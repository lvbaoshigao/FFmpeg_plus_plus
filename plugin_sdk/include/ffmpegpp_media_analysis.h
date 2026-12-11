#ifndef FFMPEGPP_MEDIA_ANALYSIS_H
#define FFMPEGPP_MEDIA_ANALYSIS_H

/* ABI v1: bounded, borrowed JSON views; no imports, allocation, libc or WASI.
 * Parse the caller-owned request with fpp_json_parse before passing its root.
 * All returned views expire with that document/buffer. Never use data on error.
 * These limits do not grant time: the host owns one cumulative invocation budget. */
#include "ffmpegpp_json.h"

#define FPP_MEDIA_ANALYSIS_CAPABILITY "media_analysis.v1"
#define FPP_MEDIA_ANALYSIS_MAX_WALL_TIME_MS 120000
#define FPP_MEDIA_ANALYSIS_MAX_TOTAL_WALL_TIME_MS 240000
#define FPP_MEDIA_ANALYSIS_MAX_REQUESTS 3
#define FPP_MEDIA_ANALYSIS_MAX_REQUEST_BYTES 4096
#define FPP_MEDIA_ANALYSIS_MAX_CONTINUATION_BYTES 8192
#define FPP_MEDIA_ANALYSIS_MAX_RESPONSE_BYTES 16384
#define FPP_MEDIA_ANALYSIS_MAX_TOTAL_RESPONSE_BYTES 49152
#define FPP_MEDIA_ANALYSIS_MAX_DURATION_SECONDS 14400
#define FPP_MEDIA_ANALYSIS_MAX_CROP_SAMPLES 12
#define FPP_MEDIA_ANALYSIS_MAX_DEPTH 16
#define FPP_MEDIA_ANALYSIS_SHARED_MAX_REQUESTS 16

typedef struct fpp_media_analysis_capabilities {
    fpp_i32 api_version;
    fpp_json_value analyzers;
    fpp_i32 max_wall_time_ms, max_total_wall_time_ms;
    fpp_i32 max_requests, max_request_bytes, max_response_bytes;
    fpp_i32 max_total_response_bytes, max_media_duration_seconds;
    fpp_i32 max_crop_samples;
} fpp_media_analysis_capabilities;

typedef struct fpp_media_analysis_response {
    fpp_i32 ok;
    fpp_json_value host_response;
    fpp_json_value result, status, reason, data, error;
} fpp_media_analysis_response;

/* Field-wise initialization/copy avoids compiler-generated libc memory calls
 * on wasm32 when aggregate sizes exceed the inline-copy threshold. */
static inline void fpp_ma_empty_view(fpp_json_value *value) {
    value->doc = 0; value->begin = 0; value->end = 0; value->type = FPP_JSON_INVALID;
}
static inline void fpp_ma_caps_clear(fpp_media_analysis_capabilities *caps) {
    caps->api_version = 0; fpp_ma_empty_view(&caps->analyzers);
    caps->max_wall_time_ms = 0; caps->max_total_wall_time_ms = 0; caps->max_requests = 0;
    caps->max_request_bytes = 0; caps->max_response_bytes = 0; caps->max_total_response_bytes = 0;
    caps->max_media_duration_seconds = 0; caps->max_crop_samples = 0;
}
static inline void fpp_ma_caps_copy(fpp_media_analysis_capabilities *out, const fpp_media_analysis_capabilities *value) {
    out->api_version = value->api_version; out->analyzers = value->analyzers;
    out->max_wall_time_ms = value->max_wall_time_ms; out->max_total_wall_time_ms = value->max_total_wall_time_ms;
    out->max_requests = value->max_requests; out->max_request_bytes = value->max_request_bytes;
    out->max_response_bytes = value->max_response_bytes; out->max_total_response_bytes = value->max_total_response_bytes;
    out->max_media_duration_seconds = value->max_media_duration_seconds; out->max_crop_samples = value->max_crop_samples;
}
static inline void fpp_ma_response_clear(fpp_media_analysis_response *value) {
    value->ok = 0; fpp_ma_empty_view(&value->host_response); fpp_ma_empty_view(&value->result);
    fpp_ma_empty_view(&value->status); fpp_ma_empty_view(&value->reason); fpp_ma_empty_view(&value->data); fpp_ma_empty_view(&value->error);
}
static inline void fpp_ma_response_copy(fpp_media_analysis_response *out, const fpp_media_analysis_response *value) {
    out->ok = value->ok; out->host_response = value->host_response; out->result = value->result;
    out->status = value->status; out->reason = value->reason; out->data = value->data; out->error = value->error;
}

