#pragma once

#include <QLayout>
#include <QStyle>
#include <QWidget>

namespace ffmpegpp::theme {
class FlowLayout final : public QLayout {
public:
    FlowLayout() { setContentsMargins(0, 0, 0, 0); setSpacing(8); }
    ~FlowLayout() override { while (auto* item = takeAt(0)) delete item; }
    void addItem(QLayoutItem* item) override { items_.append(item); invalidate(); }
    int count() const override { return items_.size(); }
    QLayoutItem* itemAt(int index) const override { return items_.value(index); }
    QLayoutItem* takeAt(int index) override { return index >= 0 && index < items_.size() ? items_.takeAt(index) : nullptr; }
    Qt::Orientations expandingDirections() const override { return {}; }
    bool hasHeightForWidth() const override { return true; }
    int heightForWidth(int width) const override { return arrange(QRect(0, 0, width, 0), false); }
    QSize sizeHint() const override { return minimumSize(); }
    QSize minimumSize() const override {
        QSize size;
        for (auto* item : items_) if (!item->isEmpty()) size = size.expandedTo(item->minimumSize());
        const auto margins = contentsMargins();
        return size + QSize(margins.left() + margins.right(), margins.top() + margins.bottom());
    }
    void setGeometry(const QRect& rect) override { QLayout::setGeometry(rect); arrange(rect, true); }
private:
    int arrange(const QRect& rect, bool apply) const {
        const auto margins = contentsMargins();
        const auto area = rect.marginsRemoved(margins);
        int x = area.x(), y = area.y(), lineHeight = 0;
        for (auto* item : items_) {
            if (item->isEmpty()) continue;
            auto size = item->sizeHint().expandedTo(item->minimumSize());
            if (x > area.x() && x + size.width() > area.x() + area.width()) {
                x = area.x();
                y += lineHeight + spacing();
                lineHeight = 0;
            }
            if (apply) {
                const auto logical = QRect(QPoint(x, y), size);
                item->setGeometry(QStyle::visualRect(parentWidget()->layoutDirection(), area, logical));
            }
            x += size.width() + spacing();
            lineHeight = qMax(lineHeight, size.height());
        }
        return y - rect.y() + lineHeight + margins.bottom();
    }
    QList<QLayoutItem*> items_;
};
} // namespace ffmpegpp::theme
