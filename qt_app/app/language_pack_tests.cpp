#include "extension_settings.h"
#include "general_settings.h"
#include <QApplication>
#include <QComboBox>
#include <QCryptographicHash>
#include <QDataStream>
#include <QDialogButtonBox>
#include <QDir>
#include <QJsonArray>
#include <QJsonDocument>
#include <QLabel>
#include <QLineEdit>
#include <QPushButton>
#include <QSettings>
#include <QTabWidget>
#include <QTemporaryDir>
#include <QtTest>
#include <memory>

using namespace ffmpegpp::app;

namespace {
QString text(const QString& locale, const QString& source) { return locale + QStringLiteral("·") + source; }

QByteArray package(const QJsonObject& manifest) {
    const auto data = QJsonDocument(manifest).toJson(QJsonDocument::Compact);
    const QByteArray name("manifest.json");
    const auto size = quint32(data.size());
    quint32 crc = 0xffffffffu;
    for (unsigned char byte : data) {
        crc ^= byte;
        for (int bit = 0; bit < 8; ++bit) crc = (crc >> 1) ^ ((crc & 1) ? 0xedb88320u : 0u);
    }
    QByteArray bytes;
    QDataStream zip(&bytes, QIODevice::WriteOnly);
    zip.setByteOrder(QDataStream::LittleEndian);
    const auto header = [&] {
        zip << quint16(20) << quint16(0) << quint16(0) << quint32(0) << quint32(~crc)
            << size << size << quint16(name.size()) << quint16(0);
    };
    zip << quint32(0x04034b50); header();
    zip.writeRawData(name.constData(), name.size());
    zip.writeRawData(data.constData(), data.size());
    const auto directory = quint32(bytes.size());
    zip << quint32(0x02014b50) << quint16(20); header();
    zip << quint16(0) << quint16(0) << quint16(0) << quint32(0) << quint32(0);
    zip.writeRawData(name.constData(), name.size());
    const auto directorySize = quint32(bytes.size()) - directory;
    zip << quint32(0x06054b50) << quint32(0) << quint16(1) << quint16(1) << directorySize << directory << quint16(0);
    return bytes;
}

QJsonObject fixture() {
    QJsonArray packs;
    for (const auto& locale : {"zh-Hant", "ja", "de", "fr", "ko"}) {
        QJsonObject strings{{"navPlugins", QString::fromLatin1(locale) + " legacy plugins"}};
        for (const auto& source : {"插件", "画布与网格", "保存", "取消", "输出", "源文件",
                                  "已加入 %1 个任务 · 跳过 %2 项"})
            strings.insert(languagePackKey(QString::fromUtf8(source)), text(QString::fromLatin1(locale), QString::fromUtf8(source)));
        strings.insert(languagePackKey(QStringLiteral("节点画布")), QString::fromLatin1(locale) + " <b>literal</b>");
        strings.insert(languagePackKey(QStringLiteral("非界面私有值")), QStringLiteral("must not replace unknown user data"));
        packs.append(QJsonObject{{"kind", "ffmpegpp.language"}, {"schema_version", 1}, {"locale", locale},
                                  {"name", locale}, {"fallback", QString(locale) == "zh-Hant" ? "zh" : "en"},
                                  {"direction", "ltr"}, {"strings", strings}});
    }
    return {{"format_version", 1}, {"api_version", 1}, {"id", "org.example.full-qt-language"}, {"app_version", "=6.0.0-beta3"},
             {"Basic_info", QJsonObject{{"Name", "Qt UI fixture"}, {"Version", "1.0.0"}, {"IsPreview", false}, {"Summary", "Language runtime regression"}}},
             {"required_capabilities", QJsonArray{"plugin_languages.v1", "language_packs.v1", "qt_ui_strings.v1"}},
             {"languages", QJsonArray{"zh-Hant", "ja", "de", "fr", "ko"}}, {"language_packs", packs}};
}
}

