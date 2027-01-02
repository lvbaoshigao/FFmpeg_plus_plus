# Third-party notices and license scope

FFmpeg++ 原创代码、文档和随附 SDK 采用 MIT + No Capture License 1.1（LicenseRef-MITNC-1.1）。独立第三方作品保留各自的版权和许可条件。下列路径均相对于源码仓库根目录。

The root LICENSE covers the original FFmpeg++ work. It follows the [MITNC v1.1 template](https://github.com/the-shop/mitnc/tree/8dea197056e82416279401cd7223d6ff8ad0f198) with the project's copyright line. Independent third-party works retain their own licenses. The project's additional restrictions do not apply to those works. Keep the relevant license texts and copyright notices when redistributing them, including separately from FFmpeg++.

## Interface and icons

- The Android UI draws its navigation symbols in `GlassDockIcon.kt` and uses AndroidX Compose Material Icons 1.7.8. Material Icons, [Kyant Backdrop 1.0.6](https://github.com/Kyant0/AndroidLiquidGlass) and Shapes 1.2.0 use Apache-2.0. See `android/app/src/main/assets/licenses/Apache-2.0.txt`. The navigation interaction design draws on the LiquidBottomTabs demo.
- Navigation, actions, settings, editor controls, notifications and favorite stars use SVG paths from [Tabler Icons v3.36.0](https://github.com/tabler/tabler-icons/tree/v3.36.0), converted from SVG to Compose vectors and Android vector drawables. Copyright (c) 2020-2025 Paweł Kuna, MIT. The complete license is in `android/app/src/main/assets/licenses/tabler-icons.txt`. The seven ANSI logic gate vectors reuse the mainline Tabler SVGs at revision `85e870dbe8680c2d6deefd062122d30ef1544a41`, Copyright (c) 2020-2026 Paweł Kuna; their MIT notice is in `android/app/src/main/assets/licenses/tabler-icons-mainline.txt`. Other Tabler keys in the SDK identify compatible icon keys; plugin authors supply their own images and licenses.
- NanoHTTPD 2.3.1 retains its BSD-3-Clause license in `android/app/src/main/assets/licenses/nanohttpd.txt`.
- APKs carry the project license in `assets/plugin_sdk/LICENSE` and separate notices in `assets/licenses/`. Open Credits and licenses → Licenses and notices to read them offline.

## Shared code and tools

| Component | Scope in the source tree | License and notices |
| --- | --- | --- |
| JSON for Modern C++ 3.11.3 | `server_cpp/include/nlohmann/json.hpp` | MIT, `server_cpp/third_party_licenses/nlohmann-json.txt` |
| miniz 3.1.2 | Upstream files in `server_cpp/include/miniz/` | MIT and file-specific notices in `server_cpp/third_party_licenses/miniz.txt` |
| WebAssembly Micro Runtime | Plugin-enabled backend builds | Apache-2.0 WITH LLVM-exception, `server_cpp/runtime/LICENSE-WAMR` |
| Three.js | Offline QR model preview tool under `make/payment-qr-model/` | MIT, `make/payment-qr-model/THIRD_PARTY_NOTICES.txt` |

FFmpeg, ffprobe, codecs and platform libraries have separate distribution conditions. Check each release's actual build flags, bundled libraries and corresponding source requirements. This component list does not replace the license files of those dependencies.
