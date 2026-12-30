#include <QCoreApplication>
#include "task_image_filters.h"

#include <QRandomGenerator>
#include <algorithm>
#include <limits>
#include <numbers>
#include <stdexcept>

namespace ffmpegpp::app::task_detail {
namespace {
using Json = model::Json;
using Type = model::PipelineStepType;

QString absoluteScale(const Json& p, int width, int height) {
    if (width <= 0 || height <= 0) throw std::runtime_error(QCoreApplication::translate("FppUi", "无法读取缩放前的图片尺寸").toStdString());
    const auto w = p.value("target_w", 0LL), h = p.value("target_h", 0LL);
    if (!w && !h) throw std::runtime_error("请至少填写目标宽度或高度");
    const auto& fit = p.at("fit");
    if (fit == "fill" && w && h) return QStringLiteral("scale=%1:%2").arg(w).arg(h);

    // Each dimension fits in a signed int. Use exact 64-bit ratios to avoid losing
    // a pixel to floating point at boundaries such as 100 * (29 / 100).
    const bool cover = fit == "cover" || fit == "outside";
    const bool byWidth = !h || (w && (cover ? w * height >= h * width : w * height <= h * width));
    const auto numerator = byWidth ? w : h;
    const auto denominator = byWidth ? width : height;
    const auto scaled = [&](int side) -> qint64 {
        if ((fit == "inside" && numerator > denominator) || (fit == "outside" && numerator < denominator)) return side;
        const auto result = (side * numerator + (cover ? denominator - 1 : 0)) / denominator;
        if (result > std::numeric_limits<int>::max()) throw std::runtime_error(QCoreApplication::translate("FppUi", "缩放结果超出范围").toStdString());
        return std::max(1LL, result);
    };
    auto filter = QStringLiteral("scale=%1:%2").arg(scaled(width)).arg(scaled(height));
    if (fit == "cover" && w && h) filter += QStringLiteral(",crop=%1:%2:(iw-ow)/2:(ih-oh)/2").arg(w).arg(h);
    return filter;
}
} // namespace

QString imageFilter(Type type, const Json& p, int width, int height) {
    const auto sample = [&](const char* mode, const char* key) {
        const bool range = type == Type::imageBrightness;
        if (p.at(mode) != (range ? "range" : "random")) return p.at(key).get<double>();
        const double lo = p.at(range ? "range_min" : "random_min").get<double>();
        const double hi = p.at(range ? "range_max" : "random_max").get<double>();
        return lo + QRandomGenerator::global()->generateDouble() * (hi - lo);
    };
    switch (type) {
    case Type::imageScale: {
        if (p.at("scale_mode") == "absolute") return absoluteScale(p, width, height);
        const auto factor = QString::number(sample("scale_mode", "scale_factor"), 'f', 6);
        return QStringLiteral("scale='max(2,trunc(iw*%1/2)*2)':'max(2,trunc(ih*%1/2)*2)'").arg(factor);
    }
    case Type::imageRotate: {
        const auto angle = sample("rotate_mode", "angle");
        if (angle == 90) return "transpose=1";
        if (angle == 180) return "transpose=1,transpose=1";
        if (angle == 270) return "transpose=2";
        if (angle == 0 || angle == 360) return "null";
        const auto radians = QString::number(angle * std::numbers::pi / 180., 'f', 9);
        return QStringLiteral("rotate=%1:ow=rotw(%1):oh=roth(%1):c=black@0").arg(radians);
    }
    case Type::imageBrightness:
        return "eq=brightness=" + QString::number(sample("brightness_mode", "brightness"), 'f', 4);
    case Type::imageNoise: {
        int strength = p.at("noise_strength").get<int>();
        if (p.at("noise_mode") == "random") {
            const int a = p.at("random_min").get<int>(), b = p.at("random_max").get<int>();
            strength = QRandomGenerator::global()->bounded(std::min(a,b), std::max(a,b) + 1);
        }
        return QStringLiteral("noise=alls=%1:allf=%2").arg(strength).arg(QString::fromStdString(p.at("noise_type").get<std::string>()));
    }
    case Type::imageSharpen:
        return QStringLiteral("unsharp=5:5:%1:5:5:0").arg(QString::number(sample("sharpen_mode", "sharpen_strength"), 'f', 3));
    case Type::imageDenoise: {
        const auto strength = QString::number(sample("denoise_mode", "denoise_strength"), 'g', 12);
        return p.at("denoise_method") == "nlmeans" ? "nlmeans=s=" + strength : QStringLiteral("hqdn3d=%1:%1").arg(strength);
    }
    case Type::imageChannelExtract: {
        const auto channel = QString::fromStdString(p.at("channel").get<std::string>());
        if (p.at("extract_method") == "isolate") return "format=rgba,extractplanes=" + channel;
        return QStringLiteral("colorchannelmixer=rr=%1:gg=%2:bb=%3").arg(int(channel == "r")).arg(int(channel == "g")).arg(int(channel == "b"));
    }
    default: throw std::runtime_error(QCoreApplication::translate("FppUi", "不支持的图片滤镜").toStdString());
    }
}
} // namespace ffmpegpp::app::task_detail
