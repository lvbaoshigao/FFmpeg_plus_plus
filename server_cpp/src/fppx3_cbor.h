#pragma once

#include <cstddef>
#include <cstdint>

#include "nlohmann/json.hpp"

namespace ffmpegpp::fppx_detail {

// Walk before serialization, without copying an untrusted/deep tree. Returns a
// conservative upper bound on CBOR bytes and rejects values outside the domain.
size_t measureFppx3Value(const nlohmann::json& value, size_t* totalValues = nullptr);

// Preflight CBOR lengths, nesting, total values, UTF-8, duplicate keys and quota
// BEFORE nlohmann::from_cbor can reserve any attacker-declared array/map size.
nlohmann::json parseFppx3Cbor(const uint8_t* data, size_t size, size_t* totalValues = nullptr);

} // namespace ffmpegpp::fppx_detail
