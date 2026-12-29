// Included in extension_settings.cpp. The standalone browser and the settings
// panel share the same validated repository, credential and installation APIs.
QString marketText(const char* zh, const char* en) {
    return QString::fromUtf8(applicationLanguage() == QStringLiteral("en") ? en : zh);
}

QString moduleStatusText(ModuleStatus status) {
    switch (status) {
    case ModuleStatus::Installable: return marketText("安装", "Install");
    case ModuleStatus::UpdateAvailable: return marketText("可更新", "Update available");
    case ModuleStatus::AlreadyInstalled: return marketText("已安装", "Installed");
    case ModuleStatus::IncompatibleApi: return marketText("API 不兼容", "Unsupported API");
    case ModuleStatus::IncompatibleApp: return marketText("版本不兼容", "Incompatible");
    case ModuleStatus::SourceOnly: return marketText("仅源码", "Source only");
    case ModuleStatus::Invalid: return marketText("信息无效", "Invalid metadata");
    }
    return {};
}

QString sourceName(const MarketPreferences& prefs, const RepositorySource& source) {
    const QUrl url(source.location);
    auto fallback = source.isGithub() ? url.path().mid(1) : url.host() + url.path().chopped(10);
    if (source.ref != QStringLiteral("main")) fallback += QStringLiteral(" @ ") + source.ref;
    return prefs.names.value(source.key(), fallback);
}

void commitSources(MarketPreferences& current, const MarketPreferences& next) {
    QSettings settings;
    settings.sync();
    require(settings.status() == QSettings::NoError && loadMarketPreferences(settings) == current,
            marketText("软件源已更改，请刷新后重试。", "Sources changed. Refresh and try again."));
    if (current == next) return;
    saveMarketPreferences(settings, next);
    current = next;
}

bool editMarketSource(QWidget* parent, MarketPreferences& prefs, std::optional<RepositorySource> original = {}) {
    QDialog dialog(parent);
    dialog.setObjectName(QStringLiteral("extensionSourceEditor"));
    dialog.setWindowTitle(original ? marketText("编辑软件源", "Edit source") : marketText("添加软件源", "Add source"));
    auto* form = new QFormLayout(&dialog);
    form->setContentsMargins(20, 20, 20, 20);
    form->setVerticalSpacing(12);
    form->setFieldGrowthPolicy(QFormLayout::AllNonFixedFieldsGrow);
    auto field = [&](const char* key, const QString& title, const QString& value, int length) {
        auto* edit = new QLineEdit(value, &dialog);
        edit->setObjectName(QString::fromLatin1(key));
        edit->setMaxLength(length);
        form->addRow(title, edit);
        return edit;
    };
    auto* name = field("extensionSourceName", marketText("显示名称", "Display name"), original ? prefs.names.value(original->key()) : QString{}, 80);
    name->setPlaceholderText(marketText("留空时使用仓库名", "Defaults to repository name"));
    auto* url = field("extensionSourceUrl", marketText("软件源地址", "Source URL"), original ? original->location : QString{}, 2048);
    url->setPlaceholderText(marketText("GitHub 仓库或 HTTPS repo.json", "GitHub repository or HTTPS repo.json"));
    auto* ref = field("extensionSourceRef", marketText("分支或提交", "Branch or commit"), original ? original->ref : QStringLiteral("main"), 200);
    ref->setReadOnly(original && original->isDefault());
    url->setReadOnly(ref->isReadOnly());
    auto* key = field("extensionSourceKey", marketText("认证密钥", "Auth key"), {}, 4096);
    key->setEchoMode(QLineEdit::Password);
    key->setPlaceholderText(marketText("可选，仅限 GitHub。留空不更改凭据", "Optional · GitHub only. Leave blank to keep credentials"));
    auto* forget = new QCheckBox(marketText("移除此仓库的已保存凭据", "Forget saved credentials for this repository"), &dialog);
    form->addRow(QString{}, forget);
    auto updateKey = [&] {
        const bool github = QUrl(url->text().trimmed()).host() == QStringLiteral("github.com");
        forget->setVisible(original && original->isGithub() && url->text().trimmed() == original->location);
        if (!forget->isVisibleTo(&dialog)) forget->setChecked(false);
        key->setEnabled(github && !forget->isChecked());
        if (!key->isEnabled()) key->clear();
    };
    QObject::connect(url, &QLineEdit::textChanged, &dialog, [&] {
        key->clear(); // Never carry typed credentials across repositories.
        updateKey();
    });
    QObject::connect(forget, &QCheckBox::toggled, &dialog, updateKey);
    updateKey();
    auto* hide = new QCheckBox(marketText("以后不再显示添加源警告", "Do not show this warning again"), &dialog);
    if (!prefs.hideSourceWarning && !(original && original->isDefault())) {
        auto* warning = new QLabel(marketText("请核对第三方来源。添加源不会安装插件，密钥仅保存在系统凭据库。",
            "Verify third-party sources. Adding a source does not install plugins. Keys stay in the system credential store."), &dialog);
        warning->setWordWrap(true);
        warning->setProperty("role", "muted");
        form->addRow(warning);
        form->addRow(hide);
    } else hide->hide();
    auto* error = new QLabel(&dialog);
    error->setObjectName(QStringLiteral("extensionSourceError"));
    error->setWordWrap(true);
    error->setTextFormat(Qt::PlainText);
    error->setProperty("role", "error");
    form->addRow(error);
    auto* buttons = new QDialogButtonBox(QDialogButtonBox::Save | QDialogButtonBox::Cancel, &dialog);
    buttons->button(QDialogButtonBox::Save)->setProperty("role", "primary");
    form->addRow(buttons);
    QObject::connect(buttons, &QDialogButtonBox::rejected, &dialog, &QDialog::reject);
    QObject::connect(buttons, &QDialogButtonBox::accepted, &dialog, [&] {
        try {
            const auto source = RepositorySource::parse(url->text(), ref->text());
            const auto label = name->text().trimmed();
            checkSourceName(label);
            auto next = prefs;
            require(!next.sources.contains(source) || source == original, marketText("软件源已存在。", "Source already exists."));
            if (original) {
                next.sources[next.sources.indexOf(*original)] = source;
                next.names.remove(original->key());
                if (next.unchecked.remove(original->key())) next.unchecked.insert(source.key());
            } else next.sources << source;
            if (!label.isEmpty()) next.names.insert(source.key(), label);
            next.hideSourceWarning |= hide->isChecked();
            auto value = key->text();
            validToken(value);
            if (!value.isEmpty() || forget->isChecked()) {
                require(source.isGithub(), marketText("密钥仅限 GitHub 仓库。", "Keys are supported only for GitHub repositories."));
                key->clear();
                // Commit the non-secret settings first. A stale source editor or a
                // failed settings write must never replace an existing credential.
                const auto previous = prefs;
                commitSources(prefs, next);
                dialog.setEnabled(false);
                auto* watcher = new QFutureWatcher<QString>(&dialog);
                QObject::connect(watcher, &QFutureWatcher<QString>::finished, &dialog, [&, watcher, previous] {
                    const auto problem = watcher->result();
                    watcher->deleteLater();
                    dialog.setEnabled(true);
                    if (problem.isEmpty()) { dialog.accept(); return; }
                    // Restore only this editor's own change. If another window has
                    // edited the sources, its newer preferences must survive.
                    try {
                        commitSources(prefs, previous);
                        error->setText(problem);
                    } catch (const std::exception&) {
                        error->setText(problem + marketText(" 软件源设置未能还原，请关闭后刷新。",
                            " Could not restore sources. Close and refresh."));
                        buttons->button(QDialogButtonBox::Save)->setEnabled(false);
                    }
                });
                watcher->setFuture(QtConcurrent::run([source, value = std::move(value)]() mutable {
                    QString problem;
                    const auto ok = value.isEmpty() ? removeCredential(QString::fromLatin1(credentialService), account(source), &problem)
                        : writeCredential(QString::fromLatin1(credentialService), account(source), value, &problem);
                    value.fill(QChar::Null);
                    return ok ? QString{} : problem.isEmpty() ? QStringLiteral("无法保存仓库凭据。") : problem;
                }));
                return;
            }
            commitSources(prefs, next);
            dialog.accept();
        } catch (const std::exception& e) { error->setText(errorText(e)); }
    });
    dialog.resize(540, dialog.sizeHint().height());
    return dialog.exec() == QDialog::Accepted;
}