/* Internal validators also reject escaped unknown/duplicate keys. */
static inline int fpp_ma_exact(const fpp_json_value *object,
                                const char *const *keys, fpp_i32 count) {
    fpp_json_parser parser;
    fpp_i32 p, end, key_begin, key_end, i;
    fpp_u32 seen = 0;
    if (!object || !object->doc || object->type != FPP_JSON_OBJECT || count < 1 || count > 16) return 0;
    parser.data = object->doc->data; parser.length = object->end;
    parser.max_depth = FPP_MEDIA_ANALYSIS_MAX_DEPTH;
    if (fpp_json_parse_value(&parser, object->begin, 0, &end) != FPP_JSON_OK || end != object->end) return 0;
    p = fpp_json_skip_ws(parser.data, object->end, object->begin + 1);
    while (p < object->end && parser.data[p] != '}') {
        key_begin = p + 1;
        if (fpp_json_string_end(parser.data, object->end, p, &key_end) != FPP_JSON_OK) return 0;
        for (i = 0; i < count; ++i)
            if (fpp_json_string_equal_literal(parser.data, key_begin, key_end - 1, keys[i])) break;
        if (i == count || (seen & ((fpp_u32)1u << i))) return 0;
        seen |= (fpp_u32)1u << i;
        p = fpp_json_skip_ws(parser.data, object->end, key_end);
        if (parser.data[p++] != ':') return 0;
        p = fpp_json_skip_ws(parser.data, object->end, p);
        if (fpp_json_parse_value(&parser, p, 0, &end) != FPP_JSON_OK) return 0;
        p = fpp_json_skip_ws(parser.data, object->end, end);
        if (p < object->end && parser.data[p] == ',') p = fpp_json_skip_ws(parser.data, object->end, p + 1);
    }
    return seen == (((fpp_u32)1u << count) - 1u);
}

static inline int fpp_ma_number(const fpp_json_value *object, const char *key,
                                 double low, double high, double *out) {
    fpp_json_value value;
    return fpp_json_object_get(object, key, &value) == FPP_JSON_OK &&
        fpp_json_get_number(&value, out) == FPP_JSON_OK && *out >= low && *out <= high;
}
static inline int fpp_ma_integer(const fpp_json_value *object, const char *key,
                                  fpp_i32 low, fpp_i32 high, fpp_i32 *out) {
    fpp_json_value value;
    return fpp_json_object_get(object, key, &value) == FPP_JSON_OK &&
        fpp_json_get_i32(&value, out) == FPP_JSON_OK && *out >= low && *out <= high;
}
static inline int fpp_ma_text_is(const fpp_json_value *object, const char *key, const char *text) {
    fpp_json_value value;
    return fpp_json_object_get(object, key, &value) == FPP_JSON_OK && fpp_json_string_equals(&value, text);
}
static inline int fpp_ma_analyzer(const char *name) {
    fpp_i32 i;
    static const char *const names[] = {"loudness", "silence", "crop"};
    if (!name) return -1;
    for (i = 0; i < 3; ++i) {
        fpp_i32 p = 0;
        while (names[i][p] && name[p] == names[i][p]) ++p;
        if (!names[i][p] && !name[p]) return i;
    }
    return -1;
}

