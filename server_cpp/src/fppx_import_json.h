#pragma once

#include "fppx_import_budget.h"
#include "fppx_validate.h"

namespace ffmpegpp {
namespace fppx_detail {

// Preflight before building the DOM. A byte-only bound misses tiny JSON values
// and empty containers: each can require a map/vector node and downstream
// copies. These conservative work charges also cover graph normalization and
// response copies; they do not claim an exact allocator measurement.
inline json parseImportJson(const uint8_t* data, size_t size) {
    if (size > kImportJsonLimitBytes)
        throw ImportResourceError("配置 JSON 超过 16MiB 上限");
    reserveImportBytes(size * 8);
    bool inString = false, escaped = false;
    size_t units = 1;
    int depth = 0;
    for (size_t i = 0; i < size; ++i) {
        if ((i & 32767u) == 0) checkImportCancelled();
        const uint8_t c = data[i];
        if (inString) {
            if (escaped) escaped = false;
            else if (c == '\\') escaped = true;
            else if (c == '"') inString = false;
        } else if (c == '"') {
            inString = true;
        } else {
            if (c == '{' || c == '[') {
                if (++depth > kMaxJsonDepth)
                    throw std::length_error("JSON nesting depth exceeds limit");
                ++units;
            } else if (c == '}' || c == ']') {
                --depth;
            } else if (c == ',' || c == ':') {
                ++units;
            }
        }
        // Reserve in small batches without letting a structural bomb allocate
        // a DOM first. Input string escapes are never counted as structure.
        if (units >= 256) {
            reserveImportBytes(units * 512);
            units = 0;
        }
    }
    reserveImportBytes(units * 512);
    size_t events = 0;
    return json::parse(data, data + size, [&events](int depth, json::parse_event_t event, json&) {
        if ((events++ & 255u) == 0) checkImportCancelled();
        if (depth >= kMaxJsonDepth &&
            (event == json::parse_event_t::object_start || event == json::parse_event_t::array_start))
            throw std::length_error("JSON nesting depth exceeds limit");
        return true;
    });
}

} // namespace fppx_detail
} // namespace ffmpegpp
