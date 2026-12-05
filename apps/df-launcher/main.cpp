#include <QApplication>
#include <QStackedWidget>
#include <QScrollBar>
#include <QFileDialog>
#include <QMessageBox>
#include "options.h"
#include <QCheckBox>
#include <QSysInfo>
#include <QMainWindow>
#include <QTabWidget>
#include <QFormLayout>
#include <QComboBox>
#include <QScrollArea>
#include <QProxyStyle>
#include <QStyleOption>
#include <QMenuBar>
#include <QMenu>
#include <QLineEdit>
#include <QSignalBlocker>
#include <QSet>
#include <QInputDialog>
#include <QListWidget>
#include <QSettings>
#include <QSaveFile>
#include <QSplitter>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QRegularExpression>
#include <QDirIterator>
#include <QDesktopServices>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QVBoxLayout>
#include <QDateTime>
#include <QIcon>
#include <QLabel>
#include <QTreeWidget>
#include <QHeaderView>
#include <QPlainTextEdit>
#include <QFontDatabase>
#include <QHash>
#include <QLocale>
#include <QTemporaryDir>
#include <QtEndian>
#include <iconv.h>
#include <zlib.h>
#include <QProcess>
#include <QProcessEnvironment>
#include <QPushButton>
#include <QStyle>
#include <QStandardPaths>
#include <QTimer>
#include <cstdio>
#include <QUrl>
#include <algorithm>

namespace {

class PaneStyle : public QProxyStyle {
    template <typename Option, typename Draw>
    static bool withoutFocus(const QStyleOption *option, const Draw &draw) {
        if (const auto *typed = qstyleoption_cast<const Option *>(option)) {
            auto copy = *typed;
            copy.state &= ~State_HasFocus;
            draw(&copy);
            return true;
        }
        return false;
    }
    template <typename Draw>
    static void paint(const QStyleOption *option, const Draw &draw) {
        // Preserve each option's complete type; slicing breaks native controls.
        if (withoutFocus<QStyleOptionFrame>(option, draw)
            || withoutFocus<QStyleOptionButton>(option, draw)
            || withoutFocus<QStyleOptionViewItem>(option, draw)
            || withoutFocus<QStyleOptionTab>(option, draw)
            || withoutFocus<QStyleOptionComboBox>(option, draw)
            || withoutFocus<QStyleOptionSpinBox>(option, draw)
            || withoutFocus<QStyleOptionSlider>(option, draw)
            || withoutFocus<QStyleOptionToolButton>(option, draw)
            || withoutFocus<QStyleOptionGroupBox>(option, draw)
            || withoutFocus<QStyleOptionHeader>(option, draw)
            || withoutFocus<QStyleOptionMenuItem>(option, draw)
            || withoutFocus<QStyleOptionTabWidgetFrame>(option, draw)
            || withoutFocus<QStyleOptionTabBarBase>(option, draw))
            return;
        if (option && option->type == QStyleOption::SO_Default) {
            auto copy = *option;
            copy.state &= ~State_HasFocus;
            draw(&copy);
        } else {
            draw(option);
        }
    }
public:
    using QProxyStyle::QProxyStyle;
    void polish(QWidget *widget) override {
        // Oxygen installs separate glowing frame widgets on scroll areas.
        // Removing the pane frame also prevents those child decorations.
        if (auto *pane = qobject_cast<QAbstractScrollArea *>(widget))
            pane->setFrameShape(QFrame::NoFrame);
        QProxyStyle::polish(widget);
    }
    void drawPrimitive(PrimitiveElement element, const QStyleOption *option,
                       QPainter *painter, const QWidget *widget) const override {
        if (element != PE_FrameFocusRect)
            paint(option, [&](const QStyleOption *plain) {
                QProxyStyle::drawPrimitive(element, plain, painter, widget);
            });
    }
    void drawControl(ControlElement element, const QStyleOption *option,
                     QPainter *painter, const QWidget *widget) const override {
        paint(option, [&](const QStyleOption *plain) {
            QProxyStyle::drawControl(element, plain, painter, widget);
        });
    }
    void drawComplexControl(ComplexControl element, const QStyleOptionComplex *option,
                            QPainter *painter, const QWidget *widget) const override {
        paint(option, [&](const QStyleOption *plain) {
            QProxyStyle::drawComplexControl(element, static_cast<const QStyleOptionComplex *>(plain), painter, widget);
        });
    }
};

enum WorldRole {
    WorldKeyRole = Qt::UserRole + 1,
    WorldFoldersRole,
    WorldDateRole,
    WorldTitleRole,
    WorldUnplayedRole,
};

struct SaveDetails {
    QString fortress;
    QString world;
    QByteArray key;
    int year = 0;
    int month = -1;
    bool unplayed = false;
};

QString decodeName(QByteArray name)
{
    iconv_t converter = iconv_open("UTF-8", "CP437");
    if (converter == reinterpret_cast<iconv_t>(-1))
        return QString::fromLatin1(name);
    QByteArray output(name.size() * 4, '\0');
    char *source = name.data();
    char *destination = output.data();
    size_t remaining = name.size();
    size_t available = output.size();
    const auto result = iconv(converter, &source, &remaining, &destination, &available);
    iconv_close(converter);
    return result == size_t(-1) ? QString() : QString::fromUtf8(output.constData(), output.size() - available);
}

SaveDetails readSave(const QString &path)
{
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly))
        return {};
    const auto header = file.read(12);
    if (header.size() != 12)
        return {};
    // Recognize the layouts verified against local DF files. Unknown versions still appear.
    const auto version = qFromLittleEndian<quint32>(header.constData());
    const bool worldOnly = path.endsWith("/world.dat");
    const bool knownVersion = version == 3547 || version == 3600 || version == 3602
        || (worldOnly ? version == 2078 : version == 3544);
    if (!knownVersion || qFromLittleEndian<quint32>(header.constData() + 4) != 1)
        return {};
    auto compressed = file.read(qMin<quint32>(qFromLittleEndian<quint32>(header.constData() + 8), 16384));
    QByteArray summary(1024, '\0');
    z_stream stream{};
    stream.next_in = reinterpret_cast<Bytef *>(compressed.data());
    stream.avail_in = compressed.size();
    stream.next_out = reinterpret_cast<Bytef *>(summary.data());
    stream.avail_out = summary.size();
    if (inflateInit(&stream) != Z_OK)
        return {};
    const auto result = inflate(&stream, Z_NO_FLUSH);
    inflateEnd(&stream);
    if (result != Z_OK && result != Z_STREAM_END)
        return {};
    summary.resize(stream.total_out);

    qsizetype offset = worldOnly ? 218 : 166;
    const auto readName = [&]() -> QByteArray {
        if (offset + 2 > summary.size())
            return {};
        const auto length = qFromLittleEndian<quint16>(summary.constData() + offset);
        offset += 2;
        if (length > 255 || offset + length > summary.size()) {
            offset = summary.size();
            return {};
        }
        const auto name = summary.mid(offset, length);
        offset += length;
        if (std::any_of(name.begin(), name.end(), [](unsigned char c) { return c < 32 || c == 127; }))
            return {};
        return name;
    };
    const auto fortress = worldOnly ? QByteArray() : readName();
    const auto nativeWorld = readName();
    if (nativeWorld.isEmpty() || offset + (worldOnly ? 8 : 12) > summary.size())
        return {};
    int year = 0;
    if (!worldOnly) {
        year = qFromLittleEndian<qint32>(summary.constData() + offset);
        offset += 4;
    }
    const auto identity = summary.mid(offset, 8);
    offset += 8;
    const auto world = readName();
    if (world.isEmpty() || year < 0)
        return {};
    readName(); // Timeline name precedes the calendar in both layouts.
    int month = -1;
    bool unplayed = false;
    if (offset + 8 <= summary.size()) {
        const auto calendarYear = qFromLittleEndian<qint32>(summary.constData() + offset);
        const auto ticks = qFromLittleEndian<qint32>(summary.constData() + offset + 4);
        if (worldOnly) {
            year = calendarYear;
            unplayed = ticks == -1;
        }
        if (calendarYear == year && ticks >= 0 && ticks < 403200)
            month = ticks / 33600;
    }
    if (worldOnly && (offset + 8 > summary.size() || year < 0))
        return {};
    return {decodeName(fortress), decodeName(world), nativeWorld + '\0' + identity, year, month, unplayed};
}

