# Third-party notices and license scope

FFmpeg++ 原创代码、文档和随附 SDK 采用 MIT + No Capture License 1.1（LicenseRef-MITNC-1.1）。独立第三方作品保留各自的版权和许可条件。下列路径均相对于源码仓库根目录。

The root LICENSE covers the original FFmpeg++ work. It follows the [MITNC v1.1 template](https://github.com/the-shop/mitnc/tree/8dea197056e82416279401cd7223d6ff8ad0f198) with the project's copyright line. Independent third-party works retain their own licenses. The project's additional restrictions do not apply to those works. Keep the relevant license texts and copyright notices when redistributing them, including separately from FFmpeg++.

## Interface and icons

- Tabler Icons, Copyright (c) 2020-2026 Paweł Kuna. The MIT notice in `ffmpegpp_gui/assets/tabler_icons/LICENSE` covers both `ffmpegpp_gui/assets/tabler_icons/outline/*.svg` and the seven logic gate SVGs in `ffmpegpp_gui/rele/logic_gates/`. See `ffmpegpp_gui/assets/tabler_icons/VENDOR.md` for provenance. The Dart wrappers and icon key mappings are separate from the artwork.
- Packages under `ffmpegpp_gui/third_party/` keep their upstream licenses, including any nested licenses. Retain those notices with local patches. Logos in `ffmpegpp_gui/assets/brand_icons/` remain subject to their owners' rights. The Tabler grant does not cover them.
- The Flutter bundle carries the Tabler MIT notice in both `assets/tabler_icons/LICENSE` and `rele/logic_gates/LICENSE`. The project license is in `assets/plugin_sdk/LICENSE`. See `assets/licenses/` for these notices and the backend terms. Its `liquid_glass_widgets_engine/` directory includes the MIT license and attribution for Tim Lehmann’s `liquid_glass_renderer` embedded in `liquid_glass_widgets`.

## Shared code and tools

| Component | Scope in the source tree | License and notices |
| --- | --- | --- |
| JSON for Modern C++ 3.11.3 | `server_cpp/include/nlohmann/json.hpp` | MIT, `server_cpp/third_party_licenses/nlohmann-json.txt` |
| miniz 3.1.2 | Upstream files in `server_cpp/include/miniz/` | MIT and file-specific notices in `server_cpp/third_party_licenses/miniz.txt` |
| WebAssembly Micro Runtime | Plugin-enabled backend builds | Apache-2.0 WITH LLVM-exception, `server_cpp/runtime/LICENSE-WAMR` |
| Three.js | Offline QR model preview tool under `make/payment-qr-model/` | MIT, `make/payment-qr-model/THIRD_PARTY_NOTICES.txt` |

FFmpeg, ffprobe, codecs and platform libraries have separate distribution conditions. Check each release's actual build flags, bundled libraries and corresponding source requirements. This component list does not replace the license files of those dependencies.
