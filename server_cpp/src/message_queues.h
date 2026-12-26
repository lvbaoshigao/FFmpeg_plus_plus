#pragma once
#include <string>
#include <queue>
#include <mutex>
#include <condition_variable>
#include <cstddef>

namespace ffmpegpp {

// Bound retained bytes as well as entries. Input admission never discards work
// that the caller has already been told was accepted.
inline constexpr size_t kMaxInputQueueSize = 1024;
inline constexpr size_t kMaxInputQueueBytes = 16u * 1024 * 1024;
inline constexpr size_t kMaxOutputQueueSize = 4096;
inline constexpr size_t kMaxOutputQueueBytes = 32u * 1024 * 1024;
inline constexpr size_t kMaxOutputMessageBytes = 16u * 1024 * 1024;

// C++ → Dart 输出队列；超大单条消息返回 false，积压时丢弃最旧输出。
// 丢弃后 popOutput 优先返回 transport_error 事件，宿主必须失败全部等待者。
// Keep the terminal id with its serialized response so poll need not parse a
// potentially large graph again. Progress and audit messages carry no id here.
bool pushOutput(const std::string& line, const std::string& terminalId = {});
std::string popOutput(std::string* terminalId = nullptr); // 非阻塞，空时返回 ""
void markOutputLost(); // poll 分配失败等消费后丢失也须通知宿主

// Dart → C++ 输入队列
bool pushInput(const std::string& line); // 满队列返回 false，不丢弃旧请求
std::string popInput(bool& shutdown); // 阻塞等待，shutdown 信号时返回 ""
void wakeInput(); // 唤醒阻塞中的 popInput

// Called only after workers have stopped, before a new FFI session starts.
void resetMessageQueues();
// Release queued requests on shutdown while leaving final responses pollable.
void clearInputQueue();

} // namespace ffmpegpp
