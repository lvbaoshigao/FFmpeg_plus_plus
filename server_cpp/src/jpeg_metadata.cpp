#include "jpeg_metadata.h"

#include <array>
#include <cerrno>
#include <cstdio>
#include <cstring>
#include <fcntl.h>
#include <memory>
#include <random>
#include <stdexcept>

#ifdef _WIN32
#include <io.h>
#include <sys/stat.h>
#else
#include <unistd.h>
#endif

namespace ffmpegpp {
namespace {
namespace fs = std::filesystem;
using File = std::unique_ptr<std::FILE, int (*)(std::FILE*)>;

// Keep ownership separate from the open stream so failures on close or rename
// also remove the temporary file. Never unlink a name we failed to create.
struct PendingJpeg {
    PendingJpeg() = default;
    PendingJpeg(const PendingJpeg&) = delete;
    PendingJpeg& operator=(const PendingJpeg&) = delete;

    fs::path path;
    bool owned = false;

    ~PendingJpeg() {
        std::error_code ignored;
        if (owned) fs::remove(path, ignored);
    }

    File create(const fs::path& directory) {
        std::random_device random;
        for (int attempt = 0; attempt < 32; ++attempt) {
            path = directory / (".jpeg-strip-" + std::to_string(random()) + "-" +
                                std::to_string(random()) + ".tmp");
#ifdef _WIN32
            const int fd = ::_wopen(path.c_str(), _O_WRONLY | _O_CREAT | _O_EXCL | _O_BINARY |
                                    _O_NOINHERIT, _S_IREAD | _S_IWRITE);
#else
            const int fd = ::open(path.c_str(), O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0666);
#endif
            if (fd < 0) {
                if (errno == EEXIST) continue;
                break;
            }
            owned = true;
#ifdef _WIN32
            if (auto* file = ::_fdopen(fd, "wb")) return File(file, &std::fclose);
            ::_close(fd);
#else
            if (auto* file = ::fdopen(fd, "wb")) return File(file, &std::fclose);
            ::close(fd);
#endif
            break;
        }
        throw std::runtime_error("无法创建 JPEG 临时文件");
    }
};

void putByte(std::FILE* output, int byte) {
    if (std::fputc(byte, output) == EOF) throw std::runtime_error("写入 JPEG 临时文件失败");
}

void copyJpeg(std::FILE* input, std::FILE* output) {
    if (std::fgetc(input) != 0xff || std::fgetc(input) != 0xd8)
        throw std::runtime_error("缺少 JPEG 起始标记");
    putByte(output, 0xff);
    putByte(output, 0xd8);

    // A length includes its own two bytes. Only one length-delimited segment
    // ever needs buffering, regardless of the size of the entropy-coded scans.
    std::array<unsigned char, 65535> segment;
    bool inScan = false;
    bool sawScan = false;
    for (;;) {
        const int byte = std::fgetc(input);
        if (byte == EOF) throw std::runtime_error("缺少 JPEG 结束标记");
        if (byte != 0xff) {
            if (!inScan) throw std::runtime_error("无效的 JPEG 标记");
            putByte(output, byte);
            continue;
        }

        int marker = std::fgetc(input);
        while (marker == 0xff) { // Preserve marker fill bytes.
            putByte(output, 0xff);
            marker = std::fgetc(input);
        }
        if (marker == EOF) throw std::runtime_error("JPEG 标记不完整");
        // Stuffed FF and restart markers belong to the current scan. TEM is
        // also standalone. All other markers return us to segment parsing.
        if (marker == 0x01 || (inScan && (marker == 0 || (marker >= 0xd0 && marker <= 0xd7)))) {
            putByte(output, 0xff);
            putByte(output, marker);
            continue;
        }
        if (marker == 0xd9) {
            if (!sawScan || std::fgetc(input) != EOF || std::ferror(input))
                throw std::runtime_error("JPEG 缺少扫描数据或结束标记后含有额外数据");
            putByte(output, 0xff);
            putByte(output, marker);
            return;
        }
        if (marker < 0xc0 || (marker >= 0xd0 && marker <= 0xd8))
            throw std::runtime_error("无效的 JPEG 标记");

        if (std::fread(segment.data(), 1, 2, input) != 2)
            throw std::runtime_error("JPEG 段长度不完整");
        const std::size_t length = (segment[0] << 8) | segment[1];
        if (length < 2 || std::fread(segment.data() + 2, 1, length - 2, input) != length - 2)
            throw std::runtime_error("JPEG 段长度无效或数据不完整");

        const bool dnlContinuesScan = inScan && marker == 0xdc;
        inScan = marker == 0xda || dnlContinuesScan;
        if (inScan && marker == 0xda) {
            // SOS carries two selector bytes per component and six fixed bytes.
            if (length < 8 || segment[2] > 4 || length != 6u + 2u * segment[2])
                throw std::runtime_error("JPEG 扫描头长度无效");
            sawScan = true;
        }
        if (marker == 0xfe) continue; // COM
        if (marker >= 0xe0 && marker <= 0xef) {
            const auto* payload = segment.data() + 2;
            const bool jfif = marker == 0xe0 && length >= 7 && std::memcmp(payload, "JFIF\0", 5) == 0;
            const bool adobe = marker == 0xee && length >= 7 && std::memcmp(payload, "Adobe", 5) == 0;
            if (!jfif && !adobe) continue;
        }
        putByte(output, 0xff);
        putByte(output, marker);
        if (std::fwrite(segment.data(), 1, length, output) != length)
            throw std::runtime_error("写入 JPEG 临时文件失败");
    }
}

} // namespace

bool stripJpegMetadata(const fs::path& stagedPath, std::string& error) {
    error.clear();
    try {
        if (stagedPath.native().find(fs::path::value_type{}) != fs::path::string_type::npos)
            throw std::runtime_error("JPEG 暂存路径无效");
        const auto target = fs::absolute(stagedPath);
        if (!fs::is_regular_file(fs::symlink_status(target)))
            throw std::runtime_error("JPEG 暂存路径不是普通文件");
#ifdef _WIN32
        File input(::_wfopen(target.c_str(), L"rb"), &std::fclose);
#else
        File input(std::fopen(target.c_str(), "rb"), &std::fclose);
#endif
        if (!input) throw std::runtime_error("无法打开 JPEG 暂存文件");
        PendingJpeg temp;
        auto output = temp.create(target.parent_path());
        copyJpeg(input.get(), output.get());
        if (std::fclose(input.release()) != 0) throw std::runtime_error("读取 JPEG 暂存文件失败");
        if (std::fflush(output.get()) != 0 || std::ferror(output.get()))
            throw std::runtime_error("刷新 JPEG 临时文件失败");
#ifdef _WIN32
        const bool synced = ::_commit(::_fileno(output.get())) == 0;
#else
        const bool synced = ::fsync(::fileno(output.get())) == 0;
#endif
        if (std::fclose(output.release()) != 0 || !synced)
            throw std::runtime_error("保存 JPEG 临时文件失败");

        // Same-directory rename replaces atomically. Never delete the original
        // or fall back to copying if replacement fails.
        std::error_code ec;
        fs::rename(temp.path, target, ec);
        if (ec) throw std::runtime_error("无法替换 JPEG 暂存文件");
        temp.owned = false;
        return true;
    } catch (const std::exception& ex) {
        error = ex.what();
        return false;
    }
}

} // namespace ffmpegpp
