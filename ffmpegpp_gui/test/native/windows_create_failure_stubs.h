#pragma once

// Only SDK boundaries are simulated; the regression compiles repository sources.
#include <algorithm>
#include <cstdint>
#include <functional>
#include <map>
#include <memory>
#include <optional>
#include <string>
#include <utility>
#include <variant>
#include <vector>

#define __stdcall
#define CALLBACK
#define __declspec(...)
using UINT = unsigned int;
using DWORD = unsigned long;
using LONG = long;
using LONG_PTR = std::intptr_t;
using LRESULT = std::intptr_t;
using WPARAM = std::uintptr_t;
using LPARAM = std::intptr_t;
using BOOL = int;
using HMODULE = void*;
using HICON = void*;
using HMONITOR = void*;
using TCHAR = wchar_t;
using LSTATUS = long;
struct TestWindow;
using HWND = TestWindow*;
struct POINT { LONG x, y; };
struct RECT { LONG left, top, right, bottom; };
struct CREATESTRUCT { void* lpCreateParams; };
using WindowProc = LRESULT (*)(HWND, UINT, WPARAM, LPARAM);
struct WNDCLASS {
  void* hCursor = nullptr;
  const wchar_t* lpszClassName = nullptr;
  UINT style = 0;
  int cbClsExtra = 0, cbWndExtra = 0;
  void* hInstance = nullptr;
  HICON hIcon = nullptr;
  std::intptr_t hbrBackground = 0;
  const wchar_t* lpszMenuName = nullptr;
  WindowProc lpfnWndProc = nullptr;
};
struct TestWindow {
  WindowProc procedure;
  LONG_PTR user_data = 0;
  bool alive = true;
};
inline constexpr UINT WM_NCCREATE = 1, WM_DESTROY = 2, WM_DPICHANGED = 3,
    WM_SIZE = 4, WM_WINDOWPOSCHANGED = 5, WM_ACTIVATE = 6,
    WM_DWMCOLORIZATIONCOLORCHANGED = 7, WM_FONTCHANGE = 8, WM_APP = 1000;
inline constexpr int CS_HREDRAW = 1, CS_VREDRAW = 2, MAX_PATH = 260,
    WS_OVERLAPPEDWINDOW = 0, MONITOR_DEFAULTTONEAREST = 0, SW_SHOWNORMAL = 1,
    SW_SHOW = 2, SW_HIDE = 3, GWLP_USERDATA = 0, SWP_NOZORDER = 1,
    SWP_NOACTIVATE = 2, GA_ROOT = 0, TRUE = 1, ERROR_SUCCESS = 0,
    RRF_RT_REG_DWORD = 0;
inline constexpr void* HKEY_CURRENT_USER = nullptr;
inline constexpr const wchar_t* IDC_ARROW = L"arrow";
inline constexpr const wchar_t* IDI_APPLICATION = L"app";

namespace native_test {
inline WNDCLASS registered_class;
inline bool fail_create_window = false;
inline bool fail_controller = false;
inline int destroyed_windows = 0;
inline std::vector<std::unique_ptr<TestWindow>> windows;
inline std::size_t LiveWindows() {
  std::size_t count = 0;
  for (const auto& window : windows) count += window->alive;
  return count;
}
}  // namespace native_test

inline void* LoadCursor(void*, const wchar_t*) { return nullptr; }
inline void* GetModuleHandle(void*) { return nullptr; }
inline void GetModuleFileName(void*, TCHAR*, int) {}
inline HICON ExtractIcon(void*, TCHAR*, int) { return nullptr; }
inline HICON LoadIcon(void*, const wchar_t*) { return nullptr; }
inline void RegisterClass(const WNDCLASS* value) { native_test::registered_class = *value; }
inline void UnregisterClass(const wchar_t*, void*) {}
inline HMODULE LoadLibraryA(const char*) { return nullptr; }
inline void* GetProcAddress(HMODULE, const char*) { return nullptr; }
inline void FreeLibrary(HMODULE) {}
inline HMONITOR MonitorFromPoint(POINT, int) { return nullptr; }
inline UINT FlutterDesktopGetDpiForMonitor(HMONITOR) { return 96; }
inline LONG_PTR SetWindowLongPtr(HWND window, int, LONG_PTR value) {
  return std::exchange(window->user_data, value);
}
inline LONG_PTR GetWindowLongPtr(HWND window, int) { return window->user_data; }
inline HWND CreateWindow(const wchar_t*, const wchar_t*, int, int, int, int, int,
                         HWND, void*, void*, void* context) {
  if (native_test::fail_create_window) return nullptr;
  auto owned = std::make_unique<TestWindow>();
  owned->procedure = native_test::registered_class.lpfnWndProc;
  auto* window = owned.get();
  native_test::windows.push_back(std::move(owned));
  CREATESTRUCT creation{context};
  window->procedure(window, WM_NCCREATE, 0, reinterpret_cast<LPARAM>(&creation));
  // Font notifications are also legal before Flutter controller initialization.
  window->procedure(window, WM_FONTCHANGE, 0, 0);
  return window;
}
inline BOOL DestroyWindow(HWND window) {
  if (!window || !window->alive) return 0;
  ++native_test::destroyed_windows;
  // Exercise controller-null dispatch and the synchronous WM_DESTROY reentry.
  window->procedure(window, WM_FONTCHANGE, 0, 0);
  window->procedure(window, WM_DESTROY, 0, 0);
  window->alive = false;
  return TRUE;
}
inline BOOL ShowWindow(HWND, int) { return TRUE; }
inline LRESULT DefWindowProc(HWND, UINT, WPARAM, LPARAM) { return 0; }
inline void PostQuitMessage(int) {}
inline void SetWindowPos(HWND, void*, LONG, LONG, LONG, LONG, int) {}
inline BOOL PostMessage(HWND, UINT, WPARAM, LPARAM) { return TRUE; }
inline void SetFocus(HWND) {}
inline void SetParent(HWND, HWND) {}
inline void MoveWindow(HWND, LONG, LONG, LONG, LONG, BOOL) {}
inline void GetClientRect(HWND, RECT* frame) { *frame = RECT{0, 0, 800, 600}; }
inline LSTATUS RegGetValue(void*, const wchar_t*, const wchar_t*, int, void*,
                           DWORD*, DWORD*) { return 1; }
