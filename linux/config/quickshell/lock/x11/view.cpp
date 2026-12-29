// Presentation only. XSecureLock owns grabs; the auth helper owns input.
#include <QGuiApplication>
#include <QDateTime>
#include <QDir>
#include <QFileSystemWatcher>
#include <QJsonDocument>
#include <QJsonObject>
#include <QProcess>
#include <QQmlProperty>
#include <QQuickItem>
#include <QQuickView>
#include <QSocketNotifier>
#include <QScreen>
#include <QTimer>
#include <unistd.h>
#include <X11/Xlib.h>

int main(int argc, char **argv) {
  QGuiApplication app(argc, argv);
  const auto id = qgetenv("XSCREENSAVER_WINDOW").toULongLong(nullptr, 0);
  if (!id || app.platformName() != "xcb") return 1;
  std::unique_ptr<QWindow> parent(QWindow::fromWinId(id));
  if (!parent) return 1;
  QQuickView view;
  view.setParent(parent.get());
  const bool prompt = app.arguments().contains("--prompt");
  auto resize = [&] {
    QRect area(QPoint(0, 0), parent->size());
    if (prompt && app.primaryScreen()) {
      auto visible = area.intersected(app.primaryScreen()->geometry());
      if (!visible.isEmpty()) area = visible;
    }
    view.setGeometry(area);
  };
  QObject::connect(&app, &QGuiApplication::primaryScreenChanged, resize);
  QObject::connect(parent.get(), &QWindow::widthChanged, resize);
  QObject::connect(parent.get(), &QWindow::heightChanged, resize);
  resize();
  view.setResizeMode(QQuickView::SizeRootObjectToView);
  view.setInitialProperties({{"promptHost", prompt}});
  view.setSource(QUrl("qrc:/lock/LockScreen.qml"));
  auto scene = view.rootObject();
  if (!scene) return 1;
  // Desktop publication replaces the inode. Re-arm after every rename and
  // watch the directory only while the file is absent.
  const auto source = QDir::home().filePath("wallpaper.png");
  QFileSystemWatcher changes;
  QTimer refresh;
  refresh.setSingleShot(true);
  QProcess worker;
  worker.setProcessChannelMode(QProcess::ForwardedErrorChannel);
  QString revision;
  bool follow = true;
  bool dirty = false;
  auto changed = [&] {
    if (follow && (changes.directories().isEmpty() || QFile::exists(source))) {
      dirty = true;
      refresh.start(100);
    }
  };
  QObject::connect(&changes, &QFileSystemWatcher::fileChanged, changed);
  QObject::connect(&changes, &QFileSystemWatcher::directoryChanged, changed);
  QObject::connect(&refresh, &QTimer::timeout, [&] {
    if (worker.state() != QProcess::NotRunning) {
      dirty = true;
      return;
    }
    dirty = false;
    if (follow && changes.files().isEmpty()) {
      if (changes.addPath(source)) {
        if (!changes.directories().isEmpty()) changes.removePaths(changes.directories());
      } else if (changes.directories().isEmpty()) changes.addPath(QDir::homePath());
    }
    worker.start("/usr/bin/timeout", {"-k", "1", "8", app.applicationDirPath() + "/qs-wallpaper", "lock-frame"});
  });
  QObject::connect(&worker, &QProcess::finished, [&](int code, QProcess::ExitStatus exit) {
    auto frame = QJsonDocument::fromJson(worker.readAllStandardOutput()).object();
    if (dirty) {
      refresh.start(100);
      return;
    }
    if (code || exit != QProcess::NormalExit || frame["key"].toString().isEmpty()) return;
    follow = frame["options"].toObject()["followWallpaper"].toBool(true);
    if (revision != frame["key"].toString()) {
      revision = frame["key"].toString();
      auto data = frame.toVariantMap();
      for (auto name : {"sharp", "blur"}) {
        auto url = QUrl::fromLocalFile(data.value(name).toString());
        url.setQuery("v=" + revision);
        data[name] = url;
      }
      scene->setProperty("wallpaper", data);
    }
    const auto next = frame["next"].toInteger();
    if (next > 0) refresh.start(int(qBound(250LL, next * 1000 - QDateTime::currentMSecsSinceEpoch(), 60000LL)));
  });
  refresh.start(0);
  QTimer fallback;
  fallback.setSingleShot(true);
  QSocketNotifier status(STDIN_FILENO, QSocketNotifier::Read);
  status.setEnabled(prompt);
  QObject::connect(&status, &QSocketNotifier::activated, [&] {
    unsigned char state;
    if (read(STDIN_FILENO, &state, 1) != 1) return app.quit();
    // Scanner updates must not clear a partially entered password.
    switch (state) {
      case 'F': scene->setProperty("fingerprint", "ready"); return;
      case 'N': scene->setProperty("fingerprint", "retry"); return;
      case 'D': scene->setProperty("fingerprint", ""); return;
      case 'M': scene->setProperty("fingerprint", "matched"); return;
    }
    if (state >= 0x80 && state <= 0x90) {
      QMetaObject::invokeMethod(scene, "showCount", Q_ARG(int, state - 0x80));
      return;
    }
    scene->setProperty("dotCount", 0);
    switch (state) {
      case 'P': scene->setProperty("message", "Password"); break;
      case 'H':
        fallback.stop();
        scene->setProperty("message", "");
        // Reveal the still-mapped saver before our child surface is destroyed.
        QTimer::singleShot(480, &view, [&] {
          // This is a foreign window. Unmap the XID on Qt's own connection
          // and wait for the server before acknowledging teardown.
          auto display = app.nativeInterface<QNativeInterface::QX11Application>()->display();
          XUnmapWindow(display, id);
          XSync(display, False);
          if (write(STDOUT_FILENO, "H", 1) != 1) app.quit();
        });
        break;
      case 'V':
        scene->setProperty("fingerprint", "");
        scene->setProperty("message", "Verifying…");
        break;
      case 'E': scene->setProperty("message", "Authentication failed"); break;
      case 'U': scene->setProperty("unlocking", true); break;
      default: app.quit();
    }
  });
  view.show();
  if (prompt) {
    // Leave the saver visible during decoding. A missing or broken image
    // must never prevent showing the password prompt.
    QQmlProperty(scene, "wallpaperReady").connectNotifySignal(parent.get(), SLOT(show()));
    QObject::connect(&fallback, &QTimer::timeout, parent.get(), &QWindow::show);
    fallback.start(350);
    if (write(STDOUT_FILENO, "R", 1) != 1) return 1;
  }
  app.exec();
  return 1;
}
