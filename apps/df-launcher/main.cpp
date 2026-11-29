#include <QApplication>
#include <QDesktopServices>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QVBoxLayout>
#include <QDateTime>
#include <QIcon>
#include <QLabel>
#include <QListWidget>
#include <QProcess>
#include <QProcessEnvironment>
#include <QPushButton>
#include <QStyle>
#include <QStandardPaths>
#include <QTimer>
#include <cstdio>
#include <QUrl>
#include <algorithm>

int main(int argc, char **argv)
{
    QApplication app(argc, argv);
    app.setApplicationName("Dwarf Fortress Launcher");
    const bool check = app.arguments().contains("--check");
    if (check && app.platformName() != "offscreen")
        return 1;
    app.setWindowIcon(QIcon::fromTheme("applications-games"));

    const QDir runs(QDir::homePath() + "/.local/state/df-launcher/runs");
    const auto override = qEnvironmentVariable("DF_STEAM_GAME_DIR");
    const auto game = override.isEmpty()
        ? QDir::homePath() + "/.local/share/Steam/steamapps/common/Dwarf Fortress"
        : QDir(override).absolutePath();
    const auto common = QFileInfo(game).absolutePath();
    QWidget window;
    window.setWindowTitle(app.applicationName());
    auto *layout = new QVBoxLayout(&window);
    auto *launch = new QPushButton("Play Dwarf Fortress with DFHack");
    auto *saves = new QListWidget;
    auto *load = new QPushButton("Load Selected Save");
    load->setEnabled(false);
    auto *status = new QLabel;
    status->setTextFormat(Qt::PlainText);
    status->setWordWrap(true);
    auto *history = new QListWidget;
    auto *open = new QPushButton("Open Run Logs");
    open->setEnabled(false);
    auto *saveLabel = new QLabel("&Saved games");
    saveLabel->setBuddy(saves);
    layout->addWidget(saveLabel);
    layout->addWidget(saves, 2);
    layout->addWidget(load);
    layout->addWidget(launch);
    layout->addWidget(status);
    layout->addWidget(new QLabel("Recent runs"));
    layout->addWidget(history);
    layout->addWidget(open);

    const auto saveDirectory = [&] {
        if (QFileInfo::exists(game + "/prefs/portable.txt"))
            return QDir(game + "/save");
        return QDir(QStandardPaths::writableLocation(QStandardPaths::GenericDataLocation)
                    + "/Bay 12 Games/Dwarf Fortress/save");
    };
    const auto startGame = [&](const QString &save) {
        if (!QFileInfo(game + "/dwarfort").isExecutable()
            || !QFileInfo(common + "/SteamLinuxRuntime_soldier/_v2-entry-point").isExecutable()
            || !QFileInfo(common + "/SteamLinuxRuntime/scout-on-soldier-entry-point-v2").isExecutable()) {
            status->setText("Dwarf Fortress or its Linux runtime could not be found.");
            return;
        }
        if (!save.isEmpty() && !QFileInfo(saveDirectory().filePath(save + "/world.sav")).isFile()) {
            status->setText("That save is no longer available.");
            return;
        }
        QProcess launcher;
        launcher.setProgram(QStandardPaths::findExecutable("df-launcher-direct"));
        QStringList arguments{game};
        if (!save.isEmpty())
            arguments.append(save);
        launcher.setArguments(arguments);
        auto environment = QProcessEnvironment::systemEnvironment();
        environment.remove("QT_PLUGIN_PATH");
        launcher.setProcessEnvironment(environment);
        status->setText(launcher.startDetached()
                            ? (save.isEmpty() ? "Starting Dwarf Fortress." : "Loading " + save + "…")
                            : "Could not start the game launcher.");
    };
    QObject::connect(launch, &QPushButton::clicked, &window, [&] { startGame({}); });
    QObject::connect(saves, &QListWidget::currentItemChanged, &window,
                     [load](QListWidgetItem *item) { load->setEnabled(item != nullptr); });
    QObject::connect(load, &QPushButton::clicked, &window, [&] {
        if (auto *item = saves->currentItem())
            startGame(item->text());
    });
    QObject::connect(saves, &QListWidget::itemActivated, &window, [&](QListWidgetItem *item) {
        startGame(item->text());
    });
    QObject::connect(history, &QListWidget::currentItemChanged, &window,
                     [open](QListWidgetItem *item) { open->setEnabled(item != nullptr); });
    QObject::connect(open, &QPushButton::clicked, &window, [&] {
        const auto name = history->currentItem()->data(Qt::UserRole).toString();
        if (!QDesktopServices::openUrl(QUrl::fromLocalFile(runs.filePath(name))))
            status->setText("Could not open the run directory.");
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
        QStringList names;
        for (const auto &world : worlds)
            names.append(world.dir().dirName());
        saveLabel->setText(names.isEmpty() ? "No saved games found" : "&Saved games");
        if (names == previousSaves)
            return;
        previousSaves = names;
        const auto selected = saves->currentItem() ? saves->currentItem()->text() : QString();
        saves->clear();
        saves->addItems(names);
        if (!names.isEmpty())
            saves->setCurrentRow(qMax<qsizetype>(0, names.indexOf(selected)));
    };
    QStringList previousRows;
    const auto refresh = [&] {
        refreshSaves();
        const auto folders = runs.entryInfoList(QDir::Dirs | QDir::NoDotAndDotDot,
                                                QDir::Name | QDir::Reversed);
        QStringList rows;
        for (const auto &folder : folders) {
            QFile result(folder.filePath() + "/result.txt");
            const auto summary = result.open(QIODevice::ReadOnly)
                ? QString::fromUtf8(result.readLine()).trimmed()
                : QString("No exit recorded yet");
            rows.append(folder.fileName() + '\n' + summary);
        }
        if (rows == previousRows)
            return;
        previousRows = rows;
        const auto selected = history->currentItem()
            ? history->currentItem()->data(Qt::UserRole).toString()
            : QString();
        history->clear();
        for (qsizetype index = 0; index < folders.size(); ++index) {
            const auto key = folders[index].fileName();
            auto *item = new QListWidgetItem(
                folders[index].birthTime().toLocalTime().toString(Qt::ISODate)
                    + "  ·  " + rows[index].section('\n', 1), history);
            item->setData(Qt::UserRole, key);
            if (key == selected)
                history->setCurrentItem(item);
        }
        if (history->count() && !history->currentItem())
            history->setCurrentRow(0);
    };
    QTimer timer;
    QObject::connect(&timer, &QTimer::timeout, &window, refresh);
    timer.start(2000);
    refresh();
    if (check) {
        std::puts(qPrintable(app.style()->objectName()));
        return 0;
    }
    window.resize(540, 490);
    window.show();
    return app.exec();
}