static inline int fpp_ma_feature_list(const fpp_json_value *caps) {
    fpp_i32 count, i, j, length; fpp_json_value item, previous;
    char text[129]; int found = 0;
    if (fpp_json_array_length(caps, &count) != FPP_JSON_OK || count < 1 || count > 32) return 0;
    for (i = 0; i < count; ++i) {
        if (fpp_json_array_at(caps, i, &item) != FPP_JSON_OK ||
            fpp_json_get_string(&item, text, sizeof(text), &length) != FPP_JSON_OK || length < 1) return 0;
        for (j = 0; j < length; ++j) if ((unsigned char)text[j] < 32u || text[j] == 127) return 0;
        for (j = 0; j < i; ++j) {
            if (fpp_json_array_at(caps, j, &previous) != FPP_JSON_OK ||
                fpp_json_string_equals(&previous, text)) return 0;
        }
        if (fpp_json_string_equals(&item, FPP_MEDIA_ANALYSIS_CAPABILITY)) found = 1;
    }
    return found;
}

static inline int fpp_media_analysis_capabilities_init(const fpp_json_value *root,
                                                        fpp_media_analysis_capabilities *out) {
    static const char *const keys[] = {"api_version", "analyzers", "limits"};
    static const char *const limit_keys[] = {"max_wall_time_ms", "max_total_wall_time_ms", "max_requests",
        "max_request_bytes", "max_response_bytes", "max_total_response_bytes", "max_media_duration_seconds", "max_crop_samples"};
    static const fpp_i32 maxima[] = {120000, 240000, 3, 4096, 16384, 49152, 14400, 12};
    fpp_media_analysis_capabilities valid;
    fpp_json_value host, caps, object, limits, item;
    fpp_i32 version, count, i, n[8];
    fpp_u32 seen = 0;
    if (!out) return FPP_JSON_E_ARGUMENT;
    fpp_ma_caps_clear(out); fpp_ma_caps_clear(&valid);
    if (fpp_json_object_get(root, "host", &host) != FPP_JSON_OK ||
        !fpp_ma_integer(&host, "api_version", 1, 1, &version) ||
        fpp_json_object_get(&host, "capabilities", &caps) != FPP_JSON_OK ||
        !fpp_ma_feature_list(&caps) ||
        fpp_json_object_get(&host, "media_analysis", &object) != FPP_JSON_OK ||
        !fpp_ma_exact(&object, keys, 3) || !fpp_ma_integer(&object, "api_version", 1, 1, &valid.api_version) ||
        fpp_json_object_get(&object, "analyzers", &valid.analyzers) != FPP_JSON_OK ||
        fpp_json_array_length(&valid.analyzers, &count) != FPP_JSON_OK || count < 1 || count > 3 ||
        fpp_json_object_get(&object, "limits", &limits) != FPP_JSON_OK || !fpp_ma_exact(&limits, limit_keys, 8)) return FPP_JSON_E_HOST;
    for (i = 0; i < count; ++i) {
        char name[16]; fpp_i32 length; int analyzer;
        if (fpp_json_array_at(&valid.analyzers, i, &item) != FPP_JSON_OK ||
            fpp_json_get_string(&item, name, sizeof(name), &length) != FPP_JSON_OK ||
            (analyzer = fpp_ma_analyzer(name)) < 0 || (seen & (1u << analyzer))) return FPP_JSON_E_INVALID;
        seen |= 1u << analyzer;
    }
    for (i = 0; i < 8; ++i)
        if (!fpp_ma_integer(&limits, limit_keys[i], i == 7 ? 3 : 1, maxima[i], &n[i])) return FPP_JSON_E_INVALID;
    if (n[1] < n[0] || n[5] < n[4]) return FPP_JSON_E_INVALID;
    valid.max_wall_time_ms = n[0]; valid.max_total_wall_time_ms = n[1];
    valid.max_requests = n[2]; valid.max_request_bytes = n[3]; valid.max_response_bytes = n[4];
    valid.max_total_response_bytes = n[5]; valid.max_media_duration_seconds = n[6]; valid.max_crop_samples = n[7];
    fpp_ma_caps_copy(out, &valid);
    return FPP_JSON_OK;
}
static inline int fpp_media_analysis_supports(const fpp_media_analysis_capabilities *caps, const char *analyzer) {
    return caps && caps->api_version == 1 && fpp_ma_analyzer(analyzer) >= 0 && fpp_host_array_contains(&caps->analyzers, analyzer);
}

