# Third-party notices and license scope

FFmpeg++ 原创代码、文档和随附 SDK 采用 MIT + No Capture License 1.1（LicenseRef-MITNC-1.1）。独立第三方作品保留各自的版权和许可条件。下列路径均相对于源码仓库根目录。

The root LICENSE covers the original FFmpeg++ work. It follows the [MITNC v1.1 template](https://github.com/the-shop/mitnc/tree/8dea197056e82416279401cd7223d6ff8ad0f198) with the project's copyright line. Independent third-party works retain their own licenses. The project's additional restrictions do not apply to those works. Keep the relevant license texts and copyright notices when redistributing them, including separately from FFmpeg++.

## Interface and icons

- The Qt interface uses bundled Tabler SVGs for action, navigation, media type, status and notification icons. The application icon is a separate resource. The SDK uses compatible icon keys. A plugin's images retain the terms set by its authors.
- [Tabler Icons](https://github.com/tabler/tabler-icons/tree/85e870dbe8680c2d6deefd062122d30ef1544a41), Copyright (c) 2020-2026 Paweł Kuna, is distributed under the MIT license. The SVGs, including the seven logic gate symbols reused by the canvas and node library, in `qt_app/theme/tabler/outline/` come from the Flutter UI at the linked upstream revision. Additional editor glyphs are converted from the Android branch’s bundled Tabler v3.36.0 drawables; their source links remain in the SVG headers. The original notice in `qt_app/theme/tabler/LICENSE` is embedded in the Qt resources and installed as `tabler-icons-MIT.txt` in the licenses directory.
- Qt and its platform plugins retain their own licenses. Check the modules and packaging terms for the particular Qt distribution used.
- The installer keeps the project license, these notices and the backend notices in `licenses/` on Windows and Linux and in `FFmpeg++.app/Contents/Resources/licenses/` on macOS.

## Shared code and tools

| Component | Scope in the source tree | License and notices |
| --- | --- | --- |
| JSON for Modern C++ 3.11.3 | `server_cpp/include/nlohmann/json.hpp` | MIT, `server_cpp/third_party_licenses/nlohmann-json.txt` |
| miniz 3.1.2 | Upstream files in `server_cpp/include/miniz/` | MIT and file-specific notices in `server_cpp/third_party_licenses/miniz.txt` |
| WebAssembly Micro Runtime | Plugin-enabled backend builds | Apache-2.0 WITH LLVM-exception, `server_cpp/runtime/LICENSE-WAMR` |
| Three.js | Offline QR model preview tool under `make/payment-qr-model/` | MIT, `make/payment-qr-model/THIRD_PARTY_NOTICES.txt` |

FFmpeg, ffprobe, codecs and platform libraries have separate distribution conditions. Check each release's actual build flags, bundled libraries and corresponding source requirements. This component list does not replace the license files of those dependencies.

## Windows media tools

Qt Windows installers build FFmpeg 8.0.2, x264, x265 3.6, LAME 3.100 and Opus 1.5.2 from pinned source archives. FFmpeg and ffprobe are separate command-line processes. The Qt application does not link to their codec libraries. GPL codecs are enabled and nonfree codecs are excluded. These third-party programs retain their own licenses and are outside the original project's license restrictions.

The installer includes the exact corresponding codec source archives and build scripts in sources/media. License texts, compiler identification and configure flags are included in licenses/media. Compiler runtime components retain the notices shipped by the MSYS2 toolchain. Hardware encoder availability depends on the compiled interfaces, operating system, drivers and device. Users can still choose external FFmpeg and ffprobe executables in the runtime settings.
