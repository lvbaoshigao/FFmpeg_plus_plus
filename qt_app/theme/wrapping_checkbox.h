#pragma once

#include <QCheckBox>
#include <QEvent>
#include <QPainter>
#include <QStyleOptionButton>
#include <limits>

namespace ffmpegpp::theme {
// Retain QCheckBox semantics while letting translated labels occupy several lines.
class WrappingCheckBox final : public QCheckBox {
public:
    explicit WrappingCheckBox(QWidget* parent = nullptr) : QCheckBox(parent) {
        auto policy = sizePolicy();
        policy.setHorizontalPolicy(QSizePolicy::Preferred);
        policy.setVerticalPolicy(QSizePolicy::Preferred);
        policy.setHeightForWidth(true);
        setSizePolicy(policy);
    }
    explicit WrappingCheckBox(const QString& text, QWidget* parent = nullptr) : WrappingCheckBox(parent) { setText(text); }
    bool hasHeightForWidth() const override { return true; }
    QSize minimumSizeHint() const override {
        const auto size = QCheckBox::sizeHint();
        return {qMin(96, size.width()), size.height()};
    }
    int heightForWidth(int width) const override {
        QStyleOptionButton option;
        initStyleOption(&option);
        option.rect = QRect(0, 0, qMax(1, width), QCheckBox::sizeHint().height());
        const auto area = style()->subElementRect(QStyle::SE_CheckBoxContents, &option, this);
        const auto bounds = fontMetrics().boundingRect(QRect(0, 0, qMax(1, area.width()), std::numeric_limits<int>::max()),
                                                       textFlags(), text());
        return qMax(QCheckBox::sizeHint().height(), bounds.height() + qMax(0, option.rect.height() - area.height()));
    }
protected:
    bool hitButton(const QPoint& point) const override { return rect().contains(point); }
    void changeEvent(QEvent* event) override {
        QCheckBox::changeEvent(event);
        if (event->type() == QEvent::FontChange || event->type() == QEvent::StyleChange) updateGeometry();
    }
    void paintEvent(QPaintEvent*) override {
        QStyleOptionButton option;
        initStyleOption(&option);
        const auto area = style()->subElementRect(QStyle::SE_CheckBoxContents, &option, this);
        auto indicator = option;
        indicator.text.clear();
        indicator.icon = {};
        QPainter painter(this);
        style()->drawControl(QStyle::CE_CheckBox, &indicator, &painter, this);
        style()->drawItemText(&painter, area, textFlags(), option.palette, isEnabled(), text(), QPalette::WindowText);
    }
private:
    int textFlags() const {
        return Qt::AlignVCenter | Qt::TextWordWrap | (isRightToLeft() ? Qt::AlignRight : Qt::AlignLeft) |
               (style()->styleHint(QStyle::SH_UnderlineShortcut, nullptr, this) ? Qt::TextShowMnemonic : Qt::TextHideMnemonic);
    }
};
} // namespace ffmpegpp::theme