class LanguagePackTests final : public QObject {
    Q_OBJECT
    std::unique_ptr<QTemporaryDir> isolated_;
    QString root_, id_;
    bool select(const QString& locale) { return applyApplicationLanguage("plugin:" + id_ + "/" + locale); }
private slots:
    void initTestCase() {
        QCoreApplication::setOrganizationName("FPP-Language-Pack-Tests");
        QCoreApplication::setApplicationName("language-switching");
        QSettings::setDefaultFormat(QSettings::IniFormat);
    }
    void init() {
        isolated_ = std::make_unique<QTemporaryDir>();
        QVERIFY(isolated_->isValid());
        QSettings::setPath(QSettings::IniFormat, QSettings::UserScope, isolated_->path());
        root_ = isolated_->filePath("plugins");
        QVERIFY(QDir().mkpath(root_));
        QSettings().setValue("plugins/root", root_);
        initializeGeneralSettings(nullptr);
        id_ = extensions::installPluginPackage(root_, package(fixture()));
        extensions::setPluginEnabled(root_, id_, true);
        QVERIFY(setPluginsEnabledPreference(true));
    }
    void cleanup() {
        QVERIFY(applyApplicationLanguage("zh"));
        QVERIFY(setPluginsEnabledPreference(false));
        isolated_.reset();
    }
    void completeCatalogKeysAndLegacyFallback() {
        const auto catalog = languagePackCatalog();
        QVERIFY(catalog.size() > 1000);
        for (auto it = catalog.cbegin(); it != catalog.cend(); ++it) {
            const auto expected = "qt" + QCryptographicHash::hash(it.key().toUtf8(), QCryptographicHash::Sha256).toHex().left(16);
            QCOMPARE(languagePackKey(it.key()), QString::fromLatin1(expected));
        }
        for (const auto& locale : {"zh-Hant", "ja", "de", "fr", "ko"}) {
            QVERIFY(select(locale));
            // These sources were absent from the original 90-label hook map.
            QCOMPARE(localize(QStringLiteral("画布与网格")), text(locale, QStringLiteral("画布与网格")));
            QCOMPARE(localize(QStringLiteral("源文件")), text(locale, QStringLiteral("源文件")));
            QCOMPARE(localize(QStringLiteral("插件")), text(locale, QStringLiteral("插件")));
            QCOMPARE(localize(QStringLiteral("非界面私有值")), QStringLiteral("非界面私有值"));
        }
        auto legacy = fixture();
        legacy["id"] = "org.example.legacy-language";
        legacy["language_packs"] = QJsonArray{QJsonObject{{"kind", "ffmpegpp.language"}, {"schema_version", 1},
            {"locale", "ja"}, {"name", "Japanese"}, {"fallback", "en"}, {"strings", QJsonObject{{"navPlugins", "旧形式プラグイン"}}}}};
        const auto owner = extensions::installPluginPackage(root_, package(legacy));
        extensions::setPluginEnabled(root_, owner, true); reloadPluginLanguages();
        QVERIFY(applyApplicationLanguage("plugin:" + owner + "/ja"));
        QCOMPARE(localize(QStringLiteral("插件")), QStringLiteral("旧形式プラグイン"));
    }
    void switchAlreadyLocalizedWidgetsInOneSession() {
        QVERIFY(select("ja"));
        QWidget window;
        auto* label = new QLabel(localize(QStringLiteral("画布与网格")), &window);
        label->setAccessibleName(localize(QStringLiteral("源文件")));
        auto* action = new QPushButton(localize(QStringLiteral("保存")), &window);
        auto* combo = new QComboBox(&window);
        combo->setProperty(general_settings::translationItemsProperty, true);
        combo->addItem(localize(QStringLiteral("输出")), 42);
        auto* tabs = new QTabWidget(&window);
        tabs->addTab(new QWidget, localize(QStringLiteral("源文件")));
        tabs->setTabToolTip(0, localize(QStringLiteral("画布与网格")));
        // No initial tree pass: initial labels already contain Japanese.
        for (const auto& locale : {"de", "fr", "ko", "zh-Hant", "ja"}) {
            QVERIFY(select(locale));
            QCOMPARE(label->text(), text(locale, QStringLiteral("画布与网格")));
            QCOMPARE(label->accessibleName(), text(locale, QStringLiteral("源文件")));
            QCOMPARE(action->text(), text(locale, QStringLiteral("保存")));
            QCOMPARE(combo->itemText(0), text(locale, QStringLiteral("输出")));
            QCOMPARE(combo->itemData(0).toInt(), 42);
            QCOMPARE(tabs->tabText(0), text(locale, QStringLiteral("源文件")));
            QCOMPARE(tabs->tabToolTip(0), text(locale, QStringLiteral("画布与网格")));
        }
        // Owners can replace content while a pack is active. Re-cache its source.
        label->setText(localize(QStringLiteral("输出")));
        combo->setItemText(0, localize(QStringLiteral("保存")));
        tabs->setTabText(0, localize(QStringLiteral("输出")));
        QVERIFY(select("fr"));
        QCOMPARE(label->text(), text("fr", QStringLiteral("输出")));
        QCOMPARE(combo->itemText(0), text("fr", QStringLiteral("保存")));
        QCOMPARE(tabs->tabText(0), text("fr", QStringLiteral("输出")));
        extensions::setPluginEnabled(root_, id_, false); reloadPluginLanguages();
        QCOMPARE(label->text(), QStringLiteral("Output"));
    }
    void opaqueValuesAndLiteralMarkupStayIntact() {
        QVERIFY(select("ja"));
        QWidget window;
        auto* input = new QLineEdit(text("ja", QStringLiteral("输出")), &window);
        input->setPlaceholderText(localize(QStringLiteral("源文件")));
        auto* owned = new QLabel(text("ja", QStringLiteral("保存")), &window);
        owned->setProperty(general_settings::translationDataProperty, true);
        auto* message = new QLabel(&window);
        const QString user = text("ja", QStringLiteral("保存")) + " /tmp/%2/<file>";
        setLocalizedText(message, QStringLiteral("已加入 %1 个任务 · 跳过 %2 项"), {user, "7"});
        auto* literal = new QLabel(localize(QStringLiteral("节点画布")), &window);
        auto* unrelated = new QLabel(QStringLiteral("<b>custom document content</b>"), &window);
        unrelated->setTextFormat(Qt::RichText);
        for (const auto& locale : {"de", "fr", "ja"}) {
            QVERIFY(select(locale));
            QCOMPARE(input->text(), text("ja", QStringLiteral("输出")));
            QCOMPARE(input->placeholderText(), text(locale, QStringLiteral("源文件")));
            QCOMPARE(owned->text(), text("ja", QStringLiteral("保存")));
            QCOMPARE(message->text(), QString(locale) + "·已加入 " + user + " 个任务 · 跳过 7 项");
            QCOMPARE(literal->text(), QString(locale) + " <b>literal</b>");
            QCOMPARE(literal->textFormat(), Qt::PlainText);
            QCOMPARE(unrelated->text(), QStringLiteral("<b>custom document content</b>"));
            QCOMPARE(unrelated->textFormat(), Qt::RichText);
        }
    }
    void standardDialogsFollowSelectedPack() {
        for (const auto& locale : {"ja", "de", "fr", "ko", "zh-Hant"}) {
            QVERIFY(select(locale));
            QDialogButtonBox buttons(QDialogButtonBox::Save | QDialogButtonBox::Cancel);
            QCOMPARE(buttons.button(QDialogButtonBox::Save)->text().remove('&'), text(locale, QStringLiteral("保存")));
            QCOMPARE(buttons.button(QDialogButtonBox::Cancel)->text().remove('&'), text(locale, QStringLiteral("取消")));
        }
        QVERIFY(applyApplicationLanguage("en"));
        QCOMPARE(QCoreApplication::translate("QPlatformTheme", "Save"), QStringLiteral("Save"));
        QVERIFY(applyApplicationLanguage("zh"));
        QCOMPARE(QCoreApplication::translate("QPlatformTheme", "Save"), QStringLiteral("保存"));
    }
};

int main(int argc, char** argv) {
    QApplication application(argc, argv);
    if (application.arguments().contains("--dump-catalog")) {
        QJsonObject catalog;
        const auto entries = languagePackCatalog();
        for (auto it = entries.cbegin(); it != entries.cend(); ++it)
            catalog.insert(languagePackKey(it.key()), QJsonObject{{"zh", it.key()}, {"en", it.value()}});
        const auto output = QJsonDocument(catalog).toJson(QJsonDocument::Indented);
        fwrite(output.constData(), 1, size_t(output.size()), stdout);
        return 0;
    }
    LanguagePackTests tests;
    return QTest::qExec(&tests, argc, argv);
}

#include "language_pack_tests.moc"
