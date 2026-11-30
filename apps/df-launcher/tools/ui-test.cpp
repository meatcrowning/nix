// Include the real app so the harness exercises its actual signal connections.
#define main launcherMain
#include "../main.cpp"
#undef main
#include <QAbstractButton>
#include <thread>
#include <cstdlib>
#undef Q_ASSERT
#define Q_ASSERT(condition) do { if (!(condition)) qFatal("UI check failed: %s", #condition); } while (false)

int main(int argc, char **argv)
{
    if (qEnvironmentVariable("QT_QPA_PLATFORM") != "offscreen"
        || qEnvironmentVariableIsSet("DISPLAY") || qEnvironmentVariableIsSet("WAYLAND_DISPLAY"))
        return 90;
    std::thread observer([] {
        while (!QCoreApplication::instance())
            std::this_thread::sleep_for(std::chrono::milliseconds(5));
        QMetaObject::invokeMethod(QCoreApplication::instance(), [] {
            auto *poll = new QTimer(qApp);
            auto *attempts = new int(0);
            QObject::connect(poll, &QTimer::timeout, qApp, [poll, attempts] {
                QTreeWidget *tree = nullptr;
                QListWidget *mods = nullptr;
                QMainWindow *window = nullptr;
                int spins = 0;
                for (auto *widget : QApplication::allWidgets()) {
                    if (auto *candidate = qobject_cast<QMainWindow *>(widget)) window = candidate;
                    if (auto *candidate = qobject_cast<QTreeWidget *>(widget)) tree = candidate;
                    if (auto *candidate = qobject_cast<QListWidget *>(widget))
                        if (candidate->accessibleName() == "Enabled mods for selected save") mods = candidate;
                    if (qobject_cast<QSpinBox *>(widget)) ++spins;
                }
                bool ready = false;
                if (window)
                    for (auto *action : window->findChildren<QAction *>())
                        if (action->text() == "Sync now" && action->isEnabled()) ready = true;
                if (!tree || !mods || mods->count() != 2 || spins == 0 || !ready) {
                    if (++*attempts > 100) std::abort();
                    return;
                }
                Q_ASSERT(QGuiApplication::platformName() == "offscreen");
                auto *status = window->findChild<QLabel *>("saveStatus");
                Q_ASSERT(status);
                Q_ASSERT(status->height() <= status->fontMetrics().height() + 8);
                Q_ASSERT(tree->height() > status->height() * 3);
                Q_ASSERT(tree->headerItem()->text(5) == " ");
                auto *row = tree->topLevelItem(0)->child(0);
                Q_ASSERT(row->text(5) == "air");
                Q_ASSERT(row->text(3) == "2 hours ago");
                Q_ASSERT(!row->toolTip(3).isEmpty());
                Q_ASSERT(mods->item(0)->text().contains("vanilla"));
                QMenu *columns = nullptr;
                for (auto *menu : window->findChildren<QMenu *>())
                    if (menu->title() == "&Columns") columns = menu;
                Q_ASSERT(columns);
                auto *year = columns->actions()[2];
                year->trigger();
                Q_ASSERT(tree->isColumnHidden(2));
                year->trigger();
                Q_ASSERT(!tree->isColumnHidden(2));
                tree->customContextMenuRequested(tree->visualItemRect(row).center());
                QMenu *context = nullptr;
                for (auto *menu : window->findChildren<QMenu *>())
                    for (auto *action : menu->actions())
                        if (action->text() == "Delete save…") context = menu;
                Q_ASSERT(context);
                bool deleted = false, renamed = false, backedUp = false;
                for (auto *action : context->actions()) {
                    if (action->text() == "Collapse all") { action->trigger(); Q_ASSERT(!tree->topLevelItem(0)->isExpanded()); }
                    if (action->text() == "Expand all") { action->trigger(); Q_ASSERT(tree->topLevelItem(0)->isExpanded()); }
                    if (action->text() == "Rename save folder…") renamed = action->isEnabled();
                    if (action->text() == "Back up save") backedUp = action->isEnabled();
                    if (action->text() == "Delete save…") { Q_ASSERT(action->isEnabled()); action->trigger(); deleted = true; }
                }
                Q_ASSERT(deleted && renamed && backedUp);
                for (auto *dialog : window->findChildren<QMessageBox *>())
                    dialog->button(QMessageBox::Cancel)->click();
                poll->stop();
                delete attempts;
                puts("offscreen columns, provenance, relative date, mod pane, game options and save menu passed");
                qApp->quit();
            });
            poll->start(50);
        }, Qt::QueuedConnection);
    });
    const int result = launcherMain(argc, argv);
    observer.join();
    return result;
}
