#include "wrapping_checkbox.h"
#include "general_settings.h"
#include "window_bar.h"
#include "extension_settings.h"
#include <QJsonObject>
#include <QJsonArray>
#include <QTimer>
#include "combo_row.h"

#include "editor_workspace.h"
#include "main_window.h"
#include "settings_search.h"
#include "workbench_pages.h"
#include "library_panel.hpp"

#include <QAction>
#include <QApplication>
#include <QCheckBox>
#include <QComboBox>
#include <QCryptographicHash>
#include <QDesktopServices>
#include <QDynamicPropertyChangeEvent>
#include <QEvent>
#include <QFrame>
#include <QFileDialog>
#include <QDir>
#include <QHash>
#include <QLabel>
#include <QLineEdit>
#include <QListWidget>
#include <QMessageBox>
#include <QMetaProperty>
#include <QPointer>
#include <QPushButton>
#include <QRegularExpression>
#include <QRecursiveMutex>
#include <QMutexLocker>
#include <QSettings>
#include <QShowEvent>
#include <QSignalBlocker>
#include <QStandardItemModel>
#include <QStringView>
#include <QTabWidget>
#include <QTranslator>
#include <QTextDocument>
#include <QLocale>
#include <QLibraryInfo>
#include <QDialogButtonBox>
#include <QAbstractButton>
#include <QUrl>
#include <QVBoxLayout>

#include <algorithm>
#include <array>
#include <utility>

