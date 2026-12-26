#include "json_io.h"
#include "message_queues.h"
#include "fppx_import_budget.h"

#include <algorithm>
#include <cstring>
#include <memory>
#include <stdexcept>

namespace ffmpegpp {
namespace {

class ResponseLimit : public std::length_error {
public:
    ResponseLimit() : std::length_error("response byte budget exceeded") {}
};

// Bound bytes while serializing, rather than after dump() has allocated an
// unbounded string. This adapter uses the serializer of the vendored JSON
// version so its UTF-8 replacement behavior stays identical to the old dump.
class BoundedOutput final : public nlohmann::detail::output_adapter_protocol<char> {
public:
    void write_character(char value) override { write_characters(&value, 1); }
    void write_characters(const char* data, std::size_t size) override {
        if (size > kMaxOutputMessageBytes - line_.size()) throw ResponseLimit();
        const auto needed = line_.size() + size;
        if (needed > line_.capacity()) {
            const auto capacity = std::min(kMaxOutputMessageBytes,
                std::max(needed, std::max(std::size_t(4096), line_.capacity() * 2)));
            // A growing string temporarily owns both old and new allocations.
            fppx_detail::reserveImportBytes(capacity);
            line_.reserve(capacity);
        }
        line_.append(data, size);
    }
    void literal(const char* value) { write_characters(value, std::strlen(value)); }
    const std::string& line() const { return line_; }
private:
    std::string line_;
};

void appendJson(const std::shared_ptr<BoundedOutput>& output, const json& value) {
    nlohmann::detail::serializer<json> serializer(
        output, ' ', json::error_handler_t::replace);
    serializer.dump(value, false, false, 0);
}

void failureReply(const std::string& id, const std::string& error) {
    // Correlation ids are bounded at admission; keep this fallback safe even
    // when called directly by native code with an invalid oversized id.
    const auto replyId = id.size() <= 1024 ? id : std::string("unknown");
    pushOutput(json({{"id", replyId}, {"success", false},
                     {"error", error.substr(0, 4096)}}).dump(
                         -1, ' ', false, json::error_handler_t::replace) + "\n", replyId);
}

std::string responseId(const json& obj) {
    if (!obj.is_object()) return "unknown";
    const auto found = obj.find("id");
    if (found == obj.end() || !found->is_string() ||
        found->get_ref<const std::string&>().size() > 1024) return "unknown";
    return found->get<std::string>();
}

} // namespace

void JsonWriter::send(const json& obj) try {
    try {
        const auto output = std::make_shared<BoundedOutput>();
        appendJson(output, obj);
        output->write_character('\n');
        const bool terminal = obj.contains("success") && obj.at("success").is_boolean();
        if (pushOutput(output->line(), terminal ? responseId(obj) : std::string{})) return;
    } catch (const ResponseLimit&) {
        // No partially serialized response is ever put on the message queue.
    } catch (const fppx_detail::ImportResourceError& error) {
        // A cancelled/exhausted import still needs a small correlated failure.
        // This path deliberately bypasses the cancelled admission context.
        failureReply(responseId(obj), error.what());
        return;
    }
    failureReply(responseId(obj), "响应超过消息大小上限");
} catch (...) {
    // If even the bounded fallback cannot be allocated, the receiver must not
    // keep waiting for a terminal reply that was never queued.
    markOutputLost();
}

void JsonWriter::reply(const std::string& id, bool success,
                       const json& data, const std::string& error) try {
    try {
        const auto output = std::make_shared<BoundedOutput>();
        output->literal("{\"id\":");
        appendJson(output, id);
        output->literal(success ? ",\"success\":true" : ",\"success\":false");
        if (!data.is_null()) {
            output->literal(",\"data\":");
            // Serialize the caller's immutable DOM directly, without copying it
            // into a new envelope just to serialize it a moment later.
            appendJson(output, data);
        }
        if (!error.empty()) {
            output->literal(",\"error\":");
            appendJson(output, error);
        }
        output->literal("}\n");
        if (pushOutput(output->line(), id)) return;
    } catch (const ResponseLimit&) {
        // Keep the same correlated size error as send().
    } catch (const fppx_detail::ImportResourceError& resourceError) {
        failureReply(id, resourceError.what());
        return;
    }
    failureReply(id, "响应超过消息大小上限");
} catch (...) {
    markOutputLost();
}

void JsonWriter::progress(const std::string& task_id, const json& stats) {
    json obj = {{"type", "progress"}, {"task_id", task_id}};
    obj.update(stats);
    send(obj);
}

void JsonWriter::audit(const std::string& task_id, const std::vector<std::string>& warnings) {
    json obj = {{"type", "audit"}, {"task_id", task_id}, {"warnings", warnings}};
    send(obj);
}

} // namespace ffmpegpp
