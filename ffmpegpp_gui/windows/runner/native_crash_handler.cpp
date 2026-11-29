#include "native_crash_handler.h"

#include <windows.h>
#include <dbghelp.h>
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
wchar_t g_report_path[kPathCapacity] = {};
wchar_t g_dump_path[kPathCapacity] = {};
wchar_t g_pending_path[kPathCapacity] = {};
wchar_t g_pending_temp_path[kPathCapacity] = {};
wchar_t g_module_path[kPathCapacity] = {};
wchar_t g_report[kReportCapacity] = {};
char g_utf8_report[kReportCapacity * 3] = {};
wchar_t g_dialog[kPathCapacity + 512] = {};
WriteDump g_write_dump = nullptr;
DWORD g_dump_load_error = ERROR_MOD_NOT_FOUND;
volatile LONG g_handling_crash = 0;
bool g_report_saved = false;
bool g_pending_saved = false;
bool g_is_dump_helper = false;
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

void ShowFatalDialog() {
  const wchar_t* path = g_report_saved ? g_report_path :
                        g_pending_saved ? g_pending_path : nullptr;
  if (path) {
    StringCchPrintfW(
        g_dialog, ARRAYSIZE(g_dialog),
        L"FFmpeg++ encountered a fatal native error and must close.\n\n"
        L"Crash report:\n%s\n\n"
        L"The report includes the minidump path and whether it was saved.", path);
  } else {
    StringCchPrintfW(
        g_dialog, ARRAYSIZE(g_dialog),
        L"FFmpeg++ encountered a fatal native error and must close.\n\n"
        L"The crash report could not be saved. Check write access to:\n%s",
        g_crash_directory[0] ? g_crash_directory : L"%APPDATA%\\FFmpeg++\\crashes");
  }
  // Synchronous, ownerless Win32 UI only: do not post work to Flutter or invoke
  // a plugin/channel while an engine may already be shutting down.
  MessageBoxW(nullptr, g_dialog, L"FFmpeg++ - fatal native error",
              MB_OK | MB_ICONERROR | MB_SYSTEMMODAL | MB_SETFOREGROUND);
}

LONG WINAPI HandleUnhandledException(EXCEPTION_POINTERS* exception) {
  // A dump-only child must never recursively report or launch another helper.
  if (g_is_dump_helper) return EXCEPTION_CONTINUE_SEARCH;
  if (InterlockedCompareExchange(&g_handling_crash, 1, 0) != 0) {
    return EXCEPTION_CONTINUE_SEARCH;
  }
  __try {
    WriteCrashReport(exception);
  } __except (EXCEPTION_EXECUTE_HANDLER) {
    // Reporting is best effort; still attempt the native fatal dialog.
  }
  __try {
    ShowFatalDialog();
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
    g_is_dump_helper = argc > 1 &&
        wcscmp(argv[1], L"--ffmpegpp-native-crash-dump") == 0;
    LocalFree(argv);
  }
  if (g_is_dump_helper) {
    SetErrorMode(SEM_FAILCRITICALERRORS | SEM_NOGPFAULTERRORBOX);
  }
  ULONG stack_guarantee = 64 * 1024;
  SetThreadStackGuarantee(&stack_guarantee);
  GetModuleFileNameW(nullptr, g_executable_path,
                     static_cast<DWORD>(kPathCapacity));
  g_executable_path[kPathCapacity - 1] = L'\0';
  NativeCrashBreadcrumb(L"Native crash handler installed");
  PrepareCrashDirectory();
  LoadDumpWriter();
}

bool RunNativeCrashDumpHelperIfRequested(int* exit_code) {
  if (!wcsstr(GetCommandLineW(), L"--ffmpegpp-native-crash-dump")) return false;
  int argc = 0;
  wchar_t** argv = CommandLineToArgvW(GetCommandLineW(), &argc);
  if (!argv) return false;
  if (argc < 2 || wcscmp(argv[1], L"--ffmpegpp-native-crash-dump") != 0) {
    LocalFree(argv);
    return false;
  }
  *exit_code = ERROR_INVALID_PARAMETER;
  if (argc == 6) {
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
  }
  LocalFree(argv);
  return true;
}

void NativeCrashBreadcrumb(const wchar_t* context) {
  const unsigned int index =
      g_breadcrumb_index.fetch_add(1, std::memory_order_relaxed);
  g_breadcrumbs[index % kBreadcrumbCount].store(context, std::memory_order_release);
}