QString saveDate(const SaveDetails &details)
{
    static const QStringList months{"Granite", "Slate", "Felsite", "Hematite", "Malachite", "Galena",
                                    "Limestone", "Sandstone", "Timber", "Moonstone", "Opal", "Obsidian"};
    return (details.month >= 0 && details.month < months.size() ? months[details.month] + " " : QString())
        + QString::number(details.year);
}

QString relativeTime(const QDateTime &saved)
{
    const auto seconds = saved.secsTo(QDateTime::currentDateTime());
    const auto elapsed = qAbs(seconds);
    if (elapsed < 60)
        return seconds < 0 ? "in a moment" : "just now";
    const auto count = elapsed < 3600 ? elapsed / 60 : elapsed < 86400 ? elapsed / 3600
        : elapsed < 31536000 ? elapsed / 86400 : elapsed / 31536000;
    const QString unit = elapsed < 3600 ? "minute" : elapsed < 86400 ? "hour"
        : elapsed < 31536000 ? "day" : "year";
    const auto duration = QString::number(count) + " " + unit + (count == 1 ? "" : "s");
    return seconds < 0 ? "in " + duration : duration + " ago";
}

QString saveName(const QTreeWidgetItem *item)
{
    return item ? item->data(0, Qt::UserRole).toString() : QString();
}

} // namespace

