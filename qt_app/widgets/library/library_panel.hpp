#pragma once

#include "model.hpp"
#include <QDockWidget>
#include <QHash>
#include <QIcon>
#include <QPointF>
#include <QStringList>
#include <QVariantMap>
#include <QVector>
#include <set>

class QCheckBox;
class QComboBox;
class QLabel;
class QScrollArea;
class QLineEdit;
class QListWidget;
class QListWidgetItem;
class QPushButton;
class QMimeData;
class QSettings;
class QStackedWidget;

namespace ffmpegpp::widgets {

// Shared with the application translator, including legacy graph types.
[[nodiscard]] QString builtInNodeEnglishLabel(const QString& type);

struct NodeUsageStatistics {
    qsizetype nodeTypes = 0;
    qint64 totalUses = 0;
    bool hasData = false;
};

struct NodeLibraryEntry {
    QString key;
    QString type;
    QString label;
    QString englishLabel;
    QString description;
    QString category;
    QVariantMap defaultParams;
    QIcon icon;
};

class NodeLibraryPanel final : public QDockWidget {
    Q_OBJECT
public:
    enum class ElementLayout { Traditional, List };
    Q_ENUM(ElementLayout)

    static constexpr auto nodeMimeType = "application/x-ffmpegpp-node";
    explicit NodeLibraryPanel(QWidget* parent = nullptr, QString settingsScope = {});

    // The editor owns editor/elementLayout persistence; this panel only consumes it.
    // Traditional matches Flutter's default: compact cards that wrap across rows.
    [[nodiscard]] ElementLayout elementLayout() const;
    void setElementLayout(ElementLayout layout);

    QString currentCategory() const;
    void setCategory(const QString& category);
    QString searchText() const;
    void setSearchText(const QString& text);
    QStringList visibleEntryKeys() const;
    QString selectedEntryKey() const;
    int useCount(const QString& key) const;
    [[nodiscard]] NodeUsageStatistics usageStatistics() const;
    // Clears only persisted counts; favorites, recent order and other preferences stay intact.
    [[nodiscard]] bool resetUsageCounts();
    bool isFavorite(const QString& key) const;
    void setFavorite(const QString& key, bool favorite);
    void setSceneCenter(const QPointF& position);
    void setPluginEntries(QVector<NodeLibraryEntry> entries);
    void setGenericMediaType(std::optional<model::MediaType> type);
    void setContainerContext(bool container);
    bool isContainerContext() const;
    void setSourceMediaType(std::optional<model::MediaType> type);
    void setSourceMediaTypes(std::set<model::MediaType> types);
    void setShowAvailableOnly(bool enabled);
    bool showAvailableOnly() const;

    // Capture in the direct nodeRequested slot, then acknowledge the command result.
    // Request admission is not command success. Confirmation consumes the id once.
    quint64 activeCreationRequestId() const;
    bool confirmCreation(quint64 requestId, bool success);

    QComboBox* categorySelector() const;
    QLineEdit* searchEditor() const;
    QListWidget* entryList() const;
    QLabel* previewTitle() const;
    QComboBox* mediaTypeSelector() const;
    bool requestCreate(const QString& key, const QPointF& scenePosition);
    bool handleCanvasDrop(const QMimeData& mimeData, const QPointF& scenePosition);
    static QMimeData* createNodeMimeData(const QString& key, const QString& type,
                                         const QVariantMap& params = {});
    static bool decodeNodeMimeData(const QMimeData& mimeData, QString* key,
                                   QString* type, QVariantMap* params);

signals:
    void usageCountsChanged();
    void nodeRequested(const QString& type, const QVariantMap& params,
                       const QPointF& scenePos);

protected:
    void changeEvent(QEvent* event) override;

private slots:
    void categoryChanged(int index);
    void searchChanged(const QString& text);
    void currentEntryChanged(QListWidgetItem* current, QListWidgetItem* previous);
    void createCurrentEntry(QListWidgetItem* item);
    void toggleCurrentFavorite();

private:
    QVector<NodeLibraryEntry> makeBuiltinEntries() const;
    void loadSettings();
    void saveUsage() const;
    void refreshSharedPanels(bool countsChanged);
    void rebuildList();
    void updatePreview(const QString& key);
    const NodeLibraryEntry* findEntry(const QString& key) const;
    bool isGeneric(const NodeLibraryEntry& entry) const;
    bool supportsMedia(const NodeLibraryEntry& entry, model::MediaType type) const;
    QVariantMap paramsFor(const NodeLibraryEntry& entry) const;
    QSettings* createSettings() const;
    void recordUse(const QString& key);
    std::set<model::MediaType> reachableMediaTypes() const;
    bool allowedInContext(const NodeLibraryEntry& entry) const;
    bool dispatchCreation(const NodeLibraryEntry& entry, const QVariantMap& params,
                          const QPointF& scenePosition);
    QMimeData* mimeDataFor(const QString& key) const;

    QString settingsScope_;
    QVector<NodeLibraryEntry> entries_;
    QHash<QString, int> usageCounts_;
    QHash<QString, qint64> recentSequence_;
    QStringList favorites_;
    qint64 nextSequence_ = 1;
    QString currentCategory_ = QStringLiteral("video");
    ElementLayout elementLayout_ = ElementLayout::Traditional;
    QString selectedKey_;
    QPointF sceneCenter_;
    bool containerContext_ = false;
    std::set<model::MediaType> sourceMediaTypes_;
    quint64 nextCreationRequestId_ = 1;
    quint64 activeCreationRequestId_ = 0;
    QHash<quint64, QString> pendingCreations_;
    QCheckBox* availableOnlyCheck_ = nullptr;
    QComboBox* categoryCombo_ = nullptr;
    QLineEdit* searchEdit_ = nullptr;
    QListWidget* list_ = nullptr;
    QStackedWidget* resultsStack_ = nullptr;
    QLabel* resultCount_ = nullptr;
    QLabel* emptyDescription_ = nullptr;
    QPushButton* clearSearchButton_ = nullptr;
    QScrollArea* details_ = nullptr;
    QLabel* previewTitle_ = nullptr;
    QLabel* previewDescription_ = nullptr;
    QLabel* previewType_ = nullptr;
    QLabel* mediaTypeLabel_ = nullptr;
    QComboBox* mediaTypeCombo_ = nullptr;
    QPushButton* favoriteButton_ = nullptr;
    QPushButton* createButton_ = nullptr;
};

} // namespace ffmpegpp::widgets
