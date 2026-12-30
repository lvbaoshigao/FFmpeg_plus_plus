#pragma once

#include <QSslSocket>
#include <QString>

namespace ffmpegpp::app {
inline QString networkRuntimeSummary() {
    const bool supported = QSslSocket::supportsSsl();
    return QStringLiteral("TLS supported=%1 backend=%2 available=%3 build=%4 runtime=%5")
        .arg(supported ? QStringLiteral("true") : QStringLiteral("false"),
             QSslSocket::activeBackend(), QSslSocket::availableBackends().join(','),
             QSslSocket::sslLibraryBuildVersionString(), QSslSocket::sslLibraryVersionString());
}
inline QString missingTlsRuntimeMessage() {
    return QStringLiteral("TLS 后端不可用。安装包可能缺少 Qt TLS 插件或依赖库，请重新安装完整软件包。 / "
                          "No functional TLS backend is available. Check Qt TLS plugins and runtime dependencies.");
}
} // namespace ffmpegpp::app
