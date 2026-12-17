#include "jpeg_metadata.h"

#include <filesystem>
#include <fstream>
#include <iostream>
#include <iterator>
#include <random>
#include <stdexcept>
#include <string>

#ifndef _WIN32
#include <csignal>
#include <sys/resource.h>
#endif

namespace {
namespace fs = std::filesystem;
using namespace std::string_literals;

void check(bool condition, const std::string& message) {
    if (!condition) throw std::runtime_error(message);
}

std::string segment(unsigned char marker, const std::string& payload) {
    const auto length = payload.size() + 2;
    check(length <= 65535, "test segment exceeds JPEG limit");
    return std::string{char(0xff), char(marker), char(length >> 8), char(length)} + payload;
}

struct Fixture {
    const fs::path dir = fs::temp_directory_path() /
        ("ffmpegpp-jpeg-" + std::to_string(std::random_device{}()));
    const fs::path staged = dir / "staged image.tmp";

    Fixture() { check(fs::create_directory(dir), "create private test directory"); }
    ~Fixture() {
        std::error_code ignored;
        fs::remove_all(dir, ignored);
    }

    void write(const std::string& bytes) const {
        std::ofstream file(staged, std::ios::binary);
        file << bytes;
        file.close();
        check(file.good(), "write staged JPEG");
    }

    void verify(const std::string& expected, const std::string& label) const {
        std::ifstream file(staged, std::ios::binary);
        check(file.good(), label + " lost source file");
        const std::string actual{std::istreambuf_iterator<char>(file), {}};
        check(actual == expected, label + " changed unexpected bytes");
        for (const auto& entry : fs::directory_iterator(dir))
            check(entry.path() == staged, label + " left a temporary file");
    }

    void reject(const std::string& bytes, const std::string& label) const {
        write(bytes);
        std::string error;
        check(!ffmpegpp::stripJpegMetadata(staged, error), label + " accepted");
        check(!error.empty(), label + " missing error");
        verify(bytes, label);
    }
};

void testJpeg() {
    Fixture file;
    std::string error;
    check(!ffmpegpp::stripJpegMetadata(file.staged, error) && !error.empty() && fs::is_empty(file.dir),
          "missing file must stay missing");

    const auto soi = "\xff\xd8"s;
    const auto eoi = "\xff\xd9"s;
    const auto jfif = segment(0xe0, "JFIF\0\x01\x02\0\0\x01\0\x01\0\0"s);
    const auto adobe = segment(0xee, "Adobe\0\x64\0\0\0\0\x01"s);
    const auto tables = segment(0xdb, "\0"s + std::string(64, '\x01')) +
                        segment(0xdd, "\0\x10"s);
    const auto frame = segment(0xc2, "\x08\0\x10\0\x10\x01\x01\x11\0"s);
    const auto sos = segment(0xda, "\x01\x01\0\0\0\0"s);
    const auto firstScan = sos + "\x11\xff\0\xe1\x22\xff\xd0\x33\xff\xff\xd7\x44"s;
    const auto secondScan = segment(0xda, "\x01\x01\0\x01\x3f\0"s) +
        std::string(150000, '\x5a') + "\xff\0\xd9\x77"s;
    const auto exif = segment(0xe1, "Exif\0\0secret\xff\xd9"s);
    const auto xmp = segment(0xe1, "http://ns.adobe.com/xap/1.0/\0private"s);
    const auto icc = segment(0xe2, "ICC_PROFILE\0"s + std::string(65521, 'i'));
    const auto iptc = segment(0xed, "Photoshop 3.0\0private"s);
    const auto comment = segment(0xfe, "private\0\xff\xda"s);
    const auto other = segment(0xe0, "JFXX\0thumbnail"s) + segment(0xee, "custom") +
                       segment(0xe7, "vendor") + segment(0xef, "");
    const auto clean = soi + jfif + adobe + tables + frame + firstScan + "\xff"s + secondScan + eoi;
    file.write(soi + jfif + exif + other + icc + adobe + tables + comment + frame + firstScan +
               xmp + iptc + "\xff"s + secondScan + comment + exif + eoi);
    for (int pass = 0; pass < 2; ++pass) {
        error = "stale error";
        const bool ok = ffmpegpp::stripJpegMetadata(file.staged, error);
        check(ok && error.empty(), "JPEG strip failed " + error);
        file.verify(clean, "progressive JPEG");
    }

    // DNL defines the line count after the first scan line and scan data resumes.
    const auto dnl = segment(0xdc, "\0\x10"s);
    const auto dnlScan = sos + "\x11"s + dnl + "\x22"s;
    const auto dnlClean = soi + jfif + tables + frame + dnlScan + eoi;
    file.write(soi + jfif + exif + tables + frame + dnlScan + eoi);
    error.clear();
    check(ffmpegpp::stripJpegMetadata(file.staged, error) && error.empty(),
          "DNL scan failed " + error);
    file.verify(dnlClean, "DNL scan continuation");

    const auto prefix = soi + exif + frame;
    file.reject("", "empty file");
    file.reject("bad" + firstScan + eoi, "missing SOI");
    file.reject(prefix + soi + firstScan + eoi, "nested SOI");
    file.reject(prefix + eoi, "missing scan");
    file.reject(prefix + firstScan, "missing EOI");
    file.reject(prefix + firstScan + "\xff", "truncated marker");
    file.reject(prefix + firstScan + eoi + "extra", "data following EOI");
    file.reject(prefix + "\xff\0"s + firstScan + eoi, "stuffed byte outside scan");
    file.reject(prefix + "\xff\xd0"s + firstScan + eoi, "restart outside scan");
    file.reject(prefix + "\xff\xe1\0\0"s + firstScan + eoi, "zero segment length");
    file.reject(prefix + firstScan + "\xff\xfe\0\x01"s + eoi, "short segment length after scan");
    file.reject(prefix + "\xff\xdb\0"s, "truncated length");
    file.reject(prefix + "\xff\xc4\xff\xff"s + firstScan + eoi, "truncated coding segment");
    file.reject(prefix + firstScan + "\xff\xe2\0\x20"s + eoi, "truncated metadata after scan");
    file.reject(prefix + segment(0xda, "\x02\x01\0\0\0\0"s) + "abc" + eoi, "short SOS header");

#ifndef _WIN32
    // Force even a buffered write to fail without exhausting the disk.
    const auto original = prefix + firstScan + eoi;
    file.write(original);
    struct rlimit oldLimit{};
    check(getrlimit(RLIMIT_FSIZE, &oldLimit) == 0, "get file size limit");
    const auto previous = std::signal(SIGXFSZ, SIG_IGN);
    check(previous != SIG_ERR, "ignore SIGXFSZ");
    const struct rlimit restricted{1, oldLimit.rlim_max};
    check(setrlimit(RLIMIT_FSIZE, &restricted) == 0, "limit output file size");
    error.clear();
    const bool ok = ffmpegpp::stripJpegMetadata(file.staged, error);
    check(setrlimit(RLIMIT_FSIZE, &oldLimit) == 0, "restore file size limit");
    check(std::signal(SIGXFSZ, previous) != SIG_ERR, "restore SIGXFSZ");
    check(!ok && !error.empty(), "write failure must be reported");
    file.verify(original, "write failure");
#endif
}
} // namespace

int main() {
    try {
        testJpeg();
        std::cout << "JPEG metadata tests passed\n";
        return 0;
    } catch (const std::exception& ex) {
        std::cerr << "JPEG metadata test failed: " << ex.what() << '\n';
        return 1;
    }
}
