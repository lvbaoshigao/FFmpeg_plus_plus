#include "native_crash_handler.h"

#ifndef UNICODE
#define UNICODE
#endif
#ifndef _UNICODE
#define _UNICODE
#endif
#ifndef _WIN32_WINNT
#define _WIN32_WINNT 0x0601
#endif
#include <windows.h>
#include <dbghelp.h>
#include <commctrl.h>
#include <dwmapi.h>
#include <shellapi.h>
#include <strsafe.h>

#include <atomic>
#include <cstddef>
#include <cstdlib>
#include <cwchar>

namespace {

constexpr size_t kPathCapacity = 32768;
constexpr size_t kReportCapacity = kPathCapacity * 3 + 8192;
constexpr unsigned int kBreadcrumbCount = 32;
using WriteDump = decltype(&MiniDumpWriteDump);

// Reserve storage before a crash: reporting must not allocate C++ objects or
// acquire application locks when the heap, engine, or UI may be damaged.
wchar_t g_crash_directory[kPathCapacity] = {};
wchar_t g_executable_path[kPathCapacity] = {};
wchar_t g_dump_command[kPathCapacity * 2 + 160] = {};
wchar_t g_crash_ui_command[kPathCapacity] = {};
wchar_t g_report_path[kPathCapacity] = {};
wchar_t g_dump_path[kPathCapacity] = {};
wchar_t g_pending_path[kPathCapacity] = {};
wchar_t g_pending_temp_path[kPathCapacity] = {};
wchar_t g_module_path[kPathCapacity] = {};
wchar_t g_report[kReportCapacity] = {};
char g_utf8_report[kReportCapacity * 3] = {};
wchar_t g_crash_fallback_dialog[kPathCapacity * 2 + 512] = {};

WriteDump g_write_dump = nullptr;
DWORD g_dump_load_error = ERROR_MOD_NOT_FOUND;
volatile LONG g_handling_crash = 0;
bool g_report_saved = false;
bool g_pending_saved = false;
bool g_is_crash_helper = false;
bool g_is_report_helper = false;
std::atomic<unsigned int> g_breadcrumb_index{0};
std::atomic<const wchar_t*> g_breadcrumbs[kBreadcrumbCount] = {};
static_assert(std::atomic<const wchar_t*>::is_always_lock_free,
              "Crash breadcrumbs must not acquire locks.");
static_assert(std::atomic<unsigned int>::is_always_lock_free,
              "Crash breadcrumbs must not acquire locks.");

bool EnsureDirectory(const wchar_t* path) {
  if (CreateDirectoryW(path, nullptr)) return true;
  if (GetLastError() != ERROR_ALREADY_EXISTS) return false;
  const DWORD attributes = GetFileAttributesW(path);
  return attributes != INVALID_FILE_ATTRIBUTES &&
         (attributes & FILE_ATTRIBUTE_DIRECTORY) != 0;
}

void PrepareCrashDirectory() {
  // APPDATA is deliberately shared with Dart. Do not clear an existing pending
  // report here: the next launch owns importing and acknowledging that file.
  const DWORD length = GetEnvironmentVariableW(
      L"APPDATA", g_crash_directory, static_cast<DWORD>(kPathCapacity));
  if (length == 0 || length >= kPathCapacity) {
    g_crash_directory[0] = L'\0';
    return;
  }
  if (FAILED(StringCchCatW(g_crash_directory, kPathCapacity, L"\\FFmpeg++"))) {
    g_crash_directory[0] = L'\0';
    return;
  }
  EnsureDirectory(g_crash_directory);
  if (FAILED(StringCchCatW(g_crash_directory, kPathCapacity, L"\\crashes"))) {
    g_crash_directory[0] = L'\0';
    return;
  }
  EnsureDirectory(g_crash_directory);
  if (FAILED(StringCchPrintfW(g_pending_path, kPathCapacity,
                             L"%s\\pending-native-crash.txt",
                             g_crash_directory))) {
    g_pending_path[0] = L'\0';
  }
}

void LoadDumpWriter() {
  // Use an absolute system path, never an app/current-directory DLL search.
  // Keep DbgHelp loaded for process lifetime, including engine teardown.
  wchar_t path[MAX_PATH] = {};
  const UINT length = GetSystemDirectoryW(path, ARRAYSIZE(path));
  if (length == 0) {
    g_dump_load_error = GetLastError();
    return;
  }
  if (length >= ARRAYSIZE(path) ||
      FAILED(StringCchCatW(path, ARRAYSIZE(path), L"\\dbghelp.dll"))) {
    g_dump_load_error = ERROR_INSUFFICIENT_BUFFER;
    return;
  }
  HMODULE module = LoadLibraryW(path);
  if (!module) {
    g_dump_load_error = GetLastError();
    return;
  }
  const FARPROC entry = GetProcAddress(module, "MiniDumpWriteDump");
  static_assert(sizeof(entry) == sizeof(g_write_dump),
                "Windows function pointers must have equal size.");
  // Copy the pointer representation without an incompatible-function cast.
  memcpy_s(&g_write_dump, sizeof(g_write_dump), &entry, sizeof(entry));
  if (!g_write_dump) g_dump_load_error = ERROR_PROC_NOT_FOUND;
}

bool WriteUtf8Report(const wchar_t* path, DWORD length) {
  if (!path[0]) return false;
  HANDLE file = CreateFileW(path, GENERIC_WRITE, FILE_SHARE_READ, nullptr,
                            CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (file == INVALID_HANDLE_VALUE) return false;
  DWORD offset = 0;
  bool success = true;
  while (offset < length) {
    DWORD written = 0;
    if (!WriteFile(file, g_utf8_report + offset, length - offset, &written,
                   nullptr) || written == 0) {
      success = false;
      break;
    }
    offset += written;
  }
  if (!FlushFileBuffers(file)) success = false;
  CloseHandle(file);
  return success;
}

void SaveReports() {
  const int length = WideCharToMultiByte(
      CP_UTF8, 0, g_report, -1, g_utf8_report,
      static_cast<int>(ARRAYSIZE(g_utf8_report)), nullptr, nullptr);
  if (length <= 0) return;
  // No BOM or trailing NUL: this is plain UTF-8 for Dart File.readAsString().
  const DWORD bytes = static_cast<DWORD>(length - 1);
  g_report_saved = WriteUtf8Report(g_report_path, bytes);
  // Publish the marker only after a complete, flushed UTF-8 write. A failed
  // final update keeps the earlier crash marker instead of truncating it.
  if (WriteUtf8Report(g_pending_temp_path, bytes)) {
    if (MoveFileExW(g_pending_temp_path, g_pending_path,
                    MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)) {
      g_pending_saved = true;
    } else {
      DeleteFileW(g_pending_temp_path);
    }
  }
}

DWORD WriteDumpForProcess(HANDLE process, DWORD process_id, DWORD thread_id,
                          EXCEPTION_POINTERS* exception,
                          const wchar_t* dump_path, BOOL client_pointers) {
  if (!g_write_dump) return g_dump_load_error;
  HANDLE file = CreateFileW(dump_path, GENERIC_WRITE, FILE_SHARE_READ, nullptr,
                            CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (file == INVALID_HANDLE_VALUE) return GetLastError();
  MINIDUMP_EXCEPTION_INFORMATION information = {};
  information.ThreadId = thread_id;
  information.ExceptionPointers = exception;
  information.ClientPointers = client_pointers;
  BOOL success = FALSE;
  DWORD error = ERROR_GEN_FAILURE;
  __try {
    success = g_write_dump(
        process, process_id, file,
        static_cast<MINIDUMP_TYPE>(MiniDumpNormal | MiniDumpWithThreadInfo |
                                   MiniDumpWithUnloadedModules),
        exception ? &information : nullptr, nullptr, nullptr);
    if (!success) {
      error = GetLastError();
      if (error == ERROR_SUCCESS) error = ERROR_GEN_FAILURE;
    }
  } __except (EXCEPTION_EXECUTE_HANDLER) {
    success = FALSE;
    error = GetExceptionCode();
    if (error == ERROR_SUCCESS) error = ERROR_UNHANDLED_EXCEPTION;
  }
  if (success && !FlushFileBuffers(file)) {
    success = FALSE;
    error = GetLastError();
  }
  CloseHandle(file);
  if (!success) DeleteFileW(dump_path);
  if (success) return ERROR_SUCCESS;
  return error == ERROR_SUCCESS ? ERROR_GEN_FAILURE : error;
}

DWORD SaveDump(EXCEPTION_POINTERS* exception) {
  if (!g_write_dump) return g_dump_load_error;
  if (!g_executable_path[0]) return ERROR_FILE_NOT_FOUND;
  if (FAILED(StringCchPrintfW(
          g_dump_command, ARRAYSIZE(g_dump_command),
          L"\"%s\" --ffmpegpp-native-crash-dump %lu %lu %p \"%s\"",
          g_executable_path, GetCurrentProcessId(), GetCurrentThreadId(),
          exception, g_dump_path))) {
    return ERROR_INSUFFICIENT_BUFFER;
  }
  STARTUPINFOW startup = {};
  startup.cb = sizeof(startup);
  startup.dwFlags = STARTF_USESHOWWINDOW;
  startup.wShowWindow = SW_HIDE;
  PROCESS_INFORMATION helper = {};
  if (!CreateProcessW(g_executable_path, g_dump_command, nullptr, nullptr,
                      FALSE, CREATE_NO_WINDOW, nullptr, nullptr, &startup,
                      &helper)) {
    return GetLastError();
  }
  CloseHandle(helper.hThread);
  // A damaged loader or DbgHelp must not indefinitely block the fatal dialog.
  // The helper reads the exception/context from this waiting parent process.
  const DWORD wait = WaitForSingleObject(helper.hProcess, 8000);
  DWORD error = ERROR_GEN_FAILURE;
  bool helper_stopped = wait == WAIT_OBJECT_0;
  if (helper_stopped) {
    if (!GetExitCodeProcess(helper.hProcess, &error)) error = GetLastError();
  } else {
    error = wait == WAIT_TIMEOUT ? ERROR_TIMEOUT : GetLastError();
    TerminateProcess(helper.hProcess, error);
    helper_stopped = WaitForSingleObject(helper.hProcess, 1000) == WAIT_OBJECT_0;
  }
  CloseHandle(helper.hProcess);
  if (error != ERROR_SUCCESS && helper_stopped) DeleteFileW(g_dump_path);
  return error;
}

void WriteCrashReport(EXCEPTION_POINTERS* exception) {
  if (!g_crash_directory[0]) PrepareCrashDirectory();
  if (!g_crash_directory[0]) return;
  EnsureDirectory(g_crash_directory);
  SYSTEMTIME utc = {};
  GetSystemTime(&utc);
  const DWORD process_id = GetCurrentProcessId();
  const DWORD thread_id = GetCurrentThreadId();
  if (FAILED(StringCchPrintfW(
          g_report_path, kPathCapacity,
          L"%s\\native-crash-%04u%02u%02u-%02u%02u%02u-%03u-%lu-%lu.txt",
          g_crash_directory, utc.wYear, utc.wMonth, utc.wDay, utc.wHour,
          utc.wMinute, utc.wSecond, utc.wMilliseconds, process_id, thread_id)) ||
      FAILED(StringCchPrintfW(
          g_dump_path, kPathCapacity,
          L"%s\\native-crash-%04u%02u%02u-%02u%02u%02u-%03u-%lu-%lu.dmp",
          g_crash_directory, utc.wYear, utc.wMonth, utc.wDay, utc.wHour,
          utc.wMinute, utc.wSecond, utc.wMilliseconds, process_id, thread_id))) {
    return;
  }

  if (FAILED(StringCchPrintfW(g_pending_temp_path, kPathCapacity,
                             L"%s.pending", g_report_path))) {
    g_pending_temp_path[0] = L'\0';
  }

  const EXCEPTION_RECORD* record = exception ? exception->ExceptionRecord : nullptr;
  const DWORD code = record ? record->ExceptionCode : 0;
  const void* address = record ? record->ExceptionAddress : nullptr;
  MEMORY_BASIC_INFORMATION memory = {};
  const void* module_base = nullptr;
  if (address && VirtualQuery(address, &memory, sizeof(memory)) != 0) {
    module_base = memory.AllocationBase;
    if (GetModuleFileNameW(static_cast<HMODULE>(memory.AllocationBase),
                           g_module_path, static_cast<DWORD>(kPathCapacity)) == 0) {
      g_module_path[0] = L'\0';
    }
    g_module_path[kPathCapacity - 1] = L'\0';
  }
  StringCchPrintfW(
      g_report, kReportCapacity,
      L"FFmpeg++ fatal native crash\r\n"
      L"Timestamp (UTC): %04u-%02u-%02uT%02u:%02u:%02u.%03uZ\r\n"
      L"Process id: %lu\r\nThread id: %lu\r\n"
      L"Exception code: 0x%08lX\r\nException address: %p\r\n"
      L"Exception module: %s\r\nModule base: %p\r\n"
      L"Report path: %s\r\nDump path: %s\r\n"
      L"Recent native lifecycle (oldest first):\r\n",
      utc.wYear, utc.wMonth, utc.wDay, utc.wHour, utc.wMinute, utc.wSecond,
      utc.wMilliseconds, process_id, thread_id, code, address,
      g_module_path[0] ? g_module_path : L"<unknown>", module_base,
      g_report_path, g_dump_path);
  const unsigned int end = g_breadcrumb_index.load(std::memory_order_acquire);
  const unsigned int count = end < kBreadcrumbCount ? end : kBreadcrumbCount;
  for (unsigned int i = end - count; i != end; ++i) {
    const wchar_t* context =
        g_breadcrumbs[i % kBreadcrumbCount].load(std::memory_order_acquire);
    if (context) {
      StringCchCatW(g_report, kReportCapacity, L"  ");
      StringCchCatW(g_report, kReportCapacity, context);
      StringCchCatW(g_report, kReportCapacity, L"\r\n");
    }
  }
  // Persist text BEFORE entering DbgHelp; even a dump failure/hang leaves Dart
  // a readable crash marker. Append its final status once the dump attempt ends.
  const size_t status_offset = wcslen(g_report);
  StringCchCatW(g_report, kReportCapacity, L"Dump status: attempting\r\n");
  SaveReports();
  const DWORD dump_error = SaveDump(exception);
  g_report[status_offset] = L'\0';
  wchar_t status[128] = {};
  StringCchPrintfW(status, ARRAYSIZE(status),
                   L"Dump status: %s (Win32/exception code 0x%08lX)\r\n",
                   dump_error == ERROR_SUCCESS ? L"written" : L"failed", dump_error);
  StringCchCatW(g_report, kReportCapacity, status);
  SaveReports();
}

constexpr int kRestartButtonId = 101;
constexpr DWORD kParentExitWaitMs = 12000;

struct CrashDialogContext {
  DWORD parent_process_id = 0;
  wchar_t report_path[kPathCapacity] = {};
  wchar_t log_directory[kPathCapacity] = {};
  wchar_t dump_path[kPathCapacity] = {};
  bool report_available = false;
};

bool ReadCrashReport(const wchar_t* path) {
  if (!path || !path[0]) return false;
  HANDLE file = CreateFileW(path, GENERIC_READ,
                            FILE_SHARE_READ | FILE_SHARE_DELETE, nullptr,
                            OPEN_EXISTING, FILE_FLAG_SEQUENTIAL_SCAN, nullptr);
  if (file == INVALID_HANDLE_VALUE) return false;
  LARGE_INTEGER size = {};
  bool success = GetFileSizeEx(file, &size) && size.QuadPart > 0 &&
                 size.QuadPart < static_cast<LONGLONG>(sizeof(g_utf8_report));
  DWORD total = 0;
  while (success && total < static_cast<DWORD>(size.QuadPart)) {
    DWORD read = 0;
    if (!ReadFile(file, g_utf8_report + total,
                  static_cast<DWORD>(size.QuadPart) - total, &read, nullptr) ||
        read == 0) {
      success = false;
      break;
    }
    total += read;
  }
  CloseHandle(file);
  if (!success) return false;
  const int characters = MultiByteToWideChar(
      CP_UTF8, MB_ERR_INVALID_CHARS, g_utf8_report, static_cast<int>(total),
      g_report, static_cast<int>(ARRAYSIZE(g_report) - 1));
  if (characters <= 0) return false;
  g_report[characters] = L'\0';
  return true;
}

bool AppendDialogText(wchar_t* text, size_t capacity, const wchar_t* suffix) {
  return SUCCEEDED(StringCchCatW(text, capacity, suffix));
}

bool AppendEscapedPath(wchar_t* text, size_t capacity, const wchar_t* path) {
  size_t used = 0;
  if (FAILED(StringCchLengthW(text, capacity, &used))) return false;
  for (const wchar_t* current = path; *current; ++current) {
    const wchar_t* escaped = nullptr;
    switch (*current) {
      case L'&': escaped = L"&amp;"; break;
      case L'<': escaped = L"&lt;"; break;
      case L'>': escaped = L"&gt;"; break;
      default: break;
    }
    const wchar_t one_character[] = {*current, L'\0'};
    const wchar_t* output = escaped ? escaped : one_character;
    const size_t length = wcslen(output);
    if (used + length >= capacity) return false;
    memcpy(text + used, output, length * sizeof(wchar_t));
    used += length;
    text[used] = L'\0';
  }
  return true;
}

void DeriveDumpPath(CrashDialogContext* context) {
  const size_t length = wcslen(context->report_path);
  if (length < 4 || _wcsicmp(context->report_path + length - 4, L".txt") != 0)
    return;
  if (FAILED(StringCchCopyW(context->dump_path, kPathCapacity,
                            context->report_path))) return;
  context->dump_path[length - 3] = L'd';
  context->dump_path[length - 2] = L'm';
  context->dump_path[length - 1] = L'p';
  const DWORD attributes = GetFileAttributesW(context->dump_path);
  if (attributes == INVALID_FILE_ATTRIBUTES ||
      (attributes & FILE_ATTRIBUTE_DIRECTORY)) {
    context->dump_path[0] = L'\0';
  }
}

wchar_t* BuildDialogContent(const CrashDialogContext& context) {
  const size_t path_characters = wcslen(context.report_path) +
                                 wcslen(context.log_directory) +
                                 wcslen(context.dump_path);
  const size_t capacity = path_characters * 5 + 2048;
  wchar_t* content = static_cast<wchar_t*>(HeapAlloc(
      GetProcessHeap(), HEAP_ZERO_MEMORY, capacity * sizeof(wchar_t)));
  if (!content) return nullptr;
  const wchar_t* opening = L"以下是崩溃日志路径，您可以点击查看\r\n\r\n";
  if (!AppendDialogText(content, capacity, opening)) goto failed;
  if (context.log_directory[0] &&
      !AppendDialogText(content, capacity,
                        L"<a href=\"folder\">打开崩溃日志目录</a>"))
    goto failed;
  if (context.report_available) {
    if (!AppendDialogText(content, capacity,
                          L"\r\n崩溃报告正文：<a href=\"report\">")) goto failed;
    if (!AppendEscapedPath(content, capacity, context.report_path) ||
        !AppendDialogText(content, capacity, L"</a>")) goto failed;
  } else {
    if (!AppendDialogText(content, capacity,
                          L"\r\n崩溃报告正文暂不可用。")) goto failed;
  }
  if (context.dump_path[0]) {
    if (!AppendDialogText(content, capacity,
                          L"\r\n转储文件：<a href=\"dump\">")) goto failed;
    if (!AppendEscapedPath(content, capacity, context.dump_path) ||
        !AppendDialogText(content, capacity, L"</a>")) goto failed;
  }
  if (context.log_directory[0]) {
    if (!AppendDialogText(content, capacity,
                          L"\r\n日志目录：<a href=\"folder\">")) goto failed;
    if (!AppendEscapedPath(content, capacity, context.log_directory) ||
        !AppendDialogText(content, capacity, L"</a>")) goto failed;
  }
  return content;
failed:
  HeapFree(GetProcessHeap(), 0, content);
  return nullptr;
}

bool ReadAppsUseLightTheme(bool* is_light) {
  HKEY key = nullptr;
  if (RegOpenKeyExW(HKEY_CURRENT_USER,
                    L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize",
                    0, KEY_QUERY_VALUE, &key) != ERROR_SUCCESS) return false;
  DWORD value = 1;
  DWORD type = 0;
  DWORD size = sizeof(value);
  const LONG result = RegQueryValueExW(key, L"AppsUseLightTheme", nullptr,
                                       &type, reinterpret_cast<BYTE*>(&value),
                                       &size);
  RegCloseKey(key);
  if (result != ERROR_SUCCESS || type != REG_DWORD || size != sizeof(value))
    return false;
  *is_light = value != 0;
  return true;
}

void ApplyWindowsTheme(HWND dialog) {
  bool is_light = true;
  if (!ReadAppsUseLightTheme(&is_light)) return;
  // Read the current user's preference in the healthy helper process; do not
  // inspect the crashed Flutter process. The common-controls TaskDialog keeps
  // its native client styling, while DWM applies the matching caption theme.
  const BOOL use_dark_caption = is_light ? FALSE : TRUE;
  const DWORD attribute = 20;  // DWMWA_USE_IMMERSIVE_DARK_MODE (Windows 11+).
  HRESULT result = DwmSetWindowAttribute(dialog, attribute, &use_dark_caption,
                                         sizeof(use_dark_caption));
  if (FAILED(result)) {
    const DWORD legacy_attribute = 19;  // Windows 10 20H1 preview value.
    DwmSetWindowAttribute(dialog, legacy_attribute, &use_dark_caption,
                          sizeof(use_dark_caption));
  }
}

bool OpenCrashPath(HWND dialog, const wchar_t* path) {
  if (!path || !path[0]) return false;
  const HINSTANCE result = ShellExecuteW(dialog, L"open", path, nullptr,
                                         nullptr, SW_SHOWNORMAL);
  if (reinterpret_cast<INT_PTR>(result) > 32) return true;
  wchar_t footer[512] = {};
  StringCchPrintfW(footer, ARRAYSIZE(footer),
                   L"无法打开日志路径（错误 %Id）：%s",
                   reinterpret_cast<INT_PTR>(result), path);
  SendMessageW(dialog, TDM_UPDATE_ELEMENT_TEXT, TDE_FOOTER,
               reinterpret_cast<LPARAM>(footer));
  return false;
}

bool RestartAfterCrashExit(const CrashDialogContext& context) {
  if (context.parent_process_id == 0 || !g_executable_path[0]) return false;
  HANDLE parent = OpenProcess(SYNCHRONIZE, FALSE, context.parent_process_id);
  if (parent) {
    const DWORD wait = WaitForSingleObject(parent, kParentExitWaitMs);
    CloseHandle(parent);
    if (wait != WAIT_OBJECT_0) return false;
  } else if (GetLastError() != ERROR_INVALID_PARAMETER) {
    // Do not risk starting a second copy if the original's state is unknown.
    return false;
  }

  wchar_t command_line[kPathCapacity + 8] = {};
  if (FAILED(StringCchPrintfW(command_line, ARRAYSIZE(command_line),
                              L"\"%s\"", g_executable_path)))
    return false;
  STARTUPINFOW startup = {};
  startup.cb = sizeof(startup);
  PROCESS_INFORMATION restarted = {};
  if (!CreateProcessW(g_executable_path, command_line, nullptr, nullptr, FALSE,
                      0, nullptr, nullptr, &startup, &restarted)) return false;
  CloseHandle(restarted.hThread);
  CloseHandle(restarted.hProcess);
  return true;
}

HRESULT CALLBACK CrashDialogCallback(HWND dialog, UINT notification,
                                     WPARAM wparam, LPARAM lparam,
                                     LONG_PTR callback_data) {
  auto* context = reinterpret_cast<CrashDialogContext*>(callback_data);
  if (notification == TDN_CREATED) {
    ApplyWindowsTheme(dialog);
  } else if (notification == TDN_HYPERLINK_CLICKED && context) {
    const wchar_t* link = reinterpret_cast<const wchar_t*>(lparam);
    if (wcscmp(link, L"report") == 0) {
      OpenCrashPath(dialog, context->report_path);
    } else if (wcscmp(link, L"folder") == 0) {
      OpenCrashPath(dialog, context->log_directory);
    } else if (wcscmp(link, L"dump") == 0) {
      OpenCrashPath(dialog, context->dump_path);
    }
  } else if (notification == TDN_BUTTON_CLICKED &&
             static_cast<int>(wparam) == kRestartButtonId && context) {
    if (RestartAfterCrashExit(*context)) return S_OK;
    SendMessageW(
        dialog, TDM_UPDATE_ELEMENT_TEXT, TDE_FOOTER,
        reinterpret_cast<LPARAM>(
            L"未能安全重启：故障进程尚未退出，或启动新进程失败。请关闭后手动重新启动。"));
    return S_OK;  // Keep the dialog open so the user can choose Close.
  }
  return S_OK;
}

bool CreateCommonControlsActivation(HANDLE* activation_context,
                                    wchar_t* manifest_path,
                                    size_t path_capacity) {
  if (path_capacity < MAX_PATH) return false;
  wchar_t temp_directory[MAX_PATH] = {};
  const DWORD temp_length = GetTempPathW(ARRAYSIZE(temp_directory),
                                         temp_directory);
  if (temp_length == 0 || temp_length >= ARRAYSIZE(temp_directory) ||
      GetTempFileNameW(temp_directory, L"fpp", 0, manifest_path) == 0)
    return false;
  HANDLE file = CreateFileW(manifest_path, GENERIC_WRITE, FILE_SHARE_READ,
                            nullptr, TRUNCATE_EXISTING, FILE_ATTRIBUTE_TEMPORARY,
                            nullptr);
  if (file == INVALID_HANDLE_VALUE) {
    DeleteFileW(manifest_path);
    return false;
  }
  static constexpr char kManifest[] =
      "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>"
      "<assembly xmlns=\"urn:schemas-microsoft-com:asm.v1\" manifestVersion=\"1.0\">"
      "<dependency><dependentAssembly><assemblyIdentity type=\"win32\" "
      "name=\"Microsoft.Windows.Common-Controls\" version=\"6.0.0.0\" "
      "processorArchitecture=\"*\" publicKeyToken=\"6595b64144ccf1df\" "
      "language=\"*\"/></dependentAssembly></dependency></assembly>";
  DWORD written = 0;
  const DWORD bytes = static_cast<DWORD>(sizeof(kManifest) - 1);
  const bool written_ok = WriteFile(file, kManifest, bytes, &written, nullptr) &&
                          written == bytes && FlushFileBuffers(file);
  CloseHandle(file);
  if (!written_ok) {
    DeleteFileW(manifest_path);
    return false;
  }
  ACTCTXW activation = {};
  activation.cbSize = sizeof(activation);
  activation.lpSource = manifest_path;
  HANDLE created = CreateActCtxW(&activation);
  DeleteFileW(manifest_path);
  if (created == INVALID_HANDLE_VALUE) return false;
  *activation_context = created;
  return true;
}

void ShowCrashDialogFallback(const CrashDialogContext& context) {
  const wchar_t* required_copy =
      L"我们遇到了一些问题，所以发生不可避免的错误\r\n\r\n"
      L"以下是崩溃日志路径，您可以点击查看";
  StringCchCopyW(g_crash_fallback_dialog, ARRAYSIZE(g_crash_fallback_dialog),
                 required_copy);
  if (context.report_path[0]) {
    StringCchCatW(g_crash_fallback_dialog, ARRAYSIZE(g_crash_fallback_dialog),
                  L"\r\n\r\n报告路径：\r\n");
    StringCchCatW(g_crash_fallback_dialog, ARRAYSIZE(g_crash_fallback_dialog),
                  context.report_path);
  }
  if (context.log_directory[0]) {
    StringCchCatW(g_crash_fallback_dialog, ARRAYSIZE(g_crash_fallback_dialog),
                  L"\r\n\r\n日志目录：\r\n");
    StringCchCatW(g_crash_fallback_dialog, ARRAYSIZE(g_crash_fallback_dialog),
                  context.log_directory);
  }
  MessageBoxW(nullptr, g_crash_fallback_dialog, L"flutter崩溃啦",
              MB_OK | MB_ICONERROR | MB_SETFOREGROUND);
}

void ShowCrashReportDialog(DWORD parent_process_id, const wchar_t* report_path,
                           const wchar_t* log_directory) {
  CrashDialogContext context = {};
  context.parent_process_id = parent_process_id;
  if (report_path && report_path[0] &&
      SUCCEEDED(StringCchCopyW(context.report_path, kPathCapacity,
                               report_path))) {
    const DWORD attributes = GetFileAttributesW(context.report_path);
    context.report_available = attributes != INVALID_FILE_ATTRIBUTES &&
                               (attributes & FILE_ATTRIBUTE_DIRECTORY) == 0;
  }
  if (log_directory && log_directory[0]) {
    StringCchCopyW(context.log_directory, kPathCapacity, log_directory);
  }
  DeriveDumpPath(&context);
  const bool report_loaded = context.report_available &&
                             ReadCrashReport(context.report_path);
  const wchar_t* details = report_loaded ? g_report :
      L"无法读取崩溃报告正文。请检查日志目录中的报告文件。";
  wchar_t* content = BuildDialogContent(context);
  if (!content) {
    ShowCrashDialogFallback(context);
    return;
  }

  HANDLE activation_context = INVALID_HANDLE_VALUE;
  wchar_t manifest_path[MAX_PATH] = {};
  bool activated = false;
  ULONG_PTR activation_cookie = 0;
  if (CreateCommonControlsActivation(&activation_context, manifest_path,
                                     ARRAYSIZE(manifest_path))) {
    activated = ActivateActCtx(activation_context, &activation_cookie) != FALSE;
  }
  HMODULE common_controls = LoadLibraryW(L"comctl32.dll");
  using TaskDialogIndirectFunction = HRESULT(WINAPI*)(
      const TASKDIALOGCONFIG*, int*, int*, BOOL*);
  TaskDialogIndirectFunction show_task_dialog = nullptr;
  if (common_controls) {
    const FARPROC entry = GetProcAddress(common_controls, "TaskDialogIndirect");
    static_assert(sizeof(entry) == sizeof(show_task_dialog),
                  "Windows function pointers must have equal size.");
    memcpy_s(&show_task_dialog, sizeof(show_task_dialog), &entry, sizeof(entry));
  }

  if (show_task_dialog) {
    const TASKDIALOG_BUTTON buttons[] = {
        {IDOK, L"关闭"}, {kRestartButtonId, L"重启程序"}};
    TASKDIALOGCONFIG config = {};
    config.cbSize = sizeof(config);
    config.hwndParent = nullptr;
    config.hInstance = GetModuleHandleW(nullptr);
    config.dwFlags = TDF_ALLOW_DIALOG_CANCELLATION | TDF_ENABLE_HYPERLINKS |
                     TDF_EXPANDED_BY_DEFAULT | TDF_EXPAND_FOOTER_AREA;
    config.dwCommonButtons = 0;
    config.pszWindowTitle = L"flutter崩溃啦";
    config.pszMainIcon = TD_ERROR_ICON;
    config.pszMainInstruction = L"我们遇到了一些问题，所以发生不可避免的错误";
    config.pszContent = content;
    config.cButtons = ARRAYSIZE(buttons);
    config.pButtons = buttons;
    config.nDefaultButton = IDOK;
    config.pszExpandedInformation = details;
    config.pszExpandedControlText = L"隐藏崩溃报告正文";
    config.pszCollapsedControlText = L"查看崩溃报告正文";
    config.pszFooter = L"关闭会结束故障程序；重启将在故障进程退出后启动。";
    config.pfCallback = CrashDialogCallback;
    config.lpCallbackData = reinterpret_cast<LONG_PTR>(&context);
    show_task_dialog(&config, nullptr, nullptr, nullptr);
  } else {
    ShowCrashDialogFallback(context);
  }
  if (common_controls) FreeLibrary(common_controls);
  if (activated) DeactivateActCtx(0, activation_cookie);
  if (activation_context != INVALID_HANDLE_VALUE) ReleaseActCtx(activation_context);
  HeapFree(GetProcessHeap(), 0, content);
}

void ShowCrashHelperLaunchFallback(const wchar_t* report_path) {
  const wchar_t* required_copy =
      L"我们遇到了一些问题，所以发生不可避免的错误\r\n\r\n"
      L"以下是崩溃日志路径，您可以点击查看";
  if (report_path && report_path[0]) {
    StringCchPrintfW(g_crash_fallback_dialog, ARRAYSIZE(g_crash_fallback_dialog),
                     L"%s\r\n\r\n报告路径：\r\n%s",
                     required_copy, report_path);
  } else {
    StringCchCopyW(g_crash_fallback_dialog, ARRAYSIZE(g_crash_fallback_dialog),
                   required_copy);
  }
  MessageBoxW(nullptr, g_crash_fallback_dialog, L"flutter崩溃啦",
              MB_OK | MB_ICONERROR | MB_SETFOREGROUND);
}

void LaunchCrashReportHelper() {
  const wchar_t* report_path = g_report_saved ? g_report_path :
                               g_pending_saved ? g_pending_path : L"";
  if (!g_executable_path[0]) {
    ShowCrashHelperLaunchFallback(report_path);
    return;
  }
  if (FAILED(StringCchPrintfW(
          g_crash_ui_command, ARRAYSIZE(g_crash_ui_command),
          L"\"%s\" --ffmpegpp-native-crash-report %lu \"%s\" \"%s\"",
          g_executable_path, GetCurrentProcessId(), report_path,
          g_crash_directory))) {
    OutputDebugStringW(L"FFmpeg++: could not build native crash UI helper command.\n");
    ShowCrashHelperLaunchFallback(report_path);
    return;
  }
  STARTUPINFOW startup = {};
  startup.cb = sizeof(startup);
  startup.dwFlags = STARTF_USESHOWWINDOW;
  startup.wShowWindow = SW_SHOWNORMAL;
  PROCESS_INFORMATION helper = {};
  if (!CreateProcessW(g_executable_path, g_crash_ui_command, nullptr, nullptr,
                      FALSE, 0, nullptr, nullptr, &startup, &helper)) {
    OutputDebugStringW(L"FFmpeg++: could not start native crash UI helper.\n");
    ShowCrashHelperLaunchFallback(report_path);
    return;
  }
  // The crash thread never waits for UI or calls into the damaged Flutter engine.
  CloseHandle(helper.hThread);
  CloseHandle(helper.hProcess);
}

LONG WINAPI HandleUnhandledException(EXCEPTION_POINTERS* exception) {
  // Neither helper is allowed to recursively report or spawn another helper.
  if (g_is_crash_helper) return EXCEPTION_CONTINUE_SEARCH;
  if (InterlockedCompareExchange(&g_handling_crash, 1, 0) != 0) {
    return EXCEPTION_CONTINUE_SEARCH;
  }
  __try {
    WriteCrashReport(exception);
  } __except (EXCEPTION_EXECUTE_HANDLER) {
    // Reporting is best effort; still try to start the independent UI process.
  }
  __try {
    LaunchCrashReportHelper();
  } __except (EXCEPTION_EXECUTE_HANDLER) {
    // Never recurse into reporting or resume the faulting application.
  }
  // Continue Windows' original fatal-exception processing (debugger/WER/exit).
  // In particular, never return EXCEPTION_CONTINUE_EXECUTION.
  return EXCEPTION_CONTINUE_SEARCH;
}

}  // namespace

void InstallNativeCrashHandler() {
  // Register before directory/DLL preparation as well as COM/engine startup.
  SetUnhandledExceptionFilter(HandleUnhandledException);
  int argc = 0;
  wchar_t** argv = CommandLineToArgvW(GetCommandLineW(), &argc);
  if (argv) {
    g_is_report_helper = argc > 1 &&
        wcscmp(argv[1], L"--ffmpegpp-native-crash-report") == 0;
    g_is_crash_helper = g_is_report_helper ||
        (argc > 1 && wcscmp(argv[1], L"--ffmpegpp-native-crash-dump") == 0);
    LocalFree(argv);
  }
  if (g_is_crash_helper) {
    SetErrorMode(SEM_FAILCRITICALERRORS | SEM_NOGPFAULTERRORBOX);
  }
  ULONG stack_guarantee = 64 * 1024;
  SetThreadStackGuarantee(&stack_guarantee);
  GetModuleFileNameW(nullptr, g_executable_path,
                     static_cast<DWORD>(kPathCapacity));
  g_executable_path[kPathCapacity - 1] = L'\0';
  if (!g_is_crash_helper) NativeCrashBreadcrumb(L"Native crash handler installed");
  if (!g_is_crash_helper) PrepareCrashDirectory();
  if (!g_is_report_helper) LoadDumpWriter();
}

bool RunNativeCrashHelperIfRequested(int* exit_code) {
  int argc = 0;
  wchar_t** argv = CommandLineToArgvW(GetCommandLineW(), &argc);
  if (!argv) return false;
  const bool dump_mode = argc > 1 &&
      wcscmp(argv[1], L"--ffmpegpp-native-crash-dump") == 0;
  const bool report_mode = argc > 1 &&
      wcscmp(argv[1], L"--ffmpegpp-native-crash-report") == 0;
  if (!dump_mode && !report_mode) {
    LocalFree(argv);
    return false;
  }
  g_is_crash_helper = true;
  g_is_report_helper = report_mode;
  *exit_code = ERROR_INVALID_PARAMETER;
  if (dump_mode && argc == 6) {
    wchar_t* process_end = nullptr;
    wchar_t* thread_end = nullptr;
    wchar_t* pointer_end = nullptr;
    const DWORD process_id = wcstoul(argv[2], &process_end, 10);
    const DWORD thread_id = wcstoul(argv[3], &thread_end, 10);
    const unsigned long long pointer = wcstoull(argv[4], &pointer_end, 16);
    if (process_id && thread_id && pointer && process_end != argv[2] &&
        thread_end != argv[3] && pointer_end != argv[4] &&
        *process_end == L'\0' && *thread_end == L'\0' &&
        *pointer_end == L'\0' && argv[5][0]) {
      HANDLE process = OpenProcess(PROCESS_QUERY_INFORMATION | PROCESS_VM_READ,
                                   FALSE, process_id);
      if (process) {
        const DWORD error = WriteDumpForProcess(
            process, process_id, thread_id,
            reinterpret_cast<EXCEPTION_POINTERS*>(static_cast<ULONG_PTR>(pointer)),
            argv[5], TRUE);
        CloseHandle(process);
        *exit_code = static_cast<int>(error);
      } else {
        *exit_code = static_cast<int>(GetLastError());
      }
    }
  } else if (report_mode && argc == 5) {
    wchar_t* process_end = nullptr;
    const DWORD process_id = wcstoul(argv[2], &process_end, 10);
    size_t report_length = 0;
    size_t directory_length = 0;
    if (process_id && process_end != argv[2] && *process_end == L'\0' &&
        SUCCEEDED(StringCchLengthW(argv[3], kPathCapacity, &report_length)) &&
        SUCCEEDED(StringCchLengthW(argv[4], kPathCapacity, &directory_length))) {
      ShowCrashReportDialog(process_id, argv[3], argv[4]);
      *exit_code = ERROR_SUCCESS;
    }
  }
  LocalFree(argv);
  return true;
}

void NativeCrashBreadcrumb(const wchar_t* context) {
  const unsigned int index =
      g_breadcrumb_index.fetch_add(1, std::memory_order_relaxed);
  g_breadcrumbs[index % kBreadcrumbCount].store(context, std::memory_order_release);
}
