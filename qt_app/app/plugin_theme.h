#pragma once
#include <QString>

class QWidget;
namespace ffmpegpp::app {
// Opens an explicit, read-only preview. Only Apply writes local preferences.
void showPluginThemes(QWidget* parent, const QString& pluginId = {});
}
