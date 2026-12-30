#include "wrapping_checkbox.h"
#include "ai_settings.h"
#include "combo_row.h"
#include "ai_provider_store.h"
#include "general_settings.h"
#include "settings_search.h"

#include <QApplication>
#include <QCheckBox>
#include <QComboBox>
#include <QElapsedTimer>
#include <QDialog>
#include <QDialogButtonBox>
#include <QEvent>
#include <QFormLayout>
#include <QFrame>
#include <QFutureWatcher>
#include <QtConcurrent/QtConcurrentRun>
#include <QGridLayout>
#include <QGroupBox>
#include <QHBoxLayout>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QJsonParseError>
#include <QLabel>
#include <QLineEdit>
#include <QListWidget>
#include <QLocale>
#include <QMessageBox>
#include <QNetworkAccessManager>
#include <QNetworkProxy>
#include <QNetworkReply>
#include <QNetworkRequest>
#include <QPointer>
#include <QPushButton>
#include <QRegularExpression>
#include <QScrollArea>
#include <QSettings>
#include <QSet>
#include <QSignalBlocker>
#include <QSizePolicy>
#include <QTimer>
#include <QToolButton>
#include <QUuid>
#include <QUrl>
#include <QVBoxLayout>

#include <algorithm>
#include <cmath>
#include <optional>
#include <utility>

