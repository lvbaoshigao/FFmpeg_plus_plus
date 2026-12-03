#pragma once

#include <cstddef>
#include <cstdint>

namespace ffmpegpp {

// FPPX V3 wire integers are big-endian. V2's marker and interpretation stay frozen.
// Header (20 bytes): magic[4], marker[1], containerVersion[2], mode[1],
// algo[1], kdf[1], iterations[4], saltLength[1], ivLength[1], storedBodyLength[4].
// Then salt, IV, stored body, and a 32-byte tag. Plain files use SHA-256;
// encrypted files use encrypt-then-HMAC-SHA256 over the ENTIRE preceding file.
// The entire module sequence, including the manifest and description, is encrypted.
// Module frame (9 bytes): id[2], version[2], flags[1], payloadLength[4], payload.
// Known module payloads are definite-length CBOR in the JSON value domain:
// null, bool, integers within signed int64 range, finite float, UTF-8 text,
// array and text-key map. Larger identities must use strings across the GUI API.
// Tags, binary strings, indefinite lengths and duplicate map keys are forbidden.
// Unknown required modules/capabilities fail closed. Unknown optional semantics
// make the document read-only; their bytes must remain in the original file.
inline constexpr uint8_t FPPX3_MARKER = 0xFE;
inline constexpr uint16_t FPPX3_VERSION = 3;
inline constexpr size_t FPPX3_HEADER_SIZE = 20;
inline constexpr size_t FPPX3_TAG_SIZE = 32;
inline constexpr size_t FPPX3_MODULE_HEADER_SIZE = 9;
inline constexpr uint16_t FPPX3_MODULE_MANIFEST = 1;
inline constexpr uint16_t FPPX3_MODULE_DESCRIPTION = 2;
inline constexpr uint16_t FPPX3_MODULE_DOCUMENT = 3;
inline constexpr uint8_t FPPX3_MODULE_REQUIRED = 1;
inline constexpr size_t FPPX3_MAX_MODULES = 64;
inline constexpr size_t FPPX3_MAX_BODY_BYTES = 16u << 20;
inline constexpr size_t FPPX3_MAX_DESCRIPTION_BYTES = 1u << 20;
inline constexpr size_t FPPX3_MAX_VALUES = 1000000;
inline constexpr const char* FPPX3_READ_ONLY_KEY = "_fppx3_read_only";

} // namespace ffmpegpp
