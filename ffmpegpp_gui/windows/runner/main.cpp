#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include "flutter_window.h"
#include "native_crash_handler.h"
#include "utils.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  InstallNativeCrashHandler();
  int dump_helper_exit_code = 0;
  if (RunNativeCrashDumpHelperIfRequested(&dump_helper_exit_code)) {
    return dump_helper_exit_code;
  }

  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  NativeCrashBreadcrumb(L"COM initialization starting");
  const HRESULT com_result =
      ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
  NativeCrashBreadcrumb(L"COM initialization finished");

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);
  NativeCrashBreadcrumb(L"Main window creation starting");
  if (!window.Create(L"ffmpegpp_gui", origin, size)) {
    NativeCrashBreadcrumb(L"Main window creation failed");
    window.Destroy();
    if (SUCCEEDED(com_result)) ::CoUninitialize();
    return EXIT_FAILURE;
  }
  NativeCrashBreadcrumb(L"Main window creation finished; entering message loop");
  window.SetQuitOnClose(true);

  ::MSG msg;
  BOOL message_result;
  while ((message_result = ::GetMessage(&msg, nullptr, 0, 0)) > 0) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  // Error/WM_QUIT paths can leave the window and its OLE targets alive.
  window.Destroy();
  NativeCrashBreadcrumb(L"Message loop exited; COM shutdown starting");
  if (SUCCEEDED(com_result)) ::CoUninitialize();
  NativeCrashBreadcrumb(L"COM shutdown finished");
  return message_result == -1 ? EXIT_FAILURE : EXIT_SUCCESS;
}