// A single-line label with the complete, untranslated value available to
// assistive technology. It must not constrain the grid to the longest name.
class MarketLabel final : public QLabel {
public:
    explicit MarketLabel(QWidget* parent) : QLabel(parent) {
        setTextFormat(Qt::PlainText);
        setSizePolicy(QSizePolicy::Ignored, QSizePolicy::Preferred);
        setProperty(general_settings::translationDataProperty, true);
    }
    void setValue(const QString& value) {
        value_ = value.simplified();
        setAccessibleName(value_);
        setToolTip(value.toHtmlEscaped().prepend(QStringLiteral("<qt>")).append(QStringLiteral("</qt>")));
        elide();
    }
protected:
    void resizeEvent(QResizeEvent* event) override { QLabel::resizeEvent(event); elide(); }
    void changeEvent(QEvent* event) override {
        QLabel::changeEvent(event);
        if (event->type() == QEvent::FontChange) elide();
    }
private:
    void elide() { setText(fontMetrics().elidedText(value_, Qt::ElideRight, contentsRect().width())); }
    QString value_;
};

class ExtensionBrowser final : public QWidget {
    using Icon = theme::Icon;
    using Stage = ExtensionService::Stage;
    struct Entry { RepositorySource source; QJsonObject module; };
    static constexpr int pageSize = 24;
public:
    ExtensionBrowser(QWidget* parent, std::function<void(const QString&)> changed, QNetworkAccessManager* manager)
        : QWidget(parent), changed_(std::move(changed)), manager_(manager) {
        setObjectName(QStringLiteral("extension_page"));
        auto* shell = new QVBoxLayout(this);
        shell->setSpacing(0);
        shell->setContentsMargins(0, 0, 0, 0);
        auto* body = new QHBoxLayout;
        body->setContentsMargins(20, 20, 20, 0);
        body->setSpacing(20);
        shell->addLayout(body, 1);
        auto* rail = new QVBoxLayout;
        rail->setSpacing(12);
        body->addLayout(rail);
        search_ = tool(this, "extensionSearch", Icon::Search);
        search_->setCheckable(true);
        rail->addWidget(search_, 0, Qt::AlignHCenter);
        auto* tabs = new QFrame(this);
        tabs->setObjectName(QStringLiteral("extensionRail"));
        auto* tabsLayout = new QVBoxLayout(tabs);
        tabsLayout->setContentsMargins(4, 4, 4, 4);
        tabsLayout->setSpacing(4);
        local_ = tool(tabs, "extensionLocal", Icon::Library);
        market_ = tool(tabs, "extensionMarket", Icon::Market);
        for (auto* button : {local_, market_}) {
            button->setCheckable(true);
            button->setAutoExclusive(true);
            tabsLayout->addWidget(button);
        }
        local_->setChecked(true);
        rail->addWidget(tabs);
        rail->addStretch();
        auto* center = new QVBoxLayout;
        center->setSpacing(16);
        body->addLayout(center, 1);
        auto* header = new QHBoxLayout;
        center->addLayout(header);
        heading_ = new MarketLabel(this);
        heading_->setObjectName(QStringLiteral("extensionHeading"));
        heading_->setSizePolicy(QSizePolicy::Preferred, QSizePolicy::Preferred);
        header->addWidget(heading_);
        count_ = new QLabel(this);
        count_->setObjectName(QStringLiteral("extensionCount"));
        header->addWidget(count_, 1);
        field_ = new QLineEdit(this);
        field_->setObjectName(QStringLiteral("extensionSearchField"));
        field_->setClearButtonEnabled(true);
        field_->setMaxLength(128);
        field_->hide();
        header->addWidget(field_, 1);
        import_ = tool(this, "extensionImportPlugin", Icon::Plus);
        refresh_ = tool(this, "extensionRefresh", Icon::Refresh);
        header->addWidget(import_);
        header->addWidget(refresh_);
        scroll_ = new QScrollArea(this);
        scroll_->setWidgetResizable(true);
        scroll_->setFrameShape(QFrame::NoFrame);
        scroll_->setHorizontalScrollBarPolicy(Qt::ScrollBarAlwaysOff);
        auto* content = new QWidget(scroll_);
        grid_ = new QGridLayout(content);
        grid_->setContentsMargins(0, 0, 4, 8);
        grid_->setSpacing(16);
        grid_->setAlignment(Qt::AlignTop);
        scroll_->setWidget(content);
        content->setAutoFillBackground(false);
        center->addWidget(scroll_, 1);
        empty_ = new QWidget(this);
        auto* blank = new QVBoxLayout(empty_);
        blank->setAlignment(Qt::AlignCenter);
        blank->setSpacing(12);
        emptyIcon_ = new QLabel(empty_);
        blank->addWidget(emptyIcon_, 0, Qt::AlignHCenter);
        prompt_ = new QLabel(empty_);
        prompt_->setObjectName(QStringLiteral("extensionEmpty"));
        prompt_->setProperty("role", "secondary");
        prompt_->setAlignment(Qt::AlignCenter);
        prompt_->setWordWrap(true);
        blank->addWidget(prompt_);
        help_ = new QLabel(empty_);
        help_->setAlignment(Qt::AlignCenter);
        help_->setProperty("role", "muted");
        help_->setWordWrap(true);
        blank->addWidget(help_);
        primary_ = new QPushButton(empty_);
        primary_->setObjectName(QStringLiteral("extensionPrimary"));
        primary_->setProperty("role", "primary");
        blank->addWidget(primary_, 0, Qt::AlignHCenter);
        center->addWidget(empty_, 1);
        auto* footer = new QHBoxLayout;
        footer->setContentsMargins(24, 10, 24, 12);
        footer->setSpacing(8);
        shell->addLayout(footer);
        status_ = new MarketLabel(this);
        status_->setProperty("role", "muted");
        status_->setObjectName(QStringLiteral("extensionStatus"));
        status_->setMinimumHeight(24);
        footer->addWidget(status_, 1);
        progress_ = new QProgressBar(this);
        progress_->setFixedSize(90, 6);
        progress_->setTextVisible(false);
        progress_->hide();
        footer->addWidget(progress_);
        cancel_ = tool(this, "extensionCancelRequest", Icon::Close);
        cancel_->hide();
        footer->addWidget(cancel_);
        previous_ = tool(this, "extensionPrevious", Icon::ChevronLeft);
        next_ = tool(this, "extensionNext", Icon::ChevronRight);
        page_ = new QLabel(this);
        footer->addWidget(previous_);
        footer->addWidget(page_);
        footer->addWidget(next_);
        connect(local_, &QToolButton::clicked, this, [this] { setMarket(false); });
        connect(market_, &QToolButton::clicked, this, [this] { setMarket(true); });
        connect(search_, &QToolButton::toggled, this, [this](bool open) {
            heading_->setVisible(!open);
            count_->setVisible(!open);
            field_->setVisible(open);
            if (open) field_->setFocus(); else field_->clear();
        });
        connect(field_, &QLineEdit::textChanged, this, [this] { updateResults(); });
        connect(previous_, &QToolButton::clicked, this, [this] { --offset_; render(); });
        connect(next_, &QToolButton::clicked, this, [this] { ++offset_; render(); });
        connect(cancel_, &QToolButton::clicked, this, [this] {
            if (!installing_) cancelled_ = true;
            pending_.clear();
            service_->cancel();
        });
        connect(refresh_, &QToolButton::clicked, this, [this] { refresh(); });
        connect(import_, &QToolButton::clicked, this, [this] { importPackage(); });
        connect(primary_, &QPushButton::clicked, this, [this] {
            if (!field_->text().trimmed().isEmpty() && !market_->isChecked() && entries_.isEmpty()) {
                const auto query = field_->text();
                setMarket(true);
                field_->setText(query);
                refresh();
            } else if (!field_->text().trimmed().isEmpty()) field_->clear();
            else if (market_->isChecked()) refresh();
            else importPackage();
        });
        syncStore();
        retranslate();
        // Settings lives in a separate window. Returning to the browser does
        // not send it a show event. Coalesce external changes, and never
        // replace a service from inside one of its own signal handlers.
        syncTimer_.setSingleShot(true);
        connect(&syncTimer_, &QTimer::timeout, this, [this] {
            if (!isVisible() || service_->busy() || QApplication::activeModalWidget()) return;
            if (catalogRevision_ != catalogRevision() || service_->installedRoot() != configuredRoot()) syncStore();
            else syncSources();
        });
        qApp->installEventFilter(this);
    }
    ~ExtensionBrowser() override { qApp->removeEventFilter(this); }
    void openQuery(const QString& query) {
        if (service_->busy()) { status_->setValue(marketText("已有请求正在进行。", "A request is in progress.")); return; }
        syncStore();
        const bool updates = query.compare("update", Qt::CaseInsensitive) == 0;
        setMarket(updates);
        search_->setChecked(!updates && !query.isEmpty());
        if (updates) {
            updatesOnly_ = true;
            refresh();
        } else if (!query.isEmpty()) {
            field_->setText(query);
            if (results_.isEmpty() && !entries_.isEmpty()) {
                setMarket(true);
                field_->setText(query);
            }
            scroll_->verticalScrollBar()->setValue(0);
        }
    }
    void populate(QMenu* menu) {
        sourceMenu_ = menu;
        menu->setToolTipsVisible(true);
        if (!service_->busy()) syncSources();
        const bool available = sourcesValid_ && !service_->busy();
        if (sourcesValid_) for (const auto& source : prefs_.sources) {
            const auto label = fontMetrics().elidedText(sourceName(prefs_, source), Qt::ElideMiddle, 330);
            auto* item = menu->addAction(QString(label).replace('&', QStringLiteral("&&")));
            item->setProperty(general_settings::translationDataProperty, true);
            item->setToolTip(source.key().toHtmlEscaped() + QStringLiteral("<br>") +
                marketText("右键编辑或删除", "Right-click to edit or remove"));
            item->setData(source.key());
            item->setCheckable(true);
            item->setChecked(!prefs_.unchecked.contains(source.key()));
            item->setEnabled(available);
            connect(item, &QAction::triggered, this, [this, source, item](bool checked) {
                auto next = prefs_;
                if (checked) next.unchecked.remove(source.key()); else next.unchecked.insert(source.key());
                try { commitSources(prefs_, next); invalidate(); }
                catch (const std::exception& e) { item->setChecked(!checked); status_->setValue(errorText(e)); }
            });
        }
        menu->addSeparator();
        auto* add = menu->addAction(theme::icon(Icon::Plus), marketText("添加软件源…", "Add source…"));
        add->setObjectName(QStringLiteral("extensionAddSource"));
        add->setEnabled(available && prefs_.sources.size() < 32);
        connect(add, &QAction::triggered, this, [this] { if (editMarketSource(this, prefs_)) invalidate(); });
    }
protected:
    bool eventFilter(QObject* watched, QEvent* event) override {
        const auto type = event->type();
        if ((type == QEvent::DynamicPropertyChange && watched == qApp &&
             static_cast<QDynamicPropertyChangeEvent*>(event)->propertyName() == "ffmpegppPluginCatalogRevision") ||
            (type == QEvent::WindowActivate && watched == window())) syncTimer_.start();
        if (type == QEvent::Resize && watched == scroll_->viewport()) layoutCards();
        if (type == QEvent::ContextMenu || (type == QEvent::MouseButtonPress &&
                    static_cast<QMouseEvent*>(event)->button() == Qt::RightButton)) {
            auto* menu = sourceMenu_.data();
            if (!menu || watched != menu || !menu->isVisible() || service_->busy()) return false;
            const auto pos = type == QEvent::ContextMenu ? static_cast<QContextMenuEvent*>(event)->pos()
                : static_cast<QMouseEvent*>(event)->position().toPoint();
            auto* item = menu->actionAt(pos);
            if (!item && type == QEvent::ContextMenu) item = menu->activeAction();
            if (!item || !item->isCheckable()) return false;
            for (const auto& source : std::as_const(prefs_.sources)) if (source.key() == item->data().toString()) {
                const auto point = menu->mapToGlobal(pos);
                QTimer::singleShot(0, this, [this, source, point] { sourceMenu(source, point); });
                menu->close();
                return true;
            }
        }
        return QWidget::eventFilter(watched, event);
    }
    void showEvent(QShowEvent* event) override {
        QWidget::showEvent(event);
        if (!service_->busy()) syncStore();
    }
    void changeEvent(QEvent* event) override {
        QWidget::changeEvent(event);
        if (service_ && (event->type() == QEvent::LanguageChange || event->type() == QEvent::PaletteChange)) retranslate();
    }
private:
    static QToolButton* tool(QWidget* parent, const char* id, Icon icon) {
        auto* button = new QToolButton(parent);
        button->setObjectName(QString::fromLatin1(id));
        button->setProperty("extensionAction", true);
        button->setIcon(theme::icon(icon));
        button->setIconSize(QSize(18, 18));
        button->setFixedSize(36, 36);
        button->setCursor(Qt::PointingHandCursor);
        return button;
    }
    static void label(QAbstractButton* button, const QString& value) {
        button->setToolTip(value);
        button->setAccessibleName(value);
    }
    void retranslate() {
        label(search_, marketText("搜索插件", "Search plugins"));
        label(local_, marketText("本地插件", "Installed plugins"));
        label(market_, marketText("插件市场", "Plugin marketplace"));
        label(import_, marketText("导入插件包", "Import package"));
        label(cancel_, marketText("取消请求", "Cancel request"));
        label(previous_, marketText("上一页", "Previous page"));
        label(next_, marketText("下一页", "Next page"));
        field_->setPlaceholderText(search_->accessibleName());
        render();
        if (!service_->busy() && sourcesValid_ && !storeError_) showCount();
    }
    void sourceMenu(const RepositorySource& source, const QPoint& point) {
        if (!prefs_.sources.contains(source) || service_->busy()) return;
        QMenu options(this);
        auto* edit = options.addAction(theme::icon(Icon::Sliders), marketText("编辑…", "Edit…"));
        auto* remove = options.addAction(theme::icon(Icon::Trash), marketText("删除…", "Remove…"));
        remove->setEnabled(!source.isDefault());
        const auto* chosen = options.exec(point);
        if (chosen == edit && editMarketSource(this, prefs_, source)) invalidate();
        if (chosen == remove && confirm(marketText("删除软件源", "Remove source"), source.key())) {
            auto next = prefs_;
            next.sources.removeOne(source);
            next.names.remove(source.key());
            next.unchecked.remove(source.key());
            try { commitSources(prefs_, next); invalidate(); }
            catch (const std::exception& e) { status_->setValue(errorText(e)); }
        }
    }
    void invalidate() {
        entries_.clear();
        cancelled_ = false;
        loadedSources_ = 0;
        errors_.clear();
        warnings_.clear();
        if (market_->isChecked()) { updateResults(); showCount(); }
    }
    void syncSources() {
        try {
            QSettings settings;
            const auto next = loadMarketPreferences(settings);
            if (!sourcesValid_ || prefs_ != next) { prefs_ = next; sourcesValid_ = true; invalidate(); }
        } catch (const std::exception& e) {
            sourcesValid_ = false;
            invalidate();
            status_->setValue(errorText(e));
        }
    }
    static QString configuredRoot() {
        return QSettings().value(QStringLiteral("plugins/root"),
            QStandardPaths::writableLocation(QStandardPaths::AppDataLocation) + QStringLiteral("/plugins")).toString();
    }
    static qulonglong catalogRevision() {
        return qApp->property("ffmpegppPluginCatalogRevision").toULongLong();
    }
    void syncStore() {
        const auto root = configuredRoot();
        if (!service_ || service_->installedRoot() != root) {
            delete service_;
            service_ = new ExtensionService(root, this, manager_);
            service_->confirmUnsupported = [this](const QJsonObject& m) { return confirmPlatform(this, m); };
            connect(service_, &ExtensionService::stageChanged, this, &ExtensionBrowser::stage);
            connect(service_, &ExtensionService::downloadProgress, this, [this](qint64 bytes, qint64 total) {
                // Release metadata, redirects and sidecar files do not describe
                // package progress. Keep those operations indeterminate.
                QString text;
                switch (stage_) {
                case Stage::Catalog: text = marketText("正在接收索引", "Receiving catalog"); break;
                case Stage::Download: text = marketText("正在下载插件包", "Downloading package"); break;
                case Stage::Module: text = marketText("正在下载模块", "Downloading module"); break;
                case Stage::Icon: text = marketText("正在下载图标", "Downloading icon"); break;
                default: return;
                }
                if (total > 0) {
                    const auto percent = int(qMin<qint64>(100, bytes * 100 / total));
                    progress_->setRange(0, 100);
                    progress_->setValue(percent);
                    status_->setValue(prefix() + text + QStringLiteral(" · %1%").arg(percent));
                } else {
                    progress_->setRange(0, 0);
                    status_->setValue(prefix() + text + QStringLiteral(" · %1 KiB").arg((bytes + 1023) / 1024));
                }
            });
            connect(service_, &ExtensionService::catalogWarning, this, [this](const QString& warning) {
                warnings_ << sourceName(prefs_, current_) + QStringLiteral(" · ") + warning;
            });
            connect(service_, &ExtensionService::catalogReady, this, [this](const QJsonObject&, const QJsonArray& modules) {
                // Same plugin ID from different indexes is intentional. Never alias
                // one source's data to another source's install action.
                for (const auto& m : modules) entries_.append({current_, m.toObject()});
            });
            connect(service_, &ExtensionService::installedRootChanged, this, [this] { committed(); });
            connect(service_, &ExtensionService::operationFinished, this, &ExtensionBrowser::finished);
        }
        syncSources();
        loadInstalled();
        updateResults();
        if (!storeError_ && sourcesValid_) showCount();
    }
    void loadInstalled() {
        catalogRevision_ = catalogRevision();
        installed_.clear();
        try { installed_ = installedPlugins(service_->installedRoot()); storeError_ = false; }
        catch (const std::exception& e) { storeError_ = true; status_->setValue(errorText(e)); }
    }
    void committed() {
        status_->setValue(marketText("正在刷新插件列表…", "Refreshing plugins…"));
        const auto warning = publishExtensionChange(service_->installedRoot(), true, changed_);
        loadInstalled();
        updateResults();
        if (!warning.isEmpty()) { storeError_ = true; status_->setValue(warning); }
        else if (!storeError_) showCount();
    }
    void stage(Stage stage) {
        stage_ = stage;
        progress_->setRange(0, 0);
        QString text;
        switch (stage) {
        case Stage::Connecting: text = marketText("正在连接软件源…", "Connecting to source…"); break;
        case Stage::Catalog: text = marketText("正在请求插件列表…", "Requesting catalog…"); break;
        case Stage::Compatibility: text = marketText("正在检查兼容性…", "Checking compatibility…"); break;
        case Stage::Release: text = marketText("正在查询发布版本…", "Looking up release…"); break;
        case Stage::Download: text = marketText("正在下载插件包…", "Downloading package…"); break;
        case Stage::Checksum: text = marketText("正在读取校验文件…", "Reading checksums…"); break;
        case Stage::Manifest: text = marketText("正在读取插件清单…", "Reading manifest…"); break;
        case Stage::Module: text = marketText("正在下载模块…", "Downloading module…"); break;
        case Stage::Icon: text = marketText("正在下载图标…", "Downloading icon…"); break;
        case Stage::Installing: text = marketText("正在校验并安装…", "Verifying and installing…"); break;
        }
        status_->setValue(prefix() + text);
    }
    QString prefix() const {
        if (installing_ || totalSources_ < 2) return {};
        return QStringLiteral("%1/%2 · ").arg(totalSources_ - pending_.size()).arg(totalSources_);
    }
    void operation(bool running) {
        if (!running) syncTimer_.start(); // Pick up changes deferred during network operations.
        setProperty("settingsPendingChanges", running);
        cancel_->setVisible(running);
        progress_->setVisible(running);
        for (auto* button : {import_, refresh_, local_, market_}) button->setEnabled(!running);
        primary_->setEnabled(!running);
        scroll_->widget()->setEnabled(!running);
    }
    void refresh() {
        if (service_->busy()) return;
        syncStore();
        if (!market_->isChecked()) {
            const auto warning = publishExtensionChange(service_->installedRoot(), false, changed_);
            catalogRevision_ = catalogRevision();
            if (!warning.isEmpty()) status_->setValue(warning);
            return;
        }
        if (!sourcesValid_) return;
        invalidate();
        for (const auto& source : std::as_const(prefs_.sources))
            if (!prefs_.unchecked.contains(source.key())) pending_ << source;
        totalSources_ = pending_.size();
        if (pending_.isEmpty()) { showCount(); return; }
        operation(true);
        readNext();
    }
    void readNext() {
        current_ = pending_.takeFirst();
        service_->loadSource(current_);
    }
    void finished(bool ok, const QString& message) {
        if (installing_) {
            installing_ = false;
            operation(false);
            if (!ok || !storeError_) status_->setValue(ok ? marketText("安装完成，插件默认禁用。", "Installed. New plugins are disabled by default.") : localize(message));
            return;
        }
        if (ok) ++loadedSources_;
        else if (!cancelled_) errors_ << sourceName(prefs_, current_) + QStringLiteral(" · ") + localize(message);
        if (!pending_.isEmpty()) { readNext(); return; }
        operation(false);
        status_->setValue(marketText("正在显示插件列表…", "Rendering catalog…"));
        updateResults();
        showCount();
    }
    void setMarket(bool market) {
        updatesOnly_ = false;
        (market ? market_ : local_)->setChecked(true);
        field_->clear();
        updateResults();
        if (sourcesValid_ && !storeError_) showCount();
    }
    void showCount() {
        if (!market_->isChecked()) {
            const auto enabled = std::count_if(installed_.cbegin(), installed_.cend(), [](const auto& plugin) { return plugin.enabled; });
            status_->setValue(marketText("本地插件 %1 个 · 已启用 %2 个", "%1 installed · %2 enabled").arg(installed_.size()).arg(enabled));
            status_->setToolTip(service_->installedRoot().toHtmlEscaped());
            return;
        }
        const auto count = prefs_.sources.size() - prefs_.unchecked.size();
        if (!count) status_->setValue(marketText("请从软件源菜单勾选至少一个来源。", "Choose at least one source from the Sources menu."));
        else if (cancelled_ || !errors_.isEmpty()) {
            auto status = (cancelled_ ? marketText("已取消 · 已读取 %1/%2 个软件源", "Cancelled · %1/%2 sources loaded")
                                      : marketText("已读取 %1/%2 个软件源", "%1/%2 sources loaded")).arg(loadedSources_).arg(count);
            if (!errors_.isEmpty()) status += marketText(" · %1 个失败 · ", " · %1 failed · ").arg(errors_.size()) + errors_.join(QStringLiteral(" / "));
            status_->setValue(status);
        } else if (!loadedSources_) status_->setValue(marketText("已选择 %1 个软件源", "%1 sources selected").arg(count));
        else {
            auto status = updatesOnly_ ? marketText("已检查 %1 个软件源 · %2 项可更新", "Checked %1 sources · %2 updates available").arg(loadedSources_).arg(results_.size())
                                       : marketText("已完成 · %1 个软件源 · %2 个插件", "Done · %1 sources · %2 plugins").arg(loadedSources_).arg(entries_.size());
            if (!warnings_.isEmpty()) status += QStringLiteral(" · ") + warnings_.join(QStringLiteral(" / "));
            status_->setValue(status);
        }
    }
    void updateResults() {
        const auto search = field_->text().trimmed();
        results_.clear();
        const auto matches = [&](const QString& value) { return value.contains(search, Qt::CaseInsensitive); };
        if (market_->isChecked()) {
            for (qsizetype i = 0; i < entries_.size(); ++i) {
                const auto& entry = entries_.at(i);
                if (updatesOnly_ && moduleStatus(entry.module, installed_) != ModuleStatus::UpdateAvailable) continue;
                if (search.isEmpty() || matches(entry.module.value("name").toString()) || matches(entry.module.value("id").toString()) ||
                    matches(entry.module.value("summary").toString()) || matches(sourceName(prefs_, entry.source)) ||
                    matches(entry.module.value("author").toObject().value("name").toString()) ||
                    matches(entry.module.value("tags").toVariant().toStringList().join(' '))) results_ << i;
            }
        } else {
            for (qsizetype i = 0; i < installed_.size(); ++i) {
                const auto& plugin = installed_.at(i);
                if (search.isEmpty() || matches(plugin.name) || matches(plugin.id) || matches(plugin.summary) ||
                    matches(localizedPluginText(plugin.basicInfo, "Name")) || matches(localizedPluginText(plugin.basicInfo, "Summary"))) results_ << i;
            }
        }
        if (!search.isEmpty()) {
            // A name or ID typed in the command box wins over incidental matches in summaries.
            std::stable_partition(results_.begin(), results_.end(), [&](qsizetype i) {
                const auto exact = [&](const QString& value) { return value.compare(search, Qt::CaseInsensitive) == 0; };
                if (!market_->isChecked()) return exact(installed_.at(i).name) || exact(installed_.at(i).id) ||
                    exact(localizedPluginText(installed_.at(i).basicInfo, "Name"));
                const auto& entry = entries_.at(i).module;
                return exact(entry.value("name").toString()) || exact(entry.value("id").toString());
            });
        }
        offset_ = 0;
        render();
    }
    void layoutCards() {
        const auto columns = qBound(1, (scroll_->viewport()->width() + 8) / 312, 6);
        if (columns == columns_) return;
        while (grid_->count()) delete grid_->takeAt(0);
        for (int i = 0; i < 6; ++i) grid_->setColumnStretch(i, i < columns ? 1 : 0);
        for (int i = 0; i < cards_.size(); ++i) grid_->addWidget(cards_[i], i / columns, i % columns);
        columns_ = columns;
    }
    void render() {
        const bool market = market_->isChecked();
        const auto pages = (results_.size() + pageSize - 1) / pageSize;
        const auto title = updatesOnly_ ? marketText("插件更新", "Plugin updates") : market ? marketText("插件市场", "Plugin marketplace") : marketText("本地插件", "Installed plugins");
        heading_->setValue(title);
        count_->setText(QString::number(results_.size()));
        import_->setVisible(!market);
        label(refresh_, market ? marketText("从所选软件源读取索引", "Load selected sources") : marketText("刷新目录", "Refresh folder"));
        previous_->setVisible(pages > 1);
        next_->setVisible(pages > 1);
        page_->setVisible(pages > 1);
        page_->setText(QStringLiteral("%1 / %2").arg(offset_ + 1).arg(pages));
        previous_->setEnabled(offset_ > 0);
        next_->setEnabled(offset_ + 1 < pages);
        for (auto* card : std::as_const(cards_)) { grid_->removeWidget(card); card->hide(); card->deleteLater(); }
        cards_.clear();
        scroll_->setVisible(!results_.isEmpty());
        empty_->setVisible(results_.isEmpty());
        if (results_.isEmpty()) {
            const bool filtering = !field_->text().trimmed().isEmpty();
            const auto icon = filtering ? Icon::Search : market ? Icon::Market : Icon::Plugin;
            emptyIcon_->setPixmap(theme::icon(icon).pixmap(QSize(44, 44), devicePixelRatioF()));
            prompt_->setText(filtering ? marketText("未找到匹配的插件", "No matching plugins") :
                market ? (cancelled_ ? marketText("已取消读取", "Loading cancelled") :
                          !errors_.isEmpty() ? marketText("未能从全部软件源读取列表", "Some sources failed to load") :
                          updatesOnly_ && loadedSources_ ? marketText("没有可用的插件更新", "No plugin updates available") :
                          loadedSources_ ? marketText("所选软件源暂无插件", "No plugins in these sources") : marketText("浏览插件市场", "Browse plugins"))
                       : marketText("暂无本地插件", "No installed plugins"));
            help_->setText(filtering ? marketText("尝试其他关键词。", "Try another search.") :
                market ? marketText("可在软件源菜单选择多个来源，点击读取后连接。", "Choose sources from the Sources menu. Connect only when you load them.")
                       : marketText("导入 .fppplugin 文件，或前往插件市场。", "Import a .fppplugin file or open the marketplace."));
            const bool lookup = filtering && !market && entries_.isEmpty();
            primary_->setText(lookup ? marketText("在插件市场搜索", "Search marketplace") : filtering ? marketText("清除搜索", "Clear search") :
                market ? marketText("读取插件列表", "Load plugins") : marketText("导入插件包", "Import package"));
            primary_->setIcon(theme::primaryIcon(lookup ? Icon::Search : filtering ? Icon::Close : market ? Icon::Refresh : Icon::Plus));
            primary_->setEnabled(!service_->busy() && (filtering || !market || (sourcesValid_ && prefs_.unchecked.size() < prefs_.sources.size())));
        } else {
            const auto end = qMin<qsizetype>(results_.size(), (offset_ + 1) * pageSize);
            for (auto i = offset_ * pageSize; i < end; ++i) cards_ << makeCard(results_.at(i), market);
        }
        columns_ = 0;
        layoutCards();
        scroll_->verticalScrollBar()->setValue(0);
    }
    QPixmap artwork(const InstalledPlugin* plugin) const {
        if (plugin && !plugin->icon.isEmpty()) {
            try {
                const auto root = rootPath(service_->installedRoot(), false);
                const auto file = child(root, QStringLiteral("packages/") + plugin->directory + '/' + plugin->icon);
                auto bytes = readFile(file, 512 * 1024);
                QBuffer buffer(&bytes);
                buffer.open(QIODevice::ReadOnly);
                QImageReader reader(&buffer);
                const QList<QByteArray> formats{"png", "jpeg", "webp", "gif"};
                if (!formats.contains(reader.format())) return theme::icon(Icon::Plugin).pixmap(QSize(24, 24), devicePixelRatioF());
                const auto size = reader.size();
                if (!size.isEmpty() && size.width() <= 2048 && size.height() <= 2048) {
                    reader.setScaledSize(size.scaled(QSize(36, 36) * devicePixelRatioF(), Qt::KeepAspectRatio));
                    auto image = QPixmap::fromImage(reader.read());
                    image.setDevicePixelRatio(devicePixelRatioF());
                    if (!image.isNull()) return image;
                }
            } catch (const std::exception&) { /* Missing artwork must not hide the plugin. */ }
        }
        return theme::icon(Icon::Plugin).pixmap(QSize(24, 24), devicePixelRatioF());
    }
    QWidget* makeCard(qsizetype index, bool market) {
        auto* card = new QFrame(scroll_->widget());
        card->setObjectName(QStringLiteral("extensionCard"));
        card->setProperty("role", "surface");
        card->setSizePolicy(QSizePolicy::Expanding, QSizePolicy::Fixed);
        const auto* plugin = market ? nullptr : &installed_.at(index);
        const auto module = market ? entries_.at(index).module : QJsonObject{};
        const auto name = market ? module.value("name").toString() : localizedPluginText(plugin->basicInfo, "Name");
        const auto id = market ? module.value("id").toString() : plugin->id;
        const auto summary = market ? module.value("summary").toString() : localizedPluginText(plugin->basicInfo, "Summary");
        card->setProperty("pluginId", id);
        auto* layout = new QVBoxLayout(card);
        layout->setContentsMargins(18, 16, 16, 14);
        layout->setSpacing(12);
        auto* header = new QHBoxLayout;
        layout->addLayout(header);
        header->setSpacing(10);
        auto* icon = new QLabel(card);
        auto image = artwork(plugin);
        icon->setAlignment(Qt::AlignCenter);
        icon->setFixedSize(36, 36);
        if (!plugin || plugin->icon.isEmpty()) {
            const auto color = palette().color(QPalette::Link);
            QPainter ink(&image);
            ink.setCompositionMode(QPainter::CompositionMode_SourceIn);
            ink.fillRect(image.rect(), color);
            ink.end();
            icon->setObjectName(QStringLiteral("extensionFallbackIcon"));
        }
        icon->setPixmap(image);
        header->addWidget(icon);
        auto* title = new MarketLabel(card);
        title->setObjectName(QStringLiteral("extensionTitle"));
        title->setValue(name);
        header->addWidget(title, 1);
        const auto status = market ? moduleStatus(module, installed_) : ModuleStatus::AlreadyInstalled;
        const auto badge = market ? module.value("version").toString() : plugin->version;
        auto* version = new QLabel(card);
        version->setObjectName(QStringLiteral("extensionVersion"));
        version->setProperty(general_settings::translationDataProperty, true);
        version->setTextFormat(Qt::PlainText);
        const auto appVersion = module.value("app_version").toString();
        const auto requirement = appVersion == QStringLiteral("*") ? marketText("不限版本", "Any version") : appVersion;
        const auto display = market && status != ModuleStatus::Installable ? moduleStatusText(status) : badge;
        // Measure after the label-small rule is active. AlignTop prevents the
        // badge from stretching to the artwork height on the same row.
        version->ensurePolished();
        version->setAlignment(Qt::AlignCenter);
        version->setText(version->fontMetrics().elidedText(display, Qt::ElideRight, 92));
        version->setAccessibleName(display);
        const auto versionText = marketText("版本 · ", "Version · ") + badge;
        version->setToolTip(market ? versionText + QStringLiteral(" · ") + moduleStatusText(status) +
                            QStringLiteral(" · API %1\n").arg(module.value("api_version").toInteger()) +
                            marketText("主程序版本要求 · ", "App requirement · ") + requirement : versionText);
        header->addWidget(version, 0, Qt::AlignTop);
        auto* description = new MarketLabel(card);
        description->setObjectName(QStringLiteral("extensionSummary"));
        description->setValue(summary.trimmed().isEmpty() ? marketText("无描述", "No description") : summary);
        layout->addWidget(description);
        if (status == ModuleStatus::UpdateAvailable) {
            const auto previous = std::find_if(installed_.cbegin(), installed_.cend(), [&](const auto& p) { return p.id == id; });
            if (previous != installed_.cend()) {
                auto* versions = new MarketLabel(card);
                versions->setObjectName("extensionUpdateVersions");
                versions->setValue(previous->version + QStringLiteral("  →  ") + badge);
                layout->addWidget(versions);
            }
        }
        auto* footer = new QHBoxLayout;
        footer->setSpacing(6);
        layout->addLayout(footer);
        auto* details = tool(card, "extensionInfo", Icon::Info);
        label(details, marketText("更多信息", "Details") + QStringLiteral(" · ") + name);
        if (market) {
            const auto entry = entries_.at(index);
            auto* origin = new MarketLabel(card);
            origin->setObjectName(QStringLiteral("extensionOrigin"));
            origin->setValue(sourceName(prefs_, entry.source));
            origin->setToolTip(entry.source.key());
            footer->addWidget(origin, 1);
            footer->addWidget(details);
            auto* install = tool(card, "extensionInstallModule", Icon::Import);
            label(install, moduleStatusText(status) + QStringLiteral(" · ") + name);
            install->setEnabled(canInstall(status) && !storeError_);
            footer->addWidget(install);
            connect(details, &QToolButton::clicked, this, [this, entry] { marketDetails(entry, false); });
            connect(install, &QToolButton::clicked, this, [this, entry] { marketDetails(entry, true); });
        } else {
            footer->addWidget(details);
            if (plugin->configurable && plugin->supported && plugin->enabled) {
                auto* settings = tool(card, "extensionConfigure", Icon::Sliders);
                label(settings, marketText("设置与节点", "Settings and nodes") + QStringLiteral(" · ") + name);
                connect(settings, &QToolButton::clicked, this, [this, id] { showPluginPreferences(this, id); });
                footer->addWidget(settings);
            }
            footer->addStretch();
            auto* enabled = new theme::MaterialSwitch(card);
            enabled->setObjectName(QStringLiteral("extensionTogglePlugin"));
            enabled->setChecked(plugin->enabled);
            enabled->setEnabled(plugin->supported || plugin->enabled);
            if (!plugin->supported) footer->addWidget(new QLabel(marketText("系统不兼容", "Unsupported OS"), card));
            label(enabled, (plugin->enabled ? marketText("禁用", "Disable") : marketText("启用", "Enable")) + QStringLiteral(" · ") + name);
            footer->addWidget(enabled);
            connect(enabled, &QCheckBox::clicked, this, [this, plugin = *plugin, enabled] {
                enabled->setChecked(plugin.enabled);
                if (!plugin.enabled && !confirm(marketText("启用插件", "Enable plugin"),
                        marketText("启用 %1 后，主机可以加载其主题或运行包内的 WASM 模块。请核对权限：", "Enable %1 to make its themes or WASM module available. Grant the following permissions?").arg(plugin.name)
                        + QStringLiteral("\n\n") + permissions(plugin))) return;
                editPlugin(plugin, [&] { setPluginEnabled(service_->installedRoot(), plugin.id, !plugin.enabled,
                    plugin.enabled ? QStringList{} : plugin.requestedPermissions); });
            });
            connect(details, &QToolButton::clicked, this, [this, plugin = *plugin] { localDetails(plugin); });
        }
        return card;
    }
    bool confirm(const QString& title, const QString& message) {
        QMessageBox dialog(QMessageBox::Question, title, {}, QMessageBox::Yes | QMessageBox::Cancel, this);
        dialog.setTextFormat(Qt::PlainText);
        dialog.setText(message);
        dialog.setDefaultButton(QMessageBox::Cancel);
        return dialog.exec() == QMessageBox::Yes;
    }
    static QString permissions(const InstalledPlugin& plugin) {
        return plugin.requestedPermissions.isEmpty() ? marketText("无额外权限", "No extra permissions") : plugin.requestedPermissions.join('\n');
    }
    void marketDetails(const Entry& entry, bool install) {
        const auto& m = entry.module;
        const auto title = m.value("name").toString() + QStringLiteral(" · ") + m.value("version").toString();
        const auto source = m.value("source").toObject();
        const auto description = QStringList{m.value("summary").toString(),
            m.value("author").toObject().value("name").toString() + QStringLiteral(" · ") + m.value("license").toString(),
            moduleStatusText(moduleStatus(m, installed_)) + QStringLiteral(" · API %1").arg(m.value("api_version").toInteger()),
            marketText("插件宿主版本 · ", "Plugin host · ") + QString::fromLatin1(plugins::hostVersion) + QStringLiteral(" · API %1").arg(plugins::hostApiVersion),
            marketText("主程序版本要求 · ", "App requirement · ") + m.value("app_version").toString(),
            marketText("软件源 · ", "Source · ") + entry.source.key(), m.value("id").toString(),
            source.value("repo").toString(), source.value("commit").toString()}.join('\n');
        QMessageBox dialog(QMessageBox::Information, title, {}, QMessageBox::Close, this);
        dialog.setTextFormat(Qt::PlainText);
        dialog.setText(description);
        if (!install) { dialog.exec(); return; }
        if (service_->busy() || !confirm(marketText("安装插件", "Install plugin"), title + QStringLiteral("\n\n") + description +
                marketText("\n\n校验不能替代发布者签名。安装后默认禁用，启用时需确认权限。继续？",
                           "\n\nChecksums cannot establish publisher identity. New packages stay disabled pending permission review. Continue?"))) return;
        try {
            QSettings settings;
            require(loadMarketPreferences(settings) == prefs_ && configuredRoot() == service_->installedRoot(),
                marketText("软件源或安装目录已更改，请刷新后重试。", "Sources or installation folder changed. Refresh and try again."));
            installing_ = true;
            operation(true);
            service_->installModule(entry.source, m);
        } catch (const std::exception& e) { status_->setValue(errorText(e)); }
    }
    void requireCurrent(const InstalledPlugin& plugin) const {
        const auto root = configuredRoot();
        require(root == service_->installedRoot(), marketText("安装目录已更改，请刷新后重试。", "Installation folder changed. Refresh and try again."));
        const auto current = installedPlugins(root);
        require(std::any_of(current.begin(), current.end(), [&](const auto& p) {
            return p.id == plugin.id && p.directory == plugin.directory && p.enabled == plugin.enabled;
        }), marketText("插件已更改，请刷新后重试。", "Plugin changed. Refresh and try again."));
    }
    template<typename Edit> void editPlugin(const InstalledPlugin& plugin, Edit action) {
        try {
            requireCurrent(plugin);
            action();
            committed();
        } catch (const std::exception& e) { status_->setValue(errorText(e)); }
    }
    void localDetails(InstalledPlugin plugin) {
        // Applying a theme may recreate the card while its dialog is open.
        try { requireCurrent(plugin); }
        catch (const std::exception& e) { syncStore(); status_->setValue(errorText(e)); return; }
        QDialog dialog(this);
        dialog.setWindowTitle(marketText("插件详情", "Plugin details"));
        auto* layout = new QVBoxLayout(&dialog);
        layout->setContentsMargins(20, 20, 20, 16);
        layout->setSpacing(12);
        auto* text = new QPlainTextEdit(&dialog);
        text->setReadOnly(true);
        text->setPlainText(QStringList{plugin.name + QStringLiteral(" · ") + plugin.version, plugin.id, {}, plugin.summary,
            {}, marketText("声明权限", "Requested permissions"), permissions(plugin)}.join('\n'));
        layout->addWidget(text);
        auto* buttons = new QDialogButtonBox(QDialogButtonBox::Close, &dialog);
        auto* configure = buttons->addButton(marketText("设置与节点…", "Settings and nodes…"), QDialogButtonBox::ActionRole);
        auto* remove = buttons->addButton(marketText("删除…", "Remove…"), QDialogButtonBox::DestructiveRole);
        auto* rollback = buttons->addButton(marketText("回退…", "Roll back…"), QDialogButtonBox::ActionRole);
        try {
            const auto details = pluginDetails(service_->installedRoot(), plugin.id);
            if (details.manifest.contains("platforms")) text->appendPlainText(marketText("支持系统  ", "Supported systems  ") +
                details.manifest.value("platforms").toVariant().toStringList().join(", "));
            rollback->setEnabled(details.hasRollback);
            if (!details.manifest.value("themes").toArray().isEmpty()) {
                if (details.manifest.value("Node_info").toArray().isEmpty() && !details.manifest.contains("settings"))
                    configure->hide();
                auto* themes = buttons->addButton(marketText("插件主题…", "Plugin themes…"), QDialogButtonBox::ActionRole);
                themes->setEnabled(plugin.enabled);
                themes->setObjectName("extensionPluginThemes");
                if (!plugin.enabled) text->appendPlainText(marketText("启用插件后可预览和应用主题。", "Enable this plugin to preview and apply themes."));
                connect(themes, &QPushButton::clicked, &dialog, [&] {
                    try { requireCurrent(plugin); showPluginThemes(&dialog, plugin.id); }
                    catch (const std::exception& e) { text->appendPlainText(errorText(e)); }
                });
            }
        }
        catch (const std::exception& e) { text->appendPlainText(errorText(e)); rollback->setEnabled(false); configure->setEnabled(false); }
        layout->addWidget(buttons);
        connect(buttons, &QDialogButtonBox::rejected, &dialog, &QDialog::reject);
        connect(configure, &QPushButton::clicked, &dialog, [&] { dialog.done(1); });
        connect(remove, &QPushButton::clicked, &dialog, [&] { dialog.done(2); });
        connect(rollback, &QPushButton::clicked, &dialog, [&] { dialog.done(3); });
        dialog.resize(560, 320);
        switch (dialog.exec()) {
        case 1:
            try {
                requireCurrent(plugin);
                configureInstalled(this, service_->installedRoot(), plugin, [this] { committed(); });
            }
            catch (const std::exception& e) { status_->setValue(errorText(e)); }
            break;
        case 2:
            if (confirm(marketText("删除插件", "Remove plugin"), marketText("删除 %1 的当前和上一版本？", "Remove the current and previous versions of %1?").arg(plugin.name)))
                editPlugin(plugin, [&] { removePlugin(service_->installedRoot(), plugin.id); });
            break;
        case 3:
            if (confirm(marketText("回退插件", "Roll back plugin"), marketText("恢复 %1 的上一版本并禁用该插件及其依赖项？", "Restore the previous version of %1 and disable it and its dependents?").arg(plugin.name)))
                editPlugin(plugin, [&] { rollbackPlugin(service_->installedRoot(), plugin.id); });
            break;
        }
    }
    void importPackage() {
        const auto file = QFileDialog::getOpenFileName(this, marketText("导入插件包", "Import package"), {}, QStringLiteral("*.fppplugin"));
        if (file.isEmpty()) return;
        try {
            const auto bytes = readFile(pathFs(file), packageLimit);
            const auto package = inspectPluginPackage(bytes);
            const auto name = package.manifest.value("Basic_info").toObject().value("Name").toString();
            if (!confirm(marketText("导入插件", "Import plugin"), name + QStringLiteral("\n") + package.requestedPermissions.join('\n') +
                    marketText("\n\n安装后默认禁用。继续？", "\n\nThe plugin will be disabled by default. Continue?"))) return;
            require(configuredRoot() == service_->installedRoot(), marketText("安装目录已更改，请刷新后重试。", "Installation folder changed. Refresh and try again."));
            if (!confirmPlatform(this, package.manifest)) return;
            require(configuredRoot() == service_->installedRoot(), marketText("安装目录已更改。", "Installation folder changed."));
            (void)commitPackage(service_->installedRoot(), package, true);
            committed();
        } catch (const std::exception& e) { status_->setValue(errorText(e)); }
    }
    std::function<void(const QString&)> changed_;
    QTimer syncTimer_;
    qulonglong catalogRevision_ = 0;
    QPointer<QMenu> sourceMenu_;
    QPointer<QNetworkAccessManager> manager_;
    ExtensionService* service_ = nullptr;
    MarketPreferences prefs_;
    QList<RepositorySource> pending_;
    RepositorySource current_;
    qsizetype totalSources_ = 0, loadedSources_ = 0;
    Stage stage_ = Stage::Connecting;
    QStringList errors_, warnings_;
    QList<Entry> entries_;
    QList<InstalledPlugin> installed_;
    QList<qsizetype> results_;
    QList<QWidget*> cards_;
    int columns_ = 0, offset_ = 0;
    bool updatesOnly_ = false;
    bool sourcesValid_ = false, cancelled_ = false, installing_ = false, storeError_ = false;
    QToolButton *search_, *local_, *market_, *refresh_, *import_, *cancel_, *previous_, *next_;
    QLineEdit* field_;
    MarketLabel *heading_, *status_;
    QLabel* count_;
    QLabel *page_, *prompt_, *help_, *emptyIcon_;
    QPushButton* primary_;
    QWidget* empty_;
    QScrollArea* scroll_;
    QGridLayout* grid_;
    QProgressBar* progress_;
};
