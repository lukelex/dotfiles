// Presentation only. XSecureLock owns grabs; the auth helper owns input.
#include <QGuiApplication>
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
  scene->setProperty("backdrop", QUrl::fromLocalFile(qEnvironmentVariable("QS_LOCK_IMAGE")));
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
        scene->setProperty("message", "");
        // Reveal the still-mapped saver before our child surface is destroyed.
        QTimer::singleShot(140, &view, [&] {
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
    parent->show();
    if (write(STDOUT_FILENO, "R", 1) != 1) return 1;
  }
  app.exec();
  return 1;
}
