#define _CRT_SECURE_NO_WARNINGS
#include "flutter_window.h"

#include <ole2.h>
#include <optional>
#include <shellapi.h>
#include <string>
#include <vector>
#include <cstdio>

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include "flutter/generated_plugin_registrant.h"
#include "native_crash_handler.h"
// 独立面板窗口（desktop_multi_window）：每个子窗口是**独立的 Flutter 引擎**，
// 插件不会自动注册进去。必须在这个回调里给新引擎再跑一遍 RegisterPlugins，
// 否则子窗口里 window_manager / desktop_drop 等全部调不动。
#include "desktop_multi_window/desktop_multi_window_plugin.h"

// ---------- debug log ----------
static std::string DropLogPath() {
  const char* appdata = std::getenv("APPDATA");
  if (!appdata) appdata = "C:\\Temp";
  return std::string(appdata) + "\\FFmpeg++\\drop_debug.log";
}

static void DropLog(const char* fmt, ...) {
  static std::string path = DropLogPath();
  FILE* f = fopen(path.c_str(), "a");
  if (!f) return;
  SYSTEMTIME st;
  GetLocalTime(&st);
  fprintf(f, "[%02d:%02d:%02d.%03d] ",
          st.wHour, st.wMinute, st.wSecond, st.wMilliseconds);
  va_list ap;
  va_start(ap, fmt);
  vfprintf(f, fmt, ap);
  va_end(ap);
  fprintf(f, "\n");
  fclose(f);
}

static std::string WideToUtf8(const std::wstring& wide) {
  if (wide.empty()) return {};
  int size = WideCharToMultiByte(CP_UTF8, 0, wide.data(),
                                  (int)wide.size(), nullptr, 0, nullptr, nullptr);
  std::string result(size, 0);
  WideCharToMultiByte(CP_UTF8, 0, wide.data(), (int)wide.size(),
                      &result[0], size, nullptr, nullptr);
  return result;
}

// ---------- OLE IDropTarget ----------
class AppDropTarget : public IDropTarget {
 public:
  AppDropTarget(flutter::MethodChannel<flutter::EncodableValue>* ch,
                HWND hwnd)
      : channel_(ch), hwnd_(hwnd), ref_(1) {}

  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID riid, void** ppv) override {
    if (riid == IID_IDropTarget || riid == IID_IUnknown) {
      AddRef();
      *ppv = this;
      return S_OK;
    }
    *ppv = nullptr;
    return E_NOINTERFACE;
  }
  ULONG STDMETHODCALLTYPE AddRef() override {
    return InterlockedIncrement(&ref_);
  }
  ULONG STDMETHODCALLTYPE Release() override {
    LONG c = InterlockedDecrement(&ref_);
    if (c == 0) delete this;
    return c;
  }

  HRESULT STDMETHODCALLTYPE DragEnter(IDataObject*, DWORD,
                                      POINTL pt, DWORD* pdwEffect) override {
    DropLog("OLE DragEnter (%ld,%ld)", pt.x, pt.y);
    POINT p = {pt.x, pt.y};
    ScreenToClient(hwnd_, &p);
    channel_->InvokeMethod("entered",
        std::make_unique<flutter::EncodableValue>(flutter::EncodableList{
            flutter::EncodableValue(static_cast<double>(p.x)),
            flutter::EncodableValue(static_cast<double>(p.y)),
        }));
    *pdwEffect = DROPEFFECT_COPY;
    return S_OK;
  }

  HRESULT STDMETHODCALLTYPE DragOver(DWORD, POINTL pt,
                                     DWORD* pdwEffect) override {
    POINT p = {pt.x, pt.y};
    ScreenToClient(hwnd_, &p);
    channel_->InvokeMethod("updated",
        std::make_unique<flutter::EncodableValue>(flutter::EncodableList{
            flutter::EncodableValue(static_cast<double>(p.x)),
            flutter::EncodableValue(static_cast<double>(p.y)),
        }));
    *pdwEffect = DROPEFFECT_COPY;
    return S_OK;
  }

  HRESULT STDMETHODCALLTYPE DragLeave() override {
    DropLog("OLE DragLeave");
    channel_->InvokeMethod("exited",
        std::make_unique<flutter::EncodableValue>());
    return S_OK;
  }

  HRESULT STDMETHODCALLTYPE Drop(IDataObject* pDataObj, DWORD,
                                 POINTL pt, DWORD* pdwEffect) override {
    DropLog("OLE Drop (%ld,%ld)", pt.x, pt.y);
    flutter::EncodableList list;
    FORMATETC fmt = {CF_HDROP, nullptr, DVASPECT_CONTENT, -1, TYMED_HGLOBAL};
    STGMEDIUM stg;
    if (pDataObj->QueryGetData(&fmt) == S_OK &&
        pDataObj->GetData(&fmt, &stg) == S_OK) {
      // DragQueryFileW takes the CF_HDROP handle, not a GlobalLock pointer.
      HDROP drop = reinterpret_cast<HDROP>(stg.hGlobal);
      UINT count = DragQueryFileW(drop, 0xFFFFFFFF, nullptr, 0);
      DropLog("OLE Drop %u files", count);
      for (UINT i = 0; i < count; i++) {
        UINT len = DragQueryFileW(drop, i, nullptr, 0);
        std::wstring path(len + 1, L'\0');
        DragQueryFileW(drop, i, &path[0], len + 1);
        path.resize(len);
        list.push_back(flutter::EncodableValue(WideToUtf8(path)));
      }
      ReleaseStgMedium(&stg);
    }
    channel_->InvokeMethod("performOperation",
        std::make_unique<flutter::EncodableValue>(list));
    *pdwEffect = DROPEFFECT_COPY;
    return S_OK;
  }

 private:
  flutter::MethodChannel<flutter::EncodableValue>* channel_;
  HWND hwnd_;
  LONG ref_;
};