int main(int argc, char **argv)
{
    QApplication app(argc, argv);
    app.setApplicationName("ULNL - UltimateLazyNoobLauncher (for Dwarf Fortress)");
    app.setDesktopFileName("df-launcher");
    const bool check = app.arguments().contains("--check");
    if (check && app.platformName() != "offscreen")
        return 1;
    app.setWindowIcon(QIcon::fromTheme("steam_icon_975370", QIcon::fromTheme("applications-games")));

    const QDir runs(QDir::homePath() + "/.local/state/df-launcher/runs");
    const auto override = qEnvironmentVariable("DF_STEAM_GAME_DIR");
    const auto game = override.isEmpty()
        ? QDir::homePath() + "/.local/share/Steam/steamapps/common/Dwarf Fortress"
        : QDir(override).absolutePath();
    const auto common = QFileInfo(game).absolutePath();
    QSettings settings("df-launcher", "launcher");
    QMainWindow window;
    window.setWindowTitle(app.applicationName());
    auto *content = new QWidget;
    window.setCentralWidget(content);
    auto *layout = new QVBoxLayout(content);
    auto *sections = new QSplitter(Qt::Vertical);
    auto *tabs = new QTabWidget;
    auto *workshop = new QPushButton("Open in Steam Workshop");
    workshop->setObjectName("workshopButton");
    workshop->setEnabled(false);
    auto *split = new QSplitter(Qt::Horizontal);
    auto *paneStyle = new PaneStyle(app.style()->name());
    app.setStyle(paneStyle);
    auto *savePane = new QWidget;
    auto *saveLayout = new QVBoxLayout(savePane);
    saveLayout->setContentsMargins(0, 0, 0, 0);
    auto *saves = new QTreeWidget;
    saves->setHeaderLabels({"World / Save", "Fortress", "Date", "Last saved", "File size", " "});
    saves->setAlternatingRowColors(true);
    saves->setUniformRowHeights(true);
    saves->header()->setStretchLastSection(false);
    saves->header()->setSectionResizeMode(QHeaderView::Interactive);
    if (!saves->header()->restoreState(settings.value("saveColumns").toByteArray())) {
        const QList<int> widths{230, 180, 55, 120, 95, 45};
        for (int index = 0; index < widths.size(); ++index)
            saves->header()->resizeSection(index, widths[index]);
    }
    QObject::connect(saves->header(), &QHeaderView::sectionResized, &window, [&] {
        settings.setValue("saveColumns", saves->header()->saveState());
    });
    saves->setAccessibleName("Existing worlds and their saves");
    auto *saveSplit = new QSplitter(Qt::Horizontal);
    saveSplit->addWidget(saves);
    auto *saveMods = new QListWidget;
    saveMods->setAccessibleName("Enabled mods for selected save");
    saveMods->setToolTip("Enabled modules in the selected save, including vanilla content.");
    auto *saveDetail = new QStackedWidget;
    saveDetail->addWidget(saveMods);
    auto *worldInfo = new QPlainTextEdit;
    worldInfo->setReadOnly(true);
    worldInfo->setAccessibleName("Selected world information");
    saveDetail->addWidget(worldInfo);
    auto *saveSide = new QWidget;
    auto *saveSideLayout = new QVBoxLayout(saveSide);
    saveSideLayout->setContentsMargins(0, 0, 0, 0);
    saveSideLayout->addWidget(saveDetail, 1);
    saveSplit->addWidget(saveSide);
    saveSplit->setStretchFactor(0, 3);
    saveSplit->setStretchFactor(1, 1);
    saveSplit->setChildrenCollapsible(false);
    saveSplit->restoreState(settings.value("saveSplitter").toByteArray());
    saveLayout->addWidget(saveSplit, 1);

    auto *modPane = new QWidget;
    auto *modLayout = new QVBoxLayout(modPane);
    modLayout->setContentsMargins(0, 0, 0, 0);
    auto *mods = new QListWidget;
    mods->setAccessibleName("Mods for new worlds");
    modLayout->addWidget(mods, 1);
    auto *worldForm = new QWidget;
    auto *form = new QFormLayout(worldForm);
    QMap<QString, QComboBox *> worldFields;
    const auto addWorldField = [&](const QString &key, const QString &label, const QStringList &options, int defaultIndex) {
        auto *selector = new QComboBox;
        selector->addItems(options);
        selector->setCurrentIndex(qBound(0, settings.value("world/" + key, defaultIndex).toInt(),
                                         static_cast<int>(options.size()) - 1));
        QObject::connect(selector, &QComboBox::currentIndexChanged, &window,
                         [&, key](int index) { settings.setValue("world/" + key, index); });
        form->addRow(label, selector);
        worldFields.insert(key, selector);
    };
    const QStringList levels{"Very Low", "Low", "Medium", "High", "Very High"};
    addWorldField("simple_world_size", "&World size", {"Pocket", "Smaller", "Small", "Medium", "Large"}, 3);
    addWorldField("simple_history", "&History", {"5 years", "50 years", "100 years", "250 years", "500 years"}, 2);
    addWorldField("simple_civ_num", "&Civilizations", levels, 2);
    addWorldField("simple_site_cap", "Maximum &sites", levels, 2);
    addWorldField("simple_beast", "&Beasts", levels, 2);
    addWorldField("simple_savagery", "Natural sava&gery", levels, 2);
    addWorldField("simple_real_world_extinct", "E&xtinct creatures", {"Extinct", "Isolated", "Untamed Wilds", "Any Wilderness", "Domesticated"}, 2);
    addWorldField("simple_minerals", "M&ineral occurrence", {"Very Rare", "Rare", "Sparse", "Frequent", "Everywhere"}, 4);
    const auto worldSettings = [&] {
        QVariantMap values;
        for (auto it = worldFields.cbegin(); it != worldFields.cend(); ++it)
            values.insert(it.key(), it.value()->currentIndex());
        return values;
    };
    auto *worldScroll = new QScrollArea;
    worldScroll->setFrameShape(QFrame::NoFrame);
    worldScroll->setWidgetResizable(true);
    worldScroll->setWidget(worldForm);
    split->addWidget(worldScroll);
    split->addWidget(modPane);
    split->setCollapsible(0, false);
    split->setCollapsible(1, false);
    split->setStretchFactor(0, 1);
    split->setStretchFactor(1, 1);
    const int savesTab = tabs->addTab(savePane, "&Existing Worlds");
    const int worldTab = tabs->addTab(split, "&World Gen");
    auto *gameOptions = new GameOptions(check);
    auto *optionsSplit = new QSplitter(Qt::Horizontal);
    optionsSplit->addWidget(gameOptions);
    auto *installedSide = new QWidget;
    auto *installedLayout = new QVBoxLayout(installedSide);
    installedLayout->setContentsMargins(0, 0, 0, 0);
    auto *installedList = new QListWidget;
    installedList->setAccessibleName("All installed mods");
    installedLayout->addWidget(installedList, 1);
    optionsSplit->addWidget(installedSide);
    optionsSplit->setChildrenCollapsible(false);
    optionsSplit->setStretchFactor(0, 2);
    optionsSplit->setStretchFactor(1, 1);
    optionsSplit->restoreState(settings.value("optionsSplitter").toByteArray());
    const int optionsTab = tabs->addTab(optionsSplit, "&Game options");
    tabs->setCurrentIndex(qBound(savesTab, settings.value("tab", savesTab).toInt(), optionsTab));
    sections->addWidget(tabs);
    layout->addWidget(sections, 1);
    split->restoreState(settings.value("worldSplitter").toByteArray());

    const auto selectedMods = [&] {
        QStringList ids;
        for (int i = 0; i < mods->count(); ++i) {
            const auto *item = mods->item(i);
            if (item->checkState() == Qt::Checked)
                ids.append(item->data(Qt::UserRole).toString());
        }
        return ids;
    };
    const auto setMods = [&](const QStringList &ids) {
        QSignalBlocker blocker(mods);
        int destination = 0;
        for (const auto &id : ids) {
            for (int i = destination; i < mods->count(); ++i) {
                if (mods->item(i)->data(Qt::UserRole).toString() == id) {
                    if (i != destination)
                        mods->insertItem(destination, mods->takeItem(i));
                    ++destination;
                    break;
                }
            }
        }
        for (int i = 0; i < mods->count(); ++i) {
            auto *item = mods->item(i);
            item->setCheckState(ids.contains(item->data(Qt::UserRole).toString()) ? Qt::Checked : Qt::Unchecked);
        }
        settings.setValue("mods", selectedMods());
    };
    const auto dataRoot = QStandardPaths::writableLocation(QStandardPaths::GenericDataLocation)
        + "/Bay 12 Games/Dwarf Fortress";
    const auto modRoot = QFileInfo::exists(game + "/prefs/portable.txt") ? game : dataRoot;
    QMap<QString, QString> installedMods;
    QMap<QString, QString> allModNames;
    QMap<QString, QString> workshopIds;
    QMap<QString, QString> workshopVersions;
    const auto workshopRoot = QFileInfo(common).absolutePath() + "/workshop/content/975370";
    QSet<QString> vanilla;
    for (const auto &directory : {game + "/data/vanilla", modRoot + "/data/installed_mods",
                                  game + "/data/installed_mods", modRoot + "/mods", game + "/mods", workshopRoot}) {
        QDirIterator files(directory, {"info.txt"}, QDir::Files, QDirIterator::Subdirectories);
        while (files.hasNext()) {
            QFile info(files.next());
            if (!info.open(QIODevice::ReadOnly))
                continue;
            const auto text = QString::fromUtf8(info.read(256 * 1024));
            const auto id = QRegularExpression(R"(\[ID:([^\]\r\n]+)\])").match(text).captured(1);
            const auto name = QRegularExpression(R"(\[NAME:([^\]\r\n]+)\])").match(text).captured(1);
            if (id.isEmpty())
                continue;
            allModNames.insert(id, name.isEmpty() ? id : name);
            auto workshop = QRegularExpression(R"(\[STEAM_FILE_ID:([0-9]+)\])").match(text).captured(1);
            if (workshop.toULongLong() == 0 && info.fileName().startsWith(workshopRoot + "/"))
                workshop = QDir(workshopRoot).relativeFilePath(info.fileName()).section('/', 0, 0);
            if (workshop.toULongLong() > 0) {
                workshopIds.insert(id, workshop);
                const auto version = QRegularExpression(R"(\[NUMERIC_VERSION:([0-9]+)\])").match(text).captured(1);
                workshopVersions.insert(id + "\n" + version, workshop);
            }
            if (directory.endsWith("/data/vanilla"))
                vanilla.insert(id);
            else if (!installedMods.contains(id))
                installedMods.insert(id, name.isEmpty() ? id : name);
        }
    }
    for (auto it = installedMods.cbegin(); it != installedMods.cend(); ++it) {
        if (vanilla.contains(it.key()))
            continue;
        auto *item = new QListWidgetItem(it.value(), mods);
        item->setData(Qt::UserRole, it.key());
        item->setData(Qt::UserRole + 1, workshopIds.value(it.key()));
        item->setToolTip(it.key());
        item->setCheckState(Qt::Unchecked);
    }
    for (auto it = allModNames.cbegin(); it != allModNames.cend(); ++it) {
        auto *item = new QListWidgetItem(it.value() + (vanilla.contains(it.key()) ? " (vanilla)" : ""), installedList);
        item->setData(Qt::UserRole, it.key());
        item->setData(Qt::UserRole + 1, workshopIds.value(it.key()));
        item->setToolTip(it.key());
    }
    const auto selectedWorkshopId = [&] {
        QListWidget *list = nullptr;
        if (tabs->currentIndex() == savesTab && saveDetail->currentWidget() == saveMods)
            list = saveMods;
        else if (tabs->currentIndex() == worldTab)
            list = mods;
        else if (tabs->currentIndex() == optionsTab)
            list = installedList;
        const auto *item = list ? list->currentItem() : nullptr;
        return item ? item->data(Qt::UserRole + 1).toString() : QString();
    };
    const auto updateWorkshop = [&] {
        const auto id = selectedWorkshopId();
        workshop->setEnabled(id.toULongLong() > 0);
        workshop->setToolTip(id.toULongLong() > 0 ? "Open the selected mod's Steam Workshop page."
            : "Select a mod with a Steam Workshop page. Vanilla modules have no Workshop page.");
    };
    for (auto *list : {saveMods, mods, installedList})
        QObject::connect(list, &QListWidget::currentItemChanged, &window, updateWorkshop);
    QObject::connect(tabs, &QTabWidget::currentChanged, &window, updateWorkshop);
    QObject::connect(saveDetail, &QStackedWidget::currentChanged, &window, updateWorkshop);
    QObject::connect(workshop, &QPushButton::clicked, &window, [&] {
        const auto id = selectedWorkshopId();
        if (id.toULongLong() > 0)
            QDesktopServices::openUrl(QUrl("steam://url/CommunityFilePage/" + id));
    });
    updateWorkshop();
    mods->setDragDropMode(QAbstractItemView::InternalMove);
    const auto dfhackPresets = [&] {
        QFile file(game + "/dfhack-config/mod-manager.json");
        return file.open(QIODevice::ReadOnly) ? QJsonDocument::fromJson(file.readAll()).array() : QJsonArray{};
    };
    const auto presetMods = [](const QJsonValue &preset) {
        QStringList ids;
        for (const auto &entry : preset.toObject().value("modlist").toArray())
            ids.append(entry.toObject().value("id").toString());
        return ids;
    };
    if (settings.contains("mods")) {
        setMods(settings.value("mods").toStringList());
    } else {
        for (const auto &preset : dfhackPresets()) {
            if (preset.toObject().value("default").toBool()) {
                setMods(presetMods(preset));
                break;
            }
        }
    }
    QObject::connect(mods, &QListWidget::itemChanged, &window, [&] { settings.setValue("mods", selectedMods()); });
    QObject::connect(mods->model(), &QAbstractItemModel::rowsMoved, &window, [&] { settings.setValue("mods", selectedMods()); });

    auto *presetsMenu = window.menuBar()->addMenu("&Presets");
    QObject::connect(presetsMenu, &QMenu::aboutToShow, &window, [&] {
        presetsMenu->clear();
        auto *savePreset = presetsMenu->addAction("Save World Gen Preset…");
        QObject::connect(savePreset, &QAction::triggered, &window, [&] {
            bool accepted;
            const auto name = QInputDialog::getText(&window, "Save World Gen Preset", "Preset name",
                                                    QLineEdit::Normal, {}, &accepted).trimmed();
            if (accepted && !name.isEmpty()) {
                auto presets = settings.value("presets").toMap();
                presets.insert(name, QVariantMap{{"mods", selectedMods()}, {"world", worldSettings()}});
                settings.setValue("presetName", name);
                settings.setValue("presets", presets);
            }
        });
        const auto presets = settings.value("presets").toMap();
        if (!presets.isEmpty())
            presetsMenu->addSeparator();
        for (auto it = presets.cbegin(); it != presets.cend(); ++it) {
            auto *action = presetsMenu->addAction(it.key());
            action->setCheckable(true);
            action->setChecked(settings.value("presetName").toString() == it.key());
            QObject::connect(action, &QAction::triggered, &window, [&, name = it.key(), preset = it.value()] {
                const auto values = preset.toMap();
                setMods(values.isEmpty() ? preset.toStringList() : values.value("mods").toStringList());
                const auto world = values.value("world").toMap();
                for (auto value = world.cbegin(); value != world.cend(); ++value) {
                    if (auto *field = worldFields.value(value.key()))
                        field->setCurrentIndex(qBound(0, value.value().toInt(), field->count() - 1));
                }
                settings.setValue("presetName", name);
            });
        }
        const auto imported = dfhackPresets();
        if (!imported.isEmpty())
            presetsMenu->addSeparator();
        for (const auto &preset : imported) {
            const auto ids = presetMods(preset);
            auto *action = presetsMenu->addAction(preset.toObject().value("name").toString() + " (DFHack)");
            action->setCheckable(true);
            action->setChecked(settings.value("presetName").toString() == action->text());
            QObject::connect(action, &QAction::triggered, &window, [&, ids, name = action->text()] {
                setMods(ids);
                settings.setValue("presetName", name);
            });
        }
    });


    auto *log = new QPlainTextEdit;
    log->setReadOnly(true);
    log->setMaximumBlockCount(3000);
    auto logFont = QFontDatabase::systemFont(QFontDatabase::FixedFont);
    logFont.setPointSizeF(app.font().pointSizeF());
    log->setFont(logFont);
    log->setPlaceholderText("Log will appear here.");
    log->setAccessibleName("Launch log");
    auto *logPane = new QWidget;
    auto *logLayout = new QVBoxLayout(logPane);
    logLayout->setContentsMargins(0, 0, 0, 0);
    logLayout->addWidget(log);
    sections->addWidget(logPane);
    sections->setChildrenCollapsible(false);
    sections->setStretchFactor(0, 3);
    sections->setStretchFactor(1, 2);
    sections->restoreState(settings.value("sections").toByteArray());

    auto *buttons = new QHBoxLayout;
    auto *open = new QPushButton("Open Run Logs");
    auto *launch = new QPushButton("Launch DF");
    auto *generate = new QPushButton("Generate World");
    auto *load = new QPushButton("Launch Save");
    auto *kill = new QPushButton("Force Quit DF");
    kill->setToolTip("Immediately stop the game launched here. Unsaved progress will be lost.");
    buttons->addWidget(open);
    buttons->addWidget(kill);
    buttons->addStretch();
    auto *steam = new QCheckBox("Steam overlay");
    steam->setToolTip("Start Steam in the tray and enable its overlay. Unchecked: launch without Steam.");
    steam->setChecked(settings.value("steamOverlay", false).toBool());
    QObject::connect(steam, &QCheckBox::toggled, &window, [&](bool enabled) {
        settings.setValue("steamOverlay", enabled);
    });
    buttons->addWidget(workshop);
    buttons->addWidget(steam);
    buttons->addWidget(launch);
    buttons->addWidget(generate);
    buttons->addWidget(load);
    layout->addLayout(buttons);

    const auto saveDirectory = [&] {
        if (QFileInfo::exists(game + "/prefs/portable.txt"))
            return QDir(game + "/save");
        return QDir(QStandardPaths::writableLocation(QStandardPaths::GenericDataLocation)
                    + "/Bay 12 Games/Dwarf Fortress/save");
    };
    QString runPath;
    QHash<QString, qint64> offsets;
    bool running = false;
    bool syncing = false;
    bool managing = false;
    auto *manager = new QProcess(&window);
    auto *sync = new QProcess(&window);
    auto *saveTools = window.menuBar()->addMenu("&Saves");
    auto *syncNow = saveTools->addAction("Sync now");
    auto *openSaves = saveTools->addAction("Open saves folder");
    auto *restore = saveTools->addAction("Restore deleted save…");
    auto *syncStatus = new QLabel;
    syncStatus->setObjectName("saveStatus");
    syncStatus->setSizePolicy(QSizePolicy::Preferred, QSizePolicy::Maximum);
    syncStatus->setTextFormat(Qt::PlainText);
    syncStatus->setWordWrap(true);
    saveLayout->addWidget(syncStatus);
    bool killRequested = false;
    const auto updateButtons = [&] {
        const bool onWorldTab = tabs->currentIndex() == worldTab;
        const bool busy = running || syncing || managing;
        gameOptions->setGameBusy(busy);
        launch->setVisible(onWorldTab);
        generate->setVisible(onWorldTab);
        load->setVisible(tabs->currentIndex() == savesTab);
        steam->setEnabled(!busy);
        syncNow->setEnabled(!busy);
        restore->setEnabled(!busy);
        launch->setEnabled(!busy);
        generate->setEnabled(!busy);
        const auto *selected = saves->currentItem();
        const bool hasSave = !saveName(selected).isEmpty();
        const bool hasWorldFolder = selected && !selected->data(0, WorldFoldersRole).toStringList().isEmpty();
        load->setText(hasWorldFolder ? "Launch Dwarf Fortress" : "Launch Save");
        load->setToolTip(hasWorldFolder ? "Opens the game menu. Choose Start Playing to select a world." : QString());
        load->setEnabled(!busy && (hasSave || hasWorldFolder));
        open->setEnabled(!runPath.isEmpty());
        kill->setEnabled(running && !killRequested);
    };
    const auto pollLog = [&] {
        if (!running)
            return;
        const QDir run(runPath);
        const bool finished = QFileInfo::exists(run.filePath("launcher-exit.txt"));
        for (const auto &name : {"host.log", "run.txt", "process-stdout.txt",
                                 "process-stderr.txt", "game.txt", "save-load.txt", "mods-load.txt", "launcher-exit.txt"}) {
            QFile file(run.filePath(name));
            if (!file.open(QIODevice::ReadOnly) || !file.seek(offsets.value(name)))
                continue;
            while (!file.atEnd()) {
                auto line = file.readLine();
                if (line.isEmpty() || (!finished && !line.endsWith('\n')))
                    break;
                if (line.endsWith('\n'))
                    line.chop(1);
                log->appendPlainText(QString::fromUtf8(line));
                offsets[name] = file.pos();
            }
        }
        if (finished) {
            running = false;
            updateButtons();
        }
    };
    QString pendingSave;
    bool pendingWorld = false;
    bool pendingProfile = true;
    bool pendingLaunch = false;
    bool launchAfterSync = false;
    const auto beginSync = [&] {
        if (syncing || running || managing)
            return;
        syncing = true;
        syncStatus->setText("Syncing saves…");
        updateButtons();
        sync->start("df-launcher-saves", {"sync"});
    };
    const auto startGame = [&](const QString &save, bool generateWorld = false, bool applyProfile = true) {
        if (running || managing || pendingLaunch)
            return;
        if (!launchAfterSync) {
            pendingSave = save;
            pendingWorld = generateWorld;
            pendingProfile = applyProfile;
            pendingLaunch = true;
            beginSync();
            return;
        }
        if (running)
            return;
        log->clear();
        runPath.clear();
        offsets.clear();
        updateButtons();
        log->appendPlainText(save.isEmpty() ? "Preparing to launch Dwarf Fortress with DFHack."
                                           : "Preparing to load save " + save + ".");
        for (const auto &path : {game + "/dwarfort",
                                 common + "/SteamLinuxRuntime_soldier/_v2-entry-point",
                                 common + "/SteamLinuxRuntime/scout-on-soldier-entry-point-v2"}) {
            if (!QFileInfo(path).isExecutable()) {
                log->appendPlainText("Missing executable: " + path);
                return;
            }
            log->appendPlainText("Found " + path);
        }
        if (!save.isEmpty() && !QFileInfo(saveDirectory().filePath(save + "/world.sav")).isFile()) {
            log->appendPlainText("That save is no longer available.");
            return;
        }
        const auto executable = QStandardPaths::findExecutable("df-launcher-direct");
        if (executable.isEmpty() || !QDir().mkpath(runs.path())) {
            log->appendPlainText("Could not find the launch helper or create the run logs directory.");
            return;
        }
        QTemporaryDir run(runs.filePath(QDateTime::currentDateTimeUtc().toString("yyyyMMdd-HHmmss") + "-XXXXXX"));
        if (!run.isValid()) {
            log->appendPlainText("Could not create the run directory: " + run.errorString());
            return;
        }
        if (save.isEmpty() && applyProfile) {
            QSaveFile profile(run.filePath("mods.json"));
            QJsonObject options{{"mods", QJsonArray::fromStringList(selectedMods())}};
            if (generateWorld)
                options.insert("world", QJsonObject::fromVariantMap(worldSettings()));
            const auto data = QJsonDocument(options).toJson();
            if (!profile.open(QIODevice::WriteOnly) || profile.write(data) != data.size() || !profile.commit()) {
                log->appendPlainText("Could not write the mod selection.");
                return;
            }
        }
        killRequested = false;
        run.setAutoRemove(false);
        runPath = run.path();
        log->appendPlainText("Starting " + executable);
        QProcess launcher;
        launcher.setProgram(executable);
        QStringList arguments{"--launch-log", runPath, game};
        if (!save.isEmpty())
            arguments.append(save);
        launcher.setArguments(arguments);
        auto environment = QProcessEnvironment::systemEnvironment();
        environment.remove("QT_PLUGIN_PATH");
        environment.insert("DF_STEAM_OVERLAY", steam->isChecked() ? "1" : "0");
        launcher.setProcessEnvironment(environment);
        launcher.setProcessChannelMode(QProcess::MergedChannels);
        launcher.setStandardOutputFile(run.filePath("host.log"));
        running = launcher.startDetached();
        if (!running)
            log->appendPlainText("Could not start the game launcher.");
        updateButtons();
    };
    const auto loadItem = [&](QTreeWidgetItem *item) {
        const auto save = saveName(item);
        if (!save.isEmpty())
            startGame(save);
    };
    QObject::connect(kill, &QPushButton::clicked, &window, [&] {
        QFile request(QDir(runPath).filePath("kill-request"));
        if (!request.open(QIODevice::WriteOnly)) {
            log->appendPlainText("Could not request a force quit.");
            return;
        }
        request.close();
        killRequested = true;
        updateButtons();
    });
    QObject::connect(launch, &QPushButton::clicked, &window, [&] { startGame({}); });
    QObject::connect(generate, &QPushButton::clicked, &window, [&] { startGame({}, true); });
    QObject::connect(tabs, &QTabWidget::currentChanged, &window, [&](int tab) {
        settings.setValue("tab", tab);
        updateButtons();
    });
    QObject::connect(saves, &QTreeWidget::currentItemChanged, &window, updateButtons);
    QObject::connect(load, &QPushButton::clicked, &window, [&] {
        const auto *item = saves->currentItem();
        if (item && !item->data(0, WorldFoldersRole).toStringList().isEmpty())
            startGame({}, false, false);
        else
            loadItem(saves->currentItem());
    });
    QObject::connect(saves, &QTreeWidget::itemActivated, &window, loadItem);
    QObject::connect(open, &QPushButton::clicked, &window, [&] {
        if (!QDesktopServices::openUrl(QUrl::fromLocalFile(runPath)))
            log->appendPlainText("Could not open the run directory.");
    });

    std::function<void()> refreshSelectedWorld;
    QStringList previousSaves;
    const auto refreshSaves = [&] {
        QFileInfoList worlds;
        const auto folders = saveDirectory().entryInfoList(QDir::Dirs | QDir::NoDotAndDotDot | QDir::NoSymLinks);
        for (const auto &folder : folders) {
            if (folder.fileName() == "current")
                continue;
            for (const auto *name : {"world.sav", "world.dat"}) {
                const QFileInfo world(folder.filePath() + "/" + name);
                if (world.isFile() && !world.isSymLink())
                    worlds.append(world);
            }
        }
        std::stable_sort(worlds.begin(), worlds.end(), [](const QFileInfo &a, const QFileInfo &b) {
            return a.lastModified() > b.lastModified();
        });
        QStringList snapshot;
        for (const auto &world : worlds)
            snapshot.append(world.filePath() + '\n' + QString::number(world.size()) + '\n'
                            + QString::number(world.lastModified().toMSecsSinceEpoch()) + '\n'
                            + QString::number(QFileInfo(world.dir().filePath(".ulnl-origin")).lastModified().toMSecsSinceEpoch()));
        saves->setToolTip(worlds.isEmpty() ? "No existing worlds found" : saveDirectory().path());
        if (snapshot == previousSaves) {
            for (int group = 0; group < saves->topLevelItemCount(); ++group) {
                auto *world = saves->topLevelItem(group);
                for (int index = 0; index < world->childCount(); ++index) {
                    auto *item = world->child(index);
                    item->setText(3, relativeTime(item->data(3, Qt::UserRole).toDateTime()));
                }
            }
            if (refreshSelectedWorld)
                refreshSelectedWorld();
            return;
        }
        previousSaves = snapshot;
        const auto selected = saveName(saves->currentItem());
        const bool selectedGroup = saves->currentItem() && !saves->currentItem()->parent();
        const auto selectedWorld = selectedGroup ? saves->currentItem()->data(0, WorldKeyRole).toByteArray() : QByteArray();
        QHash<QByteArray, bool> expanded;
        for (int index = 0; index < saves->topLevelItemCount(); ++index) {
            auto *group = saves->topLevelItem(index);
            expanded.insert(group->data(0, WorldKeyRole).toByteArray(), group->isExpanded());
        }
        saves->clear();
        QHash<QByteArray, QTreeWidgetItem *> groups;
        QTreeWidgetItem *selection = nullptr;
        for (const auto &world : worlds) {
            const auto details = readSave(world.filePath());
            const bool worldOnly = world.fileName() == "world.dat";
            const auto name = world.dir().dirName();
            const auto key = worldOnly && details.key.isEmpty() ? QByteArray("\0", 1) + name.toUtf8() : details.key;
            auto *group = groups.value(key);
            if (!group) {
                const auto title = details.world.isEmpty() ? (worldOnly ? name : "Unidentified worlds") : details.world;
                group = new QTreeWidgetItem(saves, {title});
                group->setData(0, WorldTitleRole, title);
                group->setFirstColumnSpanned(true);
                group->setData(0, WorldKeyRole, key);
                auto font = group->font(0);
                font.setBold(true);
                group->setFont(0, font);
                groups.insert(key, group);
                if (selectedGroup && key == selectedWorld)
                    selection = group;
            }
            if (worldOnly) {
                auto paths = group->data(0, WorldFoldersRole).toStringList();
                paths.append(name);
                group->setData(0, WorldFoldersRole, paths);
                group->setToolTip(0, paths.join('\n'));
                if (paths.size() == 1 && !details.world.isEmpty())
                    group->setData(0, WorldDateRole, saveDate(details));
                group->setData(0, WorldUnplayedRole,
                    details.unplayed && (paths.size() == 1 || group->data(0, WorldUnplayedRole).toBool()));
                continue;
            }
            auto computer = QSysInfo::machineHostName().section('.', 0, 0);
            QFile originFile(world.dir().filePath(".ulnl-origin"));
            if (originFile.open(QIODevice::ReadOnly)) {
                const auto origin = QJsonDocument::fromJson(originFile.read(4096)).object();
                const auto host = origin.value("host").toString();
                if ((host == "top" || host == "book")
                    && origin.value("world_mtime_ms").toVariant().toLongLong() == world.lastModified().toMSecsSinceEpoch()
                    && origin.value("world_size").toVariant().toLongLong() == world.size())
                    computer = host;
            }
            if (computer == "book")
                computer = "air";
            auto *item = new QTreeWidgetItem(group, {
                name, details.fortress,
                details.world.isEmpty() ? QString() : saveDate(details),
                relativeTime(world.lastModified()),
                QLocale().formattedDataSize(world.size()), computer
            });
            item->setData(0, Qt::UserRole, name);
            item->setData(3, Qt::UserRole, world.lastModified());
            item->setToolTip(3, QLocale().toString(world.lastModified(), QLocale::LongFormat));
            item->setToolTip(0, world.dir().absolutePath());
            if (name == selected)
                selection = item;
            if (check)
                std::printf("%s\t%s\t%s\t%s\t%s\t%s\t%s\n", qPrintable(group->text(0)), qPrintable(name),
                            qPrintable(item->text(1)), qPrintable(item->text(2)), qPrintable(item->text(3)),
                            qPrintable(item->toolTip(3)), qPrintable(item->text(5)));
        }
        for (auto it = groups.cbegin(); it != groups.cend(); ++it) {
            auto *group = it.value();
            const int count = group->childCount();
            const bool unplayed = group->data(0, WorldUnplayedRole).toBool();
            const auto status = count == 0 ? (unplayed ? "Unplayed" : "No saves")
                : count == 1 ? "1 save" : QString::number(count) + " saves";
            group->setText(0, group->data(0, WorldTitleRole).toString() + " · " + status);
            group->setExpanded(expanded.value(it.key(),
                settings.value("worldExpansion/" + QString::fromLatin1(it.key().toHex()), false).toBool()));
        }
        if (!selection)
            selection = saves->topLevelItem(0);
        if (selection && selection->parent() && !selection->parent()->isExpanded())
            selection = selection->parent();
        saves->setCurrentItem(selection);
    };
    const auto rememberExpansion = [&](QTreeWidgetItem *item) {
        if (!item->parent())
            settings.setValue("worldExpansion/" + QString::fromLatin1(item->data(0, WorldKeyRole).toByteArray().toHex()),
                              item->isExpanded());
    };
    QObject::connect(saves, &QTreeWidget::itemExpanded, &window, rememberExpansion);
    QObject::connect(saves, &QTreeWidget::itemCollapsed, &window, rememberExpansion);
    QObject::connect(openSaves, &QAction::triggered, &window, [&] {
        QDir().mkpath(saveDirectory().path());
        QDesktopServices::openUrl(QUrl::fromLocalFile(saveDirectory().path()));
    });
    QObject::connect(syncNow, &QAction::triggered, &window, beginSync);
    const auto syncFinished = [&] {
        if (!syncing)
            return;
        syncing = false;
        const auto message = QString::fromUtf8(sync->readAllStandardOutput() + sync->readAllStandardError()).trimmed();
        syncStatus->setText(message.isEmpty() ? "Save sync unavailable; is your other computer on?" : message);
        syncStatus->setToolTip(syncStatus->text());
        refreshSaves();
        updateButtons();
        if (pendingLaunch) {
            pendingLaunch = false;
            launchAfterSync = true;
            startGame(pendingSave, pendingWorld, pendingProfile);
            launchAfterSync = false;
        }
    };
    QObject::connect(sync, &QProcess::finished, &window, syncFinished);
    QObject::connect(sync, &QProcess::errorOccurred, &window, [&](QProcess::ProcessError error) {
        if (error == QProcess::FailedToStart)
            syncFinished();
    });
    gameOptions->onBusy = [&](bool busy) {
        managing = busy;
        updateButtons();
    };
    const auto manageSave = [&](const QStringList &arguments) {
        if (running || syncing || managing) {
            syncStatus->setText("Wait for the game or current save operation to finish.");
            return;
        }
        managing = true;
        syncStatus->setText("Updating saves…");
        updateButtons();
        manager->start("df-launcher-saves", arguments);
    };
    QObject::connect(manager, &QProcess::finished, &window, [&] {
        managing = false;
        syncStatus->setText(QString::fromUtf8(manager->readAllStandardOutput() + manager->readAllStandardError()).trimmed());
        refreshSaves();
        updateButtons();
    });
    QObject::connect(manager, &QProcess::errorOccurred, &window, [&](QProcess::ProcessError error) {
        if (error == QProcess::FailedToStart) {
            managing = false;
            syncStatus->setText("The save-management helper could not start.");
            updateButtons();
        }
    });

    auto *columns = window.menuBar()->addMenu("&Columns");
    const QStringList columnNames{"World / Save", "Fortress", "Date", "Last saved", "File size", "Computer"};
    for (int index = 0; index < columnNames.size(); ++index) {
        auto *action = columns->addAction(columnNames[index]);
        action->setCheckable(true);
        action->setChecked(settings.value("columns/" + QString::number(index), true).toBool());
        saves->setColumnHidden(index, !action->isChecked());
        QObject::connect(action, &QAction::toggled, &window, [&, index](bool visible) {
            saves->setColumnHidden(index, !visible);
            settings.setValue("columns/" + QString::number(index), visible);
        });
    }
    saves->header()->setContextMenuPolicy(Qt::CustomContextMenu);
    QObject::connect(saves->header(), &QWidget::customContextMenuRequested, &window, [&](const QPoint &point) {
        columns->popup(saves->header()->mapToGlobal(point));
    });
    auto *collapse = saveTools->addAction("Collapse all");
    auto *expand = saveTools->addAction("Expand all");
    QObject::connect(collapse, &QAction::triggered, saves, &QTreeWidget::collapseAll);
    QObject::connect(expand, &QAction::triggered, saves, &QTreeWidget::expandAll);
    auto *openBackup = saveTools->addAction("Open backups");
    QObject::connect(openBackup, &QAction::triggered, &window, [&] {
        const auto path = QDir::homePath() + "/.local/state/df-launcher/backups";
        QDir().mkpath(path);
        QDesktopServices::openUrl(QUrl::fromLocalFile(path));
    });
    QObject::connect(restore, &QAction::triggered, &window, [&] {
        if (running || syncing || managing)
            return;
        const auto folder = QFileDialog::getExistingDirectory(&window, "Choose the deleted save folder containing world.sav",
            QDir::homePath() + "/.local/state/df-launcher/trash");
        if (!folder.isEmpty())
            manageSave({"restore", folder});
    });
    saves->setContextMenuPolicy(Qt::CustomContextMenu);
    QObject::connect(saves, &QWidget::customContextMenuRequested, &window, [&](const QPoint &point) {
        auto *item = saves->itemAt(point);
        if (item)
            saves->setCurrentItem(item);
        const auto name = saveName(item);
        auto *menu = new QMenu(&window);
        menu->setAttribute(Qt::WA_DeleteOnClose);
        if (!name.isEmpty()) {
            const bool editable = !running && !syncing && !managing;
            auto *play = menu->addAction("Launch save");
            play->setEnabled(editable);
            QObject::connect(play, &QAction::triggered, &window, [&, name] { startGame(name); });
            auto *folder = menu->addAction("Open save folder");
            QObject::connect(folder, &QAction::triggered, &window, [&, name] {
                QDesktopServices::openUrl(QUrl::fromLocalFile(saveDirectory().filePath(name)));
            });
            auto *backup = menu->addAction("Back up save");
            backup->setEnabled(editable);
            QObject::connect(backup, &QAction::triggered, &window, [&, name] { manageSave({"backup", name}); });
            auto *rename = menu->addAction("Rename save folder…");
            rename->setEnabled(editable);
            QObject::connect(rename, &QAction::triggered, &window, [&, name] {
                bool accepted;
                const auto value = QInputDialog::getText(&window, "Rename save folder", "Folder name", QLineEdit::Normal, name, &accepted);
                if (accepted && value != name)
                    manageSave({"rename", name, value});
            });
            auto *remove = menu->addAction("Delete save…");
            remove->setEnabled(editable);
            QObject::connect(remove, &QAction::triggered, &window, [&, name] {
                auto *dialog = new QMessageBox(QMessageBox::Warning, "Delete save",
                    "Move " + name + " to local trash? Sync will not restore this version automatically. You can restore it from the Saves menu.",
                    QMessageBox::Yes | QMessageBox::Cancel, &window);
                dialog->setTextFormat(Qt::PlainText);
                dialog->setOption(QMessageBox::Option::DontUseNativeDialog);
                dialog->setDefaultButton(QMessageBox::Cancel);
                dialog->setAttribute(Qt::WA_DeleteOnClose);
                QObject::connect(dialog, &QMessageBox::finished, &window, [&, name](int result) {
                    if (result == QMessageBox::Yes)
                        manageSave({"delete", name});
                });
                dialog->open();
            });
            menu->addSeparator();
        } else if (item) {
            const auto folders = item->data(0, WorldFoldersRole).toStringList();
            for (const auto &name : folders) {
                auto *folder = menu->addAction(folders.size() == 1 ? "Open world folder" : "Open world folder — " + name);
                QObject::connect(folder, &QAction::triggered, &window, [&, name] {
                    QDesktopServices::openUrl(QUrl::fromLocalFile(saveDirectory().filePath(name)));
                });
            }
            if (!folders.isEmpty())
                menu->addSeparator();
        }
        menu->addAction(syncNow);
        menu->addAction(collapse);
        menu->addAction(expand);
        menu->addAction(restore);
        menu->addMenu(columns);
        menu->popup(saves->viewport()->mapToGlobal(point));
    });

    auto *inspector = new QProcess(&window);
    QString requestedInspection;
    QString activeInspection;
    std::function<void()> inspectSave;
    inspectSave = [&] {
        if (check)
            return;
        auto *selected = saves->currentItem();
        requestedInspection = saveName(selected);
        if (selected && !selected->parent()) {
            if (inspector->state() != QProcess::NotRunning)
                inspector->kill();
            saveMods->clear();
            QStringList info;
            info << selected->data(0, WorldTitleRole).toString() << "";
            if (selected->data(0, WorldKeyRole).toByteArray().isEmpty())
                info << "These saves could not be identified as a single world.";
            info << "Available saves: " + QString::number(selected->childCount());
            const auto folders = selected->data(0, WorldFoldersRole).toStringList();
            if (!folders.isEmpty()) {
                info << "World folders: " + folders.join(", ");
                const auto date = selected->data(0, WorldDateRole).toString();
                if (!date.isEmpty())
                    info << "World date: " + date;
                if (selected->childCount() == 0)
                    info << "" << "Choose Start Playing in Dwarf Fortress to begin a game in this world.";
            }
            QMap<QString, QStringList> forts;
            QDateTime latest;
            for (int index = 0; index < selected->childCount(); ++index) {
                const auto *save = selected->child(index);
                const auto saved = save->data(3, Qt::UserRole).toDateTime();
                if (!latest.isValid() || saved > latest)
                    latest = saved;
                auto description = save->text(0);
                if (!save->text(2).isEmpty())
                    description += " — " + save->text(2);
                forts[save->text(1)].append(description);
            }
            if (latest.isValid())
                info << "Last saved: " + relativeTime(latest) + " (" + QLocale().toString(latest, QLocale::LongFormat) + ")";
            if (!forts.isEmpty())
                info << "" << "Fortresses recorded in these saves:";
            for (auto it = forts.cbegin(); it != forts.cend(); ++it) {
                info << "" << (it.key().isEmpty() ? "Saves without a fortress name" : it.key());
                for (const auto &save : it.value())
                    info << "  " + save;
            }
            const auto text = info.join('\n');
            if (worldInfo->toPlainText() != text) {
                const auto position = worldInfo->verticalScrollBar()->value();
                worldInfo->setPlainText(text);
                worldInfo->verticalScrollBar()->setValue(position);
            }
            saveDetail->setCurrentWidget(worldInfo);
            return;
        }
        saveDetail->setCurrentWidget(saveMods);
        if (inspector->state() != QProcess::NotRunning) {
            if (requestedInspection != activeInspection)
                inspector->kill();
            return;
        }
        activeInspection = requestedInspection;
        saveMods->clear();
        if (activeInspection.isEmpty())
            return;
        saveMods->addItem("Reading enabled mods…");
        inspector->start("df-launcher-saves", {"inspect", activeInspection});
    };
    QObject::connect(inspector, &QProcess::finished, &window, [&](int code) {
        const auto output = inspector->readAllStandardOutput();
        const auto error = inspector->readAllStandardError();
        if (activeInspection != requestedInspection) {
            inspectSave();
            return;
        }
        saveMods->clear();
        if (code != 0) {
            saveMods->addItem(QString::fromUtf8(error).trimmed());
            return;
        }
        for (const auto &value : QJsonDocument::fromJson(output).array()) {
            const auto mod = value.toObject();
            auto *item = new QListWidgetItem(mod.value("name").toString()
                + (mod.value("vanilla").toBool() ? " (vanilla)" : ""), saveMods);
            const auto id = mod.value("id").toString();
            const auto version = QString::number(mod.value("version").toInt());
            item->setData(Qt::UserRole, id);
            item->setData(Qt::UserRole + 1, workshopVersions.value(id + "\n" + version, workshopIds.value(id)));
            item->setToolTip(id + " · version " + version);
        }
    });
    QObject::connect(inspector, &QProcess::errorOccurred, &window, [&](QProcess::ProcessError error) {
        if (error == QProcess::FailedToStart) {
            saveMods->clear();
            saveMods->addItem("The mod-inspection helper could not start.");
        }
    });
    QObject::connect(saves, &QTreeWidget::currentItemChanged, &window, inspectSave);
    refreshSelectedWorld = [&] {
        if (saves->currentItem() && !saves->currentItem()->parent())
            inspectSave();
    };
    QTimer syncTimer;
    QObject::connect(&syncTimer, &QTimer::timeout, &window, beginSync);
    syncTimer.start(300000);
    QTimer saveTimer;
    QObject::connect(&saveTimer, &QTimer::timeout, &window, refreshSaves);
    saveTimer.start(2000);
    QTimer logTimer;
    QObject::connect(&logTimer, &QTimer::timeout, &window, [&] {
        const bool wasRunning = running;
        pollLog();
        if (wasRunning && !running)
            beginSync();
    });
    logTimer.start(200);
    refreshSaves();
    updateButtons();
    if (check)
        return 0;
    inspectSave();
    QTimer::singleShot(0, &window, beginSync);
    window.resize(1000, 620);
    window.restoreGeometry(settings.value("geometry").toByteArray());
    QObject::connect(&app, &QCoreApplication::aboutToQuit, &window, [&] {
        settings.setValue("geometry", window.saveGeometry());
        settings.setValue("worldSplitter", split->saveState());
        settings.setValue("sections", sections->saveState());
        settings.setValue("saveSplitter", saveSplit->saveState());
        settings.setValue("optionsSplitter", optionsSplit->saveState());
        settings.setValue("saveColumns", saves->header()->saveState());
    });
    window.show();
    const int result = app.exec();
    // QProcess destruction can emit finished while its receiver is being torn down.
    for (auto *process : {sync, manager, inspector})
        process->disconnect(&window);
    return result;
}
