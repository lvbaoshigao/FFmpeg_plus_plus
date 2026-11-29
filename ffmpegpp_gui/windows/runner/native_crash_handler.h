#ifndef RUNNER_NATIVE_CRASH_HANDLER_H_
#define RUNNER_NATIVE_CRASH_HANDLER_H_

// Call first in wWinMain, before COM, Flutter, or plugin initialization.
void InstallNativeCrashHandler();

// Dispatch the private dump-only process mode immediately after installation.
// Returns true if handled; the caller must exit before COM/Flutter setup.
bool RunNativeCrashDumpHelperIfRequested(int* exit_code);

// Context must be a string literal (or otherwise have process lifetime). Keeps a
// bounded, lock-free history for the fatal report; does not call Flutter or COM.
void NativeCrashBreadcrumb(const wchar_t* context);

#endif  // RUNNER_NATIVE_CRASH_HANDLER_H_
