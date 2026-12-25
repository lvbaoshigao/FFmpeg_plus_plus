# Third-party notices and license scope

FFmpeg++ 原创代码、文档和随附 SDK 采用 MIT + No Capture License 1.1（LicenseRef-MITNC-1.1）。独立第三方作品保留各自的版权和许可条件。下列路径均相对于源码仓库根目录。

The root LICENSE covers the original FFmpeg++ work. It follows the [MITNC v1.1 template](https://github.com/the-shop/mitnc/tree/8dea197056e82416279401cd7223d6ff8ad0f198) with the project's copyright line. Independent third-party works retain their own licenses. The project's additional restrictions do not apply to those works. Keep the relevant license texts and copyright notices when redistributing them, including separately from FFmpeg++.

## Interface and icons

- Qt draws its toolbar and navigation icons with QPainter in `qt_app/theme/icons.cpp`. The application icon is a separate resource. This build does not ship the Flutter Tabler SVG collection. The SDK uses compatible icon keys. A plugin's images retain the terms set by its authors.
- [Tabler Icons](https://github.com/tabler/tabler-icons/tree/85e870dbe8680c2d6deefd062122d30ef1544a41), Copyright (c) 2020-2026 Paweł Kuna, is MIT-licensed artwork used by the original Flutter UI. The project's license does not replace the upstream MIT terms.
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
