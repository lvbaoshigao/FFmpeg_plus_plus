#pragma once

// QCOMPARE/QVERIFY print the compared values on failure, which requires an
// ostream-style operator for the type. Without one, Qt's own
// has_ostream_operator_v check falls back to probing nlohmann::json's
// generic conversion-operator overload resolution; on Windows that
// resolution can reach Qt's forward-declared (incomplete) tagMSG/MSG type,
// and Clang's __is_constructible builtin treats an incomplete type as a
// hard compile error there rather than a SFINAE failure. Declaring this
// overload up front gives QTest an exact match so it never has to probe.
//
// Lives outside model.hpp on purpose: model.hpp/ffmpegpp_model has no Qt
// dependency, and this operator needs <QDebug>. Include this header
// directly in any Qt test .cpp file that QCOMPARE()s a model::Json value.

#include "model.hpp"
#include <QDebug>
#include <QString>

namespace nlohmann {
inline QDebug operator<<(QDebug debug, const ffmpegpp::model::Json& json) {
    debug.noquote().nospace() << QString::fromStdString(json.dump());
    return debug;
}
}
