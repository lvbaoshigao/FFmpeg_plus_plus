#include "fppx_gzip.h"

#include <cstdio>
#include <algorithm>
#include <array>
#include <cstdlib>
#include <memory>

#include "fppx_import_budget.h"
#include "miniz/miniz_tdef.h"
#include "miniz/miniz_tinfl.h"

namespace ffmpegpp {

namespace {

// CRC32（IEEE 802.3，gzip 与 FPPX v2 的完整性校验共用同一种）
uint32_t crc32Bytes(const uint8_t* data, size_t len) {
    // Imports/exports run concurrently on auxiliary FFI threads. Function-local
    // static initialization publishes a complete immutable table exactly once.
    static const auto table = [] {
        std::array<uint32_t, 256> values{};
        for (uint32_t i = 0; i < values.size(); ++i) {
            uint32_t c = i;
            for (int k = 0; k < 8; ++k)
                c = (c & 1) ? (0xEDB88320u ^ (c >> 1)) : (c >> 1);
            values[i] = c;
        }
        return values;
    }();
    uint32_t crc = 0xFFFFFFFFu;
    for (size_t i = 0; i < len; ++i) {
        if ((i & 32767u) == 0) fppx_detail::checkImportCancelled();
        crc = table[(crc ^ data[i]) & 0xFF] ^ (crc >> 8);
    }
    return crc ^ 0xFFFFFFFFu;
}

} // namespace

uint32_t fppxCrc32(const uint8_t* data, size_t len) { return crc32Bytes(data, len); }

std::vector<uint8_t> gzipCompress(const uint8_t* data, size_t len) {
    // gzip 头：magic + deflate + 无 flags + mtime 0 + XFL 0 + OS=Unix(3)
    std::vector<uint8_t> out{0x1F, 0x8B, 0x08, 0x00, 0, 0, 0, 0, 0x00, 0x03};

    // 原始 deflate 流（未设 TDEFL_WRITE_ZLIB_HEADER → raw）
    size_t defLen = 0;
    int flags = tdefl_create_comp_flags_from_zip_params(6 /*level*/, -15 /*raw*/, 0);
    std::unique_ptr<void, decltype(&free)> def(
        tdefl_compress_mem_to_heap(data, len, &defLen, flags), &free);
    if (!def) return {};
    const uint8_t* d = static_cast<const uint8_t*>(def.get());
    out.insert(out.end(), d, d + defLen);

    // gzip 尾：CRC32 + ISIZE（均小端）
    uint32_t crc = crc32Bytes(data, len);
    uint32_t isize = static_cast<uint32_t>(len & 0xFFFFFFFFu);
    for (int i = 0; i < 4; ++i) out.push_back(static_cast<uint8_t>((crc >> (8 * i)) & 0xFF));
    for (int i = 0; i < 4; ++i) out.push_back(static_cast<uint8_t>((isize >> (8 * i)) & 0xFF));
    return out;
}

bool gzipDecompress(const uint8_t* data, size_t len, std::vector<uint8_t>& out,
                    std::string& error, size_t maxOutputBytes) try {
    // A failed import must not keep a partially expanded vector (or an old
    // caller buffer) alive. The successful result is published only at the end.
    std::vector<uint8_t>().swap(out);
    error.clear();
    std::vector<uint8_t> decoded;
    fppx_detail::checkImportCancelled();
    if (!data || len < 18 || data[0] != 0x1F || data[1] != 0x8B) {
        error = "不是有效的 gzip 数据";
        return false;
    }
    if (data[2] != 0x08) {
        error = "不支持的 gzip 压缩方法";
        return false;
    }
    uint8_t flg = data[3];
    if (flg & 0xE0) { error = "gzip 头包含保留标志位"; return false; }
    size_t pos = 10; // 固定头 10 字节
    // FEXTRA(2B 长度+数据) / FNAME(0 结尾) / FCOMMENT(0 结尾) / FHCRC(2B)
    if (flg & 0x04) {
        if (pos + 2 > len) { error = "gzip 头不完整"; return false; }
        uint16_t xlen = static_cast<uint16_t>(data[pos] | (data[pos + 1] << 8));
        pos += 2 + xlen;
        // [FIX M-16] 推进后必须校验，避免 xlen 越界；后续 len - pos - 8 用无符号减法
        // 若 pos 超过 len 会回绕成巨大值 → 越界读取。
        if (pos > len) { error = "gzip FEXTRA 数据越界"; return false; }
    }
    if (flg & 0x08) {
        while (pos < len && data[pos] != 0) ++pos;
        // [FIX M-16] 必须以 NUL 结尾，否则 ++pos 会越过缓冲尾
        if (pos >= len) { error = "gzip FNAME 未以 NUL 结尾"; return false; }
        ++pos;
    }
    if (flg & 0x16) { // FCOMMENT (0x10) 与 FHCRC (0x02)
        if (flg & 0x10) {
            while (pos < len && data[pos] != 0) ++pos;
            if (pos >= len) { error = "gzip FCOMMENT 未以 NUL 结尾"; return false; }  // [FIX M-16]
            ++pos;
        }
        if (flg & 0x02) {
            if (pos + 2 > len - 8) { error = "gzip FHCRC 越界"; return false; }
            const uint16_t headerCrc = static_cast<uint16_t>(data[pos] | (data[pos + 1] << 8));
            if (static_cast<uint16_t>(crc32Bytes(data, pos)) != headerCrc) {
                error = "gzip 头 CRC 校验失败";
                return false;
            }
            pos += 2;
        }
    }
    // [FIX M-16] 用 pos <= len - 8 显式校验（等价于 pos + 8 > len，但避免无符号回绕），
    // 确保下方 data + pos 与 len - pos - 8 不会越界。
    if (pos > len - 8) { error = "gzip 头不完整"; return false; }

    // ISIZE is only a consistency check, never an allocation request.
    uint32_t isize = 0;
    for (int i = 0; i < 4; ++i)
        isize |= static_cast<uint32_t>(data[len - 4 + i]) << (8 * i);

    tinfl_decompressor inflater;
    tinfl_init(&inflater);
    std::array<uint8_t, TINFL_LZ_DICT_SIZE> dictionary{};
    const size_t deflateSize = len - pos - 8;
    size_t consumedTotal = 0, dictionaryOffset = 0;
    for (;;) {
        fppx_detail::checkImportCancelled();
        size_t consumed = std::min<size_t>(32768, deflateSize - consumedTotal);
        const bool hasMoreInput = consumed < deflateSize - consumedTotal;
        size_t written = dictionary.size() - dictionaryOffset;
        const tinfl_status status = tinfl_decompress(
            &inflater, data + pos + consumedTotal, &consumed, dictionary.data(),
            dictionary.data() + dictionaryOffset, &written,
            hasMoreInput ? TINFL_FLAG_HAS_MORE_INPUT : 0);
        consumedTotal += consumed;
        if (status < TINFL_STATUS_DONE) {
            error = "gzip 数据损坏，解压失败";
            return false;
        }
        if (written > maxOutputBytes - decoded.size()) {
            error = "解压后数据过大";
            return false;
        }
        if (written > static_cast<size_t>(isize) - decoded.size()) {
            error = "gzip 大小校验失败，数据损坏";
            return false;
        }
        const size_t needed = decoded.size() + written;
        if (needed > decoded.capacity()) {
            const size_t capacity = std::min(maxOutputBytes,
                std::max(needed, decoded.capacity() ? decoded.capacity() * 2 : size_t(32768)));
            // Charge the whole new allocation before reserve: the old and new
            // buffers can coexist during a vector growth operation.
            fppx_detail::reserveImportBytes(capacity);
            decoded.reserve(capacity);
        }
        decoded.insert(decoded.end(), dictionary.data() + dictionaryOffset,
                       dictionary.data() + dictionaryOffset + written);
        dictionaryOffset = (dictionaryOffset + written) & (dictionary.size() - 1);
        if (status == TINFL_STATUS_DONE) break;
        if (consumed == 0 && written == 0) {
            error = "gzip 数据损坏，解压无进展";
            return false;
        }
    }
    // Require exactly one complete deflate stream, with no hidden bytes.
    if (consumedTotal != deflateSize) {
        error = "gzip 压缩数据后存在多余字节";
        return false;
    }
    if (decoded.size() != isize) {
        error = "gzip 大小校验失败，数据损坏";
        return false;
    }
    uint32_t crc = 0;
    for (int i = 0; i < 4; ++i)
        crc |= static_cast<uint32_t>(data[len - 8 + i]) << (8 * i);
    fppx_detail::checkImportCancelled();
    if (crc32Bytes(decoded.data(), decoded.size()) != crc) {
        error = "gzip CRC 校验失败，数据损坏";
        return false;
    }
    out.swap(decoded);
    return true;
} catch (const std::exception& e) {
    error = e.what();
    return false;
}

} // namespace ffmpegpp