inline void DwmSetWindowAttribute(HWND, int, const BOOL*, std::size_t) {}
inline HWND GetAncestor(HWND window, int) { return window; }
struct UUID { unsigned int value; };
using RPC_CSTR = unsigned char*;
inline void UuidCreate(UUID* uuid) { static unsigned int next = 0; uuid->value = ++next; }
inline void UuidToStringA(UUID* uuid, RPC_CSTR* output) {
  const auto id = std::to_string(uuid->value);
  *output = new unsigned char[id.size() + 1];
  std::copy(id.c_str(), id.c_str() + id.size() + 1, *output);
}
inline void RpcStringFreeA(RPC_CSTR* value) { delete[] *value; }
using FlutterDesktopPluginRegistrarRef = void*;
inline void* FlutterDesktopPluginRegistrarGetView(void*) { return nullptr; }
inline HWND FlutterDesktopViewGetHWND(void*) { return nullptr; }

namespace flutter {
class EncodableValue;
using EncodableList = std::vector<EncodableValue>;
using EncodableMap = std::map<EncodableValue, EncodableValue>;
class EncodableValue : public std::variant<std::monostate, bool, std::string,
                                           EncodableList, EncodableMap> {
 public:
  using variant::variant;
  EncodableValue(const char* text) : variant(std::string(text)) {}
};
template <class T> class MethodResult {
 public:
  virtual ~MethodResult() = default;
  virtual void Success(const T& value = T()) = 0;
  virtual void Error(const std::string& code, const std::string& message) = 0;
  virtual void NotImplemented() = 0;
};
template <class T> class MethodCall {
 public:
  MethodCall(std::string name, T arguments)
      : name_(std::move(name)), arguments_(std::move(arguments)) {}
  const std::string& method_name() const { return name_; }
  const T* arguments() const { return &arguments_; }
 private:
  std::string name_;
  T arguments_;
};
class StandardMethodCodec {
 public:
  static const StandardMethodCodec& GetInstance() { static StandardMethodCodec codec; return codec; }
};
template <class T = EncodableValue> class MethodChannel {
 public:
  using Handler = std::function<void(const MethodCall<T>&, std::unique_ptr<MethodResult<T>>)>;
  inline static Handler latest_handler;
  MethodChannel(void*, const char*, const StandardMethodCodec*) {}
  void SetMethodCallHandler(Handler handler) { latest_handler = std::move(handler); }
  void InvokeMethod(const std::string&, std::unique_ptr<T>) {}
};
class Plugin { public: virtual ~Plugin() = default; };
class PluginRegistrarWindows {
 public:
  void* messenger() { return nullptr; }
  void AddPlugin(std::unique_ptr<Plugin> plugin) { plugins_.push_back(std::move(plugin)); }
 private:
  std::vector<std::unique_ptr<Plugin>> plugins_;
};
class PluginRegistrarManager {
 public:
  static PluginRegistrarManager* GetInstance() { static PluginRegistrarManager manager; return &manager; }
  template <class T> T* GetRegistrar(FlutterDesktopPluginRegistrarRef registrar) {
    return static_cast<T*>(registrar);
  }
};
enum class UIThreadPolicy { RunOnSeparateThread };
class DartProject {
 public:
  explicit DartProject(const wchar_t*) {}
  void set_ui_thread_policy(UIThreadPolicy) {}
  void set_dart_entrypoint_arguments(const std::vector<std::string>&) {}
};
class FlutterEngine {
 public:
  void ReloadSystemFonts() {}
  FlutterDesktopPluginRegistrarRef GetRegistrarForPlugin(const char*) { return &registrar_; }
 private:
  PluginRegistrarWindows registrar_;
};
class FlutterView {
 public:
  HWND GetNativeWindow() { return reinterpret_cast<HWND>(1); }
};
class FlutterViewController {
 public:
  FlutterViewController(LONG, LONG, const DartProject&) {
    if (!native_test::fail_controller) {
      engine_ = std::make_unique<FlutterEngine>();
      view_ = std::make_unique<FlutterView>();
    }
  }
  FlutterEngine* engine() { return engine_.get(); }
  FlutterView* view() { return view_.get(); }
  std::optional<LRESULT> HandleTopLevelWindowProc(HWND, UINT, WPARAM, LPARAM) { return std::nullopt; }
 private:
  std::unique_ptr<FlutterEngine> engine_;
  std::unique_ptr<FlutterView> view_;
};
}  // namespace flutter
