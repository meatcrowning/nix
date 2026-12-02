#pragma once
#include <QCheckBox>
#include <QComboBox>
#include <QFormLayout>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QLabel>
#include <QProcess>
#include <QPushButton>
#include <QScrollArea>
#include <QSpinBox>
#include <QSlider>
#include <QHBoxLayout>
#include <QVBoxLayout>
#include <functional>

class GameOptions : public QWidget {
    QProcess *worker;
    QFormLayout *form;
    QLabel *status;
    QPushButton *apply;
    QMap<QString, std::function<QString()>> fields;
    QMap<QString, QString> baseline;
    QJsonObject pending;
    bool loading = true;
    bool blocked = false;
public:
    std::function<void(bool)> onBusy;
    explicit GameOptions(bool check = false, QWidget *parent = nullptr) : QWidget(parent) {
        auto *layout = new QVBoxLayout(this);
        auto *scroll = new QScrollArea;
        scroll->setWidgetResizable(true);
        scroll->setFrameShape(QFrame::NoFrame);
        auto *body = new QWidget;
        form = new QFormLayout(body);
        scroll->setWidget(body);
        layout->addWidget(scroll, 1);
        status = new QLabel("Loading game options…");
        status->setWordWrap(true);
        status->setTextFormat(Qt::PlainText);
        layout->addWidget(status);
        apply = new QPushButton("Apply game options");
        apply->setToolTip("Changes apply on the next game launch. Existing preferences are backed up.");
        apply->setEnabled(false);
        layout->addWidget(apply);
        worker = new QProcess(this);
        QObject::connect(worker, &QProcess::finished, this, [this](int code) {
            const auto output = worker->readAllStandardOutput();
            const auto error = worker->readAllStandardError();
            if (loading && code == 0) {
                for (const auto &entry : QJsonDocument::fromJson(output).array()) {
                    const auto item = entry.toObject();
                    const auto key = item.value("key").toString();
                    const auto value = item.value("value").toString();
                    const auto kind = item.value("kind").toString();
                    baseline.insert(key, value);
                    QWidget *widget;
                    if (kind == "bool") {
                        auto *field = new QCheckBox;
                        field->setChecked(value == "YES");
                        fields.insert(key, [field] { return field->isChecked() ? "YES" : "NO"; });
                        widget = field;
                    } else if (kind == "int" && key.endsWith("_VOLUME")) {
                        auto *field = new QSlider(Qt::Horizontal);
                        const auto limits = item.value("limits").toArray();
                        field->setRange(limits[0].toInt(), limits[1].toInt());
                        field->setValue(value.toInt());
                        field->setAccessibleName(item.value("label").toString());
                        auto *number = new QLabel(QString::number(field->value()));
                        number->setMinimumWidth(number->fontMetrics().horizontalAdvance("255"));
                        QObject::connect(field, &QSlider::valueChanged, number, [number](int value) {
                            number->setText(QString::number(value));
                        });
                        widget = new QWidget;
                        auto *row = new QHBoxLayout(widget);
                        row->setContentsMargins(0, 0, 0, 0);
                        row->addWidget(field, 1);
                        row->addWidget(number);
                        fields.insert(key, [field] { return QString::number(field->value()); });
                    } else if (kind == "int") {
                        auto *field = new QSpinBox;
                        const auto limits = item.value("limits").toArray();
                        field->setRange(limits[0].toInt(), limits[1].toInt());
                        field->setValue(value.toInt());
                        fields.insert(key, [field] { return QString::number(field->value()); });
                        widget = field;
                    } else {
                        auto *field = new QComboBox;
                        for (const auto &option : item.value("limits").toArray())
                            field->addItem(option.toString());
                        field->setCurrentText(value);
                        fields.insert(key, [field] { return field->currentText(); });
                        widget = field;
                    }
                    widget->setToolTip(item.value("help").toString());
                    form->addRow(item.value("label").toString(), widget);
                }
                status->setText(fields.isEmpty() ? "No supported game preferences found." : QString());
                status->setVisible(fields.isEmpty());
            } else {
                status->setText(QString::fromUtf8(output + error).trimmed());
                status->show();
                if (code == 0)
                    for (auto it = pending.begin(); it != pending.end(); ++it)
                        baseline.insert(it.key(), it.value().toString());
                pending = {};
            }
            const bool wasLoading = loading;
            loading = false;
            apply->setEnabled(!blocked && !fields.isEmpty());
            if (!wasLoading && onBusy)
                onBusy(false);
        });
        QObject::connect(worker, &QProcess::errorOccurred, this, [this](QProcess::ProcessError error) {
            if (error != QProcess::FailedToStart)
                return;
            status->setText("The game-options helper could not start.");
            status->show();
            loading = false;
            if (onBusy)
                onBusy(false);
        });
        QObject::connect(apply, &QPushButton::clicked, this, [this] {
            if (blocked || worker->state() != QProcess::NotRunning)
                return;
            QJsonObject values;
            for (auto it = fields.cbegin(); it != fields.cend(); ++it)
                if (it.value()() != baseline.value(it.key()))
                    values.insert(it.key(), it.value()());
            if (values.isEmpty()) {
                status->setText("No changes to save.");
                status->show();
                return;
            }
            pending = values;
            if (onBusy)
                onBusy(true);
            apply->setEnabled(false);
            status->setText("Saving game options…");
            status->show();
            worker->start("df-launcher-saves", {"options"});
            worker->write(QJsonDocument(values).toJson());
            worker->closeWriteChannel();
        });
        if (!check)
            worker->start("df-launcher-saves", {"options-list"});
    }
    ~GameOptions() override {
        worker->disconnect(this);
    }
    void setGameBusy(bool busy) {
        blocked = busy;
        apply->setEnabled(!busy && !loading && !fields.isEmpty() && worker->state() == QProcess::NotRunning);
    }
};
