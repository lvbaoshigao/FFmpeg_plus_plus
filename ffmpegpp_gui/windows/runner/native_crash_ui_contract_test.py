#!/usr/bin/env python3
"""Source-level contracts for native crash UI and teardown ordering."""

from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[3]
RUNNER = ROOT / "ffmpegpp_gui" / "windows" / "runner"


def function_body(source: str, signature: str) -> str:
    start = source.index(signature)
    opening = source.index("{", start)
    depth = 0
    for position in range(opening, len(source)):
        if source[position] == "{":
            depth += 1
        elif source[position] == "}":
            depth -= 1
            if depth == 0:
                return source[start : position + 1]
    raise AssertionError(f"unclosed function: {signature}")


class NativeCrashUiContractTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.crash = (RUNNER / "native_crash_handler.cpp").read_text(encoding="utf-8")
        cls.header = (RUNNER / "native_crash_handler.h").read_text(encoding="utf-8")
        cls.main = (RUNNER / "main.cpp").read_text(encoding="utf-8")
        cls.window = (RUNNER / "flutter_window.cpp").read_text(encoding="utf-8")

    def test_exact_chinese_copy_and_independent_window(self) -> None:
        self.assertIn('L"flutter崩溃啦"', self.crash)
        self.assertIn('L"我们遇到了一些问题，所以发生不可避免的错误"', self.crash)
        self.assertIn('L"以下是崩溃日志路径，您可以点击查看', self.crash)
        self.assertIn("TDF_ENABLE_HYPERLINKS", self.crash)
        self.assertIn("pszExpandedInformation = details", self.crash)
        self.assertIn('L"AppsUseLightTheme"', self.crash)
        self.assertIn("DwmSetWindowAttribute", self.crash)

    def test_restart_closes_dialog_and_fallback_keeps_artifact_paths(self) -> None:
        callback = function_body(self.crash, "HRESULT CALLBACK CrashDialogCallback(")
        self.assertIn("if (RestartAfterCrashExit(*context)) return S_OK;", callback)
        fallback = function_body(
            self.crash, "void ShowCrashDialogFallback(const CrashDialogContext& context)"
        )
        self.assertIn("context.report_path", fallback)
        self.assertIn("context.log_directory", fallback)
        report_dialog = function_body(
            self.crash, "void ShowCrashReportDialog(DWORD parent_process_id"
        )
        self.assertIn("ShowCrashDialogFallback(context)", report_dialog)

    def test_report_and_log_links_are_only_opened_by_helper(self) -> None:
        self.assertIn('L"--ffmpegpp-native-crash-report"', self.crash)
        self.assertIn('L"report"', self.crash)
        self.assertIn('L"folder"', self.crash)
        self.assertIn('ShellExecuteW(dialog, L"open", path', self.crash)
        helper = function_body(self.crash, "void LaunchCrashReportHelper()")
        self.assertIn("CreateProcessW", helper)
        self.assertIn("CloseHandle(helper.hProcess)", helper)
        self.assertNotIn("WaitForSingleObject", helper)
        self.assertIn("g_is_crash_helper", function_body(
            self.crash, "LONG WINAPI HandleUnhandledException"))

    def test_helper_startup_failures_show_minimal_chinese_fallback(self) -> None:
        fallback = function_body(
            self.crash, "void ShowCrashHelperLaunchFallback(")
        self.assertIn('L"flutter崩溃啦"', fallback)
        self.assertIn('L"我们遇到了一些问题，所以发生不可避免的错误', fallback)
        self.assertIn('L"以下是崩溃日志路径，您可以点击查看"', fallback)
        self.assertIn("report_path", fallback)

        launch = function_body(self.crash, "void LaunchCrashReportHelper()")
        self.assertEqual(launch.count("ShowCrashHelperLaunchFallback(report_path)"), 3)
        command_failure = launch[
            launch.index("if (FAILED(StringCchPrintfW"):launch.index("STARTUPINFOW")
        ]
        create_failure = launch[
            launch.index("if (!CreateProcessW"):launch.index("// The crash thread")
        ]
        self.assertIn("ShowCrashHelperLaunchFallback(report_path)", command_failure)
        self.assertIn("ShowCrashHelperLaunchFallback(report_path)", create_failure)
        self.assertEqual(launch.count("const wchar_t* report_path ="), 1)

    def test_helpers_exit_before_flutter_initialization(self) -> None:
        self.assertIn("RunNativeCrashHelperIfRequested", self.header)
        self.assertIn("RunNativeCrashHelperIfRequested", self.main)
        dispatch = self.main.index("RunNativeCrashHelperIfRequested")
        self.assertLess(dispatch, self.main.index("CoInitializeEx"))
        self.assertLess(dispatch, self.main.index("FlutterWindow window"))
        install = function_body(self.crash, "void InstallNativeCrashHandler()")
        self.assertIn("g_is_crash_helper", install)
        self.assertIn("g_is_report_helper", install)

    def test_flutter_teardown_invalidates_callbacks_before_release(self) -> None:
        on_create = function_body(self.window, "bool FlutterWindow::OnCreate()")
        self.assertIn("tearing_down_ = false", on_create)
        self.assertIn("frame_lifetime_ = std::make_shared<bool>(true)", on_create)
        self.assertIn("!frame_lifetime.expired() && GetHandle()", on_create)

        on_destroy = function_body(self.window, "void FlutterWindow::OnDestroy()")
        invalidation = on_destroy.index("tearing_down_ = true")
        token_reset = on_destroy.index("frame_lifetime_.reset()")
        revoke = on_destroy.index("RevokeDragDrop")
        channel_reset = on_destroy.index("drop_channel_.reset()")
        controller_reset = on_destroy.index("flutter_controller_.reset()")
        self.assertLess(invalidation, token_reset)
        self.assertLess(token_reset, revoke)
        self.assertLess(revoke, channel_reset)
        self.assertLess(channel_reset, controller_reset)

        message_handler = function_body(
            self.window, "FlutterWindow::MessageHandler(HWND hwnd")
        self.assertIn("if (!tearing_down_ && flutter_controller_)", message_handler)


if __name__ == "__main__":
    unittest.main(verbosity=2)