/* Locale-free ordinary decimal, rounded to 9 fractional places (error <= 0.5e-9).
 * The bounded range covers every request/result here. Failure sets length to 0;
 * a partial buffer must never be submitted to response_write. */
static inline int fpp_media_analysis_decimal(char *out, fpp_i32 capacity, double value, fpp_i32 *out_length) {
    char text[32], digits[16]; fpp_i32 n = 0, k = 0, i; fpp_i64 scaled, whole, fraction;
    if (out_length) *out_length = 0;
    if (!out || !out_length || capacity < 1 || !(value >= -1000000.0 && value <= 1000000.0)) return FPP_JSON_E_ARGUMENT;
    if (value < 0) { text[n++] = '-'; value = -value; }
    scaled = (fpp_i64)(value * 1000000000.0 + 0.5);
    whole = scaled / 1000000000; fraction = scaled % 1000000000;
    if (scaled == 0) n = 0;
    do { digits[k++] = (char)('0' + whole % 10); whole /= 10; } while (whole);
    for (i = k - 1; i >= 0; --i) text[n++] = digits[i];
    if (fraction) {
        fpp_i64 divisor = 100000000;
        text[n++] = '.';
        while (divisor) { text[n++] = (char)('0' + fraction / divisor); fraction %= divisor; divisor /= 10; }
        while (text[n - 1] == '0') --n;
    }
    if (n >= capacity) return FPP_JSON_E_OVERFLOW;
    for (i = 0; i < n; ++i) out[i] = text[i];
    out[n] = 0; *out_length = n;
    return FPP_JSON_OK;
}
static inline int fpp_ma_id(const char *id) {
    fpp_i32 i;
    if (!id) return 0;
    for (i = 0; id[i]; ++i) {
        char c = id[i];
        int alnum = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9');
        if (i >= 128 || (!alnum && (i == 0 || (c != '_' && c != '.' && c != ':' && c != '-')))) return 0;
    }
    return i > 0;
}
static inline int fpp_ma_stage(const char *stage) {
    fpp_i32 n = 0, p = 0; fpp_u32 cp;
    if (!stage) return 0;
    while (stage[n]) { if (++n > 64) return 0; }
    if (!n) return 0;
    while (p < n) if (fpp_json_next_text_codepoint(stage, n, &p, &cp) != FPP_JSON_OK || cp < 32u || cp == 127u) return 0;
    return 1;
}
static inline void fpp_ma_write_number(fpp_json_writer *writer, const char *key, double number) {
    char text[32]; fpp_i32 length;
    if (fpp_media_analysis_decimal(text, sizeof(text), number, &length) != FPP_JSON_OK) { fpp_json_writer_fail(writer, FPP_JSON_E_INVALID); return; }
    fpp_json_writer_key(writer, key); fpp_json_writer_number_literal(writer, text);
}
static inline int fpp_ma_request_begin(fpp_json_writer *w, char *out, fpp_i32 capacity,
                                       const char *id, const char *analyzer, fpp_i32 index,
                                       const char *stage, fpp_i32 *out_length) {
    if (out_length) *out_length = 0;
    if (!out || !out_length || capacity < 1 || !fpp_ma_id(id) || !fpp_ma_stage(stage) || index < 0 || index > 15) return FPP_JSON_E_ARGUMENT;
    fpp_json_writer_init(w, out, capacity);
    fpp_json_writer_begin_object(w); fpp_json_writer_key(w, "host_request"); fpp_json_writer_begin_object(w);
    fpp_json_writer_key(w, "id"); fpp_json_writer_string(w, id);
    fpp_json_writer_key(w, "method"); fpp_json_writer_string(w, "media.analyze");
    fpp_json_writer_key(w, "analyzer"); fpp_json_writer_string(w, analyzer);
    fpp_json_writer_key(w, "stream"); fpp_json_writer_begin_object(w);
    fpp_json_writer_key(w, "type"); fpp_json_writer_string(w, fpp_ma_analyzer(analyzer) == 2 ? "video" : "audio");
    fpp_json_writer_key(w, "index"); fpp_json_writer_i32(w, index); fpp_json_writer_end(w);
    fpp_json_writer_key(w, "options"); fpp_json_writer_begin_object(w);
    return w->error;
}
static inline int fpp_ma_request_end(fpp_json_writer *w, const char *stage, fpp_i32 *out_length) {
    fpp_i32 length;
    fpp_json_writer_end(w); fpp_json_writer_end(w);
    fpp_json_writer_key(w, "continuation"); fpp_json_writer_begin_object(w);
    fpp_json_writer_key(w, "stage"); fpp_json_writer_string(w, stage);
    fpp_json_writer_end(w); fpp_json_writer_end(w);
    if (fpp_json_writer_finish(w, &length) != FPP_JSON_OK) return w->error;
    /* Entire envelope is bounded even more tightly than host_request alone. */
    if (length > FPP_MEDIA_ANALYSIS_MAX_REQUEST_BYTES) return FPP_JSON_E_LIMIT;
    *out_length = length;
    return FPP_JSON_OK;
}
static inline int fpp_media_analyze_loudness(char *out, fpp_i32 capacity, const char *id,
    fpp_i32 stream_index, double target_i, double target_tp, double target_lra,
    int dual_mono, const char *stage, fpp_i32 *out_length) {
    fpp_json_writer w; int error;
    if (out_length) *out_length = 0;
    if (!(target_i >= -70 && target_i <= -5 && target_tp >= -9 && target_tp <= 0 && target_lra >= 1 && target_lra <= 50) ||
        (dual_mono != 0 && dual_mono != 1)) return FPP_JSON_E_ARGUMENT;
    error = fpp_ma_request_begin(&w, out, capacity, id, "loudness", stream_index, stage, out_length);
    if (error != FPP_JSON_OK) return error;
    fpp_ma_write_number(&w, "target_i", target_i); fpp_ma_write_number(&w, "target_tp", target_tp);
    fpp_ma_write_number(&w, "target_lra", target_lra);
    fpp_json_writer_key(&w, "dual_mono"); fpp_json_writer_bool(&w, dual_mono);
    return fpp_ma_request_end(&w, stage, out_length);
}
static inline int fpp_media_analyze_silence(char *out, fpp_i32 capacity, const char *id,
    fpp_i32 stream_index, double threshold_db, double min_silence_seconds,
    const char *stage, fpp_i32 *out_length) {
    fpp_json_writer w; int error;
    if (out_length) *out_length = 0;
    if (!(threshold_db >= -80 && threshold_db <= -20 && min_silence_seconds >= 0.05 && min_silence_seconds <= 2)) return FPP_JSON_E_ARGUMENT;
    error = fpp_ma_request_begin(&w, out, capacity, id, "silence", stream_index, stage, out_length);
    if (error != FPP_JSON_OK) return error;
    fpp_ma_write_number(&w, "threshold_db", threshold_db); fpp_ma_write_number(&w, "min_silence_seconds", min_silence_seconds);
    return fpp_ma_request_end(&w, stage, out_length);
}
static inline int fpp_media_analyze_crop(char *out, fpp_i32 capacity, const char *id,
    fpp_i32 stream_index, double black_threshold, fpp_i32 sample_count,
    const char *stage, fpp_i32 *out_length) {
    fpp_json_writer w; int error;
    if (out_length) *out_length = 0;
    if (!(black_threshold >= 0 && black_threshold <= 0.25) || sample_count < 3 || sample_count > 12) return FPP_JSON_E_ARGUMENT;
    error = fpp_ma_request_begin(&w, out, capacity, id, "crop", stream_index, stage, out_length);
    if (error != FPP_JSON_OK) return error;
    fpp_ma_write_number(&w, "black_threshold", black_threshold);
    fpp_json_writer_key(&w, "sample_count"); fpp_json_writer_i32(&w, sample_count);
    return fpp_ma_request_end(&w, stage, out_length);
}