// -------------------------------------------------------------------------

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {
  // The base destructor cannot dispatch to this OnDestroy after members die.
  Destroy();
}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  tearing_down_ = false;
  frame_lifetime_ = std::make_shared<bool>(true);
  DropLog("===== OnCreate START =====");

  RECT frame = GetClientArea();

  NativeCrashBreadcrumb(L"Main Flutter engine/view creation starting");
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    NativeCrashBreadcrumb(L"Main Flutter engine/view creation failed");
    DropLog("FlutterViewController FAILED");
    return false;
  }
  NativeCrashBreadcrumb(L"Main Flutter engine/view created; registering plugins");
  RegisterPlugins(flutter_controller_->engine());
  NativeCrashBreadcrumb(L"Main Flutter plugins registered");
  DesktopMultiWindowSetWindowCreatedCallback([](void* controller) {
    NativeCrashBreadcrumb(L"Secondary Flutter engine created; registering plugins");
    auto* flutter_view_controller =
        reinterpret_cast<flutter::FlutterViewController*>(controller);
    auto* registry = flutter_view_controller->engine();
    RegisterPlugins(registry);
    NativeCrashBreadcrumb(L"Secondary Flutter plugins registered");
  });

  HWND child = flutter_controller_->view()->GetNativeWindow();
  SetChildContent(child);
  HWND top = GetHandle();
  DropLog("top=%p child=%p", top, child);

  // Method channel (same name as desktop_drop plugin)
  drop_channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "desktop_drop",
      &flutter::StandardMethodCodec::GetInstance());

  // --- Primary: OLE IDropTarget on child window ---
  ole_initialized_ = SUCCEEDED(OleInitialize(nullptr));
  RevokeDragDrop(child);
  auto* target = new AppDropTarget(drop_channel_.get(), child);
  HRESULT hr = RegisterDragDrop(child, target);
  if (SUCCEEDED(hr)) child_drop_window_ = child;
  DropLog("RegisterDragDrop(child) = 0x%08lx", hr);
  target->Release();

  // Also register on top window
  RevokeDragDrop(top);
  auto* target2 = new AppDropTarget(drop_channel_.get(), top);
  hr = RegisterDragDrop(top, target2);
  if (SUCCEEDED(hr)) top_drop_window_ = top;
  DropLog("RegisterDragDrop(top) = 0x%08lx", hr);
  target2->Release();

  // --- Fallback: WM_DROPFILES for elevated processes ---
  // ChangeWindowMessageFilterEx allows WM_DROPFILES through UIPI
  // without calling DragAcceptFiles (which would revoke OLE registration).
  ChangeWindowMessageFilterEx(top, WM_DROPFILES, MSGFLT_ALLOW, nullptr);
  ChangeWindowMessageFilterEx(top, WM_COPYDATA, MSGFLT_ALLOW, nullptr);
  ChangeWindowMessageFilterEx(top, 0x0049, MSGFLT_ALLOW, nullptr);
  ChangeWindowMessageFilterEx(child, WM_DROPFILES, MSGFLT_ALLOW, nullptr);
  ChangeWindowMessageFilterEx(child, WM_COPYDATA, MSGFLT_ALLOW, nullptr);
  ChangeWindowMessageFilterEx(child, 0x0049, MSGFLT_ALLOW, nullptr);
  // Enable WM_DROPFILES on both windows (only effective when OLE is blocked)
  DragAcceptFiles(top, TRUE);
  DropLog("WM_DROPFILES fallback configured");

  const std::weak_ptr<bool> frame_lifetime = frame_lifetime_;
  flutter_controller_->engine()->SetNextFrameCallback([this, frame_lifetime]() {
    if (!frame_lifetime.expired() && GetHandle()) Show();
  });
  flutter_controller_->ForceRedraw();

  NativeCrashBreadcrumb(L"Main Flutter window initialization finished");
  DropLog("===== OnCreate END =====");
  return true;
}

