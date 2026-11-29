# Native Windows crash reports

`InstallNativeCrashHandler()` is the first action in `wWinMain`, before COM,
Flutter engine creation, or plugin registration. The handler stays installed
through teardown. DbgHelp is loaded by absolute system DLL path at startup;
there is no new DbgHelp link or deployment dependency.

## Dart handoff

Directory: `%APPDATA%\FFmpeg++\crashes`.

- `pending-native-crash.txt` is the fixed next-launch handoff. It contains the
  complete plain UTF-8 report, without a BOM or trailing NUL, with CRLF lines.
- The runner never reads, deletes, or clears this marker during normal startup.
  Dart should import it and acknowledge/remove it only after retaining the report.
- A crash also writes `native-crash-YYYYMMDD-HHMMSS-mmm-PID-TID.txt` and attempts
  the matching `.dmp` beside it. The filename timestamp and report time are UTC.
- `Dump path:` contains the absolute intended dump path. `Dump status:` reports
  `written`, `failed` with the Win32/exception error code, or `attempting` if the
  process stopped inside DbgHelp. Do not assume a dump exists just from its path.
- Reports include process/thread IDs, exception code/address/module/base, and
  recent runner lifecycle breadcrumbs. Pending publication uses a flushed
  temporary file and replacement so a failed update preserves an earlier marker.

Text is saved before the dump attempt. The same executable runs a private, hidden
`--ffmpegpp-native-crash-dump PID TID EXCEPTION_POINTERS DUMP_PATH` helper mode,
dispatched before COM or Flutter setup. It opens the waiting parent with query/read
access and uses `ClientPointers = TRUE` for the parent exception data. Reporting
is disabled in helper mode, preventing recursive helpers. The parent waits up to
eight seconds, terminates a timed-out helper, and allows up to one second to reap
it before removing a partial dump. A failed/slow helper cannot indefinitely block
the parent from proceeding to its dialog and fatal exit.

A synchronous, ownerless Win32 fatal error dialog shows the saved report path,
or explains that storage failed. It
does not use Dart, a plugin channel, or posted shutdown work. The filter always
returns `EXCEPTION_CONTINUE_SEARCH`; it never resumes the corrupted process.

## Scope and validation

Reporting is best effort in an already-faulting process. The primary thread
reserves emergency stack space; a recursion/concurrent-crash guard prevents
repeated reporting. OS termination, fail-fast exceptions that bypass the Windows
unhandled-exception filter, faults before `wWinMain`, and a later library replacing
the process filter are outside this handler.

On Windows, validate a deliberate unhandled native exception outside a debugger:
confirm the native dialog, nonzero process exit, readable UTF-8 pending report,
matching exception details, and a dump that opens in WinDbg/Visual Studio. Check
a Unicode APPDATA path, unwritable crash directory, missing dump-writer fallback,
dump-helper fault/timeout handling, and main/secondary-window creation and closure.
A Wine compatibility smoke check does not substitute for a Windows/Flutter
runtime test.
