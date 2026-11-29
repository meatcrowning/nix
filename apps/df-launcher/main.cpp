#include <QApplication>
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

struct SaveDetails {
    QString fortress;
    QString world;
    QByteArray key;
    int year = 0;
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
    // These versions share a save-summary layout. Unknown versions remain loadable.
    const auto version = qFromLittleEndian<quint32>(header.constData());
    if ((version != 3600 && version != 3602)
        || qFromLittleEndian<quint32>(header.constData() + 4) != 1)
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

    qsizetype offset = 166;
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
    const auto fortress = readName();
    const auto nativeWorld = readName();
    if (nativeWorld.isEmpty() || offset + 12 > summary.size())
        return {};
    const auto year = qFromLittleEndian<qint32>(summary.constData() + offset);
    const auto identity = summary.mid(offset + 4, 8);
    offset += 12;
    const auto world = readName();
    if (world.isEmpty() || year < 0)
        return {};
    return {decodeName(fortress), decodeName(world), nativeWorld + '\0' + identity, year};
}

QString saveName(const QTreeWidgetItem *item)
{
    return item ? item->data(0, Qt::UserRole).toString() : QString();
}

} // namespace

int main(int argc, char **argv)
{
    QApplication app(argc, argv);
    app.setApplicationName("Ultra Lazy Noob Launcher");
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
    QWidget window;
    window.setWindowTitle(app.applicationName());
    auto *layout = new QVBoxLayout(&window);
    auto *saves = new QTreeWidget;
    saves->setHeaderLabels({"Save", "Fortress", "Year", "Last saved", "File size"});
    saves->setAlternatingRowColors(true);
    saves->setUniformRowHeights(true);
    saves->header()->setStretchLastSection(false);
    saves->header()->setSectionResizeMode(QHeaderView::ResizeToContents);
    saves->header()->setSectionResizeMode(1, QHeaderView::Stretch);
    auto *saveLabel = new QLabel("&Saved games");
    saveLabel->setBuddy(saves);
    layout->addWidget(saveLabel);
    layout->addWidget(saves, 3);

    auto *log = new QPlainTextEdit;
    log->setReadOnly(true);
    log->setMaximumBlockCount(3000);
    log->setFont(QFontDatabase::systemFont(QFontDatabase::FixedFont));
    log->setPlaceholderText("Launch diagnostics will appear here.");
    auto *logLabel = new QLabel("Launch &log");
    logLabel->setBuddy(log);
    layout->addWidget(logLabel);
    layout->addWidget(log, 2);

    auto *buttons = new QHBoxLayout;
    auto *open = new QPushButton("Open Run Logs");
    auto *launch = new QPushButton("Play with DFHack");
    auto *load = new QPushButton("Load Selected Save");
    buttons->addWidget(open);
    buttons->addStretch();
    buttons->addWidget(launch);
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
    const auto updateButtons = [&] {
        launch->setEnabled(!running);
        load->setEnabled(!running && !saveName(saves->currentItem()).isEmpty());
        open->setEnabled(!runPath.isEmpty());
    };
    const auto pollLog = [&] {
        if (!running)
            return;
        const QDir run(runPath);
        const bool finished = QFileInfo::exists(run.filePath("launcher-exit.txt"));
        for (const auto &name : {"host.log", "run.txt", "process-stdout.txt",
                                 "process-stderr.txt", "game.txt", "save-load.txt", "launcher-exit.txt"}) {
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
    const auto startGame = [&](const QString &save) {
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
    QObject::connect(launch, &QPushButton::clicked, &window, [&] { startGame({}); });
    QObject::connect(saves, &QTreeWidget::currentItemChanged, &window, updateButtons);
    QObject::connect(load, &QPushButton::clicked, &window, [&] { loadItem(saves->currentItem()); });
    QObject::connect(saves, &QTreeWidget::itemActivated, &window, loadItem);
    QObject::connect(open, &QPushButton::clicked, &window, [&] {
        if (!QDesktopServices::openUrl(QUrl::fromLocalFile(runPath)))
            log->appendPlainText("Could not open the run directory.");
    });

    QStringList previousSaves;
    const auto refreshSaves = [&] {
        QFileInfoList worlds;
        const auto folders = saveDirectory().entryInfoList(QDir::Dirs | QDir::NoDotAndDotDot);
        for (const auto &folder : folders) {
            if (folder.fileName() == "current")
                continue;
            const QFileInfo world(folder.filePath() + "/world.sav");
            if (world.isFile())
                worlds.append(world);
        }
        std::stable_sort(worlds.begin(), worlds.end(), [](const QFileInfo &a, const QFileInfo &b) {
            return a.lastModified() > b.lastModified();
        });
        QStringList snapshot;
        for (const auto &world : worlds)
            snapshot.append(world.filePath() + '\n' + QString::number(world.size()) + '\n'
                            + QString::number(world.lastModified().toMSecsSinceEpoch()));
        saveLabel->setText(worlds.isEmpty() ? "No saved games found" : "&Saved games");
        if (snapshot == previousSaves)
            return;
        previousSaves = snapshot;
        const auto selected = saveName(saves->currentItem());
        QHash<QByteArray, bool> expanded;
        for (int index = 0; index < saves->topLevelItemCount(); ++index) {
            auto *group = saves->topLevelItem(index);
            expanded.insert(group->data(0, Qt::UserRole + 1).toByteArray(), group->isExpanded());
        }
        saves->clear();
        QHash<QByteArray, QTreeWidgetItem *> groups;
        QTreeWidgetItem *first = nullptr;
        QTreeWidgetItem *selection = nullptr;
        for (const auto &world : worlds) {
            const auto details = readSave(world.filePath());
            auto *group = groups.value(details.key);
            if (!group) {
                group = new QTreeWidgetItem(saves, {details.world.isEmpty() ? "Unidentified worlds" : details.world});
                group->setFlags(group->flags() & ~Qt::ItemIsSelectable);
                group->setFirstColumnSpanned(true);
                group->setData(0, Qt::UserRole + 1, details.key);
                auto font = group->font(0);
                font.setBold(true);
                group->setFont(0, font);
                groups.insert(details.key, group);
            }
            const auto name = world.dir().dirName();
            auto *item = new QTreeWidgetItem(group, {
                name, details.fortress,
                details.world.isEmpty() ? QString() : QString::number(details.year),
                QLocale().toString(world.lastModified(), QLocale::ShortFormat),
                QLocale().formattedDataSize(world.size())
            });
            item->setData(0, Qt::UserRole, name);
            item->setToolTip(0, world.dir().absolutePath());
            if (!first)
                first = item;
            if (name == selected)
                selection = item;
            if (check)
                std::printf("%s\t%s\t%s\t%s\n", qPrintable(group->text(0)), qPrintable(name),
                            qPrintable(item->text(1)), qPrintable(item->text(2)));
        }
        for (auto it = groups.cbegin(); it != groups.cend(); ++it)
            it.value()->setExpanded(expanded.value(it.key(), true));
        if (selection || first)
            saves->setCurrentItem(selection ? selection : first);
    };
    QTimer saveTimer;
    QObject::connect(&saveTimer, &QTimer::timeout, &window, refreshSaves);
    saveTimer.start(2000);
    QTimer logTimer;
    QObject::connect(&logTimer, &QTimer::timeout, &window, pollLog);
    logTimer.start(200);
    refreshSaves();
    updateButtons();
    if (check)
        return 0;
    window.resize(900, 620);
    window.show();
    return app.exec();
}