namespace ffmpegpp::app {
namespace {

constexpr auto kSelectedKey = "ai/selectedProviderId";
constexpr qint64 kMaxResponseBytes = 2 * 1024 * 1024;
constexpr int kDefaultTimeoutSeconds = 10;

struct Header {
    QString name;
    QString value;
};

struct Profile {
    QString id = QUuid::createUuid().toString(QUuid::WithoutBraces);
    QString name;
    QString group;
    QJsonObject original;
    bool enabled = true;
    QString protocol = QStringLiteral("openai");
    QString apiUrl;
    QString apiPath = QStringLiteral("/chat/completions");
    QString apiKey;
    QStringList apiKeys;
    bool multiKeyEnabled = false;
    QString proxyUrl;
    QList<Header> headers;
    QString model;
    QStringList models;
    QJsonArray modelSettings;
    bool responsesApi = false;
    int timeoutSeconds = kDefaultTimeoutSeconds;
    int contextWindow = 128000;
    int maxTokens = 4096;
    double temperature = 0.3;
};

QJsonObject toJson(const Profile& profile) {
    QJsonArray headers;
    for (const auto& header : profile.headers) {
        headers.append(QJsonObject{{QStringLiteral("name"), header.name},
                                   {QStringLiteral("value"), header.value}});
    }
    QJsonObject result = profile.original;
    const QJsonObject fields{{QStringLiteral("id"), profile.id},
            {QStringLiteral("name"), profile.name},
            {QStringLiteral("group"), profile.group},
            {QStringLiteral("enabled"), profile.enabled},
            {QStringLiteral("provider"), profile.protocol},
            {QStringLiteral("api_url"), profile.apiUrl},
            {QStringLiteral("api_path"), profile.apiPath},
            {QStringLiteral("api_key"), profile.apiKey},
            {QStringLiteral("api_keys"), QJsonArray::fromStringList(profile.apiKeys)},
            {QStringLiteral("multi_key_enabled"), profile.multiKeyEnabled},
            {QStringLiteral("proxy_url"), profile.proxyUrl},
            {QStringLiteral("headers"), headers},
            {QStringLiteral("model"), profile.model},
            {QStringLiteral("models"), QJsonArray::fromStringList(profile.models)},
            {QStringLiteral("model_settings"), profile.modelSettings},
            {QStringLiteral("use_responses_api"), profile.responsesApi},
            {QStringLiteral("timeout_seconds"), profile.timeoutSeconds},
            {QStringLiteral("context_window"), profile.contextWindow},
            {QStringLiteral("max_tokens"), profile.maxTokens},
            {QStringLiteral("temperature"), profile.temperature}};
    for (auto it = fields.begin(); it != fields.end(); ++it) result.insert(it.key(), it.value());
    return result;
}

Profile fromJson(const QJsonObject& object) {
    Profile profile;
    profile.original = object;
    profile.group = object.value(QStringLiteral("group")).toString();
    profile.modelSettings = object.value(QStringLiteral("model_settings")).toArray();
    profile.multiKeyEnabled = object.value(QStringLiteral("multi_key_enabled")).toBool();
    for (const auto& key : object.value(QStringLiteral("api_keys")).toArray())
        if (key.isString() && !key.toString().trimmed().isEmpty()) profile.apiKeys.append(key.toString());
    profile.id = object.value(QStringLiteral("id")).toString();
    profile.name = object.value(QStringLiteral("name")).toString();
    profile.enabled = object.value(QStringLiteral("enabled")).toBool(true);
    profile.protocol = object.value(QStringLiteral("provider")).toString(QStringLiteral("openai"));
    profile.apiUrl = object.value(QStringLiteral("api_url")).toString();
    profile.apiPath = object.value(QStringLiteral("api_path")).toString();
    profile.apiKey = object.value(QStringLiteral("api_key")).toString();
    profile.proxyUrl = object.value(QStringLiteral("proxy_url")).toString();
    for (const auto& value : object.value(QStringLiteral("headers")).toArray()) {
        const auto header = value.toObject();
        profile.headers.append({header.value(QStringLiteral("name")).toString(),
                                header.value(QStringLiteral("value")).toString()});
    }
    profile.model = object.value(QStringLiteral("model")).toString();
    QSet<QString> modelIds;
    for (const auto& value : object.value(QStringLiteral("models")).toArray()) {
        const auto id = value.toString().trimmed();
        if (value.isString() && !id.isEmpty() && !modelIds.contains(id)) {
            modelIds.insert(id);
            profile.models.append(id);
        }
    }
    if (!profile.model.isEmpty() && !profile.models.contains(profile.model)) profile.models.append(profile.model);
    profile.responsesApi = object.value(QStringLiteral("use_responses_api")).toBool();
    profile.timeoutSeconds = object.value(QStringLiteral("timeout_seconds")).toInt(kDefaultTimeoutSeconds);
    profile.contextWindow = object.value(QStringLiteral("context_window")).toInt(128000);
    profile.maxTokens = object.value(QStringLiteral("max_tokens")).toInt(4096);
    profile.temperature = object.value(QStringLiteral("temperature")).toDouble(0.3);
    return profile;
}

bool hasWhitespace(const QString& text) {
    return std::any_of(text.cbegin(), text.cend(), [](QChar value) { return value.isSpace(); });
}

bool hasHeaderControl(const QString& text) {
    return std::any_of(text.cbegin(), text.cend(), [](QChar value) {
        return (value.unicode() < 0x20 && value != QLatin1Char('\t')) || value.unicode() == 0x7f;
    });
}

bool validHttpUrl(const QString& text, bool allowEmpty = false) {
    if (text.isEmpty()) return allowEmpty;
    const QUrl url(text, QUrl::StrictMode);
    const int port = url.port(url.scheme() == QStringLiteral("https") ? 443 : 80);
    return url.isValid() && (url.scheme() == QStringLiteral("http") || url.scheme() == QStringLiteral("https")) &&
           !url.host().isEmpty() && url.userInfo().isEmpty() && port > 0 && port <= 65535 &&
           !hasWhitespace(text) && !hasHeaderControl(text) && !url.hasFragment();
}

bool validApiPath(const QString& text) {
    if (text.isEmpty()) return true;
    const QUrl path(text, QUrl::StrictMode);
    return path.isValid() && path.isRelative() && path.authority().isEmpty() &&
           !text.startsWith(QStringLiteral("//")) && !path.hasFragment() && !hasWhitespace(text);
}

// Mirrors aiModelListUri: custom apiPath is not a discovery base, versioned and
// gateway prefixes and query parameters survive; only known final routes strip.
QUrl modelListUrl(const Profile& profile) {
    QUrl url(profile.apiUrl, QUrl::StrictMode);
    auto path = url.path(QUrl::FullyEncoded);
    path.remove(QRegularExpression(QStringLiteral("/+$")));
    path.remove(QRegularExpression(QStringLiteral("/(chat/completions|messages|responses)$")));
    if (profile.protocol == QStringLiteral("anthropic") &&
        !QRegularExpression(QStringLiteral("/v[0-9]+$")).match(path).hasMatch()) {
        path += QStringLiteral("/v1");
    }
    url.setPath(path + QStringLiteral("/models"), QUrl::StrictMode);
    url.setFragment({});
    return url;
}

QLabel* makeLabel(const QString& text, QWidget* parent, const char* name, bool muted = false) {
    auto* label = new QLabel(text, parent);
    label->setObjectName(QLatin1String(name));
    label->setTextFormat(Qt::PlainText);
    label->setSizePolicy(QSizePolicy::Ignored, QSizePolicy::Preferred);
    label->setWordWrap(true);
    if (muted) label->setProperty("role", QStringLiteral("muted"));
    return label;
}

QLineEdit* makeEdit(QWidget* parent, const char* name, const QString& accessibleName, bool secret = false) {
    auto* edit = new QLineEdit(parent);
    edit->setObjectName(QLatin1String(name));
    edit->setAccessibleName(accessibleName);
    edit->setMinimumWidth(0);
    if (secret) {
        edit->setEchoMode(QLineEdit::Password);
        edit->setInputMethodHints(Qt::ImhHiddenText | Qt::ImhSensitiveData | Qt::ImhNoPredictiveText);
    }
    return edit;
}

QPushButton* makeButton(const QString& text, QWidget* parent, const char* name) {
    auto* button = new QPushButton(text, parent);
    button->setObjectName(QLatin1String(name));
    button->setAccessibleName(text);
    return button;
}

void addField(QFormLayout* form, const QString& text, QWidget* field) {
    auto* group = new QWidget(form->parentWidget());
    auto* column = new QVBoxLayout(group);
    column->setContentsMargins(0, 0, 0, 0);
    column->setSpacing(4);
    auto* label = new QLabel(text, group);
    label->setTextFormat(Qt::PlainText);
    label->setWordWrap(true);
    label->setMinimumWidth(0);
    label->setBuddy(field);
    if (auto* combo = qobject_cast<QComboBox*>(field)) {
        column->addLayout(theme::comboRow(combo, label));
    } else {
        column->addWidget(label);
        column->addWidget(field);
    }
    auto* error = makeLabel({}, group, "ai_field_error");
    error->setProperty("role", "error");
    error->hide();
    column->addWidget(error);
    form->addRow(group);
}

class AiSettingsPanel final : public QFrame {
public:
    explicit AiSettingsPanel(QWidget* parent) : QFrame(parent) {
        setObjectName(QStringLiteral("ai_settings_panel"));
        setProperty(general_settings::searchKeywordsProperty, settingsPanelKeywords(objectName()));
        setAccessibleName(QStringLiteral("AI 提供商设置"));
        setProperty("role", QStringLiteral("surface"));
        auto* content = this;
        auto* layout = new QVBoxLayout(content);
        layout->setContentsMargins(20, 20, 20, 20);
        layout->setSpacing(12);
        layout->addWidget(makeLabel(QStringLiteral("AI 提供商"), content, "ai_heading"));
        layout->addWidget(makeLabel(
            QStringLiteral("管理聊天与 AI 图编辑使用的提供商和模型。保存、启用或选中配置不会发出网络请求。"),
            content, "ai_feature_boundary", true));

        auto* providers = new QGroupBox(QStringLiteral("提供商配置"), content);
        auto* providersLayout = new QVBoxLayout(providers);
        selected_ = makeLabel({}, providers, "ai_selected_provider");
        selected_->setProperty("ffmpegpp.i18nData", true);
        providersLayout->addWidget(selected_);
        list_ = new QListWidget(providers);
        list_->setObjectName(QStringLiteral("ai_provider_list"));
        list_->setAccessibleName(QStringLiteral("已保存的提供商；选择条目进行编辑"));
        list_->setMinimumHeight(90);
        list_->setMaximumHeight(180);
        list_->setTextElideMode(Qt::ElideRight);
        providersLayout->addWidget(list_);
        auto* providerButtons = new QGridLayout;
        add_ = makeButton(QStringLiteral("添加提供商"), providers, "ai_add_provider");
        use_ = makeButton(QStringLiteral("设为当前"), providers, "ai_select_provider");
        remove_ = makeButton(QStringLiteral("删除提供商"), providers, "ai_delete_provider");
        providerButtons->addWidget(add_, 0, 0);
        providerButtons->addWidget(use_, 0, 1);
        providerButtons->addWidget(remove_, 1, 0, 1, 2);
        providersLayout->addLayout(providerButtons);
        layout->addWidget(providers);

        editor_ = new QGroupBox(QStringLiteral("编辑配置"), content);
        auto* editorLayout = new QVBoxLayout(editor_);
        auto* form = new QFormLayout;
        form->setRowWrapPolicy(QFormLayout::WrapAllRows);
        form->setFieldGrowthPolicy(QFormLayout::AllNonFixedFieldsGrow);
        name_ = makeEdit(editor_, "ai_provider_name", QStringLiteral("提供商名称"));
        addField(form, QStringLiteral("提供商名称"), name_);
        group_ = makeEdit(editor_, "ai_provider_group", QStringLiteral("提供商分组；空为未分组"));
        addField(form, QStringLiteral("分组（空为未分组）"), group_);
        preset_ = new QComboBox(editor_);
        preset_->setObjectName(QStringLiteral("ai_provider_preset"));
        preset_->setProperty("ffmpegpp.i18nItems", true);
        preset_->setAccessibleName(QStringLiteral("提供商预设"));
        preset_->addItem(QStringLiteral("选择端点预设"), QString{});
        preset_->addItem(QStringLiteral("OpenAI"), QStringLiteral("openai"));
        preset_->addItem(QStringLiteral("Anthropic"), QStringLiteral("anthropic"));
        preset_->addItem(QStringLiteral("DeepSeek"), QStringLiteral("deepseek"));
        preset_->addItem(QStringLiteral("Ollama"), QStringLiteral("ollama"));
        addField(form, QStringLiteral("端点预设（不预填模型）"), preset_);
        enabled_ = new theme::WrappingCheckBox(QStringLiteral("启用此提供商"), editor_);
        enabled_->setObjectName(QStringLiteral("ai_provider_enabled"));
        enabled_->setAccessibleName(QStringLiteral("启用此提供商，保存后生效"));
        form->addRow(enabled_);
        protocol_ = new QComboBox(editor_);
        protocol_->setObjectName(QStringLiteral("ai_protocol"));
        protocol_->setProperty("ffmpegpp.i18nItems", true);
        protocol_->addItem(QStringLiteral("OpenAI 兼容"), QStringLiteral("openai"));
        protocol_->addItem(QStringLiteral("Anthropic"), QStringLiteral("anthropic"));
        protocol_->setAccessibleName(QStringLiteral("API 格式"));
        addField(form, QStringLiteral("API 格式"), protocol_);
        url_ = makeEdit(editor_, "ai_base_url", QStringLiteral("API 地址"));
        url_->setPlaceholderText(QStringLiteral("https://api.example.com/v1"));
        addField(form, QStringLiteral("API 地址（Base URL 或完整请求地址）"), url_);
        key_ = makeEdit(editor_, "ai_api_key", QStringLiteral("API Key；本机无认证接口可留空"), true);
        addField(form, QStringLiteral("API Key（本机无认证接口可留空）"), key_);
        multiKey_ = new theme::WrappingCheckBox(QStringLiteral("启用多 Key 轮换"), editor_);
        multiKey_->setObjectName(QStringLiteral("ai_multi_key_enabled"));
        form->addRow(multiKey_);
        keysHost_ = new QWidget(editor_);
        keysLayout_ = new QVBoxLayout(keysHost_);
        keysLayout_->setContentsMargins(0, 0, 0, 0);
        addField(form, QStringLiteral("轮换 Keys（每次请求依次使用；空列表回退单 Key）"), keysHost_);
        auto* addKey = makeButton(QStringLiteral("添加 API Key"), editor_, "ai_add_key");
        form->addRow(addKey);
        connect(addKey, &QPushButton::clicked, this, [this] { addKeyRow({}); markConnectionDirty(); });
        connect(multiKey_, &QCheckBox::toggled, this, [this](bool enabled) { keysHost_->setEnabled(enabled); markConnectionDirty(); });
        model_ = new QComboBox(editor_);
        model_->setObjectName(QStringLiteral("ai_model"));
        model_->setProperty("ffmpegpp.i18nData", true);
        model_->setAccessibleName(QStringLiteral("当前模型 ID；可输入自定义模型"));
        model_->setEditable(true);
        model_->setInsertPolicy(QComboBox::NoInsert);
        model_->setSizeAdjustPolicy(QComboBox::AdjustToMinimumContentsLengthWithIcon);
        model_->setMinimumContentsLength(1);
        model_->setMinimumWidth(0);
        model_->lineEdit()->setPlaceholderText(QStringLiteral("输入模型 ID，或获取模型列表"));
        addField(form, QStringLiteral("当前模型 ID（保存前必填）"), model_);
        modelCount_ = makeLabel({}, editor_, "ai_model_count", true);
        form->addRow(modelCount_);
        modelsList_ = new QListWidget(editor_);
        modelsList_->setObjectName(QStringLiteral("ai_models_list"));
        modelsList_->setAccessibleName(QStringLiteral("模型管理列表，包含已停用模型"));
        modelsList_->setMinimumHeight(70);
        modelsList_->setMaximumHeight(160);
        modelsList_->setMinimumWidth(0);
        modelsList_->setTextElideMode(Qt::ElideRight);
        form->addRow(modelsList_);
        auto* modelActions = new QWidget(editor_);
        auto* modelButtons = new QGridLayout(modelActions);
        modelButtons->setContentsMargins(0, 0, 0, 0);
        auto* addModel = makeButton(QStringLiteral("添加模型"), modelActions, "ai_add_model");
        auto* editModel = makeButton(QStringLiteral("编辑模型"), modelActions, "ai_edit_model");
        auto* toggleModel = makeButton(QStringLiteral("启用 / 停用"), modelActions, "ai_toggle_model");
        auto* removeModel = makeButton(QStringLiteral("删除模型"), modelActions, "ai_remove_model");
        auto* clearModels = makeButton(QStringLiteral("清空模型"), modelActions, "ai_clear_models");
        modelButtons->addWidget(addModel, 0, 0); modelButtons->addWidget(editModel, 0, 1);
        modelButtons->addWidget(toggleModel, 1, 0); modelButtons->addWidget(removeModel, 1, 1);
        modelButtons->addWidget(clearModels, 2, 0, 1, 2);
        form->addRow(modelActions);
        connect(addModel, &QPushButton::clicked, this, [this] { editModelEntry(-1); });
        connect(editModel, &QPushButton::clicked, this, [this] { editModelEntry(modelsList_->currentRow()); });
        connect(modelsList_, &QListWidget::itemDoubleClicked, this, [this] { editModelEntry(modelsList_->currentRow()); });
        connect(toggleModel, &QPushButton::clicked, this, [this] { toggleModelEntry(); });
        connect(removeModel, &QPushButton::clicked, this, [this] { removeModelEntry(false); });
        connect(clearModels, &QPushButton::clicked, this, [this] { removeModelEntry(true); });
        timeout_ = makeEdit(editor_, "ai_timeout_seconds", QStringLiteral("连接与响应等待时间，秒，1 至 300"));
        addField(form, QStringLiteral("等待超时（秒，1–300；默认 10）"), timeout_);
        editorLayout->addLayout(form);
        generationSummary_ = makeLabel({}, editor_, "ai_generation_summary", true);
        generationSummary_->setProperty("ffmpegpp.i18nData", true);
        editorLayout->addWidget(generationSummary_);

        auto* advancedToggle = new QToolButton(editor_);
        advancedToggle_ = advancedToggle;
        advancedToggle->setText(QStringLiteral("高级参数"));
        advancedToggle->setToolTip(QStringLiteral("高级连接与生成参数"));
        advancedToggle->setObjectName(QStringLiteral("ai_advanced_toggle"));
        advancedToggle->setToolButtonStyle(Qt::ToolButtonTextBesideIcon);
        advancedToggle->setArrowType(Qt::RightArrow);
        advancedToggle->setCheckable(true);
        editorLayout->addWidget(advancedToggle);
        auto* advanced = new QWidget(editor_);
        advanced_ = advanced;
        auto* advancedForm = new QFormLayout(advanced);
        advancedForm->setContentsMargins(0, 0, 0, 0);
        advancedForm->setRowWrapPolicy(QFormLayout::WrapAllRows);
        advancedForm->setFieldGrowthPolicy(QFormLayout::AllNonFixedFieldsGrow);
        path_ = makeEdit(advanced, "ai_api_path", QStringLiteral("请求路径；完整地址时留空"));
        addField(advancedForm, QStringLiteral("请求路径（完整地址时留空）"), path_);
        responses_ = new theme::WrappingCheckBox(QStringLiteral("Responses API"), advanced);
        responses_->setObjectName(QStringLiteral("ai_responses_api"));
        responses_->setAccessibleName(QStringLiteral("使用 OpenAI Responses API"));
        advancedForm->addRow(responses_);
        proxy_ = makeEdit(advanced, "ai_proxy_url", QStringLiteral("HTTP 代理地址；留空直连"));
        proxy_->setPlaceholderText(QStringLiteral("http://127.0.0.1:7890"));
        addField(advancedForm, QStringLiteral("HTTP(S) 代理地址（留空直连）"), proxy_);
        headersHost_ = new QWidget(advanced);
        headersLayout_ = new QVBoxLayout(headersHost_);
        headersLayout_->setContentsMargins(0, 0, 0, 0);
        addField(advancedForm, QStringLiteral("自定义请求头（同名覆盖内置头；值隐藏）"), headersHost_);
        auto* addHeader = makeButton(QStringLiteral("添加请求头"), advanced, "ai_add_header");
        advancedForm->addRow(addHeader);
        context_ = makeEdit(advanced, "ai_context_window", QStringLiteral("上下文窗口"));
        addField(advancedForm, QStringLiteral("上下文窗口（正整数）"), context_);
        output_ = makeEdit(advanced, "ai_max_tokens", QStringLiteral("最大输出 Token"));
        addField(advancedForm, QStringLiteral("最大输出 Token（小于上下文）"), output_);
        temperature_ = makeEdit(advanced, "ai_temperature", QStringLiteral("温度，0 至 2"));
        addField(advancedForm, QStringLiteral("温度（0–2）"), temperature_);
        advanced->hide();
        editorLayout->addWidget(advanced);
        layout->addWidget(editor_);
        connect(advancedToggle, &QToolButton::toggled, this, [advanced, advancedToggle](bool open) {
            advanced->setVisible(open);
            advancedToggle->setArrowType(open ? Qt::DownArrow : Qt::RightArrow);
        });
        connect(addHeader, &QPushButton::clicked, this, [this] { addHeaderRow({}); markConnectionDirty(); });

        auto* saveButtons = new QHBoxLayout;
        save_ = makeButton(QStringLiteral("保存配置"), content, "ai_save_provider");
        revert_ = makeButton(QStringLiteral("还原更改"), content, "ai_revert_provider");
        save_->setProperty("role", "primary");
        saveButtons->addWidget(save_);
        saveButtons->addWidget(revert_);
        layout->addLayout(saveButtons);
        layout->addWidget(makeLabel(
            QStringLiteral("API Key、多 Key 和请求头值保存在系统凭据库，不写入普通设置。凭据库不可用或锁定时保存会明确失败；本机无认证接口可留空。"),
            content, "ai_credentials_notice", true));

        auto* connection = new QGroupBox(QStringLiteral("连接与模型"), content);
        auto* connectionLayout = new QVBoxLayout(connection);
        connectionLayout->addWidget(makeLabel(
            QStringLiteral("点击下方按钮会将此草稿的凭据发送至模型接口（GET /models）。测试连接只检查接口可达，不验证聊天或工具能力；获取的模型合并到草稿，保存后才写入配置。"),
            connection, "ai_connection_notice", true));
        auto* actions = new QGridLayout;
        test_ = makeButton(QStringLiteral("测试连接"), connection, "ai_test_connection");
        fetch_ = makeButton(QStringLiteral("获取模型列表"), connection, "ai_fetch_models");
        cancel_ = makeButton(QStringLiteral("取消请求"), connection, "ai_cancel_request");
        balance_ = makeButton(QStringLiteral("查询余额"), connection, "ai_fetch_balance");
        actions->addWidget(test_, 0, 0);
        actions->addWidget(fetch_, 0, 1);
        actions->addWidget(balance_, 1, 0);
        actions->addWidget(cancel_, 1, 1);
        connectionLayout->addLayout(actions);
        status_ = makeLabel({}, connection, "ai_status");
        status_->setAccessibleName(QStringLiteral("AI 设置操作结果"));
        connectionLayout->addWidget(status_);
        layout->addWidget(connection);

        for (auto* edit : {url_, key_, path_, proxy_, timeout_}) {
            connect(edit, &QLineEdit::textChanged, this, [this] { markConnectionDirty(); });
        }
        for (auto* edit : {name_, group_, context_, output_, temperature_}) {
            connect(edit, &QLineEdit::textChanged, this, [this] { markDirty(); });
        }
        connect(enabled_, &QCheckBox::toggled, this, [this] { markDirty(); });
        connect(model_, &QComboBox::editTextChanged, this, [this] { markDirty(); });
        connect(protocol_, &QComboBox::currentIndexChanged, this, [this] {
            if (loading_) return;
            const bool anthropic = protocol_->currentData().toString() == QStringLiteral("anthropic");
            if (anthropic) { const QSignalBlocker block(responses_); responses_->setChecked(false); }
            responses_->setEnabled(!anthropic);
            updateStandardPath(anthropic ? QStringLiteral("/messages") :
                               (responses_->isChecked() ? QStringLiteral("/responses") : QStringLiteral("/chat/completions")));
            markConnectionDirty();
        });
        connect(responses_, &QCheckBox::toggled, this, [this](bool enabled) {
            if (loading_) return;
            updateStandardPath(enabled ? QStringLiteral("/responses") : QStringLiteral("/chat/completions"));
            markConnectionDirty();
        });
        connect(add_, &QPushButton::clicked, this, [this] {
            if (!canLeaveDraft()) return;
            { const QSignalBlocker block(list_); list_->setCurrentRow(-1); }
            loadDraft(Profile{});
            name_->setFocus();
        });
        connect(list_, &QListWidget::currentRowChanged, this, [this](int row) {
            if (loading_ || row < 0 || row >= profiles_.size()) return;
            if (!canLeaveDraft()) {
                const QSignalBlocker block(list_);
                list_->setCurrentRow(indexOf(draftId_));
                return;
            }
            loadDraft(profiles_.at(row));
        });
        connect(preset_, &QComboBox::currentIndexChanged, this, [this] { applyPreset(); });
        connect(balance_, &QPushButton::clicked, this, [this] { startBalance(); });
        connect(save_, &QPushButton::clicked, this, [this] { saveDraft(); });
        connect(revert_, &QPushButton::clicked, this, [this] {
            const auto index = indexOf(draftId_);
            loadDraft(index < 0 ? Profile{} : profiles_.at(index));
            setStatus(QStringLiteral("已还原为保存的配置。"), "idle");
        });
        connect(use_, &QPushButton::clicked, this, [this] { selectProvider(); });
        connect(remove_, &QPushButton::clicked, this, [this] { deleteProvider(); });
        connect(test_, &QPushButton::clicked, this, [this] { startRequest(false); });
        connect(fetch_, &QPushButton::clicked, this, [this] { startRequest(true); });
        connect(cancel_, &QPushButton::clicked, this, [this] { cancelRequest(); });
        timeoutTimer_ = new QTimer(this);
        timeoutTimer_->setSingleShot(true);
        connect(timeoutTimer_, &QTimer::timeout, this, [this] {
            if (!reply_) return;
            requestFailure_ = requestBalance_ ? QStringLiteral("余额查询超时，请重试。")
                                              : QStringLiteral("请求超时；可调整等待时间后重试。原有模型列表未改变。");
            reply_->abort();
        });
        restore();
    }

