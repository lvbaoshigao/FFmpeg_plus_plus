#ifndef FFMPEGPP_RENDERER_POLICY_H_
#define FFMPEGPP_RENDERER_POLICY_H_

#include <dirent.h>
#include <sys/stat.h>

#include <cerrno>
#include <cstdlib>
#include <cstring>

namespace ffmpegpp {
namespace linux_renderer {

// Only confirmed absence permits an automatic renderer change. A device node
// may be usable through a display server even when this process cannot open it.
enum class DevicePresence { kAbsent, kPresent, kUnknown };

inline bool ShouldUseSoftwareRenderer(const char* explicit_renderer,
                                     DevicePresence drm,
                                     DevicePresence nvidia,
                                     DevicePresence dxg) {
  // An explicitly set empty/unknown value belongs to the user and engine too.
  return explicit_renderer == nullptr && drm == DevicePresence::kAbsent &&
         nvidia == DevicePresence::kAbsent && dxg == DevicePresence::kAbsent;
}

// A CPU software compositor must not keep the project's Impeller default on,
// including when /dev/dri exists but contains no GPU nodes. Otherwise retain
// the runner's existing device-path compatibility gate for OpenGL.
inline bool ShouldDisableImpeller(const char* renderer, bool has_drm_directory,
                                 bool has_nvidia_device) {
  return (renderer != nullptr && std::strcmp(renderer, "software") == 0) ||
         (!has_drm_directory && !has_nvidia_device);
}

inline bool IsNumberedDeviceName(const char* name, const char* prefix) {
  const auto prefix_length = std::strlen(prefix);
  if (std::strncmp(name, prefix, prefix_length) != 0) return false;
  const char* number = name + prefix_length;
  if (*number == '\0') return false;
  for (; *number != '\0'; ++number) {
    if (*number < '0' || *number > '9') return false;
  }
  return true;
}

inline bool IsDrmDeviceName(const char* name) {
  return IsNumberedDeviceName(name, "card") ||
         IsNumberedDeviceName(name, "renderD");
}

inline bool IsNvidiaDeviceName(const char* name) {
  return IsNumberedDeviceName(name, "nvidia");
}

inline DevicePresence DeviceProbeFailure(int error) {
  return error == ENOENT || error == ENOTDIR ? DevicePresence::kAbsent
                                           : DevicePresence::kUnknown;
}

inline DevicePresence ProbeDeviceDirectory(const char* path,
                                          bool (*matches)(const char*)) {
  DIR* directory = opendir(path);
  if (directory == nullptr) return DeviceProbeFailure(errno);
  auto result = DevicePresence::kAbsent;
  while (true) {
    errno = 0;
    const dirent* entry = readdir(directory);
    if (entry == nullptr) {
      if (errno != 0) result = DevicePresence::kUnknown;
      break;
    }
    // Treat an existing matching entry conservatively; do not require access
    // permissions or open GPU devices just to choose the default renderer.
    if (matches(entry->d_name)) {
      result = DevicePresence::kPresent;
      break;
    }
  }
  closedir(directory);
  return result;
}

inline DevicePresence ProbeDevicePath(const char* path) {
  struct stat info {};
  return stat(path, &info) == 0 ? DevicePresence::kPresent
                              : DeviceProbeFailure(errno);
}

// Must run before GTK/Flutter or other application threads start. The official
// Linux embedder reads this variable in release builds as well as debug builds.
inline void ConfigureDefaultRenderer() {
  const char* explicit_renderer = std::getenv("FLUTTER_LINUX_RENDERER");
  if (explicit_renderer != nullptr) return;
  const auto drm = ProbeDeviceDirectory("/dev/dri", IsDrmDeviceName);
  const auto nvidia = ProbeDeviceDirectory("/dev", IsNvidiaDeviceName);
  const auto dxg = ProbeDevicePath("/dev/dxg");  // WSLg GPU acceleration.
  if (ShouldUseSoftwareRenderer(explicit_renderer, drm, nvidia, dxg)) {
    // Best effort; failure keeps the engine default. overwrite=0 also protects
    // an explicit setting. Use FLUTTER_LINUX_RENDERER=opengl to opt out.
    setenv("FLUTTER_LINUX_RENDERER", "software", 0);
  }
}

}  // namespace linux_renderer
}  // namespace ffmpegpp

#endif  // FFMPEGPP_RENDERER_POLICY_H_
