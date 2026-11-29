#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <memory>

#include "win32_window.h"

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  // Method channel for forwarding WM_DROPFILES to the desktop_drop Dart plugin.
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> drop_channel_;

  // OLE targets retain a raw channel pointer and must be revoked before engine
  // teardown. Keep their handles because GetHandle() is null during WM_DESTROY.
  HWND child_drop_window_ = nullptr;
  HWND top_drop_window_ = nullptr;
  bool ole_initialized_ = false;
  bool tearing_down_ = false;
  std::shared_ptr<bool> frame_lifetime_;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