    void changeEvent(QEvent* event) override {
        QFrame::changeEvent(event);
        if (event->type() != QEvent::LanguageChange || !generationSummary_) return;
        // Only presentation changes here. Rebuilding the model combo would reset
        // its custom ID, cursor and validation state while a draft is being edited.
        updateGenerationSummary();
        refreshItemLabels();
    }

    ~AiSettingsPanel() override {
        if (reply_) {
            disconnect(reply_, nullptr, this, nullptr);
            reply_->abort();
        }
    }

private:
    struct HeaderRow {
        QWidget* widget = nullptr;
        QLineEdit* name = nullptr;
        QLineEdit* value = nullptr;
    };

    void addHeaderRow(const Header& header) {
        HeaderRow row;
        row.widget = new QWidget(headersHost_);
        auto* form = new QFormLayout(row.widget);
        form->setContentsMargins(0, 0, 0, 0);
        form->setRowWrapPolicy(QFormLayout::WrapAllRows);
        form->setFieldGrowthPolicy(QFormLayout::AllNonFixedFieldsGrow);
        row.name = makeEdit(row.widget, "ai_header_name", QStringLiteral("请求头名称"));
        row.name->setPlaceholderText(QStringLiteral("Header-Name"));
        row.name->setText(header.name);
        row.value = makeEdit(row.widget, "ai_header_value", QStringLiteral("请求头值；隐藏输入"), true);
        row.value->setText(header.value);
        addField(form, QStringLiteral("名称"), row.name);
        addField(form, QStringLiteral("值"), row.value);
        auto* remove = makeButton(QStringLiteral("移除此请求头"), row.widget, "ai_remove_header");
        form->addRow(remove);
        headersLayout_->addWidget(row.widget);
        headerRows_.append(row);
        for (auto* edit : {row.name, row.value}) {
            connect(edit, &QLineEdit::textChanged, this, [this] { markConnectionDirty(); });
        }
        connect(remove, &QPushButton::clicked, this, [this, widget = row.widget] {
            headerRows_.removeIf([widget](const HeaderRow& value) { return value.widget == widget; });
            headersLayout_->removeWidget(widget);
            delete widget;
            markConnectionDirty();
        });
    }

