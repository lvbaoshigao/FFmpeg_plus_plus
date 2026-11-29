# Windows detached-window creation regression

Run from the repository root with a C++17 compiler and Python 3:

```sh
python3 ffmpegpp_gui/test/native/run_windows_create_failure_test.py --verify-baseline
```

The test compiles the repository's actual `win32_window.cpp`, `flutter_window.cc`,
`multi_window_manager.cc`, and `desktop_multi_window_plugin.cpp` into a local
executable. Minimal Win32/Flutter SDK stubs inject OS-window and Flutter-controller
creation failures. No Flutter build is required, and all generated includes and
executables live in a temporary directory.

The cases execute native creation cleanup, synchronous `WM_DESTROY` reentry,
controller-null `WM_FONTCHANGE` handling, manager cleanup after duplicate pending
failed IDs, and platform-channel failure/success results. A failed controller must
leave no live HWND; failed native creation must report `window_create_failed`
instead of returning an empty window ID as success. Normal creation and close
remain exercised.

`--verify-baseline` additionally copies the sources to a temporary directory and
reverts only the two creation guards there. The controller-failure and plugin-error
cases must then exit 1, while the fixed sources must pass all four cases with exit
0. The wrapper script exits 0 only when both expectations hold.

These are Linux-hosted C++ source regressions against simulated SDK boundaries.
They do not validate actual Windows SDK ABI, Flutter engine behavior, native
message delivery, rendering, or multi-window interaction on a Windows machine.
