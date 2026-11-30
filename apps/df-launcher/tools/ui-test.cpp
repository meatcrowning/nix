// Include the real app so the harness exercises its actual signal connections.
#define main launcherMain
#include "../main.cpp"
#undef main
#include <QAbstractButton>
#include <QTextBrowser>
#include <thread>
#include <cstdlib>
#undef Q_ASSERT
#define Q_ASSERT(condition) do { if (!(condition)) qFatal("UI check failed: %s", #condition); } while (false)

class UrlCapture : public QTextBrowser {
    QVariant loadResource(int, const QUrl &) override { return QString(); }
};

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
                Q_ASSERT(tree->header()->sectionResizeMode(1) == QHeaderView::Interactive);
                if (qEnvironmentVariable("DF_UI_TEST_PASS") == "2")
                    Q_ASSERT(tree->header()->sectionSize(1) == 273);
                tree->header()->resizeSection(1, 273);
                QSettings widths("df-launcher", "launcher");
                QTreeWidget restored;
                restored.setColumnCount(6);
                Q_ASSERT(restored.header()->restoreState(widths.value("saveColumns").toByteArray()));
                Q_ASSERT(restored.header()->sectionSize(1) == 273);
                bool applyTooltip = false, placeholder = false;
                for (auto *button : window->findChildren<QPushButton *>())
                    if (button->text() == "Apply game options")
                        applyTooltip = button->toolTip().contains("next game launch");
                for (auto *edit : window->findChildren<QPlainTextEdit *>())
                    if (edit->accessibleName() == "Launch log")
                        placeholder = edit->placeholderText() == "Log will appear here.";
                Q_ASSERT(applyTooltip && placeholder);
                UrlCapture captured;
                Q_ASSERT(captured.metaObject()->indexOfMethod("setSource(QUrl)") >= 0);
                QDesktopServices::setUrlHandler("steam", &captured, "setSource");
                int workshopLinks = 0;
                for (auto *list : window->findChildren<QListWidget *>()) {
                    for (int index = 0; index < list->count(); ++index) {
                        if (list->item(index)->data(Qt::UserRole).toString() != "example_mod")
                            continue;
                        list->setCurrentRow(index);
                        auto *pane = list->parentWidget();
                        if (qobject_cast<QStackedWidget *>(pane)) pane = pane->parentWidget();
                        for (auto *button : pane->findChildren<QPushButton *>()) {
                            if (button->text() != "Open in Steam Workshop") continue;
                            Q_ASSERT(button->isEnabled());
                            captured.setSource(QUrl("capture://reset/" + QString::number(workshopLinks)));
                            button->click();
                            Q_ASSERT(captured.source().toString() == "steam://url/CommunityFilePage/123456789");
                            ++workshopLinks;
                        }
                    }
                }
                QDesktopServices::unsetUrlHandler("steam");
                Q_ASSERT(workshopLinks == 3);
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
                auto *world = tree->topLevelItem(0);
                tree->setCurrentItem(world);
                Q_ASSERT(tree->currentItem() == world);
                bool worldDetails = false;
                for (auto *edit : window->findChildren<QPlainTextEdit *>())
                    if (edit->accessibleName() == "Selected world information") {
                        worldDetails = edit->toPlainText().contains("Test World")
                            && edit->toPlainText().contains("Test Fortress")
                            && edit->toPlainText().contains("Available saves: 1");
                    }
                Q_ASSERT(worldDetails);
                poll->stop();
                delete attempts;
                puts("offscreen column persistence, world details, Workshop links, options and save menus passed");
                qApp->quit();
            });
            poll->start(50);
        }, Qt::QueuedConnection);
    });
    const int result = launcherMain(argc, argv);
    observer.join();
    return result;
}