static inline int fpp_ma_result_data(const fpp_json_value *data, int analyzer, int all_silent) {
    static const char *const loudness_keys[] = {"duration_seconds", "input_i", "input_tp", "input_lra", "input_thresh", "target_offset"};
    static const double low[] = {0, -99, -99, 0, -99, -99}, high[] = {14400, 0, 99, 99, 0, 99};
    static const char *const silence_keys[] = {"duration_seconds", "leading_silence_seconds", "trailing_silence_seconds", "trim_start_seconds", "trim_end_seconds"};
    static const char *const crop_keys[] = {"duration_seconds", "width", "height", "x", "y", "w", "h", "samples_requested", "samples_valid"};
    double d, number, leading, trailing, start, end, delta;
    fpp_i32 i, n[8]; fpp_json_value value;
    if (!fpp_ma_number(data, "duration_seconds", 0, 14400, &d) || d <= 0) return 0;
    if (analyzer == 0) {
        if (!fpp_ma_exact(data, loudness_keys, 6)) return 0;
        for (i = 1; i < 6; ++i) if (!fpp_ma_number(data, loudness_keys[i], low[i], high[i], &number)) return 0;
        return 1;
    }
    if (analyzer == 1) {
        if (!fpp_ma_exact(data, silence_keys, 5) ||
            !fpp_ma_number(data, "leading_silence_seconds", 0, d, &leading) ||
            !fpp_ma_number(data, "trailing_silence_seconds", 0, d, &trailing)) return 0;
        if (all_silent) return leading == d && trailing == d &&
            fpp_json_object_get(data, "trim_start_seconds", &value) == FPP_JSON_OK && value.type == FPP_JSON_NULL &&
            fpp_json_object_get(data, "trim_end_seconds", &value) == FPP_JSON_OK && value.type == FPP_JSON_NULL;
        if (!fpp_ma_number(data, "trim_start_seconds", 0, d, &start) ||
            !fpp_ma_number(data, "trim_end_seconds", 0, d, &end) || start >= end || leading != start) return 0;
        delta = trailing - (d - end);
        return delta >= -1e-9 && delta <= 1e-9;
    }
    if (!fpp_ma_exact(data, crop_keys, 9)) return 0;
    for (i = 0; i < 8; ++i)
        if (!fpp_ma_integer(data, crop_keys[i + 1], 0, i < 6 ? 16384 : 12, &n[i])) return 0;
    return n[0] >= 2 && n[1] >= 2 && (fpp_i64)n[0] * n[1] <= 67108864 &&
        n[4] >= 2 && n[5] >= 2 && !(n[2] % 2 || n[3] % 2 || n[4] % 2 || n[5] % 2) &&
        n[2] + n[4] <= n[0] && n[3] + n[5] <= n[1] &&
        (fpp_i64)n[4] * n[5] * 4 >= (fpp_i64)n[0] * n[1] &&
        (n[2] >= 2 || n[3] >= 2 || n[0] - n[2] - n[4] >= 2 || n[1] - n[3] - n[5] >= 2) &&
        n[6] >= 3 && n[7] >= 3 && n[7] >= (n[6] + 1) / 2 && n[7] <= n[6];
}