    struct KeyRow { QWidget* widget = nullptr; QLineEdit* edit = nullptr; };

    void addKeyRow(const QString& value) {
        auto* row = new QWidget(keysHost_);
        auto* layout = new QHBoxLayout(row);
        layout->setContentsMargins(0, 0, 0, 0);
        auto* edit = makeEdit(row, "ai_rotation_key", QStringLiteral("轮换 API Key；隐藏输入"), true);
        edit->setText(value);
        auto* remove = makeButton(QStringLiteral("移除"), row, "ai_remove_key");
        layout->addWidget(edit, 1); layout->addWidget(remove);
        keyRows_.append({row, edit}); keysLayout_->addWidget(row);
        connect(edit, &QLineEdit::textChanged, this, [this] { markConnectionDirty(); });
        connect(remove, &QPushButton::clicked, this, [this, row] {
            keyRows_.removeIf([row](const KeyRow& item) { return item.widget == row; });
            delete row; markConnectionDirty();
        });
    }

    void applyPreset() {
        if (loading_) return;
        const auto preset = preset_->currentData().toString();
        if (preset.isEmpty()) return;
        protocol_->setCurrentIndex(preset == QStringLiteral("anthropic") ? 1 : 0);
        responses_->setChecked(false);
        const auto endpoint = preset == QStringLiteral("anthropic") ? QStringLiteral("https://api.anthropic.com/v1") :
            preset == QStringLiteral("deepseek") ? QStringLiteral("https://api.deepseek.com/v1") :
            preset == QStringLiteral("ollama") ? QStringLiteral("http://localhost:11434/v1") : QStringLiteral("https://api.openai.com/v1");
        url_->setText(endpoint);
        path_->setText(preset == QStringLiteral("anthropic") ? QStringLiteral("/messages") : QStringLiteral("/chat/completions"));
        context_->setText(preset == QStringLiteral("anthropic") ? QStringLiteral("200000") :
            preset == QStringLiteral("deepseek") ? QStringLiteral("64000") :
            preset == QStringLiteral("ollama") ? QStringLiteral("8192") : QStringLiteral("128000"));
        model_->setEditText(modelIds_.isEmpty() ? QString{} : modelIds_.first());
        markDirty();
        setStatus(QStringLiteral("已应用端点预设。模型须从接口获取或手动填写；保存后生效。"), "idle");
    }

    static QJsonObject newModel(const QString& id, bool infer = false) {
        QJsonArray caps{QStringLiteral("chat")};
        QJsonArray inputs{QStringLiteral("text")};
        if (infer) {
            const auto lower = id.toLower();
            if (lower.contains(QStringLiteral("embed"))) caps = {QStringLiteral("embedding")};
            else {
                caps.append(QStringLiteral("tools"));
                if (lower.contains(QStringLiteral("vision")) || lower.contains(QStringLiteral("-vl")) ||
                    lower.contains(QStringLiteral("4o")) || lower.contains(QStringLiteral("gemini")) || lower.contains(QStringLiteral("claude"))) {
                    caps.append(QStringLiteral("vision")); inputs.append(QStringLiteral("image"));
                }
                if (lower.contains(QStringLiteral("think")) || lower.contains(QStringLiteral("reason")) ||
                    lower.startsWith(QStringLiteral("o1")) || lower.startsWith(QStringLiteral("o3")) || lower.contains(QStringLiteral("r1")))
                    caps.append(QStringLiteral("reasoning"));
            }
        }
        return {{QStringLiteral("id"), id}, {QStringLiteral("display_name"), QString{}},
            {QStringLiteral("enabled"), true}, {QStringLiteral("capabilities"), caps},
            {QStringLiteral("input_modalities"), inputs}, {QStringLiteral("output_modalities"), QJsonArray{QStringLiteral("text")}},
            {QStringLiteral("context_window"), QJsonValue::Null}, {QStringLiteral("max_tokens"), QJsonValue::Null},
            {QStringLiteral("temperature"), QJsonValue::Null}, {QStringLiteral("top_p"), QJsonValue::Null}};
    }

    void synchronizeModels() {
        QSet<QString> known;
        for (const auto& value : modelSettings_) known.insert(value.toObject().value(QStringLiteral("id")).toString());
        for (const auto& id : std::as_const(modelIds_)) if (!known.contains(id)) { modelSettings_.append(newModel(id)); known.insert(id); }
    }

    void refreshModels(const QString& requested) {
        synchronizeModels();
        const auto oldRow = modelsList_->currentRow();
        modelsList_->clear();
        QStringList enabled;
        for (const auto& value : modelSettings_) {
            const auto m = value.toObject();
            const auto id = m.value(QStringLiteral("id")).toString();
            const auto name = m.value(QStringLiteral("display_name")).toString().trimmed();
            auto* item = new QListWidgetItem(modelsList_);
            item->setData(Qt::UserRole, id);
            item->setData(Qt::UserRole + 1, name.isEmpty() ? id : name + QStringLiteral(" · ") + id);
            item->setData(Qt::UserRole + 2, m.value(QStringLiteral("enabled")).toBool(true));
            if (m.value(QStringLiteral("enabled")).toBool(true)) enabled.append(id);
        }
        if (modelsList_->count()) modelsList_->setCurrentRow(std::clamp(oldRow, 0, modelsList_->count() - 1));
        const QSignalBlocker block(model_);
        model_->clear(); model_->addItems(enabled);
        const bool disabled = modelIds_.contains(requested) && !enabled.contains(requested);
        model_->setEditText(disabled || requested.isEmpty() ? (enabled.isEmpty() ? QString{} : enabled.first()) : requested);
        setLocalizedText(modelCount_, QStringLiteral("草稿模型列表：%1 个，%2 个启用；停用模型不参与当前路由。"),
                         {QLocale().toString(modelIds_.size()), QLocale().toString(enabled.size())});
        refreshItemLabels();
    }

    void toggleModelEntry() {
        const auto row = modelsList_->currentRow();
        if (row < 0 || row >= modelSettings_.size()) return;
        auto model = modelSettings_.at(row).toObject();
        model.insert(QStringLiteral("enabled"), !model.value(QStringLiteral("enabled")).toBool(true));
        modelSettings_[row] = model;
        refreshModels(model_->currentText()); markDirty();
    }

    void removeModelEntry(bool all) {
        const auto row = modelsList_->currentRow();
        if (!all && (row < 0 || row >= modelSettings_.size())) return;
        if (all && QMessageBox::question(this, QStringLiteral("清空模型"),
            QStringLiteral("清空此提供商的模型列表和当前模型？保存后生效。"), QMessageBox::Yes | QMessageBox::No, QMessageBox::No) != QMessageBox::Yes) return;
        auto current = model_->currentText();
        if (all) { modelIds_.clear(); modelSettings_ = {}; current.clear(); clearedModels_ = true; }
        else {
            const auto id = modelSettings_.at(row).toObject().value(QStringLiteral("id")).toString();
            modelSettings_.removeAt(row); modelIds_.removeAll(id);
            if (modelIds_.isEmpty()) clearedModels_ = true;
            if (current == id) current = modelIds_.isEmpty() ? QString{} : modelIds_.first();
        }
        refreshModels(current); markDirty();
    }

