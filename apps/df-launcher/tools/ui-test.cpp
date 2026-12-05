// Include the real app so the harness exercises its actual signal connections.
#define main launcherMain
#include "../main.cpp"
#undef main
#include <QAbstractButton>
#include <QTextBrowser>
#include <QCommonStyle>
#include <thread>
#include <cstdlib>
#undef Q_ASSERT
#define Q_ASSERT(condition) do { if (!(condition)) qFatal("UI check failed: %s", #condition); } while (false)

class PaintRecorder : public QCommonStyle {
public:
    mutable QStyle::State lastState;
    mutable int calls = 0;
    void drawPrimitive(PrimitiveElement, const QStyleOption *option, QPainter *, const QWidget *) const override {
        lastState = option->state;
        ++calls;
    }
    void drawControl(ControlElement, const QStyleOption *option, QPainter *, const QWidget *) const override {
        lastState = option->state;
        ++calls;
    }
    void drawComplexControl(ComplexControl, const QStyleOptionComplex *option, QPainter *, const QWidget *) const override {
        lastState = option->state;
        ++calls;
    }
};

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
                static bool checkedExpansion = false;
                if (tree && tree->topLevelItemCount() && !checkedExpansion) {
                    auto *group = tree->topLevelItem(0);
                    Q_ASSERT(!group->isExpanded());
                    Q_ASSERT(tree->currentItem() == group);
                    checkedExpansion = true;
                    group->setExpanded(true);
                    tree->setCurrentItem(group->child(0));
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
                const auto sliders = window->findChildren<QSlider *>();
                Q_ASSERT(sliders.size() == 5);
                for (auto *slider : sliders) {
                    Q_ASSERT(slider->minimum() == 0 && slider->maximum() == 255);
                    if (slider->accessibleName() == "Master volume") {
                        Q_ASSERT(slider->value() == 128);
                        slider->setValue(200);
                    }
                }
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
                auto *workshop = window->findChild<QPushButton *>("workshopButton");
                Q_ASSERT(workshop);
                int workshopButtons = 0;
                for (auto *button : window->findChildren<QPushButton *>())
                    if (button->text() == "Open in Steam Workshop") ++workshopButtons;
                Q_ASSERT(workshopButtons == 1);
                bool footerOrder = false;
                for (auto *bar : window->findChildren<QHBoxLayout *>())
                    for (auto *box : window->findChildren<QCheckBox *>())
                        if (box->text() == "Steam overlay" && bar->indexOf(workshop) >= 0)
                            footerOrder = bar->indexOf(box) == bar->indexOf(workshop) + 1;
                Q_ASSERT(footerOrder);
                auto *tabs = window->findChild<QTabWidget *>();
                Q_ASSERT(tabs);
                Q_ASSERT(tabs->tabText(0) == "&Existing Worlds");
                Q_ASSERT(tree->topLevelItemCount() == 2);
                auto *generated = tree->topLevelItem(1);
                Q_ASSERT(generated->text(0).contains("New World"));
                Q_ASSERT(generated->text(0).contains("Unplayed"));
                Q_ASSERT(generated->childCount() == 0);
                Q_ASSERT(saveName(generated).isEmpty());
                int workshopLinks = 0;
                for (auto *list : window->findChildren<QListWidget *>()) {
                    const auto name = list->accessibleName();
                    const int tab = name == "Enabled mods for selected save" ? 0
                        : name == "Mods for new worlds" ? 1 : name == "All installed mods" ? 2 : -1;
                    if (tab < 0) continue;
                    tabs->setCurrentIndex(tab);
                    for (int index = 0; index < list->count(); ++index) {
                        if (list->item(index)->data(Qt::UserRole).toString() != "example_mod")
                            continue;
                        list->setCurrentRow(index);
                        Q_ASSERT(workshop->isEnabled());
                        captured.setSource(QUrl("capture://reset/" + QString::number(workshopLinks)));
                        workshop->click();
                        Q_ASSERT(captured.source().toString() == "steam://url/CommunityFilePage/123456789");
                        ++workshopLinks;
                    }
                }
                tabs->setCurrentIndex(0);
                Q_ASSERT(dynamic_cast<PaneStyle *>(qApp->style()));
                for (auto *pane : window->findChildren<QAbstractScrollArea *>())
                    Q_ASSERT(pane->style() == qApp->style());
                Q_ASSERT(tree->focusPolicy() != Qt::NoFocus);
                auto *record = new PaintRecorder;
                PaneStyle focusStyle(record);
                QStyleOptionFrame frame;
                frame.state = QStyle::State_HasFocus | QStyle::State_Selected;
                focusStyle.drawPrimitive(QStyle::PE_FrameLineEdit, &frame, nullptr, nullptr);
                Q_ASSERT(!(record->lastState & QStyle::State_HasFocus));
                Q_ASSERT(record->lastState & QStyle::State_Selected);
                focusStyle.drawControl(QStyle::CE_ShapedFrame, &frame, nullptr, nullptr);
                Q_ASSERT(!(record->lastState & QStyle::State_HasFocus));
                QStyleOptionComboBox combo;
                combo.state = QStyle::State_HasFocus | QStyle::State_Selected;
                focusStyle.drawComplexControl(QStyle::CC_ComboBox, &combo, nullptr, nullptr);
                Q_ASSERT(!(record->lastState & QStyle::State_HasFocus));
                Q_ASSERT(record->lastState & QStyle::State_Selected);
                Q_ASSERT(record->calls == 3);
                focusStyle.drawPrimitive(QStyle::PE_FrameFocusRect, &frame, nullptr, nullptr);
                Q_ASSERT(record->calls == 3);
                QDesktopServices::unsetUrlHandler("steam");
                Q_ASSERT(workshopLinks == 3);
                auto *row = tree->topLevelItem(0)->child(0);
                Q_ASSERT(row->text(5) == "air");
                Q_ASSERT(tree->headerItem()->text(2) == "Date");
                Q_ASSERT(row->text(2) == "Timber 250");
                for (auto *pane : window->findChildren<QAbstractScrollArea *>())
                    Q_ASSERT(pane->frameShape() == QFrame::NoFrame);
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
                            && edit->toPlainText().contains("Available saves: 1")
                            && edit->toPlainText().contains("World folders: region3");
                    }
                Q_ASSERT(worldDetails);
                tree->setCurrentItem(generated);
                bool generatedDetails = false;
                for (auto *edit : window->findChildren<QPlainTextEdit *>())
                    if (edit->accessibleName() == "Selected world information")
                        generatedDetails = edit->toPlainText().contains("World folders: region2")
                            && edit->toPlainText().contains("Available saves: 0")
                            && edit->toPlainText().contains("Start Playing");
                Q_ASSERT(generatedDetails);
                world->setExpanded(false);
                poll->stop();
                delete attempts;
                puts("offscreen shared Workshop footer, focus painting, column persistence and save menus passed");
                if (qEnvironmentVariable("DF_UI_TEST_PASS") == "2") {
                    QFile holdSync(qEnvironmentVariable("DF_UI_TEST_HOME") + "/hold-sync");
                    Q_ASSERT(holdSync.open(QIODevice::WriteOnly));
                    holdSync.close();
                    tree->itemActivated(row, 0);
                    Q_ASSERT(status->text() == "Syncing saves…");
                    bool syncRunning = false;
                    for (auto *process : window->findChildren<QProcess *>())
                        if (process->arguments() == QStringList{"sync"})
                            syncRunning = process->waitForStarted(2000);
                    Q_ASSERT(syncRunning);
                }
                window->close();
            });
            poll->start(50);
        }, Qt::QueuedConnection);
    });
    const int result = launcherMain(argc, argv);
    observer.join();
    return result;
}
