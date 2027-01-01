// Included in extension_settings.cpp. All plugin management uses this page and
// the validated repository, credential and installation APIs.
QString marketText(const char* zh, const char* en) {
    Q_UNUSED(en);
    return localize(QString::fromUtf8(zh));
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
    auto* savedStatus = new QLabel(marketText("密钥输入框保持空白以保护已保存的内容。", "The key field stays empty to protect saved values."), &dialog);
    savedStatus->setObjectName(QStringLiteral("extensionSourceCredentialStatus"));
    savedStatus->setWordWrap(true);
    savedStatus->setProperty("role", "muted");
    form->addRow(savedStatus);
    if (original && original->isGithub()) {
        auto* statusWatcher = new QFutureWatcher<QString>(&dialog);
        QObject::connect(statusWatcher, &QFutureWatcher<QString>::finished, &dialog, [statusWatcher, savedStatus] {
            savedStatus->setText(statusWatcher->result());
            statusWatcher->deleteLater();
        });
        const auto presentText = marketText("已保存认证密钥。留空保存会保留现有值。", "An authentication key is saved. Leave the field empty to keep it.");
        const auto absentText = marketText("尚未保存认证密钥。公开仓库可以不填写。", "No authentication key is saved. Public repositories do not require one.");
        statusWatcher->setFuture(QtConcurrent::run([source = *original, presentText, absentText] {
            QString stored, problem;
            const auto ok = readCredential(QString::fromLatin1(credentialService), account(source), &stored, &problem);
            const bool present = !stored.isEmpty();
            stored.fill(QChar::Null);
            if (!ok) return problem;
            return present ? presentText : absentText;
        }));
    }
    auto* forget = new theme::WrappingCheckBox(marketText("移除此仓库的已保存凭据", "Forget saved credentials for this repository"), &dialog);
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
    auto* hide = new theme::WrappingCheckBox(marketText("以后不再显示添加源警告", "Do not show this warning again"), &dialog);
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
            auto value = key->text().trimmed();
            validToken(value);
            if (!value.isEmpty() || forget->isChecked()) {
                require(source.isGithub(), marketText("密钥仅限 GitHub 仓库。", "Keys are supported only for GitHub repositories."));
                key->clear();
                // Commit the non-secret settings first. A stale source editor or a
                // failed settings write must never replace an existing credential.
                const auto previous = prefs;
                commitSources(prefs, next);
                error->setText(marketText("正在保存到系统凭据库…", "Saving to the system credential store…"));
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
                    return ok ? QString{} : problem.isEmpty() ? QCoreApplication::translate("FppUi", "无法保存仓库凭据。") : problem;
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

// Keep names, summaries and request errors readable in narrow cards. Wrapping
// provides height-for-width without constraining the grid to the longest name.
class MarketLabel final : public QLabel {
public:
    explicit MarketLabel(QWidget* parent) : QLabel(parent) {
        setTextFormat(Qt::PlainText);
        setSizePolicy(QSizePolicy::Ignored, QSizePolicy::Preferred);
        setWordWrap(true);
        setProperty(general_settings::translationDataProperty, true);
    }
    void setValue(const QString& value) {
        value_ = value.simplified();
        setAccessibleName(value_);
        setToolTip(value.toHtmlEscaped().prepend(QStringLiteral("<qt>")).append(QStringLiteral("</qt>")));
        setText(value_);
    }
    void setCopyable() {
        copyable_ = true;
        setTextInteractionFlags(Qt::TextSelectableByMouse | Qt::TextSelectableByKeyboard);
        setFocusPolicy(Qt::ClickFocus);
        setCursor(Qt::IBeamCursor);
    }
protected:
    void keyPressEvent(QKeyEvent* event) override {
        if (copyable_ && event->matches(QKeySequence::Copy)) {
            QApplication::clipboard()->setText(hasSelectedText() ? selectedText() : value_);
            event->accept();
            return;
        }
        QLabel::keyPressEvent(event);
    }
    void contextMenuEvent(QContextMenuEvent* event) override {
        if (!copyable_) return QLabel::contextMenuEvent(event);
        QMenu menu(this);
        auto* copy = menu.addAction(marketText("复制", "Copy"));
        copy->setEnabled(!value_.isEmpty());
        connect(copy, &QAction::triggered, this, [this] {
            QApplication::clipboard()->setText(hasSelectedText() ? selectedText() : value_);
        });
        auto* full = menu.addAction(marketText("复制完整文本", "Copy full text"));
        full->setEnabled(!value_.isEmpty());
        connect(full, &QAction::triggered, this, [this] { QApplication::clipboard()->setText(value_); });
        menu.exec(event->globalPos());
    }
private:
    QString value_;
    bool copyable_ = false;
};

class AgentSkillsPage final : public QWidget {
public:
    explicit AgentSkillsPage(QWidget* parent) : QWidget(parent) {
        setObjectName(QStringLiteral("extensionSkillsPage"));
        auto* layout = new QVBoxLayout(this);
        layout->setContentsMargins(0, 0, 0, 0);
        layout->setSpacing(12);
        note_ = new QLabel(this);
        note_->setObjectName(QStringLiteral("extensionSkillsNote"));
        note_->setWordWrap(true);
        note_->setProperty("role", "muted");
        layout->addWidget(note_);
        auto* actions = new theme::FlowLayout;
        import_ = new QPushButton(this);
        import_->setObjectName(QStringLiteral("extensionImportSkills"));
        import_->setIcon(theme::icon(theme::Icon::Import));
        preview_ = new QPushButton(this);
        preview_->setObjectName(QStringLiteral("extensionPreviewSkill"));
        toggle_ = new QPushButton(this);
        toggle_->setObjectName(QStringLiteral("extensionToggleSkill"));
        remove_ = new QPushButton(this);
        remove_->setObjectName(QStringLiteral("extensionDeleteSkill"));
        for (auto* button : {import_, preview_, toggle_, remove_}) actions->addWidget(button);
        layout->addLayout(actions);
        table_ = new QTableWidget(0, 3, this);
        table_->setObjectName(QStringLiteral("extensionAgentSkills"));
        table_->setSelectionBehavior(QAbstractItemView::SelectRows);
        table_->setSelectionMode(QAbstractItemView::SingleSelection);
        table_->setEditTriggers(QAbstractItemView::NoEditTriggers);
        table_->setWordWrap(true);
        table_->setShowGrid(false);
        table_->setTextElideMode(Qt::ElideNone);
        table_->horizontalHeader()->setSectionResizeMode(0, QHeaderView::Stretch);
        table_->horizontalHeader()->setSectionResizeMode(1, QHeaderView::ResizeToContents);
        table_->horizontalHeader()->setSectionResizeMode(2, QHeaderView::ResizeToContents);
        table_->verticalHeader()->hide();
        table_->verticalHeader()->setMinimumSectionSize(56);
        table_->verticalHeader()->setSectionResizeMode(QHeaderView::ResizeToContents);
        layout->addWidget(table_, 1);
        empty_ = new QLabel(this);
        empty_->setObjectName(QStringLiteral("extensionSkillsEmpty"));
        empty_->setAlignment(Qt::AlignCenter);
        empty_->setWordWrap(true);
        layout->addWidget(empty_, 1);
        error_ = new QLabel(this);
        error_->setObjectName(QStringLiteral("extensionSkillsStatus"));
        error_->setWordWrap(true);
        error_->setTextFormat(Qt::PlainText);
        error_->hide();
        layout->addWidget(error_);
        connect(table_, &QTableWidget::itemSelectionChanged, this, [this] { updateActions(); });
        connect(import_, &QPushButton::clicked, this, [this] { guard([&] { importSkills(); }); });
        connect(preview_, &QPushButton::clicked, this, [this] { guard([&] { preview(); }); });
        connect(toggle_, &QPushButton::clicked, this, [this] { guard([&] {
            const auto skill = selected();
            if (!skill.enabled && !confirm(marketText("启用 AI 技能", "Enable AI skill"),
                    marketText("%1 的正文会随聊天发送给所选 AI 服务。确认启用？", "The content of %1 will be sent to the selected AI service with chat messages. Enable it?").arg(skill.name))) return;
            QSettings settings;
            setAgentSkillEnabled(settings, skill.id, !skill.enabled);
            refresh();
        }); });
        connect(remove_, &QPushButton::clicked, this, [this] { guard([&] {
            const auto skill = selected();
            if (!confirm(marketText("删除技能", "Remove skill"), marketText("删除 %1？", "Remove %1?").arg(skill.name))) return;
            QSettings settings;
            removeAgentSkill(settings, skill.id);
            refresh();
        }); });
        refresh();
    }
    void filter(const QString& query) { query_ = query.trimmed(); render(); }
    void refresh(bool resetQuery = false) {
        if (resetQuery) query_.clear();
        guard([&] { QSettings settings; skills_ = loadAgentSkills(settings); render(); });
    }
protected:
    void changeEvent(QEvent* event) override {
        QWidget::changeEvent(event);
        if (table_ && event->type() == QEvent::LanguageChange) render();
    }
private:
    template<class Function> void guard(Function action) {
        try { action(); }
        catch (const std::exception& e) { error_->setText(errorText(e)); error_->show(); }
    }
    bool confirm(const QString& title, const QString& text) {
        QMessageBox box(QMessageBox::Question, title, text, QMessageBox::Yes | QMessageBox::Cancel, this);
        box.setTextFormat(Qt::PlainText);
        box.setDefaultButton(QMessageBox::Cancel);
        return box.exec() == QMessageBox::Yes;
    }
    AgentSkill selected() const {
        const auto* item = table_->item(table_->currentRow(), 0);
        require(item != nullptr, marketText("请先选择技能。", "Select a skill first."));
        QSettings settings;
        const auto latest = loadAgentSkills(settings);
        for (const auto& skill : latest) if (skill.id == item->data(Qt::UserRole).toString()) return skill;
        fail(marketText("技能已更改，请刷新后重试。", "Skills changed. Refresh and try again."));
    }
    void updateActions() {
        const bool selected = !table_->selectedItems().isEmpty();
        for (auto* button : {preview_, toggle_, remove_}) button->setEnabled(selected);
    }
    void render() {
        note_->setText(marketText("技能仅为文本，不会增加工具权限。启用后正文会随聊天发送给 AI 服务，请先检查内容。", "Skills contain text and grant no tool permissions. Enabled content is sent to the AI service with chat messages. Review it first."));
        import_->setText(marketText("导入技能包", "Import skills"));
        preview_->setText(marketText("查看内容", "View content"));
        toggle_->setText(marketText("启用 / 禁用", "Enable / disable"));
        remove_->setText(marketText("删除", "Remove"));
        table_->setHorizontalHeaderLabels({marketText("技能", "Skill"), marketText("大小", "Size"), marketText("状态", "Status")});
        table_->setRowCount(0);
        for (const auto& skill : skills_) {
            if (!query_.isEmpty() && !skill.name.contains(query_, Qt::CaseInsensitive) && !skill.id.contains(query_, Qt::CaseInsensitive)) continue;
            const auto row = table_->rowCount();
            table_->insertRow(row);
            auto* name = new QTableWidgetItem(skill.name + '\n' + skill.id);
            name->setData(Qt::UserRole, skill.id);
            name->setToolTip(skill.name + '\n' + skill.id);
            table_->setItem(row, 0, name);
            table_->setItem(row, 1, new QTableWidgetItem(QStringLiteral("%1 B").arg(skill.content.toUtf8().size())));
            table_->setItem(row, 2, new QTableWidgetItem(skill.enabled ? marketText("已启用", "Enabled") : marketText("已禁用", "Disabled")));
        }
        table_->setVisible(table_->rowCount() > 0);
        empty_->setVisible(table_->rowCount() == 0);
        empty_->setText(query_.isEmpty() ? marketText("暂无技能包，可导入 JSON、Markdown 或 ZIP 文件。", "No skills yet. Import a JSON, Markdown or ZIP file.")
                                      : marketText("未找到匹配的技能", "No matching skills"));
        updateActions();
    }
    void preview() {
        const auto skill = selected();
        QDialog dialog(this);
        dialog.setWindowTitle(skill.name);
        auto* layout = new QVBoxLayout(&dialog);
        auto* text = new QPlainTextEdit(skill.content, &dialog);
        text->setReadOnly(true);
        layout->addWidget(text);
        auto* buttons = new QDialogButtonBox(QDialogButtonBox::Close, &dialog);
        layout->addWidget(buttons);
        connect(buttons, &QDialogButtonBox::rejected, &dialog, &QDialog::reject);
        dialog.resize(600, 420);
        dialog.exec();
    }
    void importSkills() {
        const auto path = QFileDialog::getOpenFileName(this, marketText("导入技能包", "Import skills"), {}, QStringLiteral("*.json *.md *.zip"));
        if (path.isEmpty()) return;
        const auto imported = parseSkillImport(readFile(pathFs(path), skillImportLimit), path);
        QDialog dialog(this);
        dialog.setWindowTitle(marketText("技能导入预览", "Review skills"));
        auto* layout = new QVBoxLayout(&dialog);
        auto* note = new QLabel(marketText("新技能默认禁用。同 ID 的已有技能会保留。启用后正文将发送给 AI 服务。", "New skills are disabled by default. Existing IDs are kept. Enabled content is sent to the AI service."), &dialog);
        note->setWordWrap(true);
        layout->addWidget(note);
        QString content;
        for (const auto& skill : imported) content += skill.name + QStringLiteral(" · %1 B\n").arg(skill.content.toUtf8().size()) + skill.content + QStringLiteral("\n\n");
        auto* text = new QPlainTextEdit(content, &dialog);
        text->setReadOnly(true);
        layout->addWidget(text);
        auto* buttons = new QDialogButtonBox(QDialogButtonBox::Ok | QDialogButtonBox::Cancel, &dialog);
        layout->addWidget(buttons);
        connect(buttons, &QDialogButtonBox::accepted, &dialog, &QDialog::accept);
        connect(buttons, &QDialogButtonBox::rejected, &dialog, &QDialog::reject);
        dialog.resize(600, 440);
        if (dialog.exec() != QDialog::Accepted) return;
        QSettings settings;
        const auto count = importAgentSkills(settings, imported);
        refresh();
        error_->setText(marketText("已导入 %1 项技能，新项默认禁用。", "Imported %1 skills. New skills are disabled.").arg(count));
        error_->show();
    }
    QList<AgentSkill> skills_;
    QString query_;
    QLabel *note_, *empty_, *error_;
    QPushButton *import_, *preview_, *toggle_, *remove_;
    QTableWidget* table_;
};

class ExtensionTabs final : public QFrame {
public:
    explicit ExtensionTabs(QWidget* parent) : QFrame(parent) {
        setObjectName(QStringLiteral("extensionRail"));
        selection_ = new QWidget(this);
        selection_->setObjectName(QStringLiteral("extensionSelection"));
        selection_->setAttribute(Qt::WA_StyledBackground);
        selection_->setAttribute(Qt::WA_TransparentForMouseEvents);
        selection_->setFocusPolicy(Qt::NoFocus);
        connect(&slide_, &theme::Motion::valueChanged, this, [this](const QVariant& value) {
            const auto progress = value.toReal();
            const QRectF frame(from_.topLeft() + (to_.topLeft() - from_.topLeft()) * progress,
                               from_.size() + (to_.size() - from_.size()) * progress);
            selection_->setGeometry(frame.toAlignedRect());
        });
        connect(&slide_, &theme::Motion::finished, this, [this] { selection_->setGeometry(to_.toRect()); });
    }
    void follow(QToolButton* button) {
        connect(button, &QToolButton::toggled, this, [this, button](bool checked) { if (checked) select(button, true); });
    }
protected:
    bool event(QEvent* event) override {
        const auto result = QFrame::event(event);
        if (event->type() == QEvent::Show || event->type() == QEvent::Resize || event->type() == QEvent::LayoutRequest) {
            QTimer::singleShot(0, this, [this] {
                if (selected_ && (to_ != QRectF(selected_->geometry()) || !isVisible())) select(selected_, false);
            });
        }
        return result;
    }
private:
    void select(QToolButton* button, bool animate) {
        selected_ = button;
        const QRectF target(button->geometry());
        if (target.isEmpty()) return;
        from_ = selection_->geometry();
        to_ = target;
        slide_.stop();
        selection_->lower();
        if (animate && isVisible() && !theme::Motion::reduced() && from_ != to_) slide_.play(0., 1., 220);
        else selection_->setGeometry(target.toRect());
    }
    QPointer<QToolButton> selected_;
    QWidget* selection_ = nullptr;
    QRectF from_, to_;
    theme::Motion slide_{this, QStringLiteral("extension_tab_slide")};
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
        auto* body = new QVBoxLayout;
        body->setContentsMargins(24, 24, 24, 0);
        body->setSpacing(16);
        shell->addLayout(body, 1);
        auto* header = new QHBoxLayout;
        body->addLayout(header);
        heading_ = new MarketLabel(this);
        heading_->setObjectName(QStringLiteral("extensionHeading"));
        heading_->setSizePolicy(QSizePolicy::Preferred, QSizePolicy::Preferred);
        header->addWidget(heading_);
        count_ = new QLabel(this);
        count_->setObjectName(QStringLiteral("extensionCount"));
        header->addWidget(count_, 1);
        import_ = tool(this, "extensionImportPlugin", Icon::Import);
        refresh_ = tool(this, "extensionRefresh", Icon::Refresh);
        header->addWidget(import_);
        header->addWidget(refresh_);
        journal_ = tool(this, "extensionRequestLogs", Icon::Logs);
        connect(journal_, &QToolButton::clicked, this, [this] { showRequestLogs(); });
        auto* navigation = new QHBoxLayout;
        navigation->setSpacing(12);
        body->addLayout(navigation);
        auto* tabs = new ExtensionTabs(this);
        auto* tabsLayout = new QHBoxLayout(tabs);
        tabsLayout->setContentsMargins(4, 4, 4, 4);
        tabsLayout->setSpacing(4);
        local_ = textTool(tabs, "extensionLocal", Icon::Library);
        market_ = textTool(tabs, "extensionMarket", Icon::Market);
        skillsTab_ = textTool(tabs, "extensionSkills", Icon::Assistant);
        for (auto* button : {local_, market_, skillsTab_}) {
            button->setCheckable(true);
            button->setAutoExclusive(true);
            tabsLayout->addWidget(button);
            tabs->follow(button);
        }
        local_->setChecked(true);
        navigation->addWidget(tabs);
        navigation->addStretch();
        field_ = new QLineEdit(this);
        field_->setObjectName(QStringLiteral("extensionSearchField"));
        field_->setClearButtonEnabled(true);
        field_->setMaxLength(128);
        field_->addAction(theme::icon(Icon::Search), QLineEdit::LeadingPosition);
        body->addWidget(field_);
        pages_ = new QStackedWidget(this);
        pages_->setObjectName(QStringLiteral("extensionContent"));
        body->addWidget(pages_, 1);
        auto* cardsPage = new QWidget(pages_);
        auto* center = new QVBoxLayout(cardsPage);
        center->setContentsMargins(0, 0, 0, 0);
        pages_->addWidget(cardsPage);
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
        skills_ = new AgentSkillsPage(pages_);
        pages_->addWidget(skills_);
        auto* footerWidget = new QWidget(this);
        footerWidget->setObjectName(QStringLiteral("extensionFooter"));
        auto* footer = new QHBoxLayout(footerWidget);
        footer->setContentsMargins(24, 8, 12, 8);
        footer->setSpacing(8);
        shell->addWidget(footerWidget);
        status_ = new MarketLabel(this);
        status_->setProperty("role", "muted");
        status_->setObjectName(QStringLiteral("extensionStatus"));
        status_->setMinimumHeight(24);
        status_->setCopyable();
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
        page_->setTextInteractionFlags(Qt::TextSelectableByMouse | Qt::TextSelectableByKeyboard);
        footer->addWidget(previous_);
        footer->addWidget(page_);
        footer->addWidget(next_);
        journal_->setFixedSize(28, 28);
        journal_->setIconSize(QSize(16, 16));
        footer->addWidget(journal_);
        connect(local_, &QToolButton::clicked, this, [this] { setMarket(false); });
        connect(market_, &QToolButton::clicked, this, [this] { setMarket(true); });
        connect(skillsTab_, &QToolButton::clicked, this, [this] {
            updatesOnly_ = false;
            field_->clear();
            skills_->refresh(true);
            render();
            theme::reveal(pages_->currentWidget());
        });
        connect(field_, &QLineEdit::textChanged, this, [this] {
            if (skillsTab_->isChecked()) skills_->filter(field_->text());
            else updateResults();
        });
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
    QLineEdit* searchField() const { return field_; }
    QStringList completionNames() const {
        QStringList names;
        for (const auto& entry : entries_) {
            const auto name = entry.module.value("name").toString();
            if (!name.isEmpty() && !names.contains(name)) names << name;
        }
        return names;
    }
    void openQuery(const QString& query) {
        if (service_->busy()) { status_->setValue(marketText("已有请求正在进行。", "A request is in progress.")); return; }
        syncStore();
        const bool updates = query.compare("update", Qt::CaseInsensitive) == 0;
        const bool search = query.startsWith("search ", Qt::CaseInsensitive);
        setMarket(updates || search);
        if (search) {
            nameSearch_ = true;
            field_->setText(query.mid(7).trimmed());
            field_->setFocus();
            updateResults();
            if (!loadedSources_) refresh();
        } else if (updates) {
            updatesOnly_ = true;
            refresh();
        } else if (!query.isEmpty()) {
            field_->setText(query);
            field_->setFocus();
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
            const auto fullName = sourceName(prefs_, source);
            const auto width = menu->screen()->availableGeometry().width() * 3 / 4;
            const auto label = menu->fontMetrics().elidedText(fullName, Qt::ElideMiddle, width);
            auto* item = menu->addAction(QString(label).replace('&', QStringLiteral("&&")));
            item->setProperty(general_settings::translationDataProperty, true);
            item->setToolTip(fullName.toHtmlEscaped() + QStringLiteral("<br>") + source.key().toHtmlEscaped() + QStringLiteral("<br>") +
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
        auto* add = menu->addAction(theme::icon(Icon::Plus), marketText("添加软件源", "Add source"));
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
        if (type == QEvent::MouseButtonRelease && watched == sourceMenu_ &&
            static_cast<QMouseEvent*>(event)->button() == Qt::RightButton) return true;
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
                QTimer::singleShot(0, this, [this, source, menu = QPointer<QMenu>(menu), item = QPointer<QAction>(item)] {
                    if (menu && item && menu->isVisible()) sourceMenu(source, menu, item);
                });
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
        if (button->property("extensionTextAction").toBool()) {
            button->setText(value);
            button->ensurePolished();
            button->setMinimumWidth(button->fontMetrics().horizontalAdvance(value) + 48);
        }
    }
    static QToolButton* textTool(QWidget* parent, const char* id, Icon icon) {
        auto* button = tool(parent, id, icon);
        button->setMaximumWidth(QWIDGETSIZE_MAX);
        button->setSizePolicy(QSizePolicy::Fixed, QSizePolicy::Fixed);
        button->setToolButtonStyle(Qt::ToolButtonTextBesideIcon);
        button->setProperty("extensionTextAction", true);
        return button;
    }
    void retranslate() {
        label(local_, marketText("已安装", "Installed"));
        label(market_, marketText("插件市场", "Discover"));
        label(skillsTab_, marketText("AI 技能", "AI skills"));
        label(import_, marketText("导入插件", "Import"));
        label(journal_, marketText("请求日志", "Request logs"));
        label(cancel_, marketText("取消请求", "Cancel request"));
        label(previous_, marketText("上一页", "Previous page"));
        label(next_, marketText("下一页", "Next page"));
        render();
        if (!service_->busy() && sourcesValid_ && !storeError_) showCount();
    }
    void sourceMenu(const RepositorySource& source, QMenu* menu, QAction* anchor) {
        if (!prefs_.sources.contains(source) || service_->busy() || anchor->menu()) return;
        auto* options = new QMenu(menu);
        options->setObjectName(QStringLiteral("extensionSourceActions"));
        auto* edit = options->addAction(theme::icon(Icon::Sliders), marketText("编辑", "Edit"));
        auto* remove = options->addAction(theme::icon(Icon::Trash), marketText("删除", "Remove"));
        remove->setEnabled(!source.isDefault());
        anchor->setMenu(options);
        connect(options, &QMenu::aboutToHide, this, [anchor = QPointer<QAction>(anchor), options] {
            QTimer::singleShot(0, options, [anchor, options] { if (anchor) anchor->setMenu(nullptr); options->deleteLater(); });
        });
        connect(edit, &QAction::triggered, this, [this, source] { if (editMarketSource(this, prefs_, source)) invalidate(); });
        connect(remove, &QAction::triggered, this, [this, source] {
            if (!confirm(marketText("删除软件源", "Remove source"), source.key())) return;
            auto next = prefs_;
            next.sources.removeOne(source);
            next.names.remove(source.key());
            next.unchecked.remove(source.key());
            try { commitSources(prefs_, next); invalidate(); }
            catch (const std::exception& e) { status_->setValue(errorText(e)); }
        });
        menu->setActiveAction(anchor);
        QKeyEvent open(QEvent::KeyPress, menu->layoutDirection() == Qt::RightToLeft ? Qt::Key_Left : Qt::Key_Right, Qt::NoModifier);
        QApplication::sendEvent(menu, &open);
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
    static QString configuredRoot() { return configuredPluginRoot(); }
    static qulonglong catalogRevision() {
        return qApp->property("ffmpegppPluginCatalogRevision").toULongLong();
    }
    void syncStore() {
        const auto root = configuredRoot();
        if (!service_ || service_->installedRoot() != root) {
            if (journalDialog_) journalDialog_->close();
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
        recordApplicationLog(QStringLiteral("Plugin registry changed, installed=%1").arg(installed_.size()), QStringLiteral("plugins"));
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
        recordApplicationLog(text, QStringLiteral("plugins"), QStringLiteral("debug"));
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
        for (auto* button : {import_, refresh_, local_, market_, skillsTab_}) button->setEnabled(!running);
        primary_->setEnabled(!running);
        scroll_->widget()->setEnabled(!running);
    }
    void refresh() {
        if (service_->busy()) return;
        if (skillsTab_->isChecked()) { skills_->refresh(); return; }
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
        recordApplicationLog(message, QStringLiteral("plugins"), ok ? QStringLiteral("info") : QStringLiteral("error"));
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
        nameSearch_ = false;
        (market ? market_ : local_)->setChecked(true);
        field_->clear();
        updateResults();
        if (sourcesValid_ && !storeError_) showCount();
        theme::reveal(pages_->currentWidget());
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
                    (!nameSearch_ && (matches(entry.module.value("summary").toString()) || matches(sourceName(prefs_, entry.source)) ||
                    matches(entry.module.value("author").toObject().value("name").toString()) ||
                    matches(entry.module.value("tags").toVariant().toStringList().join(' '))))) results_ << i;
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
        const auto columns = qBound(1, (scroll_->viewport()->width() + 16) / 312, 6);
        if (columns == columns_) return;
        while (grid_->count()) delete grid_->takeAt(0);
        for (int i = 0; i < 6; ++i) grid_->setColumnStretch(i, i < columns ? 1 : 0);
        for (int i = 0; i < cards_.size(); ++i) grid_->addWidget(cards_[i], i / columns, i % columns);
        columns_ = columns;
    }
    void render() {
        const bool market = market_->isChecked();
        const bool skills = skillsTab_->isChecked();
        pages_->setCurrentIndex(skills ? 1 : 0);
        field_->setPlaceholderText(skills ? marketText("搜索技能名称或标识符", "Search skill names or IDs") : marketText("搜索插件、作者或标识符", "Search plugins, authors or IDs"));
        const auto pages = (results_.size() + pageSize - 1) / pageSize;
        const auto title = skills ? marketText("AI 技能包", "AI skills") : updatesOnly_ ? marketText("插件更新", "Plugin updates") : market ? marketText("插件市场", "Plugin marketplace") : marketText("本地插件", "Installed plugins");
        heading_->setValue(title);
        count_->setText(QString::number(results_.size()));
        count_->setVisible(!skills);
        import_->setVisible(!market && !skills);
        label(refresh_, market ? marketText("读取列表", "Load plugins") : marketText("刷新", "Refresh"));
        previous_->setVisible(!skills && pages > 1);
        next_->setVisible(!skills && pages > 1);
        page_->setVisible(!skills && pages > 1);
        if (skills) return;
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
        auto* heading = new QVBoxLayout;
        heading->setSpacing(6);
        header->addLayout(heading, 1);
        heading->addWidget(title);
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
        version->setText(display);
        version->setWordWrap(true);
        version->setAccessibleName(display);
        const auto versionText = marketText("版本 · ", "Version · ") + badge;
        version->setToolTip(market ? versionText + QStringLiteral(" · ") + moduleStatusText(status) +
                            QStringLiteral(" · API %1\n").arg(module.value("api_version").toInteger()) +
                            marketText("主程序版本要求 · ", "App requirement · ") + requirement : versionText);
        heading->addWidget(version, 0, Qt::AlignLeft);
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
        auto* remove = buttons->addButton(marketText("删除", "Remove"), QDialogButtonBox::DestructiveRole);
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
    void showRequestLogs() {
        if (journalDialog_) { journalDialog_->show(); journalDialog_->raise(); return; }
        auto* dialog = new QDialog(this);
        journalDialog_ = dialog;
        dialog->setObjectName(QStringLiteral("extensionRequestLog"));
        dialog->setAttribute(Qt::WA_DeleteOnClose);
        dialog->setWindowTitle(marketText("软件源请求日志", "Source request logs"));
        auto* layout = new QVBoxLayout(dialog);
        auto* text = new QPlainTextEdit(dialog);
        text->setObjectName(QStringLiteral("extensionRequestLogText"));
        text->setReadOnly(true);
        text->setMaximumBlockCount(200);
        text->setPlainText(service_->requestDiagnostics().join('\n'));
        text->moveCursor(QTextCursor::End);
        layout->addWidget(text, 1);
        connect(service_, &ExtensionService::requestLogged, dialog, [text](const QString& line) { text->appendPlainText(line); });
        auto* buttons = new QDialogButtonBox(QDialogButtonBox::Close, dialog);
        buttons->button(QDialogButtonBox::Close)->setText(marketText("关闭", "Close"));
        auto* copy = buttons->addButton(marketText("复制日志", "Copy logs"), QDialogButtonBox::ActionRole);
        copy->setObjectName(QStringLiteral("extensionCopyRequestLogs"));
        connect(copy, &QPushButton::clicked, dialog, [text] { QApplication::clipboard()->setText(text->toPlainText()); });
        connect(buttons, &QDialogButtonBox::rejected, dialog, &QDialog::close);
        layout->addWidget(buttons);
        dialog->resize(780, 480);
        dialog->show();
    }
    std::function<void(const QString&)> changed_;
    QTimer syncTimer_;
    qulonglong catalogRevision_ = 0;
    QPointer<QMenu> sourceMenu_;
    QPointer<QDialog> journalDialog_;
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
    bool nameSearch_ = false;
    bool sourcesValid_ = false, cancelled_ = false, installing_ = false, storeError_ = false;
    QToolButton *local_, *market_, *skillsTab_, *refresh_, *import_, *journal_, *cancel_, *previous_, *next_;
    QLineEdit* field_;
    MarketLabel *heading_, *status_;
    QStackedWidget* pages_;
    AgentSkillsPage* skills_;
    QLabel* count_;
    QLabel *page_, *prompt_, *help_, *emptyIcon_;
    QPushButton* primary_;
    QWidget* empty_;
    QScrollArea* scroll_;
    QGridLayout* grid_;
    QProgressBar* progress_;
};
