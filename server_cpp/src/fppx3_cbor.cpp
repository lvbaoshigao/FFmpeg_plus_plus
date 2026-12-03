#include "fppx3_cbor.h"

#include <cmath>
#include <limits>
#include <set>
#include <stdexcept>
#include <string_view>

#include "fppx2_format.h"
#include "fppx3_format.h"
#include "fppx_import_budget.h"
#include "fppx_validate.h"

namespace ffmpegpp::fppx_detail {
namespace {

[[noreturn]] void invalid(const char* message) {
    throw std::runtime_error(message);
}

void validText(const char* data, size_t size) {
    if (!fppx2IsValidUtf8(reinterpret_cast<const uint8_t*>(data), size))
        invalid("V3 文本不是合法 UTF-8");
}

struct ValueMeasure {
    size_t values = 0;
    size_t bytes = 0;

    void add(size_t n) {
        if (n > FPPX3_MAX_BODY_BYTES - bytes)
            throw ImportResourceError("V3 二进制值超过 16MiB 上限");
        bytes += n;
    }

    void walk(const json& value, int depth) {
        if (++values > FPPX3_MAX_VALUES)
            throw ImportResourceError("V3 值总数超过 1000000 上限");
        if ((values & 255u) == 0) checkImportCancelled();
        if (value.is_structured() && depth >= kMaxJsonDepth)
            throw std::length_error("V3 nesting depth exceeds limit");
        // Nine bytes bound every scalar/header encoding in this value domain.
        add(9);
        if (value.is_string()) {
            const auto& text = value.get_ref<const std::string&>();
            validText(text.data(), text.size());
            add(text.size());
        } else if (value.is_object()) {
            for (const auto& item : value.items()) {
                if (++values > FPPX3_MAX_VALUES)
                    throw ImportResourceError("V3 值总数超过 1000000 上限");
                validText(item.key().data(), item.key().size());
                add(9);
                add(item.key().size());
                walk(item.value(), depth + 1);
            }
        } else if (value.is_array()) {
            for (const auto& child : value) walk(child, depth + 1);
        } else if (value.is_number_unsigned() &&
                   value.get<uint64_t>() > static_cast<uint64_t>((std::numeric_limits<int64_t>::max)())) {
            invalid("V3 整数超出有符号 64 位范围，请用字符串保留标识");
        } else if (value.is_number_float()) {
            if (!std::isfinite(value.get<double>())) invalid("V3 数值必须有限");
        } else if (!value.is_null() && !value.is_boolean() && !value.is_number_integer()) {
            invalid("V3 不支持此二进制值类型");
        }
    }
};

class CborPreflight {
public:
    CborPreflight(const uint8_t* data, size_t size, size_t& values)
        : data_(data), size_(size), values_(values) {}

    void run() {
        value(0);
        if (position_ != size_) invalid("V3 CBOR 含尾随数据");
    }

private:
    const uint8_t* data_;
    size_t size_;
    size_t position_ = 0;
    size_t& values_;

    uint8_t byte() {
        if (position_ == size_) invalid("V3 CBOR 被截断");
        return data_[position_++];
    }

    uint64_t argument(uint8_t info) {
        if (info < 24) return info;
        if (info > 27) invalid("V3 CBOR 禁止不定长或保留编码");
        const size_t width = size_t(1) << (info - 24);
        if (width > size_ - position_) invalid("V3 CBOR 长度字段被截断");
        uint64_t result = 0;
        for (size_t i = 0; i < width; ++i) result = (result << 8) | byte();
        return result;
    }

    void unit() {
        if (++values_ > FPPX3_MAX_VALUES)
            throw ImportResourceError("V3 值总数超过 1000000 上限");
        // Charge every value before even the duplicate-key preflight set allocates.
        reserveImportBytes(512);
        if ((values_ & 255u) == 0) checkImportCancelled();
    }

    std::string_view text(uint8_t info) {
        const uint64_t length = argument(info);
        if (length > size_ - position_) invalid("V3 CBOR 字符串长度越界");
        const char* begin = reinterpret_cast<const char*>(data_ + position_);
        validText(begin, static_cast<size_t>(length));
        position_ += static_cast<size_t>(length);
        return std::string_view(begin, static_cast<size_t>(length));
    }

    void value(int depth) {
        unit();
        const uint8_t initial = byte();
        const uint8_t major = initial >> 5, info = initial & 31;
        if ((major == 4 || major == 5) && depth >= kMaxJsonDepth)
            throw std::length_error("V3 nesting depth exceeds limit");
        if (major == 0) {
            if (argument(info) > static_cast<uint64_t>((std::numeric_limits<int64_t>::max)()))
                invalid("V3 CBOR 整数超出有符号 64 位范围");
        } else if (major == 1) {
            if (argument(info) > static_cast<uint64_t>((std::numeric_limits<int64_t>::max)()))
                invalid("V3 CBOR 负整数超出 64 位范围");
        } else if (major == 3) {
            text(info);
        } else if (major == 4 || major == 5) {
            const uint64_t count = argument(info);
            const uint64_t tokens = major == 5 ? count * 2 : count;
            if (count > FPPX3_MAX_VALUES || tokens > size_ - position_ ||
                tokens > FPPX3_MAX_VALUES - values_)
                throw ImportResourceError("V3 CBOR 容器长度或值总数超过上限");
            if (major == 4) {
                for (uint64_t i = 0; i < count; ++i) value(depth + 1);
            } else {
                std::set<std::string_view> keys;
                for (uint64_t i = 0; i < count; ++i) {
                    unit();
                    const uint8_t key = byte();
                    if ((key >> 5) != 3) invalid("V3 CBOR 对象键必须是文本");
                    if (!keys.insert(text(key & 31)).second) invalid("V3 CBOR 对象键重复");
                    value(depth + 1);
                }
            }
        } else if (major == 7) {
            if (info == 20 || info == 21 || info == 22) return;
            if (info != 25 && info != 26 && info != 27)
                invalid("V3 CBOR 不支持此简单值");
            const uint64_t bits = argument(info);
            if ((info == 25 && (bits & 0x7c00u) == 0x7c00u) ||
                (info == 26 && (bits & 0x7f800000u) == 0x7f800000u) ||
                (info == 27 && (bits & 0x7ff0000000000000ULL) == 0x7ff0000000000000ULL))
                invalid("V3 CBOR 数值必须有限");
        } else {
            invalid("V3 CBOR 禁止字节串或语义标签");
        }
    }
};

} // namespace

size_t measureFppx3Value(const json& value, size_t* totalValues) {
    ValueMeasure measure;
    measure.values = totalValues ? *totalValues : 0;
    measure.walk(value, 0);
    if (totalValues) *totalValues = measure.values;
    return measure.bytes;
}

json parseFppx3Cbor(const uint8_t* data, size_t size, size_t* totalValues) {
    if (size > FPPX3_MAX_BODY_BYTES)
        throw ImportResourceError("V3 CBOR 超过 16MiB 上限");
    reserveImportBytes(size * 4);
    checkImportCancelled();
    size_t localValues = 0;
    CborPreflight(data, size, totalValues ? *totalValues : localValues).run();
    checkImportCancelled();
    auto result = json::from_cbor(data, data + size, true, true);
    checkImportCancelled();
    return result;
}

} // namespace ffmpegpp::fppx_detail