    void editModelEntry(int row) {
        if (row >= modelSettings_.size()) return;
        const auto original = row < 0 ? newModel({}) : modelSettings_.at(row).toObject();
        QDialog dialog(this);
        dialog.setObjectName(QStringLiteral("ai_model_editor"));
        dialog.setWindowTitle(row < 0 ? QStringLiteral("添加模型") : QStringLiteral("编辑模型"));
        dialog.resize(480, 640);
        auto* layout = new QVBoxLayout(&dialog);
        layout->setContentsMargins(20, 20, 20, 16);
        layout->setSpacing(12);
        auto* scroll = new QScrollArea(&dialog); scroll->setWidgetResizable(true); scroll->setFrameShape(QFrame::NoFrame);
        auto* body = new QFrame(scroll);
        body->setProperty("role", "surface");
        auto* form = new QFormLayout(body); form->setRowWrapPolicy(QFormLayout::WrapAllRows);
        form->setContentsMargins(16, 16, 16, 16);
        form->setVerticalSpacing(10);
        auto* id = makeEdit(body, "ai_model_id", QStringLiteral("模型 ID")); id->setText(original.value(QStringLiteral("id")).toString());
        auto* displayName = makeEdit(body, "ai_model_display_name", QStringLiteral("模型显示名")); displayName->setText(original.value(QStringLiteral("display_name")).toString());
        addField(form, QStringLiteral("模型 ID"), id); addField(form, QStringLiteral("显示名称（空则使用 ID）"), displayName);
        auto* enabled = new theme::WrappingCheckBox(QStringLiteral("启用模型"), body); enabled->setObjectName(QStringLiteral("ai_model_enabled"));
        enabled->setChecked(original.value(QStringLiteral("enabled")).toBool(true)); form->addRow(enabled);
        QList<QCheckBox*> caps, inputs, outputs;
        const auto addChoices = [&](const QString& label, const QString& prefix, const QStringList& values, const QJsonArray& selected, QList<QCheckBox*>& boxes) {
            auto* group = new QWidget(body); auto* column = new QVBoxLayout(group); column->setContentsMargins(0, 0, 0, 0);
            for (const auto& value : values) { auto* box = new theme::WrappingCheckBox(value, group); box->setObjectName(prefix + value); box->setChecked(selected.contains(value)); boxes.append(box); column->addWidget(box); }
            addField(form, label, group);
        };
        addChoices(QStringLiteral("能力"), QStringLiteral("ai_model_cap_"), {QStringLiteral("chat"), QStringLiteral("vision"), QStringLiteral("tools"), QStringLiteral("embedding"), QStringLiteral("reasoning")}, original.value(QStringLiteral("capabilities")).toArray(), caps);
        auto inputValues = original.value(QStringLiteral("input_modalities")).toArray();
        if (original.value(QStringLiteral("capabilities")).toArray().contains(QStringLiteral("vision")) && !inputValues.contains(QStringLiteral("image"))) inputValues.append(QStringLiteral("image"));
        addChoices(QStringLiteral("输入模态（至少一种）"), QStringLiteral("ai_model_input_"), {QStringLiteral("text"), QStringLiteral("image"), QStringLiteral("voice")}, inputValues, inputs);
        addChoices(QStringLiteral("输出模态（至少一种）"), QStringLiteral("ai_model_output_"), {QStringLiteral("text"), QStringLiteral("image"), QStringLiteral("voice")}, original.value(QStringLiteral("output_modalities")).toArray(), outputs);
        QList<QLineEdit*> overrides;
        const QStringList fields{QStringLiteral("context_window"), QStringLiteral("max_tokens"), QStringLiteral("temperature"), QStringLiteral("top_p")};
        const QStringList labels{QStringLiteral("上下文覆盖"), QStringLiteral("最大输出覆盖"), QStringLiteral("温度覆盖（0–2）"), QStringLiteral("Top-P 覆盖（0–1）")};
        for (qsizetype i = 0; i < fields.size(); ++i) {
            auto* edit = makeEdit(body, qPrintable(QStringLiteral("ai_model_override_") + fields.at(i)), labels.at(i));
            edit->setPlaceholderText(QStringLiteral("留空继承提供商默认值"));
            const auto value = original.value(fields.at(i)); if (value.isDouble()) edit->setText(QString::number(value.toDouble(), 'g', 12));
            overrides.append(edit); addField(form, labels.at(i), edit);
        }
        auto* reset = makeButton(QStringLiteral("清除参数覆盖，恢复继承"), body, "ai_model_reset_overrides"); form->addRow(reset);
        connect(reset, &QPushButton::clicked, &dialog, [overrides] { for (auto* edit : overrides) edit->clear(); });
        auto* error = makeLabel({}, body, "ai_model_editor_error"); form->addRow(error);
        error->setProperty("role", "error");
        scroll->setWidget(body); layout->addWidget(scroll);
        body->setAutoFillBackground(false);
        auto* buttons = new QDialogButtonBox(QDialogButtonBox::Save | QDialogButtonBox::Cancel, &dialog);
        buttons->button(QDialogButtonBox::Save)->setProperty("role", "primary");
        buttons->button(QDialogButtonBox::Save)->setObjectName(QStringLiteral("ai_model_editor_save")); layout->addWidget(buttons);
        connect(buttons, &QDialogButtonBox::rejected, &dialog, &QDialog::reject);
        connect(buttons, &QDialogButtonBox::accepted, &dialog, [&] {
            const auto modelId = id->text().trimmed();
            if (modelId.isEmpty() || hasWhitespace(modelId) || hasHeaderControl(modelId) ||
                (modelIds_.contains(modelId) && modelId != original.value(QStringLiteral("id")).toString())) {
                error->setText(QStringLiteral("模型 ID 不能为空、含空白或与已有模型重复。")); return;
            }
            const auto selected = [](const QList<QCheckBox*>& boxes) { QJsonArray result; for (const auto* box : boxes) if (box->isChecked()) result.append(box->text()); return result; };
            const auto input = selected(inputs), output = selected(outputs);
            if (input.isEmpty() || output.isEmpty()) { error->setText(QStringLiteral("输入和输出至少选择一种模态。")); return; }
            auto capabilities = selected(caps);
            if (input.contains(QStringLiteral("image")) && !capabilities.contains(QStringLiteral("vision"))) capabilities.append(QStringLiteral("vision"));
            if (!input.contains(QStringLiteral("image"))) {
                QJsonArray filtered; for (const auto& cap : capabilities) if (cap.toString() != QStringLiteral("vision")) filtered.append(cap);
                capabilities = filtered;
            }
            if (capabilities.isEmpty()) capabilities.append(QStringLiteral("chat"));
            auto result = original;
            result.insert(QStringLiteral("id"), modelId); result.insert(QStringLiteral("display_name"), displayName->text().trimmed());
            result.insert(QStringLiteral("enabled"), enabled->isChecked()); result.insert(QStringLiteral("capabilities"), capabilities);
            result.insert(QStringLiteral("input_modalities"), input); result.insert(QStringLiteral("output_modalities"), output);
            for (qsizetype i = 0; i < fields.size(); ++i) {
                const auto raw = overrides.at(i)->text().trimmed();
                if (raw.isEmpty()) { result.insert(fields.at(i), QJsonValue::Null); continue; }
                bool ok = false; const auto number = raw.toDouble(&ok);
                if (!ok || !std::isfinite(number) || (i < 2 && (number <= 0 || number > 2147483647 || std::floor(number) != number)) ||
                    (i == 2 && (number < 0 || number > 2)) || (i == 3 && (number < 0 || number > 1))) {
                    error->setText(QStringLiteral("参数覆盖无效；Token 须为正整数，温度 0–2，Top-P 0–1。")); return;
                }
                result.insert(fields.at(i), number);
            }
            const auto window = result.value(QStringLiteral("context_window")).isNull() ? context_->text().toInt() : result.value(QStringLiteral("context_window")).toInt();
            const auto tokens = result.value(QStringLiteral("max_tokens")).isNull() ? output_->text().toInt() : result.value(QStringLiteral("max_tokens")).toInt();
            if (tokens >= window || tokens <= 0 || window <= 0) { error->setText(QStringLiteral("最大输出须小于上下文窗口。")); return; }
            auto current = model_->currentText();
            if (row < 0) { modelSettings_.append(result); modelIds_.append(modelId); if (current.isEmpty()) current = modelId; }
            else { const auto oldId = original.value(QStringLiteral("id")).toString(); modelSettings_[row] = result; modelIds_.replaceInStrings(QRegularExpression(QStringLiteral("^") + QRegularExpression::escape(oldId) + QStringLiteral("$")), modelId); if (current == oldId) current = modelId; }
            refreshModels(current); markDirty(); dialog.accept();
        });
        (void)dialog.exec();
    }

    struct LoadedProfiles { QJsonArray profiles; QString selected; QString error; };
    struct SaveResult { bool success; QString error; QString warning; };

    void restore() {
        credentialBusy_ = true;
        loadDraft(Profile{});
        setStatus(QStringLiteral("正在恢复提供商与系统凭据…"), "busy");
        auto* watcher = new QFutureWatcher<LoadedProfiles>(this);
        connect(watcher, &QFutureWatcher<LoadedProfiles>::finished, this, [this, watcher] {
            const auto result = watcher->result();
            watcher->deleteLater();
            credentialBusy_ = false;
            applyRestored(result);
        });
        watcher->setFuture(QtConcurrent::run([] {
            auto loaded = loadAiProviders();
            const auto error = aiProviderStoreError();
            QSettings settings;
            settings.setFallbacksEnabled(false);
            return LoadedProfiles{loaded, settings.value(QLatin1String(kSelectedKey)).toString(), error};
        }));
    }

    void applyRestored(const LoadedProfiles& result) {
        const auto& loaded = result.profiles;
        const auto& loadError = result.error;
        bool damaged = !loadError.isEmpty();
        QSet<QString> ids;
        for (const auto& value : loaded) {
            if (!value.isObject()) { damaged = true; continue; }
            auto profile = fromJson(value.toObject());
            if (profile.id.isEmpty() || ids.contains(profile.id)) { damaged = true; continue; }
            ids.insert(profile.id);
            profiles_.append(std::move(profile));
        }
        selectedId_ = result.selected;
        const int selectedIndex = indexOf(selectedId_);
        if (selectedIndex < 0 || !profiles_.at(selectedIndex).enabled) selectedId_.clear();
        refreshList(selectedIndex < 0 ? (profiles_.isEmpty() ? -1 : 0) : selectedIndex);
        if (list_->currentRow() >= 0) loadDraft(profiles_.at(list_->currentRow()));
        else loadDraft(Profile{});
        if (damaged) setStatus(loadError, "error");
    }

    int indexOf(const QString& id) const {
        for (qsizetype i = 0; i < profiles_.size(); ++i) {
            if (profiles_.at(i).id == id) return static_cast<int>(i);
        }
        return -1;
    }

    void refreshItemLabels() {
        for (auto* list : {list_, modelsList_}) {
            const QSignalBlocker block(list);
            for (int i = 0; i < list->count(); ++i) {
                auto* item = list->item(i);
                auto text = item->data(Qt::UserRole + 1).toString();
                text += localize(item->data(Qt::UserRole + 2).toBool() ? QStringLiteral(" · 已启用") : QStringLiteral(" · 已停用"));
                if (list == list_ && item->data(Qt::UserRole).toString() == selectedId_)
                    text += localize(QStringLiteral(" · 当前"));
                item->setText(text);
                item->setToolTip(text);
            }
        }
    }

    void refreshList(int row) {
        const QSignalBlocker block(list_);
        list_->clear();
        setLocalizedText(selected_, QStringLiteral("当前提供商：未选中"));
        for (const auto& profile : profiles_) {
            auto* item = new QListWidgetItem(list_);
            item->setData(Qt::UserRole, profile.id);
            item->setData(Qt::UserRole + 1, (profile.group.isEmpty() ? QString{} : profile.group + QStringLiteral(" · ")) + profile.name);
            item->setData(Qt::UserRole + 2, profile.enabled);
            if (profile.id == selectedId_) setLocalizedText(selected_, QStringLiteral("当前提供商：%1"), {profile.name});
        }
        refreshItemLabels();
        list_->setCurrentRow(row);
    }