void FlutterWindow::OnDestroy() {
  if (tearing_down_) return;
  tearing_down_ = true;
  frame_lifetime_.reset();
  if (!flutter_controller_ && !drop_channel_ && !ole_initialized_) {
    Win32Window::OnDestroy();
    return;
  }
  NativeCrashBreadcrumb(L"Main Flutter window teardown starting");
  DropLog("OnDestroy");
  // OLE callbacks and WM_DROPFILES must lose access to the channel before its
  // messenger/engine is destroyed. Revoke while both HWNDs are still known.
  const HWND child_drop_window = child_drop_window_;
  const HWND top_drop_window = top_drop_window_;
  child_drop_window_ = nullptr;
  top_drop_window_ = nullptr;
  if (child_drop_window) RevokeDragDrop(child_drop_window);
  if (top_drop_window) RevokeDragDrop(top_drop_window);
  drop_channel_.reset();
  NativeCrashBreadcrumb(L"Main Flutter engine teardown starting");
  flutter_controller_.reset();
  NativeCrashBreadcrumb(L"Main Flutter engine teardown finished");
  if (ole_initialized_) {
    ole_initialized_ = false;
    OleUninitialize();
  }
  Win32Window::OnDestroy();
  NativeCrashBreadcrumb(L"Main Flutter window teardown finished");
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (!tearing_down_ && flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      if (flutter_controller_ && flutter_controller_->engine()) {
        flutter_controller_->engine()->ReloadSystemFonts();
      }
      break;

    case WM_DROPFILES: {
      DropLog("WM_DROPFILES on hwnd=%p", hwnd);
      HDROP hDrop = reinterpret_cast<HDROP>(wparam);
      if (drop_channel_) {
        POINT pt;
        DragQueryPoint(hDrop, &pt);
        drop_channel_->InvokeMethod("entered",
            std::make_unique<flutter::EncodableValue>(flutter::EncodableList{
                flutter::EncodableValue(static_cast<double>(pt.x)),
                flutter::EncodableValue(static_cast<double>(pt.y)),
            }));

        UINT count = DragQueryFileW(hDrop, 0xFFFFFFFF, nullptr, 0);
        DropLog("WM_DROPFILES %u files", count);
        flutter::EncodableList files;
        for (UINT i = 0; i < count; i++) {
          UINT len = DragQueryFileW(hDrop, i, nullptr, 0);
          std::wstring path(len + 1, L'\0');
          DragQueryFileW(hDrop, i, &path[0], len + 1);
          path.resize(len);
          files.push_back(flutter::EncodableValue(WideToUtf8(path)));
        }
        drop_channel_->InvokeMethod("performOperation",
            std::make_unique<flutter::EncodableValue>(files));
      }
      DragFinish(reinterpret_cast<HDROP>(wparam));
      return 0;
    }
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
