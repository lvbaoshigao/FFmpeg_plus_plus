#pragma once

#include <QByteArray>
#include <QHostAddress>
#include <QString>

class QWidget;

namespace ffmpegpp::app {
class EditorWorkspace;
class TaskQueue;

// Pure network policy shared with HTTP admission; tests never need a public bind.
namespace mcp_network {
[[nodiscard]] QString validateHost(const QString&, QHostAddress* address = nullptr);
[[nodiscard]] bool requiresAuthentication(const QHostAddress&) noexcept;
[[nodiscard]] QByteArray generateBearerToken();
[[nodiscard]] bool authorizeRequest(const QHostAddress& bound, const QHostAddress& peer,
                                    const QByteArray& expectedToken, const QByteArray& authorization = {},
                                    const QByteArray& tokenHeader = {});
}

namespace mcp_keys {
inline constexpr auto enabled = "mcp/enabled";
inline constexpr auto host = "mcp/host";
inline constexpr auto port = "mcp/port";
inline constexpr auto allowWrite = "mcp/allowWrite";
inline constexpr auto allowFsAccess = "mcp/allowFsAccess";
}

// The HTTP service is owned by the editor, independently of the settings panel.
// Nonloopback listeners require a random, memory-only Bearer token per listener.
// Startup respects the saved enable switch; an absent switch never opens a listener.
// File probes use signature-selected formats over a pipe-only subprocess, never
// the general backend. Disconnect, deadline, revocation and service teardown
// cancel workers; their slots remain held until subprocess exit is confirmed.
void initializeMcpSettings(EditorWorkspace*);
// Non-owning GUI-thread binding. nullptr unbinds; queue destruction revokes tools.
void bindMcpTaskQueue(EditorWorkspace*, TaskQueue*);
QWidget* createMcpSettingsPanel(EditorWorkspace*, QWidget* parent = nullptr);

} // namespace ffmpegpp::app