    void loadDraft(const Profile& profile) {
        loading_ = true;
        for (auto* error : findChildren<QLabel*>(QStringLiteral("ai_field_error"))) error->hide();
        clearedModels_ = !profile.original.isEmpty() && profile.models.isEmpty();
        draftId_ = profile.id;
        draftOriginal_ = profile.original;
        name_->setText(profile.name);
        group_->setText(profile.group);
        preset_->setCurrentIndex(0);
        enabled_->setChecked(profile.enabled);
        protocol_->setCurrentIndex(protocol_->findData(profile.protocol));
        url_->setText(profile.apiUrl);
        key_->setText(profile.apiKey);
        multiKey_->setChecked(profile.multiKeyEnabled);
        for (const auto& row : std::as_const(keyRows_)) delete row.widget;
        keyRows_.clear();
        for (const auto& value : profile.apiKeys) addKeyRow(value);
        keysHost_->setEnabled(profile.multiKeyEnabled);
        path_->setText(profile.apiPath);
        proxy_->setText(profile.proxyUrl);
        responses_->setChecked(profile.responsesApi && profile.protocol != QStringLiteral("anthropic"));
        responses_->setEnabled(profile.protocol != QStringLiteral("anthropic"));
        timeout_->setText(QString::number(profile.timeoutSeconds));
        context_->setText(QString::number(profile.contextWindow));
        output_->setText(QString::number(profile.maxTokens));
        temperature_->setText(QString::number(profile.temperature, 'g', 12));
        modelIds_ = profile.models;
        modelSettings_ = profile.modelSettings;
        updateModelCombo(profile.model);
        for (const auto& row : std::as_const(headerRows_)) delete row.widget;
        headerRows_.clear();
        for (const auto& header : profile.headers) addHeaderRow(header);
        dirty_ = false;
        loading_ = false;
        resetConnectionStatus();
        updateGenerationSummary();
        updateActions();
    }

    void updateGenerationSummary() {
        const auto model = model_->currentText().trimmed();
        setLocalizedText(generationSummary_,
            QStringLiteral("草稿模型：%1；提供商默认：上下文 %2、最大输出 %3、温度 %4。单模型可覆写参数；连接测试仅 GET 模型接口。"),
            {model.isEmpty() ? localize(QStringLiteral("未选择")) : model, context_->text(), output_->text(), temperature_->text()});
    }

    void updateModelCombo(const QString& current) {
        refreshModels(current);
    }

    void updateStandardPath(const QString& target) {
        const auto current = path_->text().trimmed();
        const QStringList standard{QString{}, QStringLiteral("/chat/completions"), QStringLiteral("/messages"), QStringLiteral("/responses")};
        if (!standard.contains(current)) return;
        if (current.isEmpty()) {
            QUrl base(url_->text().trimmed(), QUrl::StrictMode);
            const auto basePath = base.path(QUrl::FullyEncoded);
            const QRegularExpression endpoint(QStringLiteral("/(chat/completions|messages|responses)/?$"));
            if (endpoint.match(basePath).hasMatch()) {
                auto replacement = basePath;
                replacement.replace(endpoint, target);
                base.setPath(replacement, QUrl::StrictMode);
                url_->setText(base.toString(QUrl::FullyEncoded));
                return;
            }
            if (base.hasQuery() || (!basePath.isEmpty() && basePath != QStringLiteral("/") &&
                !QRegularExpression(QStringLiteral("/v[0-9]+/?$")).match(basePath).hasMatch())) return;
        }
        path_->setText(target);
    }

    void resetConnectionStatus() {
        setStatus(QStringLiteral("就绪。仅在点击测试连接、获取模型或查询余额时发送请求。"), "idle");
    }

    void markConnectionDirty() {
        if (loading_) return;
        resetConnectionStatus();
        markDirty();
    }

    void markDirty() {
        if (loading_) return;
        dirty_ = true;
        updateGenerationSummary();
        updateActions();
    }

    bool canLeaveDraft() {
        if (!dirty_) return true;
        setStatus(QStringLiteral("存在未保存的更改。请先保存或还原，再切换提供商。"), "error");
        return false;
    }

    void updateActions() {
        const bool busy = !reply_.isNull() || credentialBusy_;
        setProperty("aiCredentialBusy", credentialBusy_);
        setProperty("settingsPendingChanges", dirty_ || busy);
        const int index = indexOf(draftId_);
        list_->setEnabled(!busy);
        add_->setEnabled(!busy);
        editor_->setEnabled(!busy);
        // Re-enable protocol-specific controls after enabling their parent.
        responses_->setEnabled(protocol_->currentData().toString() != QStringLiteral("anthropic"));
        save_->setEnabled(!busy && (dirty_ || index < 0));
        revert_->setEnabled(!busy && dirty_);
        remove_->setEnabled(!busy && index >= 0);
        use_->setEnabled(!busy && index >= 0 && !dirty_ && profiles_.at(index).enabled && selectedId_ != draftId_);
        test_->setEnabled(!busy);
        fetch_->setEnabled(!busy);
        balance_->setEnabled(!busy);
        cancel_->setEnabled(!reply_.isNull());
    }

    void setStatus(const QString& text, const char* state, const QStringList& arguments = {}) {
        setLocalizedText(status_, text, arguments);
        status_->setProperty("state", QLatin1String(state));
    }

    std::optional<Profile> readDraft(bool forSave) {
        Profile profile;
        profile.id = draftId_;
        profile.original = draftOriginal_;
        profile.group = group_->text().trimmed();
        profile.modelSettings = modelSettings_;
        profile.multiKeyEnabled = multiKey_->isChecked();
        for (const auto& row : std::as_const(keyRows_))
            if (!row.edit->text().trimmed().isEmpty()) profile.apiKeys.append(row.edit->text().trimmed());
        profile.name = name_->text().trimmed();
        profile.enabled = enabled_->isChecked();
        profile.protocol = protocol_->currentData().toString();
        profile.apiUrl = url_->text().trimmed();
        profile.apiPath = path_->text().trimmed();
        profile.apiKey = key_->text().trimmed();
        profile.proxyUrl = proxy_->text().trimmed();
        profile.model = model_->currentText().trimmed();
        profile.models = modelIds_;
        profile.responsesApi = responses_->isChecked();
        for (auto* error : findChildren<QLabel*>(QStringLiteral("ai_field_error"))) error->hide();
        const auto fail = [this](const QString& text, QWidget* field) -> std::optional<Profile> {
            setStatus(text, "error");
            if (advanced_->isAncestorOf(field)) advancedToggle_->setChecked(true);
            auto* error = field->parentWidget()->findChild<QLabel*>(QStringLiteral("ai_field_error"), Qt::FindDirectChildrenOnly);
            if (error) { setLocalizedText(error, text); error->show(); }
            setLocalizedText(field, text, {}, "accessibleDescription");
            field->setFocus();
            // Wait until the error label and any advanced fields have their final geometry.
            auto* target = error ? error->parentWidget() : field;
            QTimer::singleShot(0, target, [target] {
                if (!target->isVisible()) return;
                for (auto* parent = target->parentWidget(); parent; parent = parent->parentWidget()) {
                    if (auto* scroll = qobject_cast<QScrollArea*>(parent)) {
                        scroll->ensureWidgetVisible(target);
                        break;
                    }
                }
            });
            return std::nullopt;
        };
        if (profile.protocol != QStringLiteral("openai") && profile.protocol != QStringLiteral("anthropic"))
            return fail(localize(QStringLiteral("请选择 OpenAI 或 Anthropic API 格式。")), protocol_);
        if (!validHttpUrl(profile.apiUrl))
            return fail(QStringLiteral("请输入有效的 HTTP(S) API 地址，不能包含用户名、密码、空白或片段；端口须为 1–65535。"), url_);
        if (hasAiCredentialQuery(profile.apiUrl))
            return fail(QStringLiteral("API 地址不能包含凭据查询参数；请使用 API Key 或自定义请求头。"), url_);
        if (!validApiPath(profile.apiPath))
            return fail(localize(QStringLiteral("请求路径须为相对路径，例如 /chat/completions；完整地址请填写在 API 地址中。")), path_);
        if (hasAiCredentialQuery(profile.apiPath))
            return fail(localize(QStringLiteral("请求路径不能包含凭据查询参数；请使用 API Key 或自定义请求头。")), path_);
        if (!profile.apiPath.isEmpty() && QUrl(profile.apiUrl).hasQuery())
            return fail(localize(QStringLiteral("带查询参数的完整 API 地址请将请求路径留空。")), path_);
        if (!validHttpUrl(profile.proxyUrl, true))
            return fail(localize(QStringLiteral("代理须为有效的 HTTP(S) 地址，或留空使用直连。")), proxy_);
        if (hasAiCredentialQuery(profile.proxyUrl))
            return fail(localize(QStringLiteral("代理地址不能包含凭据查询参数；请使用 API Key 或自定义请求头。")), proxy_);
        bool validTimeout = false;
        profile.timeoutSeconds = timeout_->text().trimmed().toInt(&validTimeout);
        if (!validTimeout || profile.timeoutSeconds < 1 || profile.timeoutSeconds > 300)
            return fail(QStringLiteral("等待超时须为 1–300 秒的整数。"), timeout_);
        for (const auto& key : profile.apiKeys) if (hasHeaderControl(key))
            return fail(localize(QStringLiteral("API Key 不能包含控制字符。")), keysHost_);
        if (hasHeaderControl(profile.apiKey))
            return fail(localize(QStringLiteral("API Key 不能包含控制字符。")), key_);
        QSet<QString> names;
        const QRegularExpression headerName(QStringLiteral("^[!#$%&'*+.^_`|~0-9a-zA-Z-]+$"));
        for (const auto& row : std::as_const(headerRows_)) {
            Header header{row.name->text().trimmed(), row.value->text().trimmed()};
            if (header.name.isEmpty() && header.value.isEmpty()) continue;
            if (!headerName.match(header.name).hasMatch() || hasHeaderControl(header.value) ||
                names.contains(header.name.toLower())) {
                return fail(localize(QStringLiteral("自定义请求头名称无效或重复，值不能包含控制字符。")), row.name);
            }
            names.insert(header.name.toLower());
            profile.headers.append(std::move(header));
        }
        if (!forSave) return profile;
        if (profile.name.isEmpty()) return fail(QStringLiteral("提供商名称不能为空。"), name_);
        if ((profile.model.isEmpty() && profile.models.isEmpty() && !clearedModels_) || hasWhitespace(profile.model) || hasHeaderControl(profile.model))
            return fail(QStringLiteral("请输入模型 ID，或先获取模型列表；模型 ID 不能包含空白或控制字符。"), model_);
        bool validContext = false;
        bool validOutput = false;
        profile.contextWindow = context_->text().trimmed().toInt(&validContext);
        profile.maxTokens = output_->text().trimmed().toInt(&validOutput);
        if (!validContext || !validOutput || profile.contextWindow <= 0 || profile.maxTokens <= 0 ||
            profile.maxTokens >= profile.contextWindow) {
            return fail(QStringLiteral("上下文和最大输出须为正整数，且最大输出须小于上下文窗口。"), context_);
        }
        bool validTemperature = false;
        profile.temperature = temperature_->text().trimmed().toDouble(&validTemperature);
        if (!validTemperature || !std::isfinite(profile.temperature) || profile.temperature < 0 || profile.temperature > 2)
            return fail(QStringLiteral("温度须为 0–2 之间的数值。"), temperature_);
        if (!profile.model.isEmpty() && !profile.models.contains(profile.model)) {
            profile.models.append(profile.model); profile.modelSettings.append(newModel(profile.model));
        }
        return profile;
    }