static inline int fpp_media_analysis_response_init(const fpp_json_value *root,
    const char *expected_id, const char *expected_analyzer,
    fpp_i32 expected_stream_index, fpp_media_analysis_response *out) {
    static const char *const success_keys[] = {"id", "ok", "result"};
    static const char *const error_keys[] = {"id", "ok", "error"};
    static const char *const result_keys[] = {"api_version", "analyzer", "stream", "status", "reason", "data"};
    static const char *const stream_keys[] = {"type", "index"};
    static const char *const errors[] = {"invalid_host_request", "analysis_unavailable", "analysis_unsupported", "analysis_unsupported_media_type",
        "analysis_invalid_input", "analysis_stream_missing", "analysis_unsupported_input", "analysis_failed", "analysis_invalid_measurement"};
    fpp_media_analysis_response valid;
    fpp_json_value value, stream; fpp_i32 version, index, i; int ok, analyzer, no_result, all_silent;
    if (!out) return FPP_JSON_E_ARGUMENT;
    fpp_ma_response_clear(out); fpp_ma_response_clear(&valid);
    analyzer = fpp_ma_analyzer(expected_analyzer);
    if (!fpp_ma_id(expected_id) || analyzer < 0 || expected_stream_index < 0 || expected_stream_index > 15) return FPP_JSON_E_ARGUMENT;
    if (fpp_json_object_get(root, "host_response", &valid.host_response) != FPP_JSON_OK ||
        valid.host_response.end - valid.host_response.begin > FPP_MEDIA_ANALYSIS_MAX_RESPONSE_BYTES ||
        !fpp_ma_text_is(&valid.host_response, "id", expected_id) ||
        fpp_json_object_get(&valid.host_response, "ok", &value) != FPP_JSON_OK || fpp_json_get_bool(&value, &ok) != FPP_JSON_OK) return FPP_JSON_E_INVALID;
    if (!fpp_ma_exact(&valid.host_response, ok ? success_keys : error_keys, 3)) return FPP_JSON_E_INVALID;
    if (!ok) {
        if (fpp_json_object_get(&valid.host_response, "error", &valid.error) != FPP_JSON_OK) return FPP_JSON_E_INVALID;
        for (i = 0; i < 9; ++i) if (fpp_json_string_equals(&valid.error, errors[i])) break;
        if (i == 9) return FPP_JSON_E_INVALID;
        fpp_ma_response_copy(out, &valid);
        return FPP_JSON_OK; /* ok == 0: result/status/data are invalid views. */
    }
    if (fpp_json_object_get(&valid.host_response, "result", &valid.result) != FPP_JSON_OK ||
        !fpp_ma_exact(&valid.result, result_keys, 6) || !fpp_ma_integer(&valid.result, "api_version", 1, 1, &version) ||
        !fpp_ma_text_is(&valid.result, "analyzer", expected_analyzer) ||
        fpp_json_object_get(&valid.result, "stream", &stream) != FPP_JSON_OK || !fpp_ma_exact(&stream, stream_keys, 2) ||
        !fpp_ma_integer(&stream, "index", 0, 15, &index) || index != expected_stream_index ||
        !fpp_ma_text_is(&stream, "type", analyzer == 2 ? "video" : "audio") ||
        fpp_json_object_get(&valid.result, "status", &valid.status) != FPP_JSON_OK ||
        fpp_json_object_get(&valid.result, "reason", &valid.reason) != FPP_JSON_OK ||
        fpp_json_object_get(&valid.result, "data", &valid.data) != FPP_JSON_OK) return FPP_JSON_E_INVALID;
    no_result = fpp_json_string_equals(&valid.status, "no_result");
    all_silent = fpp_json_string_equals(&valid.status, "all_silent");
    if (no_result) {
        if (valid.data.type != FPP_JSON_NULL ||
            !((analyzer == 0 && (fpp_json_string_equals(&valid.reason, "non_finite_measurement") || fpp_json_string_equals(&valid.reason, "measurement_out_of_range"))) ||
              (analyzer == 2 && (fpp_json_string_equals(&valid.reason, "insufficient_samples") || fpp_json_string_equals(&valid.reason, "no_black_borders") || fpp_json_string_equals(&valid.reason, "unsafe_crop"))))) return FPP_JSON_E_INVALID;
    } else if ((!fpp_json_string_equals(&valid.status, "ok") && !(all_silent && analyzer == 1)) ||
               valid.reason.type != FPP_JSON_NULL || !fpp_ma_result_data(&valid.data, analyzer, all_silent)) return FPP_JSON_E_INVALID;
    valid.ok = 1; fpp_ma_response_copy(out, &valid);
    return FPP_JSON_OK;
}
#endif