namespace ffmpegpp::app {
namespace {
using namespace general_settings;

struct Translation { const char* zh; const char* en; };
// Only known UI labels are translated. User input, paths, and graph data are not.
constexpr auto dictionary = std::to_array<Translation>({
    {"插件安装位置", "Plugin installation folder"},
    {"插件设置", "Plugin settings"},
    {"复制完整文本", "Copy full text"},
    {"更改目录", "Change folder"},
    {"选择插件安装目录", "Choose plugin folder"},
    {"无法保存安装目录。", "Cannot save the installation folder."},
    {"更改目录不会搬移或删除现有插件，仅切换当前使用的安装目录。", "Changing folders switches the active installation folder without moving or deleting existing plugins."},
    {"收起侧边栏", "Collapse sidebar"},
    {"展开侧边栏", "Expand sidebar"},
    {"前往“关于 → 版本信息”检查更新。自动选择会在首选来源失败后尝试另一来源。", "Check for updates in About → Version information. Automatic selection tries another source if the preferred source fails."},
    {"无法连接更新源，请检查代理、DNS、TLS 证书和防火墙。调试日志包含网络错误码与请求耗时。", "Cannot connect to the update source. Check the proxy, DNS, TLS certificates and firewall. Debug logs include network error codes and request timing."},
    {"更新源返回 HTTP %1，可能为权限限制、代理拦截或接口限流。请查看调试日志。", "The update source returned HTTP %1. Check permissions, proxy filtering and rate limits in the debug logs."},
    {"代理服务器要求认证（HTTP 407），请检查系统代理设置。", "The proxy requires authentication (HTTP 407). Check the system proxy settings."},
    {"更新源返回 HTTP %1，请查看调试日志并核对软件源。", "The update source returned HTTP %1. Check the source and debug logs."},
    {"确定", "OK"}, {"保存", "Save"}, {"全部保存", "Save All"}, {"取消", "Cancel"}, {"关闭", "Close"},
    {"是", "Yes"}, {"否", "No"}, {"全部选是", "Yes to All"}, {"全部选否", "No to All"},
    {"中止", "Abort"}, {"重试", "Retry"}, {"忽略", "Ignore"}, {"放弃", "Discard"}, {"帮助", "Help"},
    {"恢复默认", "Restore Defaults"}, {"显示详情…", "Show Details..."}, {"隐藏详情…", "Hide Details..."},
    {"扩展与技能", "Extensions and skills"},
    {"软件源", "Repository"}, {"节点分类", "Category"}, {"快捷键作用页面", "Shortcut scope"},
    {"队列状态筛选", "Queue status"}, {"配置模板", "Template"}, {"可添加的处理步骤", "Available steps"},
    {"默认（1.2 秒）", "Default (1.2 seconds)"},
    {"明暗模式", "Color mode"}, {"画布背景", "Canvas background"}, {"画布与网格", "Canvas and grid"},
    {"画布显示", "Canvas display"}, {"网格样式", "Grid style"}, {"线网格", "Lines"}, {"点网格", "Dots"},
    {"网格样式无效，已使用线网格。", "Unknown grid style. Using lines."},
    {"请选择线网格或点网格。", "Choose lines or dots for the grid."},
    {"深灰", "Dark gray"}, {"黑色", "Black"}, {"亮色", "Light"},
    {"浅色", "Light"}, {"深色", "Dark"}, {"纯黑背景", "Pure black background"},
    {"莫奈取色", "Monet color source"}, {"系统强调色", "System accent"}, {"插件配色", "Plugin palette"},
    {"自定义双色", "Custom two-tone"}, {"选择主色", "Choose primary color"}, {"选择辅色", "Choose secondary color"},
    {"主色 · 按钮与焦点", "Primary color · Buttons and focus"},
    {"辅色 · 选中行与强调色", "Secondary color · Selected rows and accents"},
    // The Qt color dialog may be bundled without qtbase translations.
    {"基本颜色(&B)", "&Basic colors"}, {"自定义颜色(&C)", "&Custom colors"},
    {"从屏幕取色(&P)", "&Pick Screen Color"}, {"添加到自定义颜色(&A)", "&Add to Custom Colors"},
    {"色相(&E)", "Hu&e:"}, {"饱和度(&S)", "&Sat:"}, {"明度(&V)", "&Val:"},
    {"红(&R)", "&Red:"}, {"绿(&G)", "&Green:"}, {"蓝(&U)", "Bl&ue:"}, {"&HEX", "&HTML:"},
    {"按 Esc 取消", "Press ESC to cancel"},
    {"海蓝", "Ocean blue"}, {"青绿", "Jade"}, {"鸢紫", "Violet"}, {"琥珀", "Amber"},
    {"莫奈根据启动时的系统强调色或所选颜色为窗口、菜单和面板配色。画布背景可单独设置。", "Monet colors windows, menus and panels using the system accent at startup or a color you choose. Set the canvas background separately."},
    {"画布背景可单独设置，不影响窗口和节点的颜色。", "The canvas background is independent of window and node colors."},
    {"草稿保存间隔", "Draft save interval"},
    {"吸附网格", "Snap to grid"},
    {"正在验证所选 FFmpeg 和 ffprobe…", "Checking the selected FFmpeg and ffprobe…"},
    {"所选 FFmpeg 和 ffprobe 都必须是可执行文件。", "The selected FFmpeg and ffprobe files must both be executable."},
    {"已验证 FFmpeg / ffprobe %1。", "Verified FFmpeg / ffprobe %1."},
    {"工具路径已保存，正在应用…", "Tool paths saved. Applying…"},
    {"工具路径已保存并应用。", "Tool paths saved and applied."},
    {"余额查询需要 API Key。", "Enter an API key to check the balance."},
    {"余额查询超时，请重试。", "The balance request timed out. Try again."},
    {"余额查询失败，接口响应超过 2 MiB。", "Balance check failed. The response exceeds 2 MiB."},
    {"余额查询失败，请检查网络或稍后重试。", "Balance check failed. Check the connection or try again later."},
    {"余额查询失败，接口返回 HTTP %1。", "Balance check failed with HTTP %1."},
    {"余额查询失败，响应格式无效。", "Balance check failed. Invalid response format."},
    {"该供应商未提供余额查询接口，请在其控制台查看。", "This provider has no balance endpoint. Check its dashboard."},
    {"工具路径已保存；后端路径暂未应用：%1", "Tool paths saved. The backend could not apply them: %1"},
    {"无法保存运行环境设置，请检查配置目录权限。", "Could not save runtime settings. Check the configuration folder permissions."},
    {"媒体探测信息已更新，请重新打开媒体后再入队", "Media information has changed. Reopen the media before queueing."},
    {"容器源文件固定，请新建图文档或另存为独立文档后再更改", "Container sources are fixed. Create a graph or save a separate document before changing the source."},
    {"只读文档不能编辑", "Read-only documents cannot be edited."},
    {"素材源文件已变化，请撤销源节点更改或另存独立副本", "The media source changed. Undo the source edits or save a separate copy."},
    {"容器草稿无效或源文件顺序不匹配，已保留原草稿和当前图", "Invalid container draft or source order. The original draft and the current graph were kept."},
    {"拖动画布按键", "Canvas pan button"},
    {"源文件", "Source file"}, {"未知节点", "Unknown node"}, {"节点画布", "Node canvas"},
    {"逻辑", "Logic"}, {"媒体", "Media"}, {"左键", "Left button"}, {"右键", "Right button"},
    {"将节点拖到这里", "Drop nodes here"},
    {"从节点库拖入节点，连接端口组成处理流程。", "Drag nodes from the library and connect their ports."},
    {"%1选择和连接端口，%2拖动平移；滚轮缩放（30%–200%）。", "%1 to select and connect ports. %2 to pan. Scroll to zoom (30%–200%)."},
    {"滚轮缩放 · %1拖动平移", "Scroll to zoom · %1 to pan"},
    {"已验证 %1 个启用插件节点", "Verified plugin nodes: %1"},
    {"请选择已有的插件安装根目录。", "Select an existing plugin installation root."},
    {"插件已停用，缓存快照不提供编辑或连接资格", "Plugins disabled. Cached nodes cannot be edited or connected."},
    {"提供商配置已变更，请重新发送。", "The provider settings changed. Please send your message again."},
    {"画布快捷键", "Canvas shortcuts"}, {"鼠标操作", "Mouse controls"},
    {"节点与逻辑门", "Nodes and logic gates"}, {"节点偏好保存状态", "Node preferences status"},
    {"10 秒", "10 seconds"}, {"30 秒", "30 seconds"}, {"1 分钟", "1 minute"},
    {"2 分钟", "2 minutes"}, {"5 分钟", "5 minutes"},
    {"中键或 Shift 加选择键也可平移。滚轮以光标为中心缩放，右键单击打开菜单。", "Middle-drag or hold Shift while dragging with the selection button to pan. Scroll to zoom around the pointer. Right-click for the menu."},
    {"画布获得焦点时生效。录入组合键后点应用，清空可禁用。Esc 取消当前手势。", "These keys work when the canvas has focus. Enter a shortcut and choose Apply. Clear it to disable. Esc cancels a gesture."},
    {"应用", "Apply"},
    {"隐藏逻辑部分", "Hide logic"}, {"端口探测", "Inspect ports"},
    {"端口探测 · 将鼠标停在端口上查看类型或逻辑设计值", "Inspect ports · Hover over a port to see its type or design value"},
    {"数据输出 · %1", "Data out · %1"}, {"数据输入 · %1", "Data in · %1"},
    {"逻辑输入 · 未连接", "Logic input · Not connected"}, {"使能输入 · 默认启用", "Enable input · Enabled by default"},
    {"控制输出 · 设计值 %1", "Control output · Design value %1"}, {"控制输入 · 设计值 %1", "Control input · Design value %1"},
    {"键盘与画布操作", "Keyboard and canvas controls"},
    {"滚轮缩放。文本框获得焦点时，快捷键优先编辑文字。", "Scroll to zoom. Shortcuts edit text when a text box has focus."},
    {"右键平移 · 左键选择和连线", "Right-drag to pan · Left to select or connect"},
    {"左键平移 · 右键选择和连线", "Left-drag to pan · Right to select or connect"},
    {"偏好立即生效；节点位置和图文档内容保持独立。", "Preferences apply immediately without changing the graph or node positions."},
    {"启用自动保存时，在停止编辑达到所选间隔后保存本地恢复草稿；正式文件仍需手动保存。", "Autosave writes a local recovery draft after the selected delay. Save the document manually to keep it."},
    {"关闭后可自由拖动节点和逻辑块。多选拖动会保持节点间距。", "Turn off to drag nodes and blocks freely. Selected nodes keep their spacing when moved together."},
    {"设置已保存并立即生效", "Settings saved and applied"},
    {"尚未添加处理步骤", "No processing steps added"},
    {"此媒体方案无法读取，未使用其他媒体的方案代替", "The media plan could not be read. No other plan was substituted."},
    {"项目媒体已移除，当前图仍可另存为文档", "Media removed from the project. The graph can still be saved as a document."},
    {"诊断与维护", "Diagnostics and maintenance"},
    {"诊断与日志", "Diagnostics and logs"},
    {"记录本窗口的操作结果。日志会隐藏带有凭据、网络地址或原始载荷的消息；分享前请检查内容。", "Record actions from this window. Messages containing credentials, URLs or raw payloads are hidden. Review logs before sharing."},
    {"开启诊断信息", "Enable diagnostics"},
    {"在操作完成时记录结果与节点数量，便于排查问题。", "Record results and node counts when an operation finishes."},
    {"非常详细的日志", "Verbose logging"},
    {"汇总记录图结构变化和撤销历史数量，可能增加资源开销与日志体积，仅建议调试时开启。不会逐帧记录绘制或进度。", "Log graph changes and undo counts for debugging. This uses more resources and storage. Drawing and progress are never logged per frame."},
    {"保存日志到文件", "Save logs to disk"},
    {"日志保存目录", "Log directory"},
    {"留空使用应用数据目录中的 logs", "Leave blank to use the logs folder in app data"},
    {"选择目录…", "Choose folder…"},
    {"查看日志", "View logs"},
    {"节点使用频次", "Node usage"},
    {"统计节点库确认成功添加至画布的次数，按节点类型汇总，用于频次排序。", "Count successful additions to the canvas by node type to sort the library by frequency."},
    {"节点使用频次统计", "Node usage statistics"},
    {"仅清除使用次数，保留收藏、最近使用、项目和其它设置。", "Reset counts only. Favorites, recent items, projects and settings are kept."},
    {"重置使用次数…", "Reset usage counts…"},
    {"可再生成缓存", "Regenerable cache"},
    {"清理应用缓存目录内生成的缩略图、帧预览与波形图片。当前 Qt 页面尚未生成这类磁盘缓存，没有文件可清理时会显示 0。用户源文件、配置、草稿、字体、主题和壁纸均保留。", "Remove generated thumbnails, previews and waveforms. The Qt pages do not yet create these files, so the count may be zero. Sources, configurations, drafts and appearance assets are kept."},
    {"清理缓存…", "Clear cache…"},
    {"维护操作结果", "Maintenance result"},
    {"开启非常详细的日志？", "Enable verbose logging?"},
    {"额外的诊断记录可能增加资源开销和日志体积。仅在排查问题时开启；不会逐帧写入日志。", "Extra diagnostics can increase resource and disk use. Enable only for troubleshooting. Per-frame logs stay off."},
    {"开启", "Enable"},
    {"选择日志保存目录", "Choose log directory"},
    {"当前文件：%1\n最多 4 MiB，保留一份轮转备份；关闭保存后不再写入。", "Current file: %1\nLimit: 4 MiB plus one backup. Turn off saving to stop writing."},
    {"已记录 %1 种节点，共 %2 次使用", "%1 node types used %2 times"},
    {"重置节点使用频次？", "Reset node usage counts?"},
    {"清除本机记录的全部节点使用次数，之后重新累计。收藏、最近使用、项目与其它设置保持不变。此操作无法撤销。", "Reset all local counts and start counting again. Favorites, recent items, projects and settings are kept. This cannot be undone."},
    {"重置", "Reset"},
    {"节点使用次数已重置", "Node usage reset"},
    {"无法保存重置结果，请检查配置目录权限；当前计数已保留。", "Could not save the reset. Check folder permissions. Existing counts are kept."},
    {"清理可再生成缓存？", "Clear regenerable cache?"},
    {"仅删除应用缓存目录内已识别的缩略图、帧预览与波形图片。仍被已打开文档引用的文件、未知文件和符号链接均保留。\n源文件、配置、草稿、主题、字体与壁纸不参与清理。", "Remove only generated thumbnails, previews and waveforms. Files in use, unknown files and symbolic links stay in place.\nSources, configurations, drafts and appearance assets are kept."},
    {"清理", "Clear"},
    {"正在检查并清理缓存…", "Checking and clearing cache…"},
    {"已清理 %1 个文件，释放 %2；保留 %3 项，拒绝 %4 个符号链接。", "Removed %1 files, freed %2, kept %3 entries and skipped %4 symbolic links."},
    {" 部分操作未完成，请稍后重试。", " Some operations failed. Try again later."},
    {"本窗口最近 1000 条日志，文本上限约 512 KiB。清空只影响当前查看记录，已保存的日志文件保留。", "Up to 1,000 entries or 512 KiB from this window. Clearing leaves saved log files intact."},
    {"当前窗口日志", "Window log"},
    {"清空当前日志…", "Clear window log…"},
    {"清空当前日志？", "Clear window log?"},
    {"清空本窗口当前查看的日志。已保存到磁盘的日志文件仍会保留。", "Clear this window's entries. Saved files remain on disk."},
    {"清空", "Clear entries"},
    {"日志目录必须是绝对路径且不能经过符号链接。设置未更改。", "Use an absolute directory without symbolic links. Settings are unchanged."},
    {"无法保存诊断偏好，请检查配置目录权限。", "Cannot save diagnostics. Check the settings folder permissions."},
    {"无法写入日志：目录不可用或包含符号链接。内存日志仍可查看。", "The folder is unavailable or contains symbolic links. In-memory logs remain available."},
    {"版本信息", "Version information"}, {"检查更新", "Check for updates"},
    {"搜索文件、设置和插件", "Search files, settings and plugins"},
    {"搜索任务、节点配置、日志和设置", "Search tasks, graphs, logs and settings"},
    {"早上好", "Good morning"}, {"中午好", "Good afternoon"}, {"晚上好", "Good evening"},
    {"做些什么？", "What shall we do?"}, {"开始新的创作？", "Start something new?"},
    {"管理插件、主题和语言包", "Manage plugins, themes and language packs"},
    {"开发构建（未设置发行版本）", "Development build (no release version)"},
    {"FFmpeg++ Qt 桌面版 · %1\nQt %2 · %3 / %4", "FFmpeg++ Qt desktop · %1\nQt %2 · %3 / %4"},
    {"无法打开浏览器，请复制下方链接后重试。", "Cannot open the browser. Copy the link below and try again."},
    {"上游发行信息", "Upstream release"},
    {"上游 Flutter 发行版本：%1 · %2", "Flutter release: %1 · %2"},
    {"蓝奏云", "Lanzou"},
    {"当前运行的是 Qt 桌面迁移版。此发行源发布的是 Flutter 版，版本号不能用来判定 Qt 是否为最新。以下包仅匹配操作系统和架构，可能替换现有安装；请自行决定是否下载。", "This is the Qt desktop port. Flutter versions cannot determine whether Qt is up to date. Downloads match only the OS and architecture and may replace an existing installation."},
    {"此版本更新日志", "Release notes"},
    {"未获取到此版本的更新日志，可查看发行页面。", "Release notes unavailable. See the release page."},
    {"此版本未提供更新日志。", "No release notes provided."},
    {"蓝奏云提取密码：%1", "Lanzou download code: %1"},
    {"匹配平台的下载链接", "Downloads for this platform"},
    {"打开所选下载链接", "Open selected download link"},
    {"此发行版本没有当前平台和架构的匹配下载包，请在发行页面核对。", "No download matches this platform and architecture. Check the release page."},
    {"查看此版本发行页面", "View release page"},
    {"版本与更新", "Version and updates"},
    {"查看上游 Flutter 版的发行信息和下载链接。Qt 迁移版使用独立构建；本页不会下载或运行安装程序。", "View upstream Flutter releases and links. Qt builds are separate. This page never downloads or runs an installer."},
    {"检查更新来源", "Release source"},
    {"自动选择", "Automatic"},
    {"自动模式按语言优先选择来源，失败时尝试另一来源。指定来源保持不变；蓝奏云仅显示匹配版本的 GitHub 更新日志。", "Automatic mode uses the preferred source for your language and falls back on failure. A selected source stays fixed. Lanzou shows matching GitHub release notes only."},
    {"接收 Beta 更新", "Include beta releases"},
    {"同时检查正式版和预发布版，适用于 GitHub 与蓝奏云。", "Check stable and prerelease versions from GitHub and Lanzou."},
    {"启动后自动检查", "Check at startup"},
    {"默认关闭。开启后在主窗口显示后联网检查，发现未提示过的新上游版本时展示下载选择。", "Off by default. When enabled, check online after startup and show download choices for new upstream releases."},
    {"手动检查发行信息", "Check releases now"},
    {"取消检查", "Cancel check"},
    {"尚未检查发行信息。", "No release check yet."},
    {"更新检查状态", "Release check status"},
    {"正在获取发行信息…", "Checking releases…"},
    {"此更新源暂无符合订阅设置的发行版本。", "No matching releases on this source."},
    {"已获取上游 Flutter 发行版本：%1。Qt 构建版本不能与其直接比较。", "Found upstream Flutter release %1. Qt build versions cannot be compared directly."},
    {"无法保存更新设置，请检查配置目录权限。原设置已保留。", "Could not save update settings. Check folder permissions. Previous preferences are kept."},
    {"订阅设置已保存，下次检查使用此设置。", "Subscription saved. The next check will use these choices."},
    {"已取消检查。", "Check cancelled."},
    {"检查超时，请稍后重试或更换更新源。", "The check timed out. Retry later or change sources."},
    {"无法连接更新源，请检查网络后重试。", "Cannot reach the release source. Check your network and retry."},
    {"更新源返回 HTTP %1，请稍后重试。", "The release source returned HTTP %1. Try again later."},
    {"发行数据超过大小限制，已停止读取。", "The release data exceeded the size limit."},
    {"无法解析发行信息，请稍后重试。", "Could not parse release information. Try again later."},
    {"发行列表的分页地址无效，已停止检查。", "The next page URL is invalid. Checking stopped."},
    {"发行列表超过分页限制，未选择不完整的结果。", "The release list exceeded the page limit. Partial results were discarded."},
    {"此更新源未提供当前平台和架构的下载包。", "This source has no download for the current platform and architecture."},
    {"此更新源暂无符合订阅设置的正式版。", "No stable release matches your subscription."},
    {"MCP 服务", "MCP service"},
    {"允许外部 AI 客户端通过 HTTP JSON-RPC 访问当前节点图与已绑定队列。默认仅本机；非回环地址强制使用随机访问令牌，服务随编辑器关闭。", "External AI clients can access the graph and linked queue via HTTP JSON-RPC. Local by default. Other addresses require a random access token. Closing the editor stops the service."},
    {"无需启用 MCP，也可在节点编辑器中手动编辑流程并通过队列运行任务。", "You can edit flows manually in the node editor and run them in the queue with MCP off."},
    {"启用 MCP 服务（应用后监听）", "Enable MCP service after applying"},
    {"连接", "Connection"},
    {"监听地址", "Listen address"},
    {"MCP 监听地址", "MCP listen address"},
    {"端口", "Port"},
    {"MCP 端口", "MCP port"},
    {"支持 localhost、IPv4 和 IPv6（例如 127.0.0.1、::1、局域网地址或 0.0.0.0）。非回环监听必须使用下方访问令牌。编辑不会立即重启，点击应用后实际绑定。", "Enter localhost, IPv4 or IPv6. Non-loopback addresses require the token below. Apply changes to start listening on the new address."},
    {"应用连接设置", "Apply connection settings"},
    {"还原连接草稿", "Revert connection draft"},
    {"MCP 访问令牌", "MCP access token"},
    {"访问令牌", "Access token"},
    {"显示访问令牌", "Show access token"},
    {"非回环客户端使用 Authorization: Bearer。令牌仅保留在内存，每次重新监听都会更换。停止后失效；不会写入配置、日志或连接地址。", "Non-loopback clients use Authorization: Bearer. The token stays in memory, changes when the listener restarts and expires on stop. It is excluded from settings, logs and URLs."},
    {"MCP 独立权限", "MCP permissions"},
    {"允许写入节点图、保存文档和取消队列任务", "Allow graph edits, saves and task cancellation"},
    {"允许文件系统访问（元数据、日志与资源）", "Allow file access for metadata, logs and resources"},
    {"权限切换立即生效。文件工具仅访问临时目录、配置的输出目录、导入缓存和当前文档/源文件所在目录；不会读取任意文件内容。", "Permissions apply immediately. File tools are limited to temporary and output folders, the import cache, and the current document and source folders. Arbitrary file reads are unavailable."},
    {"此 Qt 版本实际支持", "Supported in this Qt build"},
    {"可用操作", "Available operations"},
    {"提供 initialize、ping、tools/list、tools/call、当前节点图资源，以及绑定真实队列后的任务查询、取消和 tasks://all 资源。日志为本次编辑器会话捕获的最近 30 条编辑器/队列消息。插件仅可修改当前启用目录声明的参数值。尚未提供任务提交、聊天工具或 SSE。保存新文档请先在编辑器中选择路径。", "Supports initialize, ping, tools/list, tools/call and graph resources. A linked queue adds task queries, cancellation and tasks://all. Logs include up to 30 editor and queue messages. Plugin changes are limited to declared parameters in the enabled catalog. Task submission, chat tools and SSE are unavailable. Choose a path in the editor before saving new documents."},
    {"尚未应用。确认地址和端口后点击“应用连接设置”。", "Check the address and port, then apply connection settings to start listening."},
    {"编辑器已关闭，MCP 服务已停止。", "The editor closed and MCP stopped."},
    {"正在监听 · 必须通过访问令牌认证", "Listening · Access token required"},
    {"正在监听 · 仅本机", "Listening · Local only"},
    {"已停止 · 当前没有监听端口", "Stopped · No listening port"},
    {"无法保存 MCP 设置，请检查配置目录权限并重新应用。当前会话中的设置仍然生效。", "MCP settings could not be saved. Check folder permissions and apply again. Changes remain active for this session."},
    {"端口必须是 1 到 65535 的整数。", "Enter an integer port from 1 to 65535."},
    {"监听地址无效。请输入 localhost、有效 IPv4 或 IPv6 地址。", "Enter localhost or a valid IPv4 or IPv6 address."},
    {"监听地址必须是本机单播或通配地址。", "Use a local unicast or wildcard address."},
    {"AI 聊天行为", "AI chat behavior"},
    {"发送消息才会连接提供商。权限实时生效；技能、提示词、自动批准和白名单都不能授予写入权限。", "The provider is contacted when you send. Skills, prompts, auto-approval and exemptions cannot grant write access."},
    {"权限与批准", "Permissions and approval"},
    {"启用 AI 助手", "Enable AI assistant"},
    {"允许读取图", "Allow graph reads"},
    {"允许修改图", "Allow graph edits"},
    {"允许自动执行工具", "Allow automatic tool execution"},
    {"允许 AI 提问", "Allow AI questions"},
    {"每次询问", "Ask every time"},
    {"自动批准", "Approve automatically"},
    {"批准模式", "Approval mode"},
    {"重新生成图", "Replace graph"},
    {"按 ID 合并图", "Merge by ID"},
    {"图应用方式", "Apply graph changes"},
    {"自动批准需要同时启用自动执行。读取与写入各自需要权限。每次询问模式下，以下已授权操作可以免于重复确认。", "Automatic approval also requires automatic execution. Read and write permissions are separate. In ask mode, exempt the following authorized actions from repeated confirmation."},
    {"读取完整图", "Read entire graph"},
    {"读取节点", "Read nodes"},
    {"读取连线", "Read connections"},
    {"读取节点类型", "Read node types"},
    {"读取图统计", "Read graph statistics"},
    {"撤销与重做", "Undo and redo"},
    {"错误检查", "Check errors"},
    {"清空图", "Clear graph"},
    {"其余图工具与提问", "Other graph tools and questions"},
    {"显示与提示词", "Display and prompts"},
    {"显示思考内容", "Show reasoning"},
    {"自动生成会话标题", "Generate conversation titles"},
    {"首轮回复完成后，同一次发送可额外请求一次标题。关闭对话或停止会取消该请求。", "After the first reply, a separate request can generate the title. Close or stop the conversation to cancel it."},
    {"标题提示词", "Title prompt"},
    {"系统提示词", "System prompt"},
    {"各提示词最多 32 KiB。上下文与输出预算跟随模型详细设置；历史仅按完整回合裁剪。每次发送只读取启用技能作为内容，不增加工具权限。", "Prompts are limited to 32 KiB each. Model settings determine token limits. History is trimmed by complete turns. Enabled skills add content without granting permissions."},
    {"应用 AI 行为设置", "Apply AI behavior"},
    {"提示词超过 32 KiB，未保存。", "Prompt exceeds 32 KiB. Changes were not saved."},
    {"设置写入失败，请检查配置目录。", "Cannot save settings. Check your configuration folder."},
    {"AI 行为已应用。", "AI behavior applied."},
    {"请在设置中选择可用的 AI 提供商和模型，或在节点编辑器中手动配置流程。", "Choose an AI provider and model in Settings or edit your flow manually in the node editor."},
    {"连接失败，请检查网络、代理或 TLS。可在节点编辑器中手动配置流程。", "Connection failed. Check the network, proxy or TLS. You can edit the flow manually."},
    {"提供商返回 HTTP %1，请核对配置或在节点编辑器中手动配置流程。", "The provider returned HTTP %1. Check settings or edit the flow manually."},
    {"正在准备提供商与凭据…", "Preparing provider and credentials…"},
    {"当前提供商：%1", "Current provider: %1"},
    {"草稿模型：%1；提供商默认：上下文 %2、最大输出 %3、温度 %4。单模型可覆写参数；连接测试仅 GET 模型接口。", "Draft model: %1. Provider defaults: context %2, output %3, temperature %4. Models can override these. Tests only query the models endpoint."},
    {"配置已保存。启用与当前选择已在本机保存；未发送网络请求。", "Configuration and selection saved locally. No network request was sent."},
    {"已保存当前提供商选择；聊天与 AI 图编辑下次请求使用此配置。", "Selection saved. Chat and graph edits use this provider on the next request."},
    {"提供商及其本机凭据已删除。", "Provider and local credentials removed."},
    {"请输入有效的 HTTP(S) API 地址，不能包含用户名、密码、空白或片段；端口须为 1–65535。", "Enter an HTTP(S) address without credentials, spaces or fragments. Ports must be 1–65535."},
    {"API 地址不能包含凭据查询参数；请使用 API Key 或自定义请求头。", "Remove credentials from the API URL. Use the API key or a custom header."},
    {"提供商名称不能为空。", "Enter a provider name."},
    {"请输入模型 ID，或先获取模型列表；模型 ID 不能包含空白或控制字符。", "Enter a model ID or fetch models first. IDs cannot contain spaces or control characters."},
    {"等待超时须为 1–300 秒的整数。", "Enter a whole number of seconds from 1 to 300."},
    {"上下文和最大输出须为正整数，且最大输出须小于上下文窗口。", "Enter positive whole numbers. Maximum output must be below the context window."},
    {"温度须为 0–2 之间的数值。", "Temperature must be between 0 and 2."},
    {"连接失败，请检查网络、代理或 TLS 证书。可手动输入模型 ID，原有列表未改变。", "Connection failed. Check the network, proxy or TLS. Enter a model ID manually. Your list is unchanged."},
    {"模型接口返回 HTTP %1；请检查地址、凭据或服务状态。可手动输入模型 ID，原有列表未改变。", "Models returned HTTP %1. Check the URL, credentials or service. Type a model ID manually. Your list is unchanged."},
    {"模型接口可达 · HTTP %1 · %2 ms；这不代表聊天或工具能力已验证。", "Models endpoint reached · HTTP %1 · %2 ms. Chat and tools remain unverified."},
    {"模型接口响应未完整接收；请重试。原有列表未改变。", "Incomplete response. Retry or enter the model ID manually. Your list is unchanged."},
    {"模型响应格式无效：需要包含 data 列表的 JSON。可手动输入模型 ID，原有列表未改变。", "Expected a JSON data array. Type a model ID manually. Your list is unchanged."},
    {"未返回模型，可手动输入模型 ID；原有列表未改变。", "No models returned. Type an ID manually. Your list is unchanged."},
    {"请求已取消；原有配置和模型列表未改变。", "Request cancelled. Settings and models are unchanged."},
    {"系统凭据保存失败；请检查凭据库是否可用并已解锁。", "Cannot save credentials. Check that the system store is available and unlocked."},
    {"选择来源后手动读取索引，或从本地导入插件包。安装和启用均不代表宿主已执行插件。", "Load a source index or import a local package. Installation and activation do not verify host execution."},
    {"正在读取所选源索引…", "Loading the selected source index…"},
    {"插件安装目录", "Plugin directory"},
    {"回退上一版本…", "Roll back version…"},
    {"插件设置与节点…", "Settings and nodes…"},
    {"不能删除默认源。", "The default source cannot be removed."},
    {"下次添加源时将再次显示警告。", "The warning will appear when you next add a source."},
    {"请先读取索引并选择插件。", "Load an index and select a plugin first."},
    {"安装插件", "Install plugin"},
    {"无法保存安装目录。", "Could not save the installation folder."},
    {"无额外权限", "No extra permissions"},
    {"导入插件", "Import plugin"},
    {"已安装 %1，默认禁用。", "Installed %1. Disabled by default."},
    {"启用插件", "Enable plugin"},
    {"删除插件", "Delete plugin"},
    {"当前目录没有已安装插件，可从本地导入插件包。", "No installed plugins here. Import a local package to start."},
    {"已刷新安装目录。启用状态来自本机注册表，宿主执行能力需另行验证。", "Directory refreshed. Status reflects local registration. Host execution requires separate verification."},
    {"回退插件", "Roll back plugin"},
    {"已导入 %1 项技能，新项默认禁用。", "Imported %1 skills. New skills are disabled by default."},
    {"启用 AI 技能", "Enable AI skill"},
    {"删除技能", "Delete skill"},
    {"删除 %1？", "Delete %1?"},
    {"市场偏好未读取或未选择仓库源。", "Load marketplace settings and select a source."},
    {"请选择已安装插件。", "Select an installed plugin."},
    {"请选择技能。", "Select a skill."},
    {"通用偏好", "General preferences"},
    {"语言", "Language"},
    {"应用语言", "Application language"},
    {"界面语言", "Interface language"},
    {"插件语言", "Plugin language"},
    {"跟随应用语言", "Follow application language"},
    {"语言切换立即应用于已支持的界面文字。", "Language changes immediately update supported interface text."},
    {"插件语言独立于界面语言；跟随应用时使用当前应用语言。", "Plugin language is independent of the interface; follow uses the current application language."},
    {"行为", "Behavior"},
    {"实验性插件", "Experimental plugins"},
    {"启用插件系统", "Enable plugins"},
    {"启用后显示插件入口。停用时移除插件目录与插件节点入口；已有图文档保持不变。", "Show plugin navigation when enabled. Disabling removes the plugin catalog and node entries; existing graph documents are retained."},
    {"关闭预加载", "Disable preload"},
    {"始终按需创建辅助页面。开启后，仅保留最近访问的 1 个辅助页面，关闭时最多保留 2 个。返回未保留的页面时会重新创建；编辑器始终保留。", "Auxiliary pages are created on demand. Keep only 1 recently visited auxiliary page when enabled, or up to 2 otherwise. Evicted pages rebuild when revisited; the editor is always retained."},
    {"关于与常用链接", "About and useful links"},
    {"FFmpeg++ · Qt 桌面界面", "FFmpeg++ · Qt desktop interface"},
    {"在系统浏览器中打开项目与发布信息。", "Open project and release information in the system browser."},
    {"开源地址", "Source repository"},
    {"版本发布", "Releases"},
    {"博客", "Blog"},
    {"设置已保存", "Settings saved"},
    {"无法保存设置，请检查配置目录权限。当前会话中的更改仍然生效。", "Could not save settings. Check configuration directory permissions. Changes still apply in this session."},
    {"无法打开链接，请使用浏览器访问：%1", "Could not open the link. Visit this address in your browser: %1"},
    {"设置保存状态", "Settings save status"},
    {"工作区", "Workspace"},
    {"节点编辑器已移至独立窗口，可在窗口顶部创建多个编辑页。", "The node editor opens in a separate window. Use tabs to edit multiple documents."},
    {"打开节点编辑器窗口", "Open node editor"},
    {"节点编辑器 — %1%2", "Node editor — %1%2"},
    {"未保存", "Unsaved"},
    {"未保存更改 *", "Unsaved changes *"},
    {"正在处理文件…", "Processing file…"},
    {"媒体项目", "Media projects"},
    {"切换编辑模式", "Switch editing mode"},
    {"加入队列", "Add to queue"},
    {"加入任务队列", "Add to task queue"},
    {"新建标签", "New tab"},
    {"关闭标签", "Close tab"},
    {"关闭其他标签", "Close other tabs"},
    {"关闭右侧标签", "Close tabs to the right"},
    {"打开", "Open"},
    {"另存为", "Save as"},
    {"导入 FPPX", "Import FPPX"},
    {"导出 FPPX", "Export FPPX"},
    {"隐藏编辑器窗口", "Hide editor window"},
    {"显示属性面板", "Show properties"},
    {"显示节点库", "Show node library"},
    {"显示 AI 助手", "Show AI assistant"},
    {"编辑属性", "Edit properties"},
    {"从选区创建逻辑块", "Create logic block from selection"},
    {"在此处粘贴", "Paste here"},
    {"编辑逻辑块", "Edit logic block"},
    {"折叠 / 展开逻辑块", "Collapse / expand logic block"},
    {"删除块框（保留成员）", "Remove block and keep its members"},
    {"删除连接", "Delete connection"},
    {"静态设计探测（非执行状态）", "Inspect design values (without running)"},
    {"整图任务校验 — 执行计划", "Graph validation — Execution plan"},
    {"执行计划校验通过：%1 个节点（尚未执行）", "Execution plan valid for %1 nodes (not run)"},
    {"执行计划校验未通过：%1 项错误", "Execution plan validation failed with %1 errors"},
    {"本次检查执行计划的节点、连线、逻辑块和部分参数；未知的上游时长、尺寸和运行环境需另行核对。未运行 FFmpeg，也未生成媒体产物。", "Checks nodes, connections, logic blocks and selected parameters. Verify unknown input duration, dimensions and runtime separately. FFmpeg did not run and no media was created."},
    {"导航(&N)", "&Navigate"},
    {"对齐与布局", "Alignment and layout"},
    {"左对齐", "Align left"},
    {"右对齐", "Align right"},
    {"水平居中", "Center horizontally"},
    {"顶对齐", "Align top"},
    {"底对齐", "Align bottom"},
    {"垂直居中", "Center vertically"},
    {"水平分布", "Distribute horizontally"},
    {"垂直分布", "Distribute vertically"},
    {"自动布局", "Auto layout"},
    {"新建媒体容器", "New media container"},
    {"选择容器源文件（按编号顺序）", "Select container inputs in order"},
    {"新建", "New"}, {"打开...", "Open..."}, {"保存", "Save"},
    {"另存为...", "Save as..."}, {"导入 FPPX...", "Import FPPX..."},
    {"导出 FPPX...", "Export FPPX..."}, {"退出", "Exit"},
    {"撤销", "Undo"}, {"重做", "Redo"}, {"删除", "Delete"},
    {"全选", "Select all"}, {"复制", "Copy"}, {"粘贴", "Paste"},
    {"文件(&F)", "File(&F)"}, {"编辑(&E)", "Edit(&E)"},
    {"视图(&V)", "View(&V)"}, {"帮助(&H)", "Help(&H)"},
    {"最小化", "Minimize"}, {"最大化", "Maximize"}, {"还原", "Restore"}, {"返回", "Back"},
    {"集中查看前端、后端、插件与队列日志，可按来源和级别筛选并导出。敏感信息会自动隐藏。", "View frontend, backend, plugin and queue logs. Filter by source and level, then export. Sensitive information is hidden."},
    {"全部来源", "All sources"}, {"前端", "Frontend"}, {"后端", "Backend"}, {"来源", "Source"},
    {"全部级别", "All levels"}, {"级别", "Level"}, {"信息", "Info"}, {"调试", "Debug"},
    {"日志来源", "Log source"}, {"日志级别", "Log level"}, {"导出当前日志…", "Export visible logs…"},
    {"无法导出日志，请检查目标目录权限。", "Cannot export logs. Check the target directory permissions."},
    {"实验性功能", "Experimental features"},
    {"关闭后隐藏插件入口和 /plugin 命令，已安装插件会保留。", "Disabling hides plugin entries and /plugin commands. Installed plugins are kept."},
    {"插件(&P)", "Plugins(&P)"}, {"插件", "Plugins"}, {"插件管理", "Plugin manager"},
    {"绑定源文件", "Bind source file"},
    {"绑定任务源文件", "Bind task source file"}, {"校验流程", "Validate flow"},
    {"检查执行计划的节点、连线和参数（不执行媒体处理）", "Check the execution plan nodes, connections, and parameters (without processing media)"},
    {"适应画布", "Fit canvas"}, {"重置缩放", "Reset zoom"},
    {"定位源节点", "Go to source node"},
    {"截取片段", "Extract clip"},
    {"输入秒数或时:分:秒.毫秒", "Enter seconds or hh:mm:ss.sss"},
    {"没有源文件节点", "No source nodes"},
    {"显示网格", "Show grid"}, {"显示小地图", "Show minimap"},
    {"全屏", "Full screen"}, {"快捷键", "Keyboard shortcuts"},
    {"关于 FFmpeg++", "About FFmpeg++"}, {"编辑工具栏", "Editor toolbar"},
    {"缩小画布", "Zoom out"}, {"放大画布", "Zoom in"},
    {"主导航", "Main navigation"}, {"项目", "Project"}, {"队列", "Queue"},
    {"配置库", "Configurations"}, {"设置", "Settings"},
    {"桌面节点工作台", "Desktop node workbench"},
    {"收起导航", "Collapse navigation"}, {"展开导航", "Expand navigation"},
    {"节点编辑器", "Node editor"}, {"属性", "Properties"}, {"节点库", "Node library"},
    {"选择节点开始编辑", "Select a node to start editing"},
    {"在画布中选择一个或多个节点，便可调整参数和节点外观。", "Select one or more nodes on the canvas to edit their parameters and appearance."},
    {"仅显示共同属性；修改会应用到所有选中节点。", "Shared properties apply to all selected nodes."},
    {"修改即时保存到当前图", "Changes apply to the current graph immediately."},
    {"更改即时保存", "Changes apply immediately"}, {"未知类型", "Unknown type"},
    {"就绪", "Ready"}, {"未命名图文档", "Untitled graph document"},
    {"未命名流程", "Untitled flow"}, {"查看完整结果", "View full result"},
    {"完整操作结果", "Full operation result"},
    {"双击节点库添加节点 · 拖动端口连接 · 右键平移 · 滚轮缩放", "Double-click the node library to add · Drag ports to connect · Right-drag to pan · Scroll to zoom"},
    {"%1 个节点  /  %2 条连线", "%1 nodes  /  %2 connections"},
    {"媒体项目与最近打开的处理流程。", "Media projects and recently opened flows."},
    {"此版本支持流程编辑与校验，暂不提交媒体处理任务。", "This version supports flow editing and validation. Submitting media processing tasks is not available yet."},
    {"先准备好你的处理流程", "Prepare your processing flow"}, {"从本地开始", "Start locally"},
    {"在节点编辑器中绑定源文件、连接节点并校验，保存后可从配置库继续。", "Bind a source, connect nodes, and validate in the node editor. Save to continue from Configurations."},
    {"创建或打开流程，再从节点库中选择需要的处理步骤。", "Create or open a flow, then select processing steps from the node library."},
    {"继续编辑流程", "Continue editing"},
    {"通过插件菜单选择安装目录并校验，已启用的插件节点会出现在节点库。", "Choose and validate an installation directory from the Plugins menu. Enabled plugin nodes appear in the node library."},
    {"启用并校验已有安装目录…", "Enable and validate installed directory…"},
    {"选择已有插件安装根", "Select plugin installation root"},
    {"刷新当前启用目录", "Refresh enabled directory"}, {"停用插件", "Disable plugins"},
    {"恢复上次自动草稿", "Restore last autosaved draft"},
    {"Qt 6 桌面节点编辑器\n创建处理流程，配置媒体参数，保存或交换 FPPX 方案。", "Qt 6 desktop node editor\nCreate processing flows, configure media parameters, and save or exchange FPPX plans."},
    {"调整编辑器显示、动态效果与本地草稿。偏好会保存在当前设备。", "Adjust editor display, motion, and local drafts. Preferences are saved on this device."},
    {"编辑器", "Editor"}, {"界面", "Interface"}, {"本地草稿", "Local drafts"},
    {"节点库排列", "Node library layout"}, {"传统排列", "Traditional"}, {"列表", "List"},
    {"逻辑门符号标准", "Logic gate symbols"}, {"节点交互与快捷键", "Node interaction and shortcuts"},
    {"编辑停止后按设置的间隔写入恢复草稿。正式 JSON 文件仍需手动保存；关闭此项不会删除已有草稿。", "Write a recovery draft after editing stops for the configured interval. Save the JSON document manually; disabling this keeps existing drafts."},
    {"显示偏好立即生效，不改动图文档内容。", "Display preferences apply immediately and preserve graph document content."},
    {"隐藏网格不会改变吸附设置。", "Hiding the grid leaves snapping unchanged."},
    {"在画布角落查看整体结构与当前位置。", "View the overall structure and current position in the canvas corner."},
    {"减少动态效果", "Reduce motion"},
    {"使用即时切换，减少导航等界面的过渡动画。", "Use instant transitions and reduce navigation animation."},
    {"自动保存恢复草稿", "Autosave recovery drafts"},
    {"编辑停止约 1.2 秒后写入恢复草稿。正式 JSON 文件仍需手动保存；关闭此项不会删除已有草稿。", "Write a recovery draft about 1.2 seconds after editing stops. Save the JSON document manually; disabling this keeps existing drafts."},
    {"环境与存储", "Environment and storage"}, {"后端库路径", "Backend library path"},
    {"应用数据目录", "Application data directory"}, {"打开数据目录", "Open data directory"},
    {"未找到后端库路径", "Backend library path not found"},
    {"当前没有可用的编辑器", "No editor is currently available"},
    {"设置保存失败，请检查配置目录权限", "Could not save settings. Check configuration directory permissions"},
    {"无法打开数据目录", "Could not open data directory"},
    {"无法创建目录，请检查访问权限。\n%1", "Could not create the directory. Check access permissions.\n%1"},
    {"系统文件管理器未能打开此目录。\n%1", "The system file manager could not open this directory.\n%1"},
    {"管理处理环境、编辑器、AI 服务与本机偏好。设置会保存在当前设备。", "Manage processing tools, the editor, AI services, and local preferences. Settings are saved on this device."},
    {"搜索设置名称、关键词或英文名称…", "Search setting names, keywords, or English names…"},
    {"设置分区", "Settings category"}, {"全部设置", "All settings"},
    {"处理环境", "Processing tools"}, {"AI 与 MCP", "AI and MCP"},
    {"存储与诊断", "Storage and diagnostics"}, {"版本更新", "Updates"},
    {"没有匹配的设置，试试其他关键词。", "No matching settings. Try another search term."},
    {"本次设置已在当前窗口生效，但无法写入偏好文件；请检查配置目录权限。", "Settings apply in this window but could not be saved. Check configuration directory permissions."},
    {"双击节点库添加节点 · 拖动端口连接 · 左键平移 · 滚轮缩放", "Double-click the node library to add · Drag ports to connect · Left-drag to pan · Scroll to zoom"},
    {"搜索设置", "Search settings"}, {"搜索设置…", "Search settings…"},
    {"搜索设置...", "Search settings..."}, {"搜索偏好设置", "Search preferences"},
    {"搜索设置（支持中英文）", "Search settings (Chinese or English)"},
    {"未找到匹配的设置", "No matching preferences"}, {"没有匹配的设置", "No matching settings"},
    {"尝试其他关键词。", "Try another search term."},
    {"通用", "General"}, {"外观", "Appearance"}, {"高级", "Advanced"},
    {"快速模式", "Quick mode"}, {"编辑模式", "Editing mode"}, {"节点模式", "Node mode"},
    {"关于", "About"}, {"所有设置", "All preferences"},
    {"最近打开", "Recently opened"}, {"打开图文档", "Open graph document"},
    {"导入 FPPX", "Import FPPX"}, {"恢复上次草稿", "Restore last draft"},
    {"文档路径", "Document path"}, {"文件已移动或删除", "File moved or deleted"},
    {"当前无法读取，请检查文件权限", "Cannot read this file. Check permissions"},
    {"打开", "Open"}, {"关闭", "Close"}, {"取消", "Cancel"},
    {"确认", "Confirm"}, {"确定", "OK"},
    {"添加视频、音频或图片，探测完成后点击媒体进入编辑器。也可拖入本地文件。", "Add video, audio, or images. Click a probed file to open it in the editor, or drop local files here."},
    {"添加文件", "Add files"},
    {"搜索", "Search"},
    {"搜索媒体文件名", "Search media filenames"},
    {"搜索文件名", "Search filenames"},
    {"媒体类型", "Media type"},
    {"全部类型", "All types"},
    {"视频", "Video"},
    {"音频", "Audio"},
    {"图片", "Image"},
    {"移除全部", "Remove all"},
    {"移除所选", "Remove selected"},
    {"全部加入队列", "Add all to queue"},
    {"项目媒体列表", "Project media list"},
    {"重试失败项目", "Retry failed items"},
    {"取消探测", "Cancel probing"},
    {"取消全选", "Deselect all"},
    {"添加媒体文件", "Add media files"},
    {"媒体文件 (%1)", "Media files (%1)"},
    {"已添加 %1 个媒体文件", "Added %1 media files"},
    {"没有新增媒体；重复、非媒体或不存在的文件已跳过", "No new media. Duplicate, unsupported, or missing files were skipped."},
    {"%1 秒", "%1 seconds"},
    {"等待探测…", "Waiting to probe…"},
    {"探测失败：", "Probe failed: "},
    {"拖入视频、音频或图片", "Drop video, audio, or images here"},
    {"可一次添加多个文件。解析完成后，打开素材即可编辑处理流程。", "Add one or more files. Once analyzed, open a file to edit its workflow."},
    {"没有匹配的媒体，请调整搜索或类型筛选。", "No matching media. Adjust the search or type filter."},
    {"共 %1 项 · 可用 %2 · 等待探测 %3 · 失败 %4 · 已选 %5", "%1 items · %2 ready · %3 pending · %4 failed · %5 selected"},
    {"媒体记录保存失败，请检查设置目录的写入权限。", "Could not save media records. Check write permissions for the settings directory."},
    {"移除所选媒体", "Remove selected media"},
    {"移除全部媒体", "Remove all media"},
    {"确定移除 %1 条媒体记录？只移除项目记录，不会删除源文件。", "Remove %1 media records? This removes project records and keeps the source files."},
    {"移除记录", "Remove records"},
    {"已移除媒体记录，源文件保留", "Media records removed. Source files were retained."},
    {"源文件不存在，请重新添加或重试", "Source file is missing. Add it again or retry."},
    {"源文件不存在", "Source file is missing"},
    {"编辑工作区不可用，可稍后重试", "Editor workspace is unavailable. Retry later."},
    {"探测期间源文件已变化，请重试", "The source changed during probing. Retry."},
    {"无法读取有效媒体信息", "Could not read valid media information"},
    {"媒体探测异常，请重试", "Media probing failed unexpectedly. Retry."},
    {"已取消，可重试", "Cancelled. You can retry."},
    {"已取消媒体探测", "Media probing cancelled"},
    {"源文件已变化或不存在，请重试探测", "The source changed or is missing. Probe it again."},
    {"编辑器当前忙碌或文档只读，请稍后再打开媒体", "The editor is busy or the document is read only. Open the media later."},
    {"已提交 %1 个已探测媒体到队列", "Submitted %1 probed media files to the queue"},
    {"AI 提供商设置", "AI provider settings"},
    {"AI 提供商", "AI providers"},
    {"管理聊天与 AI 图编辑使用的提供商和模型。保存、启用或选中配置不会发出网络请求。", "Manage providers and models for chat and AI graph editing. Saving, enabling, or selecting a configuration does not send a network request."},
    {"提供商配置", "Provider configurations"},
    {"已保存的提供商；选择条目进行编辑", "Saved providers. Select an entry to edit."},
    {"添加提供商", "Add provider"},
    {"设为当前", "Set as current"},
    {"删除提供商", "Delete provider"},
    {"编辑配置", "Edit configuration"},
    {"提供商名称", "Provider name"},
    {"提供商分组；空为未分组", "Provider group. Leave empty for ungrouped."},
    {"分组（空为未分组）", "Group (empty for ungrouped)"},
    {"提供商预设", "Provider preset"},
    {"选择端点预设", "Choose endpoint preset"},
    {"端点预设（不预填模型）", "Endpoint preset (no model prefilled)"},
    {"启用此提供商", "Enable this provider"},
    {"启用此提供商，保存后生效", "Enable this provider after saving"},
    {"OpenAI 兼容", "OpenAI compatible"},
    {"API 格式", "API format"},
    {"API 地址", "API address"},
    {"API 地址（Base URL 或完整请求地址）", "API address (base URL or full request URL)"},
    {"API Key；本机无认证接口可留空", "API key. Optional for local interfaces without authentication."},
    {"API Key（本机无认证接口可留空）", "API key (optional for local interfaces without authentication)"},
    {"启用多 Key 轮换", "Enable API key rotation"},
    {"轮换 Keys（每次请求依次使用；空列表回退单 Key）", "Rotating keys (used in order per request; empty uses the single key)"},
    {"添加 API Key", "Add API key"},
    {"当前模型 ID；可输入自定义模型", "Current model ID. You can enter a custom model."},
    {"输入模型 ID，或获取模型列表", "Enter a model ID or fetch the model list"},
    {"当前模型 ID（保存前必填）", "Current model ID (required before saving)"},
    {"模型管理列表，包含已停用模型", "Model management list, including disabled models"},
    {"添加模型", "Add model"},
    {"编辑模型", "Edit model"},
    {"启用 / 停用", "Enable / disable"},
    {"删除模型", "Delete model"},
    {"清空模型", "Clear models"},
    {"连接与响应等待时间，秒，1 至 300", "Connection and response timeout, 1 to 300 seconds"},
    {"等待超时（秒，1–300；默认 10）", "Timeout (seconds, 1–300; default 10)"},
    {"高级连接与生成参数", "Advanced connection and generation parameters"},
    {"高级参数", "Advanced parameters"},
    {"请求路径；完整地址时留空", "Request path. Leave empty for a full URL."},
    {"请求路径（完整地址时留空）", "Request path (empty for a full URL)"},
    {"使用 OpenAI Responses API", "Use OpenAI Responses API"},
    {"HTTP 代理地址；留空直连", "HTTP proxy URL. Leave empty for a direct connection."},
    {"HTTP(S) 代理地址（留空直连）", "HTTP(S) proxy URL (empty for direct connection)"},
    {"自定义请求头（同名覆盖内置头；值隐藏）", "Custom headers (override built-in headers with the same name; values hidden)"},
    {"添加请求头", "Add header"},
    {"上下文窗口", "Context window"},
    {"上下文窗口（正整数）", "Context window (positive integer)"},
    {"最大输出 Token", "Maximum output tokens"},
    {"最大输出 Token（小于上下文）", "Maximum output tokens (less than the context window)"},
    {"温度，0 至 2", "Temperature, 0 to 2"},
    {"温度（0–2）", "Temperature (0–2)"},
    {"保存配置", "Save configuration"},
    {"还原更改", "Revert changes"},
    {"API Key、多 Key 和请求头值保存在系统凭据库，不写入普通设置。凭据库不可用或锁定时保存会明确失败；本机无认证接口可留空。", "API keys and header values are stored in the system credential store, outside regular settings. Saving reports an error if the store is unavailable or locked. Local interfaces without authentication may leave them empty."},
    {"连接与模型", "Connection and models"},
    {"点击下方按钮会将此草稿的凭据发送至模型接口（GET /models）。测试连接只检查接口可达，不验证聊天或工具能力；获取的模型合并到草稿，保存后才写入配置。", "The buttons below send this draft's credentials to the model endpoint (GET /models). The connection test checks reachability only. Fetched models merge into the draft and enter the configuration when saved."},
    {"测试连接", "Test connection"},
    {"获取模型列表", "Fetch models"},
    {"取消请求", "Cancel request"},
    {"查询余额", "Check balance"},
    {"AI 设置操作结果", "AI settings result"},
    {"正在恢复提供商与系统凭据…", "Restoring providers and system credentials…"},
    {"正在保存配置与系统凭据…", "Saving configuration and system credentials…"},
    {"已还原为保存的配置。", "Restored the saved configuration."},
    {"请求超时；可调整等待时间后重试。原有模型列表未改变。", "Request timed out. Adjust the timeout and retry. The existing model list was retained."},
    {"请求头名称", "Header name"},
    {"请求头值；隐藏输入", "Header value, hidden input"},
    {"名称", "Name"},
    {"值", "Value"},
    {"移除此请求头", "Remove this header"},
    {"轮换 API Key；隐藏输入", "Rotating API key, hidden input"},
    {"移除", "Remove"},
    {"已应用端点预设。模型须从接口获取或手动填写；保存后生效。", "Endpoint preset applied. Fetch models or enter one manually, then save."},
    {" · 已启用", " · Enabled"},
    {" · 已停用", " · Disabled"},
    {"草稿模型列表：%1 个，%2 个启用；停用模型不参与当前路由。", "Draft models: %1 total, %2 enabled. Disabled models are excluded from routing."},
    {"清空此提供商的模型列表和当前模型？保存后生效。", "Clear this provider's model list and current model? Takes effect after saving."},
    {"模型 ID", "Model ID"},
    {"模型显示名", "Model display name"},
    {"显示名称（空则使用 ID）", "Display name (empty uses the ID)"},
    {"启用模型", "Enable model"},
    {"能力", "Capabilities"},
    {"输入模态（至少一种）", "Input modalities (at least one)"},
    {"输出模态（至少一种）", "Output modalities (at least one)"},
    {"上下文覆盖", "Context override"},
    {"最大输出覆盖", "Maximum output override"},
    {"温度覆盖（0–2）", "Temperature override (0–2)"},
    {"Top-P 覆盖（0–1）", "Top-P override (0–1)"},
    {"留空继承提供商默认值", "Leave empty to inherit provider defaults"},
    {"清除参数覆盖，恢复继承", "Clear overrides and inherit defaults"},
    {"模型 ID 不能为空、含空白或与已有模型重复。", "Model ID must be nonempty, contain no whitespace, and be unique."},
    {"输入和输出至少选择一种模态。", "Choose at least one input and one output modality."},
    {"参数覆盖无效；Token 须为正整数，温度 0–2，Top-P 0–1。", "Invalid overrides. Tokens must be positive integers, temperature 0–2, and Top-P 0–1."},
    {"最大输出须小于上下文窗口。", "Maximum output must be less than the context window."},
    {"就绪。仅在点击测试连接、获取模型或查询余额时发送请求。", "Ready. Requests are sent only when you test the connection, fetch models, or check the balance."},
    {"当前提供商：未选中", "Current provider: none selected"},
    {" · 当前", " · Current"},
    {"当前提供商：", "Current provider: "},
    {"未选择", "None selected"},
    {"存在未保存的更改。请先保存或还原，再切换提供商。", "You have unsaved changes. Save or revert before switching providers."},
    {"新对话", "New conversation"},
    {"AI 对话记录", "AI conversation history"},
    {"允许这一次", "Allow once"},
    {"拒绝", "Deny"},
    {"输入回答", "Enter an answer"},
    {"提交回答", "Submit answer"},
    {"发送给 AI 的消息", "Message to AI"},
    {"输入消息；Ctrl+Enter 发送，Enter 换行", "Enter a message. Ctrl+Enter sends; Enter adds a line."},
    {"发送", "Send"},
    {"停止", "Stop"},
    {"等待响应超时，已停止本轮。", "Response timed out. This turn was stopped."},
    {"本轮超过 180 秒，已停止。", "This turn exceeded 180 seconds and was stopped."},
    {"新对话已就绪。", "New conversation ready."},
    {"只有点击发送才会连接提供商。图工具使用本地权限与批准。", "The provider is contacted only when you send. Graph tools use local permissions and approvals."},
    {"AI 助手已停用，请在 AI 行为设置中启用。", "The AI assistant is disabled. Enable it in AI behavior settings."},
    {"你", "You"},
    {"工具", "Tool"},
    {" · 未完成", " · Incomplete"},
    {"正在根据标题提示词生成会话标题…", "Generating a conversation title from the title prompt…"},
    {"插件市场", "Plugin marketplace"},
    {"添加源…", "Add source"},
    {"删除源", "Delete source"},
    {"读取所选源索引", "Load selected source index"},
    {"恢复添加源警告", "Restore source warning"},
    {"仅在点击读取或安装时访问网络。默认源不能删除；安装不代表发布者签名可信，新包默认禁用。", "Network access occurs only when you load or install. The default source is retained. Installation does not verify a publisher signature; new packages start disabled."},
    {"版本", "Version"},
    {"说明", "Description"},
    {"安装所选插件…", "Install selected plugin…"},
    {"已安装插件", "Installed plugins"},
    {"安装目录…", "Installation directory…"},
    {"导入 .fppplugin…", "Import .fppplugin…"},
    {"启用 / 禁用…", "Enable / disable…"},
    {"删除插件…", "Delete plugin…"},
    {"刷新目录", "Refresh directory"},
    {"AI 技能包", "AI skill packages"},
    {"JSON / Markdown / ZIP 中的技能仅为文本；导入默认禁用。启用后正文会随聊天发送给 AI 服务，不增加工具权限。单项 32 KiB，最多 128 项，总正文 128 KiB。", "Skills in JSON, Markdown, or ZIP are text and start disabled. Enabled skill text is sent to the AI service with chat, without extra tool permissions. Limits: 32 KiB each, 128 skills, 128 KiB total."},
    {"技能", "Skills"},
    {"字节", "Bytes"},
    {"导入技能包…", "Import skills…"},
    {"启用 / 禁用技能…", "Enable / disable skill…"},
    {"删除技能…", "Delete skill…"},
    {"添加插件源", "Add plugin source"},
    {"仓库", "Repository"},
    {"分支 / commit", "Branch / commit"},
    {"以后不再显示添加源警告", "Hide future source warnings"},
    {"第三方源可能包含恶意插件。添加不会安装或运行插件；请只信任已核对的来源。", "Third-party sources may contain malicious plugins. Adding a source does not install or run plugins. Use verified sources."},
    {"GitHub 仓库凭据", "GitHub repository credentials"},
    {"仅使用你自己的 Contents: Read token。只存入系统凭据库，不随设置导出。留空保存会删除此仓库凭据。", "Use your own token with Contents: Read permission. It is stored only in the system credential store and excluded from settings exports. Save an empty value to delete this repository's credential."},
    {"选择插件安装根", "Choose plugin installation root"},
    {"导入插件包", "Import plugin package"},
    {"插件包 (*.fppplugin)", "Plugin packages (*.fppplugin)"},
    {"导入技能包", "Import skill package"},
    {"技能包 (*.json *.md *.zip)", "Skill packages (*.json *.md *.zip)"},
    {"技能导入预览", "Skill import preview"},
    {"已存在 ID 保留原技能；新技能默认禁用。启用后正文发送给 AI 服务。", "Existing IDs keep their current skills. New skills start disabled; enabled skill text is sent to the AI service."},
    {"已启用", "Enabled"},
    {"已禁用", "Disabled"},
    {"等待开始", "Pending"},
    {"处理中", "Processing"},
    {"正在取消", "Cancelling"},
    {"已完成", "Completed"},
    {"失败", "Failed"},
    {"已取消", "Cancelled"},
    {"等待后端确认", "Awaiting backend confirmation"},
    {"任务详情", "Task details"},
    {"任务已移除", "Task removed"},
    {"入队时间", "Queued at"},
    {"结束时间", "Finished at"},
    {"输出文件", "Output file"},
    {"输出大小", "Output size"},
    {"处理步骤", "Processing steps"},
    {"未完成", "Incomplete"},
    {"任务队列与通知", "Task queue and notifications"},
    {"最大并行任务数", "Maximum concurrent tasks"},
    {"自动（桌面 4）", "Automatic (desktop: 4)"},
    {"0 使用桌面自动值 4；1–8 限制同时消费的任务。调低时正在处理的任务会先完成。", "0 uses the desktop default of 4; 1–8 limits concurrent tasks. Active tasks finish before a lower limit applies."},
    {"任务完成或失败时发送系统通知", "Send system notifications when tasks complete or fail"},
    {"当前桌面支持托盘通知。是否展示由系统通知设置决定。", "This desktop supports tray notifications. System notification settings control their display."},
    {"当前桌面没有可用的托盘通知服务；开关会保存，在支持的桌面生效。", "No tray notification service is available. This preference is saved for supported desktops."},
    {"保存设置", "Save settings"},
    {"恢复默认", "Restore defaults"},
    {"任务设置状态", "Task settings status"},
    {"任务设置已保存", "Task settings saved"},
    {"已恢复默认：并行 1，系统通知关闭", "Defaults restored: 1 concurrent task, system notifications off"},
    {"任务服务尚未就绪", "Task service is not ready"},
    {"加入当前源文件", "Add current source"},
    {"全部开始", "Start all"},
    {"全部停止", "Stop all"},
    {"清理已结束", "Clear finished"},
    {"队列任务", "Queued tasks"},
    {"任务", "Tasks"},
    {"状态", "Status"},
    {"步骤", "Steps"},
    {"输出", "Output"},
    {"详情", "Details"},
    {"取消所选", "Cancel selected"},
    {"重试所选", "Retry selected"},
    {"打开输出目录", "Open output directory"},
    {"共 %1 项 · 等待 %2 · 消费中 %3 / %4", "%1 tasks · %2 pending · %3 / %4 active"},
    {"本地视频、音频和图片", "Local video, audio, and images"},
    {"打开编辑器", "Open editor"},
    {"快速配置", "Quick configuration"},
    {"应用配置库", "Apply configuration library"},
    {"尚未配置", "Not configured"},
    {"已加入 %1 个任务 · 跳过 %2 项", "Added %1 tasks · skipped %2 items"},
    {"尚未添加任务。先在项目中保存方案并加入队列，再选择“全部开始”。", "No tasks yet. Save a plan in Projects and add it to the queue before choosing Start all."},
    {"快速配置有尚未应用的更改，请先应用或放弃草稿", "The quick configuration has unapplied changes. Apply or discard the draft first."},
    {"有未保存编辑，请先保存媒体方案", "There are unsaved edits. Save the media plan first."}
});

const QHash<QString, QString>& translations() {
    static const auto result = [] {
        QHash<QString, QString> entries;
        const auto& shell = shellTranslations();
        entries.reserve(static_cast<qsizetype>(dictionary.size()) + shell.size());
        for (const auto& item : dictionary) entries.insert(QString::fromUtf8(item.zh), QString::fromUtf8(item.en));
        const QHash<QString, QString> extra{
#include "language_extra.inc"
        };
        for (auto it = extra.cbegin(); it != extra.cend(); ++it) entries.insert(it.key(), it.value());
        // Use the same names as the node library. The source card has a more
        // specific title than the library's Start action.
        for (const auto& node : model::NodeCatalog::builtInNodes()) {
            const auto key = QString::fromStdString(node.label);
            if (!entries.contains(key)) entries.insert(key, widgets::builtInNodeEnglishLabel(QString::fromStdString(node.id)));
        }
        // Shell routes and built-in settings share this canonical source map. The
        // shell catalog is the route owner for any overlapping page vocabulary.
        for (auto it = shell.cbegin(); it != shell.cend(); ++it)
            entries.insert(it.key(), it.value());
        return entries;
    }();
    return result;
}

const QHash<QString, QString>& sourceStrings() {
    static const auto result = [] {
        QHash<QString, QString> entries;
        // Some labels share an English spelling; avoid randomized QHash choices.
        auto sources = translations().keys();
        sources.sort();
        for (const auto& source : sources) {
            const auto text = translations().value(source);
            if (!entries.contains(text)) entries.insert(text, source);
        }
        return entries;
    }();
    return result;
}

struct LanguagePacks {
    QMap<QString, QJsonObject> packs;
    QMap<QString, QString> pluginLocales;
    QMap<QString, QString> preferences;
    QHash<QString, QString> translations;
    QHash<QString, QString> sources;
    QString selected, locale, fallback;
    bool rtl = false;
};
QRecursiveMutex languageStateMutex;
LanguagePacks languages;
QHash<QString, QString> previousLanguageSources;
const QHash<QString, QString>& legacyLanguageKeys() {
    static const QHash<QString, QString> keys{
#include "language_keys.inc"
    };
    return keys;
}
QString stableLanguageKey(const QString& source) {
    return QStringLiteral("qt") + QString::fromLatin1(
        QCryptographicHash::hash(source.toUtf8(), QCryptographicHash::Sha256).toHex().left(16));
}
QString canonicalSource(const QString& value) {
    const QMutexLocker lock(&languageStateMutex);
    if (translations().contains(value)) return value;
    if (const auto found = languages.sources.constFind(value); found != languages.sources.cend()) return found.value();
    if (const auto found = previousLanguageSources.constFind(value); found != previousLanguageSources.cend()) return found.value();
    return sourceStrings().value(value, value);
}
QHash<QString, QString> languageTranslations(const QJsonObject& strings) {
    QHash<QString, QString> result;
    const auto insert = [&](const QString& source, const QString& key) {
        const auto value = strings.value(key).toString();
        if (!value.trimmed().isEmpty()) result.insert(source, value);
    };
    for (auto it = legacyLanguageKeys().cbegin(); it != legacyLanguageKeys().cend(); ++it) {
        insert(it.key(), it.value());
        if (it.value() == QLatin1String("navSettings") && !result.contains(it.key())) insert(it.key(), QStringLiteral("settingsTitle"));
    }
    // Exact source keys cover the complete host vocabulary and its templates.
    for (auto it = translations().cbegin(); it != translations().cend(); ++it) insert(it.key(), stableLanguageKey(it.key()));
    return result;
}
QString localeTag(QString tag) { return tag.replace('_', '-').toLower(); }
void readLanguages() {
    LanguagePacks next;
    QSettings settings;
    if (pluginsEnabled()) try {
        const auto available = extensions::enabledContributions(settings.value("plugins/root").toString());
        for (const auto& item : available) {
            const auto& m = item.manifest;
            const auto owner = m.value("id").toString();
            const auto name = m.value("Basic_info").toObject().value("Name").toString();
            const auto options = m.value("settings").toObject();
            if (!options.value("fields").toArray().isEmpty()) next.preferences.insert(owner, options.value("name").toString(name));
            for (const auto& entry : m.value("languages").toArray()) next.pluginLocales.insert(localeTag(entry.toString()), entry.toString());
            for (const auto& entry : m.value("language_packs").toArray()) {
                const auto pack = entry.toObject();
                const auto tag = localeTag(pack.value("locale").toString());
                next.packs.insert("plugin:" + owner + "/" + tag, pack);
                next.pluginLocales.insert(tag, pack.value("name").toString());
            }
        }
    } catch (const std::exception&) { next = {}; }
    const auto key = settings.value(languageKey).toString();
    if (next.packs.contains(key)) {
        next.selected = key;
        const auto pack = next.packs.value(key);
        next.locale = pack.value("locale").toString();
        next.fallback = pack.value("fallback").toString("en");
        const auto primary = localeTag(next.locale).section('-', 0, 0);
        const QStringList rtl{"ar", "fa", "he", "ur", "ps", "dv", "yi"};
        next.rtl = pack.value("direction").toString(rtl.contains(primary) ? "rtl" : "ltr") == "rtl";
        auto strings = pack.value("strings").toObject();
        auto parent = key;
        while (parent.lastIndexOf('-') > parent.indexOf('/')) {
            parent.truncate(parent.lastIndexOf('-'));
            const auto extra = next.packs.value(parent).value("strings").toObject();
            for (auto it = extra.begin(); it != extra.end(); ++it) if (!strings.contains(it.key())) strings.insert(it.key(), it.value());
        }
        next.translations = languageTranslations(strings);
    }
    // Widgets can already contain pack text before their first tree pass. Only
    // exact known UI templates enter this reverse map, never formatted values.
    for (auto pack = next.packs.cbegin(); pack != next.packs.cend(); ++pack) {
        const auto texts = languageTranslations(pack.value().value("strings").toObject());
        auto sources = texts.keys();
        sources.sort();
        for (const auto& source : sources) {
            const auto text = texts.value(source);
            if (!next.sources.contains(text)) next.sources.insert(text, source);
        }
    }
    const QMutexLocker lock(&languageStateMutex);
    previousLanguageSources = languages.sources;
    languages = std::move(next);
}
QString normalizedLanguage(const QString& value, bool follow = false) {
    const QMutexLocker lock(&languageStateMutex);
    if (!follow && value.startsWith("plugin:")) return languages.selected == value ? languages.fallback : QStringLiteral("en");
    if (follow && languages.pluginLocales.contains(localeTag(value))) return localeTag(value);
    const auto locale = value.trimmed().toLower().replace(QLatin1Char('_'), QLatin1Char('-'));
    if (follow && locale.isEmpty()) return {};
    if (locale == QLatin1String("en") || locale.startsWith(QLatin1String("en-"))) return QStringLiteral("en");
    if (locale == QLatin1String("zh") || locale.startsWith(QLatin1String("zh-"))) return QStringLiteral("zh");
    return follow ? QString() : QStringLiteral("zh");
}

QString translated(const QString& text, const QString& language) {
    const QMutexLocker lock(&languageStateMutex);
    // Window routes prefix a translated page label without embedding user data.
    const auto routePrefix = QStringLiteral("FFmpeg++ - ");
    if (text.startsWith(routePrefix)) return routePrefix + translated(text.mid(routePrefix.size()), language);
    const auto source = canonicalSource(text);
    if (languages.translations.contains(source)) return languages.translations.value(source);
    return language == QLatin1String("en") ? translations().value(source, source) : source;
}

class DictionaryTranslator final : public QTranslator {
public:
    explicit DictionaryTranslator(QObject* parent) : QTranslator(parent) {
        setObjectName(QStringLiteral("general_settings_translator"));
        language_ = normalizedLanguage(QSettings().value(QLatin1String(languageKey), QStringLiteral("zh")).toString());
    }
    bool isEmpty() const override { return false; }
    QString translate(const char* context, const char* source, const char* disambiguation, int count) const override {
        const QMutexLocker lock(&languageStateMutex);
        const auto text = QString::fromUtf8(source);
        // Qt packages may omit their translation catalogs. Always cover every
        // standard dialog action, including mnemonic variants and lazy dialogs.
        const auto scope = QByteArray(context);
        if (scope.startsWith("Q") || scope == "QPlatformTheme") {
            static const QHash<QString, QString> standard{
                {"OK", "确定"}, {"Ok", "确定"}, {"Save", "保存"}, {"Save All", "全部保存"},
                {"Open", "打开"}, {"Yes", "是"}, {"Yes to All", "全部选是"}, {"No", "否"}, {"No to All", "全部选否"},
                {"Abort", "中止"}, {"Retry", "重试"}, {"Ignore", "忽略"}, {"Close", "关闭"}, {"Cancel", "取消"},
                {"Discard", "放弃"}, {"Help", "帮助"}, {"Apply", "应用"}, {"Reset", "重置"},
                {"Restore Defaults", "恢复默认"}, {"Restore defaults", "恢复默认"},
                {"Show Details...", "显示详情…"}, {"Hide Details...", "隐藏详情…"}};
            auto key = text;
            key.remove('&');
            if (standard.contains(key)) return translated(standard.value(key), language_);
            const auto catalog = qtBase_.translate(context, source, disambiguation, count);
            if (!catalog.isEmpty()) return catalog;
        }
        const auto localized = translated(text, language_);
        return localized != text || translations().contains(text) || sourceStrings().contains(text) || languages.sources.contains(text) ? localized : QString();
    }
    QString language() const { const QMutexLocker lock(&languageStateMutex); return language_; }
    void apply(const QString& language) {
        bool rtl;
        {
            const QMutexLocker lock(&languageStateMutex);
            language_ = language;
            const auto locale = languages.selected.isEmpty() ? language : languages.locale;
            if (locale != catalogLocale_) {
                catalogLocale_ = locale;
                (void)qtBase_.load(QString()); // Discard the previous locale's catalog.
                if (localeTag(locale).section('-', 0, 0) != QLatin1String("en")) {
                    const auto executable = QCoreApplication::applicationDirPath();
                    for (const auto& directory : {executable + "/translations", executable + "/../Resources/translations",
                                                  QLibraryInfo::path(QLibraryInfo::TranslationsPath)}) {
                        if (qtBase_.load(QLocale(locale), QStringLiteral("qtbase"), QStringLiteral("_"), directory)) break;
                    }
                }
            }
            rtl = languages.rtl;
        }
        // Do not hold our state lock while taking Qt's translator-list write lock.
        qApp->setLayoutDirection(rtl ? Qt::RightToLeft : Qt::LeftToRight);
        // Reinstalling triggers the standard LanguageChange event for tr() users.
        if (installed_) QCoreApplication::removeTranslator(this);
        installed_ = QCoreApplication::installTranslator(this);
    }
protected:
    bool eventFilter(QObject* watched, QEvent* event) override {
        if (!translating_ && (event->type() == QEvent::LanguageChange || event->type() == QEvent::Show)) {
            if (auto* widget = qobject_cast<QWidget*>(watched); widget && widget->isWindow()) {
                translating_ = true;
                translateWidgetTree(widget);
                translating_ = false;
            }
        }
        return QTranslator::eventFilter(watched, event);
    }
private:
    QTranslator qtBase_;
    QString language_;
    QString catalogLocale_;
    bool installed_ = false;
    bool translating_ = false;
};

DictionaryTranslator* existingTranslator() {
    if (!qApp) return nullptr;
    return static_cast<DictionaryTranslator*>(qApp->findChild<QTranslator*>(QStringLiteral("general_settings_translator"), Qt::FindDirectChildrenOnly));
}

DictionaryTranslator* ensureTranslator() {
    if (auto* current = existingTranslator()) return current;
    if (!qApp) return nullptr;
    auto* translator = new DictionaryTranslator(qApp); // QApplication owns its lifetime.
    qApp->installEventFilter(translator);
    return translator;
}

bool persist(const char* key, const QVariant& value) {
    QSettings settings;
    settings.setValue(QLatin1String(key), value);
    settings.sync();
    return settings.status() == QSettings::NoError;
}

constexpr auto sourcesProperty = "ffmpegpp.i18nSources";
constexpr auto renderedProperty = "ffmpegpp.i18nRendered";
constexpr auto templatesProperty = "ffmpegpp.i18nTemplates";

QString renderTemplate(const QString& source, const QStringList& arguments) {
    const auto text = localize(source);
    static const QRegularExpression placeholders(QStringLiteral("%L?([1-9][0-9]?)"));
    QString result;
    result.reserve(text.size());
    qsizetype end = 0;
    auto matches = placeholders.globalMatch(text);
    while (matches.hasNext()) {
        const auto match = matches.next();
        result += QStringView(text).mid(end, match.capturedStart() - end);
        const auto index = match.captured(1).toInt() - 1;
        result += index < arguments.size() ? arguments.at(index) : match.captured();
        end = match.capturedEnd();
    }
    result += QStringView(text).mid(end);
    return result;
}

QString displayText(QObject* object, const QString& property, const QString& value) {
    if (property == QLatin1String("text")) {
        if (auto* label = qobject_cast<QLabel*>(object)) label->setTextFormat(Qt::PlainText);
        if (auto* message = qobject_cast<QMessageBox*>(object)) message->setTextFormat(Qt::PlainText);
    }
    // Tooltips and What's This always use Qt's automatic rich-text renderer.
    // Escape markup there while keeping the actual language template literal.
    if ((property == QLatin1String("toolTip") || property == QLatin1String("whatsThis")) && Qt::mightBeRichText(value))
        return Qt::convertFromPlainText(value);
    return value;
}

void translateProperties(QObject* object) {
    auto sources = object->property(sourcesProperty).toMap();
    auto rendered = object->property(renderedProperty).toMap();
    auto templates = object->property(templatesProperty).toMap();
    constexpr auto properties = std::to_array<const char*>({
        "text", "title", "windowTitle", "toolTip", "statusTip", "whatsThis",
        "placeholderText", "accessibleName", "accessibleDescription"
    });
    for (const auto* name : properties) {
        // Line-edit text is user input; only its placeholder/accessibility is UI.
        if (qobject_cast<QLineEdit*>(object) && QByteArrayView(name) == "text") continue;
        const auto index = object->metaObject()->indexOfProperty(name);
        if (index < 0) continue;
        const auto property = object->metaObject()->property(index);
        if (!property.isWritable() || property.metaType() != QMetaType::fromType<QString>()) continue;
        const auto key = QString::fromLatin1(name);
        const auto current = property.read(object).toString();
        if (rendered.contains(key) && current != rendered.value(key).toString()) {
            sources.remove(key);
            templates.remove(key); // The owner has replaced this display value.
        }
        const auto specification = templates.value(key).toMap();
        const bool data = object->property(translationDataProperty).toBool();
        const bool dataProperty = key != QLatin1String("placeholderText") && key != QLatin1String("accessibleName")
            && key != QLatin1String("accessibleDescription");
        if (specification.isEmpty() && data && dataProperty) continue;
        if (current.isEmpty() && specification.isEmpty()) continue;
        if (!sources.contains(key)) sources.insert(key, canonicalSource(current));
        const auto translatedValue = specification.isEmpty() ? localize(sources.value(key).toString())
            : renderTemplate(specification.value(QStringLiteral("source")).toString(),
                             specification.value(QStringLiteral("arguments")).toStringList());
        const auto source = sources.value(key).toString();
        const bool uiText = !specification.isEmpty() || translations().contains(source) || legacyLanguageKeys().contains(source);
        const auto value = uiText ? displayText(object, key, translatedValue) : translatedValue;
        if (current != value) {
            const QSignalBlocker blocker(object);
            property.write(object, value);
        }
        rendered.insert(key, value);
    }
    object->setProperty(sourcesProperty, sources);
    object->setProperty(renderedProperty, rendered);
    object->setProperty(templatesProperty, templates);
}

QLabel* makeLabel(const QString& source, QWidget* parent, const QString& name, bool muted = false) {
    auto* label = new QLabel(localize(source), parent);
    label->setObjectName(name);
    label->setTextFormat(Qt::PlainText);
    label->setMinimumWidth(0);
    label->setSizePolicy(QSizePolicy::Ignored, QSizePolicy::Preferred);
    label->setWordWrap(true);
    if (muted) label->setProperty("role", QStringLiteral("muted"));
    return label;
}

QVBoxLayout* makeSection(QVBoxLayout* page, const QString& name, const QString& title) {
    auto* frame = new QFrame(page->parentWidget());
    frame->setObjectName(name);
    frame->setProperty("role", QStringLiteral("surface"));
    frame->setProperty("generalSettingsSection", true);
    frame->setProperty(searchKeywordsProperty, settingsPanelKeywords(name));
    auto* layout = new QVBoxLayout(frame);
    layout->setContentsMargins(20, 20, 20, 20);
    layout->setSpacing(12);
    layout->addWidget(makeLabel(title, frame, QStringLiteral("panel_heading")));
    page->addWidget(frame);
    return layout;
}

QComboBox* languageChoice(QVBoxLayout* section, const QString& name, const QString& title, bool follow) {
    auto* label = makeLabel(title, section->parentWidget(), name + QStringLiteral("_label"));
    auto* combo = new QComboBox(section->parentWidget());
    combo->setObjectName(name);
    combo->setProperty(translationItemsProperty, true);
    combo->setAccessibleName(localize(title));
    combo->setSizeAdjustPolicy(QComboBox::AdjustToMinimumContentsLengthWithIcon);
    combo->setMinimumContentsLength(10);
    combo->setSizePolicy(QSizePolicy::Expanding, QSizePolicy::Fixed);
    combo->setMinimumWidth(0);
    if (follow) combo->addItem(localize(QStringLiteral("跟随应用语言")), QString());
    combo->addItem(QStringLiteral("简体中文"), QStringLiteral("zh"));
    combo->addItem(QStringLiteral("English"), QStringLiteral("en"));
    section->addLayout(theme::comboRow(combo, label));
    return combo;
}

class GeneralSettingsPanel final : public QWidget {
public:
    GeneralSettingsPanel(EditorWorkspace* editor, QWidget* parent) : QWidget(parent), editor_(editor) {
        setObjectName(QStringLiteral("settings_general_panel"));
        setAccessibleName(localize(QStringLiteral("通用偏好")));
        auto* page = new QVBoxLayout(this);
        page->setContentsMargins(0, 0, 0, 0);
        page->setSpacing(20);
        auto* language = makeSection(page, QStringLiteral("settings_language_panel"), QStringLiteral("语言"));
        applicationLanguage_ = languageChoice(language, QStringLiteral("settings_language_menu"), QStringLiteral("应用语言"), false);
        pluginLanguage_ = languageChoice(language, QStringLiteral("settings_plugin_language_menu"), QStringLiteral("插件语言"), true);

        auto* behavior = makeSection(page, QStringLiteral("settings_behavior_panel"), QStringLiteral("行为"));
        noPreload_ = new theme::WrappingCheckBox(localize(QStringLiteral("关闭预加载")), behavior->parentWidget());
        noPreload_->setObjectName(QStringLiteral("settings_no_preload"));
        behavior->addWidget(noPreload_);
        behavior->addWidget(makeLabel(QStringLiteral("始终按需创建辅助页面。开启后，仅保留最近访问的 1 个辅助页面，关闭时最多保留 2 个。返回未保留的页面时会重新创建；编辑器始终保留。"), behavior->parentWidget(), QStringLiteral("setting_description"), true));

        auto* about = makeSection(page, QStringLiteral("settings_about_panel"), QStringLiteral("关于与常用链接"));
        about->addWidget(makeLabel(QStringLiteral("FFmpeg++ · Qt 桌面界面"), about->parentWidget(), QStringLiteral("setting_label")));
        addLink(about, QStringLiteral("settings_about_github"), QStringLiteral("开源地址"), QUrl(QStringLiteral("https://github.com/lvbaoshigao/FFmpeg_plus_plus")));
        addLink(about, QStringLiteral("settings_about_releases"), QStringLiteral("版本发布"), QUrl(QStringLiteral("https://github.com/lvbaoshigao/FFmpeg_plus_plus/releases")));
        addLink(about, QStringLiteral("settings_about_blog"), QStringLiteral("博客"), QUrl(QStringLiteral("https://blog-clstone.netlify.app/")));
        QStringList keywords;
        for (const auto* section : findChildren<QFrame*>(QString(), Qt::FindDirectChildrenOnly)) keywords.append(section->property(searchKeywordsProperty).toString());
        setProperty(searchKeywordsProperty, keywords.join(QLatin1Char(' ')));
        status_ = makeLabel({}, this, QStringLiteral("settings_general_status"), true);
        status_->setAccessibleName(localize(QStringLiteral("设置保存状态")));
        status_->setTextInteractionFlags(Qt::TextSelectableByMouse | Qt::TextSelectableByKeyboard);
        status_->hide();
        page->addWidget(status_);
        refresh();
        connect(applicationLanguage_, &QComboBox::currentIndexChanged, this, [this] {
            showSaveStatus(applyApplicationLanguage(applicationLanguage_->currentData().toString()));
        });
        connect(pluginLanguage_, &QComboBox::currentIndexChanged, this, [this] {
            showSaveStatus(setPluginLanguage(pluginLanguage_->currentData().toString()));
        });
        connect(noPreload_, &QCheckBox::toggled, this, [this](bool disabled) { showSaveStatus(setNoPreload(disabled)); });
        if (qApp) qApp->installEventFilter(this);
    }
protected:
    void changeEvent(QEvent* event) override {
        QWidget::changeEvent(event);
        if (event->type() == QEvent::LanguageChange && status_) retranslate();
    }
    void showEvent(QShowEvent* event) override {
        QWidget::showEvent(event);
        refresh();
    }
    bool eventFilter(QObject* object, QEvent* event) override {
        if (object == qApp && event->type() == QEvent::DynamicPropertyChange
            && static_cast<QDynamicPropertyChangeEvent*>(event)->propertyName() == revisionProperty) refresh();
        return QWidget::eventFilter(object, event);
    }
private:
    void refresh() {
        const QSignalBlocker applicationBlock(applicationLanguage_);
        const QSignalBlocker pluginBlock(pluginLanguage_);
        const QSignalBlocker preloadBlock(noPreload_);
        while (applicationLanguage_->count() > 2) applicationLanguage_->removeItem(2);
        while (pluginLanguage_->count() > 3) pluginLanguage_->removeItem(3);
        for (auto it = languages.packs.begin(); it != languages.packs.end(); ++it)
            applicationLanguage_->addItem(it.value().value("name").toString() + " · " + it.key().mid(7).section('/', 0, 0), it.key());
        for (auto it = languages.pluginLocales.begin(); it != languages.pluginLocales.end(); ++it)
            if (pluginLanguage_->findData(it.key()) < 0) pluginLanguage_->addItem(it.value(), it.key());
        applicationLanguage_->setCurrentIndex(applicationLanguage_->findData(languages.selected.isEmpty() ? applicationLanguage() : languages.selected));
        pluginLanguage_->setCurrentIndex(pluginLanguage_->findData(pluginLanguage()));
        noPreload_->setChecked(noPreload());
        retranslate();
    }
    void retranslate() {
        translateWidgetTree(this);
        if (!statusSource_.isEmpty()) status_->setText(statusArgument_.isEmpty() ? localize(statusSource_) : localize(statusSource_).arg(statusArgument_));
    }
    void showSaveStatus(bool saved) {
        statusSource_ = saved ? QStringLiteral("设置已保存") : QStringLiteral("无法保存设置，请检查配置目录权限。当前会话中的更改仍然生效。");
        statusArgument_.clear();
        status_->setText(localize(statusSource_));
        status_->show();
    }
    void addLink(QVBoxLayout* section, const QString& name, const QString& title, const QUrl& url) {
        auto* button = new QPushButton(localize(title), section->parentWidget());
        button->setObjectName(name);
        button->setAccessibleName(localize(title));
        button->setToolTip(url.toDisplayString());
        button->setProperty("externalUrl", url);
        section->addWidget(button);
        connect(button, &QPushButton::clicked, this, [this, url] {
            if (!QDesktopServices::openUrl(url)) {
                statusSource_ = QStringLiteral("无法打开链接，请使用浏览器访问：%1");
                statusArgument_ = url.toDisplayString();
                retranslate();
                status_->show();
            }
        });
    }
    QPointer<EditorWorkspace> editor_;
    QComboBox* applicationLanguage_ = nullptr;
    QComboBox* pluginLanguage_ = nullptr;
    QCheckBox* noPreload_ = nullptr;
    QLabel* status_ = nullptr;
    QString statusSource_;
    QString statusArgument_;
};
class ExperimentalSettingsPanel final : public QWidget {
public:
    ExperimentalSettingsPanel(EditorWorkspace* editor, QWidget* parent) : QWidget(parent), editor_(editor) {
        setObjectName(QStringLiteral("settings_experimental_panel"));
        setProperty("role", "surface");
        setProperty(searchKeywordsProperty, settingsPanelKeywords(objectName()));
        auto* layout = new QVBoxLayout(this);
        layout->setContentsMargins(20, 20, 20, 20);
        layout->setSpacing(12);
        layout->addWidget(makeLabel(QStringLiteral("实验性功能"), this, QStringLiteral("panel_heading")));
        enabled_ = new theme::WrappingCheckBox(localize(QStringLiteral("启用插件系统")), this);
        enabled_->setObjectName(QStringLiteral("settings_plugins_enabled"));
        enabled_->setAccessibleDescription(localize(QStringLiteral("关闭后隐藏插件入口和 /plugin 命令，已安装插件会保留。")));
        enabled_->setToolTip(enabled_->accessibleDescription());
        layout->addWidget(enabled_);
        auto* rootLabel = makeLabel(QStringLiteral("插件安装位置"), this, QStringLiteral("settings_plugins_root_label"));
        layout->addWidget(rootLabel);
        auto* rootRow = new QHBoxLayout;
        root_ = new QLineEdit(this);
        root_->setObjectName(QStringLiteral("settings_plugins_root"));
        root_->setReadOnly(true);
        root_->setProperty(translationDataProperty, true);
        root_->setSizePolicy(QSizePolicy::Ignored, QSizePolicy::Fixed);
        rootLabel->setBuddy(root_);
        rootRow->addWidget(root_, 1);
        chooseRoot_ = new QPushButton(this);
        chooseRoot_->setObjectName(QStringLiteral("settings_plugins_choose_root"));
        rootRow->addWidget(chooseRoot_);
        layout->addLayout(rootRow);
        rootNote_ = makeLabel({}, this, QStringLiteral("settings_plugins_root_note"), true);
        rootNote_->setProperty("role", "muted");
        layout->addWidget(rootNote_);
        error_ = makeLabel({}, this, QStringLiteral("settings_experimental_status"), true);
        error_->hide();
        layout->addWidget(error_);
        refresh();
        connect(enabled_, &QCheckBox::toggled, this, [this](bool enabled) {
            MainWindow* mainWindow = nullptr;
            for (auto* owner = window(); owner && !mainWindow; owner = owner->parentWidget())
                mainWindow = qobject_cast<MainWindow*>(owner);
            if (!mainWindow && editor_) mainWindow = qobject_cast<MainWindow*>(editor_->window());
            if (mainWindow) mainWindow->setPluginsEnabled(enabled);
            const bool saved = setPluginsEnabledPreference(enabled);
            error_->setText(saved ? QString{} : localize(QStringLiteral("无法保存设置，请检查配置目录权限。当前会话中的更改仍然生效。")));
            error_->setVisible(!saved);
        });
        connect(chooseRoot_, &QPushButton::clicked, this, [this] {
            const auto path = QFileDialog::getExistingDirectory(this, localize(QStringLiteral("选择插件安装目录")), configuredPluginRoot(),
                QFileDialog::ShowDirsOnly | QFileDialog::DontUseNativeDialog);
            if (path.isEmpty()) return;
            QString error;
            const auto saved = setPluginInstallationRoot(path, &error);
            error_->setText(error);
            error_->setVisible(!saved);
            if (saved) refresh();
        });
        qApp->installEventFilter(this);
    }
protected:
    void showEvent(QShowEvent* event) override { QWidget::showEvent(event); refresh(); }
    void changeEvent(QEvent* event) override {
        QWidget::changeEvent(event);
        if (event->type() == QEvent::LanguageChange && root_) refresh();
    }
    bool eventFilter(QObject* object, QEvent* event) override {
        if (object == qApp && event->type() == QEvent::DynamicPropertyChange) {
            const auto name = static_cast<QDynamicPropertyChangeEvent*>(event)->propertyName();
            if (name == revisionProperty || name == pluginsEnabledProperty || name == "ffmpegppPluginCatalogRevision") refresh();
        }
        return QWidget::eventFilter(object, event);
    }
private:
    void refresh() {
        const QSignalBlocker block(enabled_);
        enabled_->setChecked(pluginsEnabled());
        root_->setText(QDir::toNativeSeparators(configuredPluginRoot()));
        root_->setToolTip(root_->text());
        root_->setAccessibleName(localize(QStringLiteral("插件安装位置")));
        chooseRoot_->setText(localize(QStringLiteral("更改目录")));
        chooseRoot_->setAccessibleName(chooseRoot_->text());
        rootNote_->setText(localize(QStringLiteral("更改目录不会搬移或删除现有插件，仅切换当前使用的安装目录。")));
    }
    QPointer<EditorWorkspace> editor_;
    QCheckBox* enabled_;
    QLabel* error_;
    QLineEdit* root_ = nullptr;
    QPushButton* chooseRoot_ = nullptr;
    QLabel* rootNote_ = nullptr;
};
} // namespace

QString applicationLanguage() {
    if (const auto* translator = existingTranslator()) return translator->language();
    return normalizedLanguage(QSettings().value(QLatin1String(languageKey), QStringLiteral("zh")).toString());
}

QString pluginLanguage() {
    return normalizedLanguage(QSettings().value(QLatin1String(pluginLanguageKey), QString()).toString(), true);
}

QString effectivePluginLanguage() {
    const auto language = pluginLanguage();
    return language.isEmpty() ? (languages.locale.isEmpty() ? applicationLanguage() : languages.locale) : language;
}

bool pluginsEnabled() { return QSettings().value(QLatin1String(pluginsEnabledKey), false).toBool(); }
bool noPreload() { return QSettings().value(QLatin1String(noPreloadKey), false).toBool(); }

void notifyGeneralSettingsChanged() {
    if (!qApp) return;
    qApp->setProperty(languageProperty, languages.selected.isEmpty() ? applicationLanguage() : languages.selected);
    qApp->setProperty(pluginLanguageProperty, pluginLanguage());
    qApp->setProperty(effectivePluginLanguageProperty, effectivePluginLanguage());
    qApp->setProperty(pluginsEnabledProperty, pluginsEnabled());
    qApp->setProperty(noPreloadProperty, noPreload());
    const auto revision = qApp->property(revisionProperty).toULongLong();
    qApp->setProperty(revisionProperty, QVariant::fromValue(revision + 1));
}

void reloadPluginLanguages() {
    const auto old = languages.selected;
    readLanguages();
    if (!old.isEmpty() || !languages.selected.isEmpty()) {
        if (auto* translator = ensureTranslator()) translator->apply(normalizedLanguage(QSettings().value(languageKey).toString()));
        for (auto* window : QApplication::topLevelWidgets()) translateWidgetTree(window);
    }
    notifyGeneralSettingsChanged();
}
void initializeGeneralSettings(EditorWorkspace* editor) {
    installDialogWindowDecorations();
    readLanguages();
    Q_UNUSED(editor); // MainWindow owns editor/plugin/page lifecycle integration.
    if (auto* translator = ensureTranslator()) {
        translator->apply(normalizedLanguage(QSettings().value(QLatin1String(languageKey), QStringLiteral("zh")).toString()));
    }
    notifyGeneralSettingsChanged();
}

bool applyApplicationLanguage(const QString& value) {
    const auto requested = value.trimmed().toLower();
    if (requested != QLatin1String("zh") && requested != QLatin1String("en") && !languages.packs.contains(requested)) return false;
    const bool saved = persist(languageKey, requested);
    readLanguages();
    if (auto* translator = ensureTranslator()) translator->apply(normalizedLanguage(requested));
    // No palette, style sheet, font, icon, QLocale default, or graph changes here.
    notifyGeneralSettingsChanged();
    if (qApp) for (auto* window : QApplication::topLevelWidgets()) translateWidgetTree(window);
    return saved;
}

bool setPluginLanguage(const QString& value) {
    const auto requested = value.trimmed().toLower();
    if (!requested.isEmpty() && requested != QLatin1String("zh") && requested != QLatin1String("en") && !languages.pluginLocales.contains(requested)) return false;
    const bool saved = persist(pluginLanguageKey, requested);
    notifyGeneralSettingsChanged();
    return saved;
}

bool setPluginsEnabledPreference(bool enabled) {
    const bool saved = persist(pluginsEnabledKey, enabled);
    reloadPluginLanguages();
    return saved;
}

bool setNoPreload(bool disabled) {
    const bool saved = persist(noPreloadKey, disabled);
    notifyGeneralSettingsChanged();
    return saved;
}

QString localize(const QString& text) {
    const QMutexLocker lock(&languageStateMutex);
    return translated(text, applicationLanguage());
}
QString languagePackKey(const QString& source) { return stableLanguageKey(canonicalSource(source)); }
QMap<QString, QString> languagePackCatalog() {
    QMap<QString, QString> catalog;
    for (auto it = translations().cbegin(); it != translations().cend(); ++it) catalog.insert(it.key(), it.value());
    return catalog;
}

QString builtInUiVocabulary(const QString& text) {
    const auto source = canonicalSource(text);
    const auto found = translations().constFind(source);
    if (found == translations().cend()) return {};
    return source + ' ' + found.value() + ' ' + localize(source);
}

QString localizedText(const QString& source, const QStringList& arguments) { return renderTemplate(source, arguments); }

void setLocalizedText(QObject* object, const QString& source, const QStringList& arguments, const char* property) {
    if (!object || !property) return;
    const auto key = QString::fromLatin1(property);
    const auto value = displayText(object, key, renderTemplate(source, arguments));
    auto templates = object->property(templatesProperty).toMap();
    templates.insert(key, QVariantMap{{QStringLiteral("source"), canonicalSource(source)},
                                     {QStringLiteral("arguments"), arguments}});
    object->setProperty(templatesProperty, templates);
    auto rendered = object->property(renderedProperty).toMap();
    rendered.insert(key, value);
    object->setProperty(renderedProperty, rendered);
    const QSignalBlocker blocker(object);
    object->setProperty(property, value);
}

void translateWidgetTree(QWidget* root) {
    if (!root) return;
    // Text setters can rebuild descendants, e.g. a QMessageBox label's document.
    // Guard the entire snapshot before translating any ancestor.
    QList<QPointer<QObject>> objects{root};
    for (auto* object : root->findChildren<QObject*>()) objects.append(object);
    for (const auto& guarded : std::as_const(objects)) {
        auto* object = guarded.data();
        if (!object) continue;
        translateProperties(object);
        if (auto* combo = qobject_cast<QComboBox*>(object); combo && !combo->isEditable()
            && combo->property(translationItemsProperty).toBool() && !combo->property(translationDataProperty).toBool()
            && qobject_cast<QStandardItemModel*>(combo->model())) {
            const QSignalBlocker block(combo);
            for (int row = 0; row < combo->count(); ++row) {
                constexpr int sourceRole = Qt::UserRole + 0x720;
                constexpr int renderedRole = sourceRole + 1;
                const auto text = combo->itemText(row);
                auto source = combo->itemData(row, sourceRole).toString();
                if (!combo->itemData(row, sourceRole).isValid() || text != combo->itemData(row, renderedRole).toString())
                    source = canonicalSource(text);
                const auto translatedText = localize(source);
                combo->setItemData(row, source, sourceRole);
                combo->setItemData(row, translatedText, renderedRole);
                if (text != translatedText) combo->setItemText(row, translatedText);
            }
        }
        if (auto* list = qobject_cast<QListWidget*>(object); list
            && (list->objectName() == QLatin1String("main_navigation") || list->objectName() == QLatin1String("settings_categories"))
            && !list->property(translationDataProperty).toBool()) {
            for (int row = 0; row < list->count(); ++row) {
                auto* item = list->item(row);
                // UserRole is the route. UserRole+1 remains the original label.
                const auto source = item->data(Qt::UserRole + 1).toString();
                if (!item->text().isEmpty()) item->setText(localize(source.isEmpty() ? item->text() : source));
                item->setToolTip(localize(source.isEmpty() ? item->toolTip() : source));
                item->setData(Qt::AccessibleTextRole, localize(source.isEmpty() ? item->data(Qt::AccessibleTextRole).toString() : source));
            }
        }
        if (auto* tabs = qobject_cast<QTabWidget*>(object); tabs && !tabs->property(translationDataProperty).toBool()) {
            auto cache = tabs->property("ffmpegpp.i18nTabs").toList();
            cache.resize(tabs->count());
            const QSignalBlocker blocker(tabs);
            for (int index = 0; index < tabs->count(); ++index) {
                auto entry = cache[index].toMap();
                for (const auto* name : {"text", "toolTip"}) {
                    const auto key = QString::fromLatin1(name);
                    const auto lastKey = key + QStringLiteral("Rendered");
                    const auto current = key == QLatin1String("text") ? tabs->tabText(index) : tabs->tabToolTip(index);
                    if (!entry.contains(key) || current != entry.value(lastKey).toString()) entry.insert(key, canonicalSource(current));
                    const auto value = localize(entry.value(key).toString());
                    if (key == QLatin1String("text")) tabs->setTabText(index, value); else tabs->setTabToolTip(index, value);
                    entry.insert(lastKey, value);
                }
                cache[index] = entry;
            }
            tabs->setProperty("ffmpegpp.i18nTabs", cache);
        }
    }
}

QWidget* createGeneralSettingsPanel(EditorWorkspace* editor, QWidget* parent) {
    if (!existingTranslator()) initializeGeneralSettings(editor);
    return new GeneralSettingsPanel(editor, parent);
}

QWidget* createExperimentalSettingsPanel(EditorWorkspace* editor, QWidget* parent) {
    return new ExperimentalSettingsPanel(editor, parent);
}

void filterGeneralSettingsPanel(QWidget* panel, const QString& query) {
    if (panel) panel->setVisible(filterSettingsPanel(panel, query) >= 0);
}

} // namespace ffmpegpp::app