    template<class Completion>
    void persist(const QList<Profile>& profiles, const QString& selected, Completion completed) {
        QJsonArray array;
        for (const auto& profile : profiles) array.append(toJson(profile));
        credentialBusy_ = true;
        updateActions();
        setStatus(QStringLiteral("正在保存配置与系统凭据…"), "busy");
        // A store can commit after this panel closes. Keep its notification alive.
        auto* watcher = new QFutureWatcher<SaveResult>(qApp);
        connect(watcher, &QFutureWatcher<SaveResult>::finished, watcher, [watcher] {
            watcher->deleteLater();
            if (!watcher->result().success) return;
            constexpr auto property = "ffmpegpp.aiProviderRevision";
            const auto revision = qApp->property(property).toULongLong();
            qApp->setProperty(property, QVariant::fromValue(revision + 1));
        });
        connect(watcher, &QFutureWatcher<SaveResult>::finished, this, [this, watcher, completed = std::move(completed)] {
            const auto result = watcher->result();
            credentialBusy_ = false;
            if (result.success) {
                completed();
                if (!result.warning.isEmpty()) setStatus(result.warning, "warning");
            } else setStatus(result.error, "error");
            updateActions();
        });
        watcher->setFuture(QtConcurrent::run([array, selected] {
            QString error;
            const bool success = storeAiProviders(array, selected, &error);
            return SaveResult{success, error, success ? aiProviderStoreError() : QString{}};
        }));
    }

    static QString fallbackSelection(const QList<Profile>& profiles, const QString& selected) {
        for (const auto& profile : profiles) if (profile.id == selected && profile.enabled) return selected;
        for (const auto& profile : profiles) if (profile.enabled) return profile.id;
        return {};
    }

    void saveDraft() {
        const auto profile = readDraft(true);
        if (!profile) return;
        auto candidate = profiles_;
        auto index = indexOf(profile->id);
        if (index < 0) { candidate.append(*profile); index = static_cast<int>(candidate.size()) - 1; }
        else candidate[index] = *profile;
        const auto selected = fallbackSelection(candidate, selectedId_);
        persist(candidate, selected, [this, candidate, selected, index, profile] {
            profiles_ = candidate;
            selectedId_ = selected;
            refreshList(index);
            loadDraft(*profile);
            setStatus(QStringLiteral("配置已保存。启用与当前选择已在本机保存；未发送网络请求。"), "success");
        });
    }

    void selectProvider() {
        const auto index = indexOf(draftId_);
        if (index < 0 || dirty_ || !profiles_.at(index).enabled) return;
        persist(profiles_, draftId_, [this, selected = draftId_, index] {
            selectedId_ = selected;
            refreshList(index);
            setStatus(QStringLiteral("已保存当前提供商选择；聊天与 AI 图编辑下次请求使用此配置。"), "success");
        });
    }

    void deleteProvider() {
        const int index = indexOf(draftId_);
        if (index < 0) return;
        const auto choice = QMessageBox::warning(this, QStringLiteral("删除提供商"),
            localize(QStringLiteral("删除此提供商及保存在本机的凭据和模型？此操作不能撤销。")),
            QMessageBox::Yes | QMessageBox::No, QMessageBox::No);
        if (choice != QMessageBox::Yes) return;
        auto candidate = profiles_;
        candidate.removeAt(index);
        const auto selected = fallbackSelection(candidate, selectedId_);
        persist(candidate, selected, [this, candidate, selected, index] {
            profiles_ = candidate;
            selectedId_ = selected;
            const int row = profiles_.isEmpty() ? -1 : std::min(index, static_cast<int>(profiles_.size()) - 1);
            refreshList(row);
            loadDraft(row < 0 ? Profile{} : profiles_.at(row));
            setStatus(QStringLiteral("提供商及其本机凭据已删除。"), "success");
        });
    }

    static QStringList effectiveKeys(const Profile& profile) {
        if (profile.multiKeyEnabled && !profile.apiKeys.isEmpty()) return profile.apiKeys;
        return profile.apiKey.isEmpty() ? QStringList{} : QStringList{profile.apiKey};
    }

    static QUrl balanceUrl(const Profile& profile, int endpoint) {
        QUrl url(profile.apiUrl, QUrl::StrictMode);
        auto path = url.path(QUrl::FullyEncoded);
        path.remove(QRegularExpression(QStringLiteral("/+$")));
        path.remove(QRegularExpression(QStringLiteral("/(chat/completions|messages|responses)$")));
        url.setPath(path + (endpoint == 0 ? QStringLiteral("/dashboard/billing/credit_grants") : QStringLiteral("/user/info")), QUrl::StrictMode);
        url.setFragment({});
        return url;
    }

    void startBalance() {
        if (reply_ || credentialBusy_) return;
        const auto profile = readDraft(false);
        if (!profile) return;
        if (effectiveKeys(*profile).isEmpty()) {
            setStatus(QStringLiteral("余额查询需要 API Key。"), "error");
            return;
        }
        balanceProfile_ = profile;
        balanceEndpoint_ = 0;
        requestBalance_ = true;
        issueRequest(*profile, balanceUrl(*profile, 0), effectiveKeys(*profile).first(), true);
    }

    void issueRequest(const Profile& profile, const QUrl& url, const QString& key, bool balance) {
        auto* manager = new QNetworkAccessManager(this);
        if (profile.proxyUrl.isEmpty() || balance) manager->setProxy(QNetworkProxy::NoProxy);
        else {
            const QUrl proxy(profile.proxyUrl, QUrl::StrictMode);
            manager->setProxy(QNetworkProxy(QNetworkProxy::HttpProxy, proxy.host(),
                static_cast<quint16>(proxy.port(proxy.scheme() == QStringLiteral("https") ? 443 : 80))));
        }
        QNetworkRequest request(url);
        request.setAttribute(QNetworkRequest::RedirectPolicyAttribute, QNetworkRequest::SameOriginRedirectPolicy);
        if (balance) request.setRawHeader("Authorization", "Bearer " + key.toUtf8());
        else {
            if (profile.protocol == QStringLiteral("anthropic")) {
                if (!key.isEmpty()) request.setRawHeader("x-api-key", key.toUtf8());
                request.setRawHeader("anthropic-version", "2023-06-01");
            } else if (!key.isEmpty()) request.setRawHeader("Authorization", "Bearer " + key.toUtf8());
            for (const auto& header : profile.headers) request.setRawHeader(header.name.toLatin1(), header.value.toUtf8());
        }
        response_.clear(); requestFailure_.clear(); cancelled_ = false;
        requestTimeoutMs_ = (balance ? 10 : profile.timeoutSeconds) * 1000;
        requestWatch_.start();
        reply_ = manager->get(request);
        reply_->setReadBufferSize(kMaxResponseBytes + 1);
        connect(reply_, &QNetworkReply::metaDataChanged, this, [this] {
            if (reply_ && reply_->header(QNetworkRequest::ContentLengthHeader).toLongLong() > kMaxResponseBytes) {
                requestFailure_ = requestBalance_ ? QStringLiteral("余额查询失败，接口响应超过 2 MiB。")
                                                  : localize(QStringLiteral("接口响应超过 2 MiB，已停止读取；原有模型列表未改变。"));
                reply_->abort();
            }
        });
        connect(reply_, &QIODevice::readyRead, this, [this] { readResponse(); });
        connect(reply_, &QNetworkReply::finished, this, [this, manager] { finishRequest(manager); });
        timeoutTimer_->start(requestTimeoutMs_);
        updateActions();
        setStatus(balance ? localize(QStringLiteral("正在查询账户余额… 可取消。")) :
            localize(QStringLiteral("正在请求模型接口… 等待超时 %1 秒；可取消。")).arg(QLocale().toString(profile.timeoutSeconds)), "busy");
    }

