#include "transcoder_pixfmt.h"

namespace ffmpegpp {

bool supportsPixFmt(const std::string& encoder, const std::string& pix_fmt) {
    if (encoder.find("mediacodec") != std::string::npos)
        return pix_fmt == "nv12" || pix_fmt == "yuv420p";
    return true;
}

std::string resolvePixFmt(const std::string& encoder, const std::string& codec_key,
                          const std::string& input_pix_fmt) {
    const bool is10bit = input_pix_fmt.find("10") != std::string::npos;

    // Android MediaCodec's software-frame path only accepts 8-bit YUV420P/NV12.
    // Converting 10-bit input to NV12 is intentionally lossy; the UI exposes this
    // limitation and offers no P010LE option for MediaCodec.
    if (encoder.find("mediacodec") != std::string::npos) {
        // mediacodecenc.c accepts NV12 and YUV420P, but not P010LE. Always
        // use the 8-bit semi-planar format; 10-bit input is explicitly converted.
        return "nv12";
    }

    if (encoder == "libx264rgb") return "rgb24";

    if (codec_key == "h264" || encoder.find("264") != std::string::npos) {
        return "yuv420p";
    }

    if (encoder.find("nvenc") != std::string::npos ||
        encoder.find("amf") != std::string::npos ||
        encoder.find("qsv") != std::string::npos) {
        return is10bit ? "p010le" : "nv12";
    }

    if (encoder == "libx265") {
        if (is10bit) {
            if (input_pix_fmt.find("422") != std::string::npos) return "yuv422p10le";
            if (input_pix_fmt.find("444") != std::string::npos) return "yuv444p10le";
            return "yuv420p10le";
        }
        return "yuv420p";
    }

    if (encoder == "prores_ks") {
        return is10bit ? "yuv422p10le" : "yuv422p";
    }
    if (encoder == "ffv1") {
        // These FFV1 formats preserve non-YUV color models, alpha and their full depth.
        // Let the encoder reject unsupported variants instead of silently stripping data.
        if (input_pix_fmt.rfind("yuva", 0) == 0 || input_pix_fmt.rfind("gbr", 0) == 0 ||
            input_pix_fmt.rfind("gray", 0) == 0 || input_pix_fmt == "ya8" ||
            input_pix_fmt == "rgb48le" || input_pix_fmt == "rgba64le" || input_pix_fmt == "bgra")
            return input_pix_fmt;

        // FFV1's packed RGB input is bgr0. FFmpeg converts RGB24/BGR24 and the
        // zero-padded RGB aliases to this layout without changing color channels.
        if (input_pix_fmt == "rgb24" || input_pix_fmt == "bgr24" || input_pix_fmt == "bgr0" ||
            input_pix_fmt == "0rgb" || input_pix_fmt == "rgb0")
            return "bgr0";
        // P010 is 10-bit 4:2:0 stored semi-planar; FFV1 accepts its planar equivalent.
        if (input_pix_fmt == "p010le") return "yuv420p10le";
        if (input_pix_fmt == "p016le") return "yuv420p16le";

        // FFV1 supports multiple planar YUV depths. Keeping only a 10-bit flag
        // silently converted 9/12/14/16-bit sources to 8-bit during “lossless” encoding.
        int bit_depth = 8;
        if (input_pix_fmt.rfind("yuv", 0) == 0) {
            const auto plane = input_pix_fmt.find('p', 3);
            if (plane != std::string::npos) {
                const auto digits = plane + 1;
                auto end = digits;
                while (end < input_pix_fmt.size() && input_pix_fmt[end] >= '0' && input_pix_fmt[end] <= '9') ++end;
                if (end > digits) {
                    try { bit_depth = std::stoi(input_pix_fmt.substr(digits, end - digits)); } catch (...) {}
                }
            }
        }
        if (bit_depth != 9 && bit_depth != 10 && bit_depth != 12 && bit_depth != 14 && bit_depth != 16)
            bit_depth = 8;
        const std::string depth_suffix = bit_depth == 8 ? "" : std::to_string(bit_depth) + "le";
        const std::string subsampling = input_pix_fmt.find("440") != std::string::npos ? "440"
            : input_pix_fmt.find("422") != std::string::npos ? "422"
            : input_pix_fmt.find("444") != std::string::npos ? "444"
            : input_pix_fmt.find("411") != std::string::npos ? "411"
            : input_pix_fmt.find("410") != std::string::npos ? "410" : "420";
        return "yuv" + subsampling + "p" + depth_suffix;
    }
    return "yuv420p";
}

} // namespace ffmpegpp
