#include "json_io.h"
#include "message_queues.h"

namespace ffmpegpp {

void JsonWriter::send(const json& obj) {
    std::string line = obj.dump(-1, ' ', false, json::error_handler_t::replace) + "\n";
    if (pushOutput(line)) return;
    // Keep a correlation id when a result is too large for the output queue.
    const auto id = obj.is_object() ? obj.find("id") : obj.end();
    const std::string replyId = id != obj.end() && id->is_string()
        ? id->get<std::string>() : "unknown";
    pushOutput(json({{"id", replyId}, {"success", false},
                     {"error", "响应超过消息大小上限"}}).dump(
                         -1, ' ', false, json::error_handler_t::replace) + "\n");
}

void JsonWriter::reply(const std::string& id, bool success,
                       const json& data, const std::string& error) {
    json obj = {{"id", id}, {"success", success}};
    if (!data.is_null()) obj["data"] = data;
    if (!error.empty()) obj["error"] = error;
    send(obj);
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
