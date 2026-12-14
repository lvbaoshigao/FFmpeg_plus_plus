#ifndef FPP_ADAPTIVE_MEDIA_EXAMPLE_H
#define FPP_ADAPTIVE_MEDIA_EXAMPLE_H
/* Shared example business logic. Each package selects exactly one node.
 * State crosses calls only in the explicit stage and validated host_response;
 * every invocation starts in a new Wasm instance. Measurements are never cached. */
#include "ffmpegpp_plugin.h"
#include "ffmpegpp_ffmpeg.h"
#include "ffmpegpp_media_analysis.h"
#include "manifest.generated.h"

static char request_buffer[24576];
static char response_buffer[4096];
static char filter_buffer[1024];

static void adaptive_error(const char *text) {
    fpp_json_writer w; fpp_i32 length;
    fpp_json_writer_init(&w, response_buffer, sizeof(response_buffer));
    fpp_json_writer_begin_object(&w); fpp_json_writer_key(&w, "error"); fpp_json_writer_string(&w, text); fpp_json_writer_end(&w);
    if (fpp_json_writer_finish(&w, &length) == FPP_JSON_OK) fpp_response_write(response_buffer, length);
}
static int adaptive_append(char *out, fpp_i32 capacity, fpp_i32 *length, const char *text) {
    fpp_i32 i = 0;
    while (text[i]) {
        if (*length >= capacity - 1) return 0;
        out[(*length)++] = text[i++];
    }
    out[*length] = 0;
    return 1;
}
static int adaptive_decimal(fpp_i32 *length, double value) {
    char text[32]; fpp_i32 n;
    return fpp_media_analysis_decimal(text, sizeof(text), value, &n) == FPP_JSON_OK &&
        adaptive_append(filter_buffer, sizeof(filter_buffer), length, text);
}
static int adaptive_option(const fpp_host_capabilities *host, const char *name) {
    return fpp_host_supports_ffmpeg_option(host, name);
}
static int adaptive_media_type(const fpp_json_value *root, const char *type) {
    fpp_json_value value;
    if (!fpp_ma_text_is(root, "media_type", type)) return 0;
    if (fpp_json_object_get(root, "input_media_type", &value) == FPP_JSON_OK && !fpp_json_string_equals(&value, type)) return 0;
    if (fpp_json_object_get(root, "output_media_type", &value) == FPP_JSON_OK && !fpp_json_string_equals(&value, type)) return 0;
    return 1;
}
FPP_EXPORT(Basic_info) void Basic_info(void) { FPP_RESPOND_LITERAL(FPP_BASIC_JSON); }
FPP_EXPORT(Node_info) void Node_info(void) { FPP_RESPOND_LITERAL(FPP_NODES_JSON); }
FPP_EXPORT(Node_editor_add) void Node_editor_add(void) { FPP_RESPOND_LITERAL(FPP_EDITOR_JSON); }