    void finishBalance(int status, QNetworkReply::NetworkError networkError) {
        QString result;
        if (!cancelled_ && requestFailure_.isEmpty() && status == 200 && networkError == QNetworkReply::NoError) {
            const auto json = QJsonDocument::fromJson(response_).object();
            const auto money = [](QJsonValue value) { return value.isDouble() && std::isfinite(value.toDouble()); };
            QStringList parts;
            if (balanceEndpoint_ == 0 && (money(json.value(QStringLiteral("total_available"))) || money(json.value(QStringLiteral("total_granted"))))) {
                for (const auto& field : {std::pair{"total_available", "可用"}, {"total_used", "已用"}, {"total_granted", "总额"}})
                    if (money(json.value(QLatin1String(field.first)))) parts.append(QString::fromUtf8(field.second) + QStringLiteral(" $") + QString::number(json.value(QLatin1String(field.first)).toDouble(), 'f', 2));
            } else if (balanceEndpoint_ == 1) {
                const auto data = json.value(QStringLiteral("data")).toObject();
                if (money(data.value(QStringLiteral("quota")))) {
                    parts.append(localize(QStringLiteral("可用 $")) + QString::number(data.value(QStringLiteral("quota")).toDouble() / 500000.0, 'f', 2));
                    if (money(data.value(QStringLiteral("used_quota")))) parts.append(localize(QStringLiteral("已用 $")) + QString::number(data.value(QStringLiteral("used_quota")).toDouble() / 500000.0, 'f', 2));
                }
            }
            result = parts.join(QStringLiteral(" · "));
        }
        // Qt also reports HTTP failures as reply errors. Never retry a transport
        // failure, even if the response headers arrived before the connection broke.
        const bool unsupported = (status == 404 || status == 405 || status == 501) &&
            (networkError == QNetworkReply::NoError || networkError == QNetworkReply::ContentNotFoundError ||
             networkError == QNetworkReply::ContentOperationNotPermittedError ||
             networkError == QNetworkReply::OperationNotImplementedError);
        if (!cancelled_ && requestFailure_.isEmpty() && unsupported && balanceEndpoint_ == 0 && balanceProfile_) {
            ++balanceEndpoint_;
            issueRequest(*balanceProfile_, balanceUrl(*balanceProfile_, 1), effectiveKeys(*balanceProfile_).first(), true);
            return;
        }
        requestBalance_ = false;
        balanceProfile_.reset();
        if (cancelled_) setStatus(localize(QStringLiteral("余额查询已取消。")), "idle");
        else if (!requestFailure_.isEmpty()) setStatus(requestFailure_, "error");
        else if (unsupported) setStatus(QStringLiteral("该供应商未提供余额查询接口，请在其控制台查看。"), "idle");
        else if (status > 0 && status != 200)
            setStatus(QStringLiteral("余额查询失败，接口返回 HTTP %1。"), "error", {QString::number(status)});
        else if (networkError != QNetworkReply::NoError || !status)
            setStatus(QStringLiteral("余额查询失败，请检查网络或稍后重试。"), "error");
        else if (result.isEmpty()) setStatus(QStringLiteral("余额查询失败，响应格式无效。"), "error");
        else setStatus(result, "success");
        updateActions();
    }

    void startRequest(bool models) {
        if (reply_ || credentialBusy_) return;
        const auto profile = readDraft(false);
        if (!profile) return;
        requestBalance_ = false;
        requestModels_ = models;
        const auto keys = effectiveKeys(*profile);
        issueRequest(*profile, modelListUrl(*profile), keys.isEmpty() ? QString{} : keys.first(), false);
    }

    void readResponse() {
        if (!reply_ || !requestFailure_.isEmpty() || cancelled_) return;
        const auto remaining = kMaxResponseBytes - response_.size();
        const auto part = reply_->read(remaining + 1);
        if (part.size() > remaining) {
            requestFailure_ = requestBalance_ ? QStringLiteral("余额查询失败，接口响应超过 2 MiB。")
                                              : localize(QStringLiteral("模型接口响应超过 2 MiB，已停止读取；原有模型列表未改变。"));
            if (!reply_->isFinished()) reply_->abort();
            return;
        }
        response_ += part;
        // Like Flutter stream.timeout, each received chunk renews the body wait.
        timeoutTimer_->start(requestTimeoutMs_);
    }

    void finishRequest(QNetworkAccessManager* manager) {
        if (!reply_) { manager->deleteLater(); return; }
        readResponse();
        timeoutTimer_->stop();
        const auto status = reply_->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
        const auto error = reply_->error();
        reply_->deleteLater();
        reply_.clear();
        manager->deleteLater();
        updateActions();
        if (requestBalance_) { finishBalance(status, error); return; }
        if (cancelled_) { setStatus(QStringLiteral("请求已取消；原有配置和模型列表未改变。"), "idle"); return; }
        if (!requestFailure_.isEmpty()) { setStatus(requestFailure_, "error"); return; }
        if ((requestModels_ && status != 200) || (!requestModels_ && (status < 200 || status >= 300))) {
            if (status >= 300 && status < 400) {
                setStatus(localize(QStringLiteral("模型接口发生重定向，未向其他来源转发凭据；请核对最终 API 地址。")), "error");
            } else if (status > 0) {
                setStatus(QStringLiteral("模型接口返回 HTTP %1；请检查地址、凭据或服务状态。可手动输入模型 ID，原有列表未改变。"),
                          "error", {QString::number(status)});
            } else {
                // Never surface errorString(), request URLs or response bodies:
                // gateways can echo credentials and query-string tokens.
                setStatus(QStringLiteral("连接失败，请检查网络、代理或 TLS 证书。可手动输入模型 ID，原有列表未改变。"), "error");
            }
            return;
        }
        if (error != QNetworkReply::NoError) {
            setStatus(QStringLiteral("模型接口响应未完整接收；请重试。原有列表未改变。"), "error");
            return;
        }
        if (!requestModels_) {
            setStatus(QStringLiteral("模型接口可达 · HTTP %1 · %2 ms；这不代表聊天或工具能力已验证。"),
                      "success", {QString::number(status), QLocale().toString(requestWatch_.elapsed())});
            return;
        }
        QJsonParseError parseError;
        const auto document = QJsonDocument::fromJson(response_, &parseError);
        if (parseError.error != QJsonParseError::NoError || !document.isObject() ||
            !document.object().value(QStringLiteral("data")).isArray()) {
            setStatus(QStringLiteral("模型响应格式无效：需要包含 data 列表的 JSON。可手动输入模型 ID，原有列表未改变。"), "error");
            return;
        }
        QSet<QString> ids;
        for (const auto& value : document.object().value(QStringLiteral("data")).toArray()) {
            const auto id = value.toObject().value(QStringLiteral("id"));
            if (id.isString() && !id.toString().trimmed().isEmpty()) ids.insert(id.toString().trimmed());
        }
        if (ids.isEmpty()) {
            setStatus(QStringLiteral("未返回模型，可手动输入模型 ID；原有列表未改变。"), "idle");
            return;
        }
        auto listed = ids.values();
        std::sort(listed.begin(), listed.end());
        QSet<QString> existing(modelIds_.cbegin(), modelIds_.cend());
        for (const auto& id : std::as_const(listed)) {
            if (existing.contains(id)) continue;
            existing.insert(id);
            modelIds_.append(id);
            modelSettings_.append(newModel(id, true));
        }
        updateModelCombo(model_->currentText());
        markDirty();
        setStatus(localize(QStringLiteral("已获取 %1 个模型并合并到草稿。请选择或输入当前模型，然后保存配置。"))
                  .arg(QLocale().toString(listed.size())), "success");
    }

    void cancelRequest() {
        if (!reply_) return;
        cancelled_ = true;
        reply_->abort();
    }

    QList<Profile> profiles_;
    QString selectedId_;
    QString draftId_;
    QStringList modelIds_;
    QJsonArray modelSettings_;
    QJsonObject draftOriginal_;
    QList<KeyRow> keyRows_;
    bool clearedModels_ = false;
    bool requestBalance_ = false;
    int balanceEndpoint_ = 0;
    std::optional<Profile> balanceProfile_;
    QList<HeaderRow> headerRows_;
    bool loading_ = false;
    bool dirty_ = false;
    bool credentialBusy_ = false;
    bool cancelled_ = false;
    bool requestModels_ = false;
    int requestTimeoutMs_ = 10000;
    QByteArray response_;
    QString requestFailure_;
    QElapsedTimer requestWatch_;
    QPointer<QNetworkReply> reply_;
    QTimer* timeoutTimer_ = nullptr;
    QGroupBox* editor_ = nullptr;
    QWidget* headersHost_ = nullptr;
    QWidget* advanced_ = nullptr;
    QToolButton* advancedToggle_ = nullptr;
    QVBoxLayout* headersLayout_ = nullptr;
    QWidget* keysHost_ = nullptr;
    QVBoxLayout* keysLayout_ = nullptr;
    QListWidget* modelsList_ = nullptr;
    QListWidget* list_ = nullptr;
    QLabel* selected_ = nullptr;
    QLabel* status_ = nullptr;
    QLabel* modelCount_ = nullptr;
    QLabel* generationSummary_ = nullptr;
    QLineEdit* name_ = nullptr;
    QLineEdit* group_ = nullptr;
    QComboBox* preset_ = nullptr;
    QCheckBox* multiKey_ = nullptr;
    QLineEdit* url_ = nullptr;
    QLineEdit* key_ = nullptr;
    QLineEdit* path_ = nullptr;
    QLineEdit* proxy_ = nullptr;
    QLineEdit* timeout_ = nullptr;
    QLineEdit* context_ = nullptr;
    QLineEdit* output_ = nullptr;
    QLineEdit* temperature_ = nullptr;
    QCheckBox* enabled_ = nullptr;
    QCheckBox* responses_ = nullptr;
    QComboBox* protocol_ = nullptr;
    QComboBox* model_ = nullptr;
    QPushButton* add_ = nullptr;
    QPushButton* use_ = nullptr;
    QPushButton* remove_ = nullptr;
    QPushButton* save_ = nullptr;
    QPushButton* revert_ = nullptr;
    QPushButton* test_ = nullptr;
    QPushButton* fetch_ = nullptr;
    QPushButton* balance_ = nullptr;
    QPushButton* cancel_ = nullptr;
};

} // namespace

QWidget* createAiSettingsPanel(QWidget* parent) {
    return new AiSettingsPanel(parent);
}

} // namespace ffmpegpp::app
