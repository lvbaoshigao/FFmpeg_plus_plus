#include "transcoder_pixfmt.h"

#include <iostream>
#include <string>

int main() {
    const auto tenBitMediaCodec = ffmpegpp::resolvePixFmt("hevc_mediacodec", "h265", "yuv420p10le");
    if (tenBitMediaCodec != "nv12") {
        std::cerr << "10-bit MediaCodec input selected " << tenBitMediaCodec << " instead of nv12\n";
        return 1;
    }
    if (ffmpegpp::resolvePixFmt("h264_mediacodec", "h264", "yuv420p") != "nv12") return 2;
    if (!ffmpegpp::supportsPixFmt("h264_mediacodec", "nv12")) return 3;
    if (!ffmpegpp::supportsPixFmt("h264_mediacodec", "yuv420p")) return 4;
    if (ffmpegpp::supportsPixFmt("hevc_mediacodec", "p010le")) return 5;
    if (ffmpegpp::supportsPixFmt("libx265", "p010le") != true) return 6;
    if (ffmpegpp::resolvePixFmt("libx265", "h265", "yuv420p10le") != "yuv420p10le") return 7;
    if (ffmpegpp::resolvePixFmt("ffv1", "ffv1", "yuv420p9le") != "yuv420p9le") return 9;
    if (ffmpegpp::resolvePixFmt("ffv1", "ffv1", "yuv420p10le") != "yuv420p10le") return 25;
    if (ffmpegpp::resolvePixFmt("ffv1", "ffv1", "yuv420p12le") != "yuv420p12le") return 10;
    if (ffmpegpp::resolvePixFmt("ffv1", "ffv1", "yuv420p14le") != "yuv420p14le") return 26;
    if (ffmpegpp::resolvePixFmt("ffv1", "ffv1", "yuv420p16le") != "yuv420p16le") return 27;
    if (ffmpegpp::resolvePixFmt("ffv1", "ffv1", "yuv422p16le") != "yuv422p16le") return 11;
    if (ffmpegpp::resolvePixFmt("ffv1", "ffv1", "yuv440p10le") != "yuv440p10le") return 13;
    if (ffmpegpp::resolvePixFmt("ffv1", "ffv1", "yuv440p12le") != "yuv440p12le") return 14;
    if (ffmpegpp::resolvePixFmt("ffv1", "ffv1", "yuv411p") != "yuv411p") return 15;
    if (ffmpegpp::resolvePixFmt("ffv1", "ffv1", "yuv410p") != "yuv410p") return 16;
    if (ffmpegpp::resolvePixFmt("ffv1", "ffv1", "yuva420p10le") != "yuva420p10le") return 17;
    if (ffmpegpp::resolvePixFmt("ffv1", "ffv1", "yuva444p16le") != "yuva444p16le") return 28;
    if (ffmpegpp::resolvePixFmt("ffv1", "ffv1", "gbrp10le") != "gbrp10le") return 18;
    if (ffmpegpp::resolvePixFmt("ffv1", "ffv1", "gbrp14le") != "gbrp14le") return 29;
    if (ffmpegpp::resolvePixFmt("ffv1", "ffv1", "gray16le") != "gray16le") return 19;
    if (ffmpegpp::resolvePixFmt("ffv1", "ffv1", "gray9le") != "gray9le") return 30;
    if (ffmpegpp::resolvePixFmt("ffv1", "ffv1", "p010le") != "yuv420p10le") return 20;
    if (ffmpegpp::resolvePixFmt("ffv1", "ffv1", "rgb24") != "bgr0") return 21;
    if (ffmpegpp::resolvePixFmt("ffv1", "ffv1", "bgr24") != "bgr0") return 22;
    if (ffmpegpp::resolvePixFmt("ffv1", "ffv1", "0rgb") != "bgr0") return 23;
    if (ffmpegpp::resolvePixFmt("ffv1", "ffv1", "rgb0") != "bgr0") return 24;
    if (ffmpegpp::resolvePixFmt("ffv1", "ffv1", "bgr0") != "bgr0") return 31;
    if (ffmpegpp::resolvePixFmt("ffv1", "ffv1", "bgra") != "bgra") return 32;
    if (ffmpegpp::resolvePixFmt("ffv1", "ffv1", "yuv444p14le") != "yuv444p14le") return 12;
    if (ffmpegpp::resolvePixFmt("libx264rgb", "h264", "yuv420p") != "rgb24") return 8;
    return 0;
}
