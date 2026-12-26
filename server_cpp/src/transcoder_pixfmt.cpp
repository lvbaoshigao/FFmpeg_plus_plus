#include "transcoder_pixfmt.h"
#include <algorithm>
#include <iterator>
#include <string_view>

namespace ffmpegpp {

namespace {
// Component depths from ffprobe -show_pixel_formats. A substring match would
// classify 8-bit yuv410p as 10-bit and miss formats such as nv20le.
bool isTenBit(std::string_view format) {
    if (format.size() < 3) return false;
    const auto endian = format.substr(format.size() - 2);
    if (endian != "le" && endian != "be") return false;
    format.remove_suffix(2);
    static constexpr std::string_view known[] = {
        "yuv420p10", "yuv422p10", "yuv440p10", "yuv444p10", "yuva420p10", "yuva422p10", "yuva444p10",
        "gbrp10", "gbrap10", "gray10", "p010", "p210", "p410", "y210", "x2rgb10", "x2bgr10", "nv20", "xv30",
    };
    return std::find(std::begin(known), std::end(known), format) != std::end(known);
}
} // namespace

void collect10BitWarnings(std::vector<std::string>& warnings,
                          const std::vector<std::string>& cmd,
                          const std::string& input_pix_fmt) {
    if (!isTenBit(input_pix_fmt)) return;
    // Input options end at each -i. Skip filenames and use the final output
    // selection, including re-encoding forced by filters on a copy request.
    std::string output;
    for (size_t i = 1; i + 2 < cmd.size(); ++i) {
        if (cmd[i] == "-i") {
            output.clear();
            ++i;
        } else if (cmd[i] == "-pix_fmt") {
            output = cmd[++i];
        }
    }
    // Only warn for explicitly known 8-bit destinations. Unknown hardware
    // surfaces, stream copies and audio-only commands have no known depth.
    static constexpr std::string_view eightBit[] = {
        "yuv420p", "yuv422p", "yuv444p", "yuv410p", "yuv411p", "yuv440p", "nv12", "nv21",
        "rgb24", "bgr24", "rgba", "bgra", "bgr0", "gray", "ya8", "gbrp", "gbrap", "yuva420p", "yuva422p", "yuva444p",
    };
    if (std::find(std::begin(eightBit), std::end(eightBit), output) != std::end(eightBit))
        warnings.push_back("源文件是 10-bit (" + input_pix_fmt + ")，当前输出像素格式 " + output + " 将降至 8-bit");
}

bool supportsPixFmt(const std::string& encoder, const std::string& pix_fmt) {
    if (encoder.find("mediacodec") != std::string::npos)
        return pix_fmt == "nv12" || pix_fmt == "yuv420p";
    return true;
}

std::string resolvePixFmt(const std::string& encoder, const std::string& codec_key,
                          const std::string& input_pix_fmt) {
    const bool is10bit = isTenBit(input_pix_fmt);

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
            input_pix_fmt == "rgb48le" || input_pix_fmt == "rgba64le")
            return input_pix_fmt;
        if (input_pix_fmt == "rgba" || input_pix_fmt == "argb" || input_pix_fmt == "abgr" || input_pix_fmt == "bgra")
            return "bgra";
        if (input_pix_fmt == "rgba64be" || input_pix_fmt == "bgra64le" || input_pix_fmt == "bgra64be")
            return "rgba64le";

        // FFV1's packed RGB input is bgr0. FFmpeg converts RGB24/BGR24 and the
        // zero-padded RGB aliases to this layout without changing color channels.
        if (input_pix_fmt == "rgb24" || input_pix_fmt == "bgr24" || input_pix_fmt == "bgr0" ||
            input_pix_fmt == "0rgb" || input_pix_fmt == "0bgr" || input_pix_fmt == "rgb0")
            return "bgr0";
        // Preserve the bit depth and chroma of packed and semi-planar sources.
        if (is10bit) {
            const auto layout = std::string_view(input_pix_fmt).substr(0, input_pix_fmt.size() - 2);
            if (layout == "p010") return "yuv420p10le";
            if (layout == "p210" || layout == "nv20" || layout == "y210") return "yuv422p10le";
            if (layout == "p410" || layout == "xv30") return "yuv444p10le";
            if (layout == "x2rgb10" || layout == "x2bgr10") return "gbrp10le";
        }
        if (input_pix_fmt == "p016le" || input_pix_fmt == "p016be") return "yuv420p16le";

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