FPP_EXPORT(Node_execute) void Node_execute(void) {
    static const char *const names[] = {"loudness", "silence", "crop"};
    static const char *const nodes[] = {"loudness_normalize", "silence_trim", "auto_crop"};
    static const char *const ids[] = {"analysis-loudness", "analysis-silence", "analysis-crop"};
    static const char *const stages[] = {"after-loudness", "after-silence", "after-crop"};
    static const char *const continuation_keys[] = {"stage"};
    static const char *const loudness_keys[] = {"target_i", "target_tp", "target_lra", "dual_mono"};
    static const char *const silence_keys[] = {"threshold_db", "min_silence_seconds"};
    static const char *const crop_keys[] = {"black_threshold", "sample_count"};
    const int kind = FPP_ADAPTIVE_KIND;
    const char *type = kind == 2 ? "video" : "audio";
    const fpp_i32 length = fpp_read_json(request_buffer, sizeof(request_buffer));
    fpp_json_doc doc; fpp_json_value root, params, value, continuation, host_response;
    fpp_host_capabilities host; fpp_media_analysis_capabilities caps;
    fpp_media_analysis_response analysis;
    fpp_i32 version, count = 0, response_length, filter_length = 0;
    double a = 0, b = 0, c = 0;
    int dual_mono = 0, error, has_continuation, has_response;
    fpp_ffmpeg_plan plan;
    if (length < 0 || fpp_json_parse(&doc, request_buffer, length) != FPP_JSON_OK ||
        fpp_json_root(&doc, &root) != FPP_JSON_OK || !fpp_ma_integer(&root, "api_version", 1, 1, &version) ||
        !fpp_ma_text_is(&root, "plugin_id", FPP_ADAPTIVE_PLUGIN_ID) || !fpp_ma_text_is(&root, "node_id", nodes[kind]) ||
        !adaptive_media_type(&root, type)) { adaptive_error("Invalid adaptive request"); return; }
    if (fpp_host_capabilities_init(&root, &host) != FPP_JSON_OK ||
        !fpp_host_supports_operation(&host, "ffmpeg.execute") ||
        fpp_media_analysis_capabilities_init(&root, &caps) != FPP_JSON_OK ||
        !fpp_media_analysis_supports(&caps, names[kind]) || host.ffmpeg_api_version != 1 ||
        !adaptive_option(&host, "-map") ||
        (kind < 2 && !adaptive_option(&host, "-af")) ||
        (kind == 0 && (!adaptive_option(&host, "-ar") || !fpp_host_supports_ffmpeg_filter(&host, "loudnorm"))) ||
        (kind == 1 && (!fpp_host_supports_ffmpeg_filter(&host, "atrim") || !fpp_host_supports_ffmpeg_filter(&host, "asetpts"))) ||
        (kind == 2 && (!adaptive_option(&host, "-vf") || !adaptive_option(&host, "-c:a") || !fpp_host_supports_ffmpeg_filter(&host, "crop"))) ||
        (kind > 0 && !fpp_host_supports_operation(&host, "media.copy"))) {
        adaptive_error("Host does not support media analysis or required FFmpeg plan"); return;
    }
    error = fpp_json_object_get(&root, "params", &params);
    if (!error && kind == 0) {
        error = !fpp_ma_exact(&params, loudness_keys, 4) || !fpp_ma_number(&params, "target_i", -70, -5, &a) ||
            !fpp_ma_number(&params, "target_tp", -9, 0, &b) || !fpp_ma_number(&params, "target_lra", 1, 50, &c) ||
            fpp_json_object_get(&params, "dual_mono", &value) != FPP_JSON_OK || fpp_json_get_bool(&value, &dual_mono) != FPP_JSON_OK;
    } else if (!error && kind == 1) {
        error = !fpp_ma_exact(&params, silence_keys, 2) || !fpp_ma_number(&params, "threshold_db", -80, -20, &a) ||
            !fpp_ma_number(&params, "min_silence_seconds", 0.05, 2, &b);
    } else if (!error) {
        error = !fpp_ma_exact(&params, crop_keys, 2) || !fpp_ma_number(&params, "black_threshold", 0, 0.25, &a) ||
            !fpp_ma_integer(&params, "sample_count", 3, 12, &count) || count > caps.max_crop_samples;
    }
    if (error) { adaptive_error("Invalid adaptive parameters"); return; }
    has_continuation = fpp_json_object_get(&root, "continuation", &continuation) == FPP_JSON_OK;
    has_response = fpp_json_object_get(&root, "host_response", &host_response) == FPP_JSON_OK;
    if (!has_continuation && !has_response) {
        if (kind == 0) error = fpp_media_analyze_loudness(response_buffer, sizeof(response_buffer), ids[kind], 0, a, b, c, dual_mono, stages[kind], &response_length);
        else if (kind == 1) error = fpp_media_analyze_silence(response_buffer, sizeof(response_buffer), ids[kind], 0, a, b, stages[kind], &response_length);
        else error = fpp_media_analyze_crop(response_buffer, sizeof(response_buffer), ids[kind], 0, a, count, stages[kind], &response_length);
        {
            fpp_json_doc outgoing; fpp_json_value message, request;
            if (error || fpp_json_parse(&outgoing, response_buffer, response_length) != FPP_JSON_OK ||
                fpp_json_root(&outgoing, &message) != FPP_JSON_OK ||
                fpp_json_object_get(&message, "host_request", &request) != FPP_JSON_OK ||
                request.end - request.begin > caps.max_request_bytes) {
                adaptive_error("Analysis request exceeds buffer or host limits"); return;
            }
        }
        fpp_response_write(response_buffer, response_length); return;
    }
    if (!has_continuation || !has_response || !fpp_ma_exact(&continuation, continuation_keys, 1) ||
        !fpp_ma_text_is(&continuation, "stage", stages[kind]) ||
        fpp_media_analysis_response_init(&root, ids[kind], names[kind], 0, &analysis) != FPP_JSON_OK) {
        adaptive_error("Invalid analysis continuation"); return;
    }
    if (!analysis.ok) {
        char marker[65]; fpp_i32 n;
        if (fpp_json_get_string(&analysis.error, marker, sizeof(marker), &n) == FPP_JSON_OK) adaptive_error(marker);
        else adaptive_error("Analysis request failed");
        return;
    }
    if (fpp_json_string_equals(&analysis.status, "no_result")) {
        if (kind == 2) FPP_RESPOND_LITERAL("{\"operation\":\"media.copy\"}");
        else adaptive_error("Loudness measurement unavailable");
        return;
    }
    if (fpp_json_string_equals(&analysis.status, "all_silent")) { adaptive_error("All-silent audio cannot be trimmed"); return; }
    if (kind == 0) {
        static const char *const keys[] = {"input_i", "input_tp", "input_lra", "input_thresh", "target_offset"};
        static const char *const options[] = {":measured_I=", ":measured_TP=", ":measured_LRA=", ":measured_thresh=", ":offset="};
        double measured; fpp_i32 i;
        error = !adaptive_append(filter_buffer, sizeof(filter_buffer), &filter_length, "loudnorm=I=") || !adaptive_decimal(&filter_length, a) ||
            !adaptive_append(filter_buffer, sizeof(filter_buffer), &filter_length, ":TP=") || !adaptive_decimal(&filter_length, b) ||
            !adaptive_append(filter_buffer, sizeof(filter_buffer), &filter_length, ":LRA=") || !adaptive_decimal(&filter_length, c);
        for (i = 0; i < 5 && !error; ++i) error = !fpp_ma_number(&analysis.data, keys[i], -99, 99, &measured) ||
            !adaptive_append(filter_buffer, sizeof(filter_buffer), &filter_length, options[i]) || !adaptive_decimal(&filter_length, measured);
        if (!adaptive_append(filter_buffer, sizeof(filter_buffer), &filter_length, dual_mono ? ":linear=true:dual_mono=true" : ":linear=true:dual_mono=false")) error = 1;
    } else if (kind == 1) {
        double start, end, duration;
        if (!fpp_ma_number(&analysis.data, "trim_start_seconds", 0, 14400, &start) ||
            !fpp_ma_number(&analysis.data, "trim_end_seconds", 0, 14400, &end) ||
            !fpp_ma_number(&analysis.data, "duration_seconds", 0, 14400, &duration)) { adaptive_error("Invalid analysis continuation"); return; }
        if (start == 0 && end == duration) { FPP_RESPOND_LITERAL("{\"operation\":\"media.copy\"}"); return; }
        error = !adaptive_append(filter_buffer, sizeof(filter_buffer), &filter_length, "atrim=start=") || !adaptive_decimal(&filter_length, start) ||
            !adaptive_append(filter_buffer, sizeof(filter_buffer), &filter_length, ":end=") || !adaptive_decimal(&filter_length, end) ||
            !adaptive_append(filter_buffer, sizeof(filter_buffer), &filter_length, ",asetpts=PTS-STARTPTS");
    } else {
        static const char *const keys[] = {"w", "h", "x", "y"};
        fpp_i32 samples, i, number;
        if (!fpp_ma_integer(&analysis.data, "samples_requested", 3, 12, &samples) || samples != count) { adaptive_error("Invalid analysis continuation"); return; }
        error = !adaptive_append(filter_buffer, sizeof(filter_buffer), &filter_length, "crop=");
        for (i = 0; i < 4 && !error; ++i) error = !fpp_ma_integer(&analysis.data, keys[i], 0, 16384, &number) ||
            (i > 0 && !adaptive_append(filter_buffer, sizeof(filter_buffer), &filter_length, ":")) || !adaptive_decimal(&filter_length, (double)number);
    }
    if (error || fpp_ffmpeg_plan_init(&plan, response_buffer, sizeof(response_buffer)) != FPP_JSON_OK ||
        fpp_ffmpeg_plan_set_capabilities(&plan, &host) != FPP_JSON_OK ||
        fpp_ffmpeg_plan_add_option(&plan, "-map", kind == 2 ? "0:v:0" : "0:a:0") != FPP_JSON_OK ||
        (kind == 2 && fpp_ffmpeg_plan_add_option(&plan, "-map", "0:a:0?") != FPP_JSON_OK) ||
        fpp_ffmpeg_filtergraph_supported(&host, filter_buffer) != FPP_JSON_OK ||
        fpp_ffmpeg_plan_add_option(&plan, kind == 2 ? "-vf" : "-af", filter_buffer) != FPP_JSON_OK ||
        (kind == 0 && fpp_ffmpeg_plan_add_option(&plan, "-ar", "48000") != FPP_JSON_OK) ||
        (kind == 2 && fpp_ffmpeg_plan_add_option(&plan, "-c:a", "copy") != FPP_JSON_OK) ||
        fpp_ffmpeg_plan_write(&plan, &response_length) != FPP_JSON_OK) {
        adaptive_error("FFmpeg plan exceeds buffer or host limits"); return;
    }
    fpp_response_write(response_buffer, response_length);
}
#endif
