// Standalone check, no Flutter/GTK libraries required:
// c++ -std=c++14 -Wall -Wextra -Werror -pedantic renderer_policy_test.cc -o /tmp/ffmpegpp-renderer-policy-test
#include "../renderer_policy.h"

#include <cassert>
#include <cstdio>
#include <initializer_list>

using ffmpegpp::linux_renderer::DevicePresence;
using ffmpegpp::linux_renderer::DeviceProbeFailure;
using ffmpegpp::linux_renderer::IsDrmDeviceName;
using ffmpegpp::linux_renderer::IsNvidiaDeviceName;
using ffmpegpp::linux_renderer::ProbeDeviceDirectory;
using ffmpegpp::linux_renderer::ProbeDevicePath;
using ffmpegpp::linux_renderer::ShouldUseSoftwareRenderer;
using ffmpegpp::linux_renderer::ShouldDisableImpeller;

namespace {
bool IsNullDeviceName(const char* name) { return std::strcmp(name, "null") == 0; }
}  // namespace

int main() {
  const DevicePresence states[] = {DevicePresence::kAbsent,
                                   DevicePresence::kPresent,
                                   DevicePresence::kUnknown};
  for (const auto drm : states) {
    for (const auto nvidia : states) {
      for (const auto dxg : states) {
        const bool all_absent = drm == DevicePresence::kAbsent &&
                                nvidia == DevicePresence::kAbsent &&
                                dxg == DevicePresence::kAbsent;
        assert(ShouldUseSoftwareRenderer(nullptr, drm, nvidia, dxg) == all_absent);
        // Preserve every explicitly set value, including empty/unknown values.
        for (const char* renderer : {"", "opengl", "software", "custom"}) {
          assert(!ShouldUseSoftwareRenderer(renderer, drm, nvidia, dxg));
        }
      }
    }
  }

  for (const bool drm_directory : {false, true}) {
    for (const bool nvidia_device : {false, true}) {
      assert(ShouldDisableImpeller("software", drm_directory, nvidia_device));
      for (const char* renderer : {"", "opengl", "custom"}) {
        assert(ShouldDisableImpeller(renderer, drm_directory, nvidia_device) ==
               (!drm_directory && !nvidia_device));
      }
      assert(ShouldDisableImpeller(nullptr, drm_directory, nvidia_device) ==
             (!drm_directory && !nvidia_device));
    }
  }
  // Empty /dev/dri: node probes choose software even though the old directory
  // gate alone would leave Impeller enabled. The two decisions stay aligned.
  assert(ShouldUseSoftwareRenderer(nullptr, DevicePresence::kAbsent,
                                   DevicePresence::kAbsent,
                                   DevicePresence::kAbsent));
  assert(ShouldDisableImpeller("software", true, false));

  for (const char* name : {"card0", "card12", "renderD128", "renderD129"}) {
    assert(IsDrmDeviceName(name));
  }
  for (const char* name : {"", "card", "card-1", "card0-extra", "renderD",
                            "renderDabc", "by-path", "nvidia0"}) {
    assert(!IsDrmDeviceName(name));
  }
  for (const char* name : {"nvidia0", "nvidia1", "nvidia42"}) {
    assert(IsNvidiaDeviceName(name));
  }
  for (const char* name : {"nvidia", "nvidiactl", "nvidia-uvm", "nvidia0foo",
                            "renderD128"}) {
    assert(!IsNvidiaDeviceName(name));
  }

  assert(DeviceProbeFailure(ENOENT) == DevicePresence::kAbsent);
  assert(DeviceProbeFailure(ENOTDIR) == DevicePresence::kAbsent);
  for (const int error : {EACCES, EPERM, EIO, ENOMEM}) {
    assert(DeviceProbeFailure(error) == DevicePresence::kUnknown);
  }

  // Exercise the real read-only probes without creating fixtures or GPU devices.
  assert(ProbeDevicePath("/dev/null") == DevicePresence::kPresent);
  assert(ProbeDevicePath("/dev/null/ffmpegpp-renderer-policy-missing") ==
         DevicePresence::kAbsent);
  assert(ProbeDeviceDirectory("/dev/null", IsDrmDeviceName) ==
         DevicePresence::kAbsent);
  assert(ProbeDeviceDirectory("/dev", IsNullDeviceName) ==
         DevicePresence::kPresent);
  assert(ProbeDeviceDirectory("/proc/self/task", IsDrmDeviceName) ==
         DevicePresence::kAbsent);

  std::puts("renderer policy assertions passed");
  return 0;
}
