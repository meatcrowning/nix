#define SAVES_CLASSIC_TEST
#include "main.cpp"

static void check(bool ok, const char *message) { if (!ok) qFatal("%s", message); }
struct SavesClassicPopupHarness {
    static void events() {
        for (int i = 0; i < 50; ++i) {
            QCoreApplication::processEvents();
            QCoreApplication::sendPostedEvents(nullptr, QEvent::DeferredDelete);
            QThread::msleep(10);
        }
    }
    static void run(const QString &root) {
        Gallery g(root);
        g.show();
        events();
        QJsonObject post{{"uid", "twitter:test"}, {"author", "tester"}, {"source", "twitter"},
                         {"text", "A short text-only post."}, {"media", QJsonArray{}},
                         {"extra", QJsonObject{{"quote", QJsonObject{{"author", "quoted"}, {"text", "Quoted text."}}}}}};
        g.openViewer(post, 0);
        events();
        check(g.stage->isHidden(), "text post must not reserve a media stage");
        check(g.details->toPlainText().contains("A short text-only post."), "text body missing");
        check(g.details->toPlainText().contains("Quoted text."), "quote missing");
        check(!g.textClose->isHidden() && g.sideCopy->isHidden() && g.sideReveal->isHidden(), "text actions incorrect");
        check(g.overlay->target().width() <= 760 && g.overlay->target().height() < 650, "short text card too large");
        post["text"] = QString("A longer paragraph to scroll through.\n").repeated(300);
        g.openViewer(post, 0);
        events();
        check(g.details->verticalScrollBar()->maximum() > 0, "long text must scroll");
        QImage image(80, 60, QImage::Format_RGB32);
        image.fill(Qt::red);
        const auto path = root + "/data/test.png";
        check(image.save(path), "fixture image save failed");
        post["media"] = QJsonArray{"test.png"};
        post["_dir"] = root + "/data";
        g.openViewer(post, 0);
        events();
        check(!g.stage->isHidden() && g.textClose->isHidden(), "media stage not restored");
        check(g.viewerPanel->width() == 360 && g.sideCopy->isHidden(), "media sidebar not restored");
        auto menu = [&](const QString &label, bool enabled) {
            QTimer::singleShot(0, [&] {
                auto m = qobject_cast<QMenu *>(QApplication::activePopupWidget());
                check(m && m->actions().size() >= 5, "media menu missing");
                check(m->actions().first()->text() == label, "wrong media copy label");
                check(m->actions().first()->isEnabled() == enabled, "copy availability incorrect");
                m->close();
            });
            g.popupMediaMenu(QPoint(10, 10));
        };
        menu("Copy Image", true);
        g.viewed["media"] = QJsonArray{"missing.mp4"};
        menu("Copy Video", false);
        QFile file(root + "/data/video.mp4");
        check(file.open(QIODevice::WriteOnly), "fixture video save failed");
        file.write("fixture"); file.close();
        g.viewed["media"] = QJsonArray{"video.mp4"};
        menu("Copy Video", true);
        // A stub records arguments; no test may claim the real clipboard.
        g.copyToClipboard(path, true);
        events();
        QFile copied(root + "/copied.json");
        check(copied.open(QIODevice::ReadOnly), "clipboard helper not invoked");
        auto args = QJsonDocument::fromJson(copied.readAll()).array(); copied.close();
        check(args == QJsonArray{"--image", path}, "image copy must offer pixels and file");
        g.copyToClipboard(root + "/data/video.mp4", false);
        events();
        check(copied.open(QIODevice::ReadOnly), "video helper not invoked");
        args = QJsonDocument::fromJson(copied.readAll()).array(); copied.close();
        check(args == QJsonArray{root + "/data/video.mp4"}, "video copy must offer original file");
        post["media"] = QJsonArray{"test.png", "test.png", "test.png"};
        post["text"] = "Hello @example.account and https://example.com/";
        g.openViewer(post, 0);
        events();
        check(g.details->toHtml().contains("saves-account:/example.account"), "account mention link missing");
        check(bool(g.sideName->clicked) && bool(g.sideHandle->clicked), "author link missing");
        check(g.sideAuthor->isHidden() && g.sidePlay->isHidden() && g.sideCopy->isHidden(), "extra popup buttons visible");
        check(g.stepViewer(-1) && g.viewedFrame == 2, "previous must wrap");
        events();
        check(g.stepViewer(1) && g.viewedFrame == 0, "next must wrap");
        events();
        check(g.viewPrevious->isVisible() && g.viewNext->isVisible(), "both carousel arrows required at ends");
        g.closeViewer();
        events();
        g.close();
        GalleryView view(root);
        view.resize(1600, 1200);
        view.show();
        events();
        QJsonArray clips;
        for (int i = 0; i < 6; ++i)
            clips.append(QJsonObject{{"uid", QString("preview:%1").arg(i)},
                                     {"media", QJsonArray{"preview.mp4"}}, {"preview", "missing-short-preview.mp4"},
                                     {"thumb", "test.png"}, {"thumb_w", 80}, {"thumb_h", 60}});
        view.append(clips);
        view.setAnimating(true);
        events();
        auto players = view.findChildren<QMediaPlayer *>();
        check(players.size() == 6, "every visible clip must autoplay, including clips after the fourth");
        for (auto player : players) {
            check(player->audioOutput() && player->audioOutput()->volume() == 0, "gallery previews must remain muted");
            check(player->loops() == QMediaPlayer::Infinite && player->source().fileName() == "preview.mp4", "previews must loop the full source video");
            check(player->videoSink() && player->videoSink()->videoFrame().isValid(), "preview must decode frames");
        }
        view.hoverVolume = [](double) { return 0.7; };
        view.hovered = 0;
        view.setHoverAllowed(true);
        view.updateHover();
        check(view.previews.size() == 6, "hover must retain previews");
        check(!view.hoverPlayer, "hover must not replace the preview player");
        check(view.previews.value("preview:0").player->audioOutput()->volume() > 0.69, "hover must unmute current preview");
        view.setHoverAllowed(false);
        check(view.previews.value("preview:0").player->audioOutput()->volume() == 0, "hover exit must mute preview");
        view.setAnimating(false);
        events();
        check(view.findChildren<QMediaPlayer *>().isEmpty(), "disabling motion must release previews");
        view.close();
    }
};
int main(int argc, char **argv) {
    QApplication app(argc, argv);
    check(QGuiApplication::platformName() == "offscreen", "offscreen isolation required");
    QCoreApplication::setOrganizationName("saves-popup-test");
    QCoreApplication::setApplicationName("saves-popup-test");
    SavesClassicPopupHarness::run(qEnvironmentVariable("SAVES_TEST_ROOT"));
}
