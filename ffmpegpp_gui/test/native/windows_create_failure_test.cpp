#include "windows_create_failure_stubs.h"

#include <iostream>
#include <stdexcept>

// Include actual sources so both cleanup and result dispatch execute in this test.
#include "win32_window.cpp"
#include "flutter_window.cc"
#include "multi_window_manager.cc"
#include "desktop_multi_window_plugin.cpp"

void WindowChannelPluginRegisterWithRegistrar(flutter::PluginRegistrarWindows*) {}

namespace {
void Check(bool condition, const char* message) {
  if (!condition) throw std::runtime_error(message);
}

struct ResultState {
  bool success = false;
  std::string error;
  flutter::EncodableValue value;
};
class CapturedResult : public flutter::MethodResult<flutter::EncodableValue> {
 public:
  explicit CapturedResult(ResultState& state) : state_(state) {}
  void Success(const flutter::EncodableValue& value) override {
    state_.success = true;
    state_.value = value;
  }
  void Error(const std::string& code, const std::string&) override { state_.error = code; }
  void NotImplemented() override { state_.error = "not_implemented"; }
 private:
  ResultState& state_;
};

void ControllerFailure() {
  auto* manager = MultiWindowManager::Instance();
  native_test::fail_controller = true;
  Check(manager->Create(nullptr).empty(), "failed controller must fail creation");
  Check(native_test::LiveWindows() == 0, "failed controller left a live HWND with dangling window context");
  Check(native_test::destroyed_windows == 1, "failure must destroy its HWND exactly once despite WM_DESTROY reentry");

  // OnDestroy queues the same failed id during Destroy and WM_DESTROY. Running
  // the real manager cleanup on the next successful creation must tolerate it.
  native_test::fail_controller = false;
  const auto id = manager->Create(nullptr);
  Check(!id.empty(), "creation after failed controller must succeed");
  Check(manager->GetAllWindowIds() == std::vector<std::string>{id},
        "duplicate pending failed ids must not remove the replacement window");
  Check(native_test::LiveWindows() == 1, "successful replacement must keep its HWND");
  DestroyWindow(manager->GetWindow(id)->GetWindowHandle());
  Check(native_test::LiveWindows() == 0, "successful replacement must still close normally");
}

void OsWindowFailure() {
  native_test::fail_create_window = true;
  Check(MultiWindowManager::Instance()->Create(nullptr).empty(), "CreateWindow failure must fail creation");
  Check(native_test::LiveWindows() == 0, "CreateWindow failure must not leave a HWND");
  Check(native_test::destroyed_windows == 0, "no HWND exists to destroy on CreateWindow failure");
}

void PluginResult(bool fail) {
  native_test::fail_create_window = fail;
  FlutterWindowWrapper host("host", nullptr);
  flutter::PluginRegistrarWindows registrar;
  DesktopMultiWindowPlugin plugin(&host, &registrar);
  // Copy the host handler before successful child creation registers its channel.
  auto handler = flutter::MethodChannel<flutter::EncodableValue>::latest_handler;
  ResultState result;
  handler(flutter::MethodCall<flutter::EncodableValue>("createWindow", flutter::EncodableMap{}),
          std::make_unique<CapturedResult>(result));
  if (fail) {
    Check(!result.success, "failed native creation must not report Success with an empty id");
    Check(result.error == "window_create_failed", "failed native creation must report window_create_failed");
  } else {
    Check(result.success && result.error.empty(), "successful native creation must report Success");
    const auto id = std::get<std::string>(result.value);
    Check(!id.empty(), "successful native creation must return a nonempty id");
    DestroyWindow(MultiWindowManager::Instance()->GetWindow(id)->GetWindowHandle());
    Check(native_test::LiveWindows() == 0, "successful plugin window must still close normally");
  }
}
}  // namespace

int main(int argc, char** argv) {
  try {
    Check(argc == 2, "provide a regression case name");
    const std::string test = argv[1];
    if (test == "controller_failure") ControllerFailure();
    else if (test == "os_window_failure") OsWindowFailure();
    else if (test == "plugin_error") PluginResult(true);
    else if (test == "success") PluginResult(false);
    else throw std::runtime_error("unknown regression case");
    std::cout << "PASS " << test << std::endl;
    return 0;
  } catch (const std::exception& error) {
    std::cerr << "FAIL: " << error.what() << std::endl;
    return 1;
  }
}
