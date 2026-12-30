#pragma once

namespace ffmpegpp::plugins {
// The Qt plugin host contract is independent of the desktop build label.
inline constexpr char hostVersion[] = "6.0.0-beta3";
#if defined(__ANDROID__)
inline constexpr char platform[] = "android";
#elif defined(_WIN32)
inline constexpr char platform[] = "windows";
#elif defined(__APPLE__)
inline constexpr char platform[] = "macos";
#elif defined(__linux__)
inline constexpr char platform[] = "linux";
#else
inline constexpr char platform[] = "unknown";
#endif
inline constexpr int hostApiVersion = 1;
inline constexpr char qtUiStringsCapability[] = "qt_ui_strings.v1";
} // namespace ffmpegpp::plugins
