// Presentation only. XSecureLock owns grabs; the auth helper owns input.
#include <QGuiApplication>
#include <QCursor>
#include <QPointer>
#include <malloc.h>
#include "status-feed.h"
#include <QDateTime>
#include <QDBusConnection>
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
#include <QStandardPaths>
#include <QTimer>
#include <unistd.h>
#include <X11/Xlib.h>
#include <X11/XKBlib.h>
#include <X11/extensions/sync.h>
#include <sys/prctl.h>
#include <signal.h>

int main(int argc, char **argv) {
  // Release large temporary decode buffers when the incoming frame settles.
  mallopt(M_MMAP_THRESHOLD, 512 * 1024);
  QGuiApplication app(argc, argv);
  const auto id = qgetenv("XSCREENSAVER_WINDOW").toULongLong(nullptr, 0);
  if (!id || app.platformName() != "xcb") return 1;
  std::unique_ptr<QWindow> parent(QWindow::fromWinId(id));
  if (!parent) return 1;
  QQuickView view;
  view.setParent(parent.get());
  const bool prompt = app.arguments().contains("--prompt");
  // Pin the prompt to the output under the pointer when authentication
  // starts. Moving the mouse mid-password must not move the prompt.
  QPointer<QScreen> active = app.screenAt(QCursor::pos());
  QString connector;
  QTimer refresh;
  bool dirty = false;
  auto resize = [&] {
    QRect area(QPoint(0, 0), parent->size());
    if (prompt && app.primaryScreen()) {
      if (!app.screens().contains(active.data())) active = app.primaryScreen();
      auto visible = area.intersected(active->geometry());
      if (!visible.isEmpty()) area = visible;
    }
    view.setGeometry(area);
    auto output = prompt ? active.data() : app.screenAt(parent->mapToGlobal(area.center()));
    if (view.rootObject())
      view.rootObject()->setProperty("outputName", output ? output->name() : QString());
    if (output && output->name() != connector) {
      connector = output->name();
      dirty = true;
      refresh.start(100);
    }
    if (!prompt && view.rootObject()) {
      auto target = app.screens().contains(active.data()) ? active.data() : app.primaryScreen();
      view.rootObject()->setProperty("secondary", output && target && output != target);
    }
  };
  // Rearranging outputs can move the primary without changing either the
  // primary screen identity or the dimensions of the X11 root window.
  auto trackScreen = [&](QScreen *screen) {
    QObject::connect(screen, &QScreen::geometryChanged, &view, resize);
  };
  for (auto *screen : app.screens()) trackScreen(screen);
  QObject::connect(&app, &QGuiApplication::screenAdded, &view, [&](QScreen *screen) {
    trackScreen(screen);
    resize();
  });
  QObject::connect(&app, &QGuiApplication::screenRemoved, &view, resize);
  QObject::connect(&app, &QGuiApplication::primaryScreenChanged, &view, resize);
  QObject::connect(parent.get(), &QWindow::widthChanged, resize);
  QObject::connect(parent.get(), &QWindow::heightChanged, resize);
  QObject::connect(parent.get(), &QWindow::xChanged, resize);
  QObject::connect(parent.get(), &QWindow::yChanged, resize);
  resize();
  view.setResizeMode(QQuickView::SizeRootObjectToView);
  // Seed visibility before the first frame so disabled labels don't flash
  // while the asynchronous wallpaper and status probes are still running.
  QFile preferences(qEnvironmentVariable("DOTFILES_PREFERENCES",
    QDir::home().filePath("dotfiles/linux/config/system-settings/preferences.json")));
  QVariantMap initial;
  QJsonObject options;
  int osdDuration = 1500;
  if (preferences.open(QIODevice::ReadOnly)) {
    const auto prefs = QJsonDocument::fromJson(preferences.read(1024 * 1024)).object();
    options = prefs.value("lockScreen").toObject();
    const auto target = options.value("promptOutput").toString("focused");
    if (target == "primary") active = app.primaryScreen();
    else if (target != "focused") {
      for (auto screen : app.screens())
        if (screen->name() == target) active = screen;
    }
    osdDuration = qBound(500, prefs["display"].toObject()["osdDurationMs"].toInt(1500), 10000);
    for (auto key : {"showClock", "showDate", "showInstructions", "showFingerprintHint"})
      initial.insert(key, options.value(key).toBool(true));
    for (auto key : {"clockSize", "clockPosition", "statusPosition"})
      initial.insert(key, options.value(key).toVariant());
    preferences.close();
  }
  view.setInitialProperties({{"promptHost", prompt}, {"widgets", initial},
    {"oledProtection", options.value("oledProtection").toBool(false)},
    {"highContrast", options.value("highContrast").toBool(false)},
    {"largePrompt", options.value("largePrompt").toBool(false)},
    {"lockEpoch", qEnvironmentVariable("QS_LOCK_EPOCH").toDouble()},
    {"personalDetails", options.value("personalDetails").toString("built-in only")},
    {"iconDirectory", QUrl("qrc:/lucide/svg/")},
    {"motion", options.value("motion").toString("normal")}});
  view.setSource(QUrl("qrc:/lock/LockScreen.qml"));
  auto scene = view.rootObject();
  if (!scene) return 1;
  resize();
  // Watch the directory across atomic replacements. Preserve the original
  // expiry when the prompt replaces the saver.
  QFileSystemWatcher levels;
  const auto runtime = qEnvironmentVariable("XDG_RUNTIME_DIR");
  const auto epoch = qEnvironmentVariable("QS_LOCK_EPOCH");
  const auto directory = runtime + "/qs-lock-osd";
  auto showLevel = [&] {
    QFile file(directory + "/current");
    if (!file.open(QIODevice::ReadOnly)) return;
    const auto reading = QJsonDocument::fromJson(file.read(512)).object();
    const auto age = file.fileTime(QFileDevice::FileModificationTime).msecsTo(QDateTime::currentDateTime());
    if (reading["epoch"].toString() != epoch || age < 0 || age >= osdDuration) return;
    QMetaObject::invokeMethod(scene, "showLevel", Q_ARG(QString, reading["kind"].toString()),
      Q_ARG(int, reading["level"].toInt(-1)), Q_ARG(bool, reading["muted"].toBool()),
      Q_ARG(int, int(osdDuration - age)));
  };
  if (!epoch.isEmpty() && QDir::isAbsolutePath(runtime) && QDir().mkpath(directory)) {
    QObject::connect(&levels, &QFileSystemWatcher::directoryChanged, &view, showLevel);
    levels.addPath(directory);
    showLevel();
  }
  // Observe server idle transitions even during XSecureLock's grabs. No
  // input events, periodic queries or changes to the server's sleep timer.
  const bool caps = options["showCapsLock"].toBool(true);
  const bool layout = options["showLayout"].toBool(true);
  std::unique_ptr<Display, decltype(&XCloseDisplay)> keyboard(
    XOpenDisplay(nullptr), XCloseDisplay);
  auto *d = keyboard.get();
  QTimer grace;
  grace.setSingleShot(true);
  grace.setInterval(15000);
  auto wake = [&] {
    scene->setProperty("quiet", false);
    grace.start();
  };
  int syncBase = -1, syncError, syncMajor, syncMinor;
  XSyncAlarm dim = None, resume = None;
  if (d && XSyncQueryExtension(d, &syncBase, &syncError)
        && XSyncInitialize(d, &syncMajor, &syncMinor)) {
    int count = 0;
    auto counters = XSyncListSystemCounters(d, &count);
    for (int i = 0; i < count; ++i) {
      if (qstrcmp(counters[i].name, "IDLETIME")) continue;
      const auto counter = counters[i].counter;
      XSyncAlarmAttributes attrs{};
      attrs.trigger.counter = counter;
      attrs.trigger.value_type = XSyncAbsolute;
      XSyncIntToValue(&attrs.trigger.wait_value, grace.interval());
      attrs.events = True;
      const auto mask = XSyncCACounter | XSyncCAValueType | XSyncCAValue |
                        XSyncCATestType | XSyncCADelta | XSyncCAEvents;
      attrs.trigger.test_type = XSyncPositiveTransition;
      dim = XSyncCreateAlarm(d, mask, &attrs);
      attrs.trigger.test_type = XSyncNegativeTransition;
      resume = XSyncCreateAlarm(d, mask, &attrs);
      XFlush(d);
      // An automatic lock may start with the counter already past the limit.
      QObject::connect(&grace, &QTimer::timeout, [=] {
        XSyncValue idle;
        if (XSyncQueryCounter(d, counter, &idle))
          scene->setProperty("quiet", bool(XSyncValueGreaterOrEqual(idle, attrs.trigger.wait_value)));
      });
      grace.start();
      break;
    }
    if (counters) XSyncFreeSystemCounterList(counters);
  }
  auto refreshKeyboard = [=] {
    XkbStateRec state{};
    if (XkbGetState(d, XkbUseCoreKbd, &state) != Success) return;
    scene->setProperty("capsLock", bool(caps && (state.locked_mods & LockMask)));
    if (!layout) return;
    QString name;
    if (auto *kb = XkbAllocKeyboard()) {
      kb->dpy = d;
      kb->device_spec = XkbUseCoreKbd;
      if (XkbGetNames(d, XkbGroupNamesMask, kb) == Success && kb->names
          && state.group < XkbNumKbdGroups && kb->names->groups[state.group]) {
        auto *label = XGetAtomName(d, kb->names->groups[state.group]);
        name = QString::fromUtf8(label);
        XFree(label);
      }
      XkbFreeKeyboard(kb, XkbAllComponentsMask, True);
    }
    scene->setProperty("keyboardLayout", name);
  };
  int opcode, base, error, major = XkbMajorVersion, minor = XkbMinorVersion;
  const bool xkb = d && (caps || layout) && XkbQueryExtension(d, &opcode, &base, &error, &major, &minor);
  if (xkb) {
    const unsigned mask = XkbNamesNotifyMask | XkbNewKeyboardNotifyMask;
    XkbSelectEvents(d, XkbUseCoreKbd, mask, mask);
    XkbSelectEventDetails(d, XkbUseCoreKbd, XkbStateNotify, XkbAllStateComponentsMask,
                          XkbModifierLockMask | XkbGroupStateMask);
    refreshKeyboard();
  }
  if (xkb || dim) {
    auto *events = new QSocketNotifier(ConnectionNumber(d), QSocketNotifier::Read, scene);
    QObject::connect(events, &QSocketNotifier::activated, [=, &grace] {
      while (XPending(d)) {
        XEvent event;
        XNextEvent(d, &event);
        if (dim && event.type == syncBase + XSyncAlarmNotify) {
          const auto alarm = reinterpret_cast<XSyncAlarmNotifyEvent *>(&event)->alarm;
          if (alarm == resume) scene->setProperty("quiet", false);
          if (alarm == dim && !grace.isActive()) scene->setProperty("quiet", true);
        }
      }
      if (xkb) refreshKeyboard();
    });
  }
  const auto backend = app.applicationDirPath() + "/qs-backend";
  StatusFeed feed(scene);
  QProcess webcam, audioEvents, microphone;
  QTimer sample;
  sample.setSingleShot(true);
  sample.setInterval(100);
  // The authentication renderer can be killed without normal Qt teardown.
  for (auto *process : {&webcam, &audioEvents, &microphone})
    process->setChildProcessModifier([] { prctl(PR_SET_PDEATHSIG, SIGKILL); });
  if (options["showCamera"].toBool(true)) {
    QObject::connect(&webcam, &QProcess::readyReadStandardOutput, [&] {
      while (webcam.canReadLine())
        feed.publish("cameraActive", webcam.readLine().trimmed() == "true");
    });
    QObject::connect(&webcam, &QProcess::finished, [&] { feed.publish("cameraActive", false); });
    webcam.setProgram(backend);
    webcam.setArguments({"session-lock", "camera-activity"});
  }
  QTimer update;
  const bool showMic = options["showMicrophone"].toBool(true);
  const bool showAudio = options["showAudio"].toBool(true);
  if (showMic || showAudio) {
    auto env = QProcessEnvironment::systemEnvironment();
    env.insert("LC_ALL", "C");
    audioEvents.setProcessEnvironment(env);
    QObject::connect(&audioEvents, &QProcess::readyReadStandardOutput, [&] {
      while (audioEvents.canReadLine()) {
        const auto line = audioEvents.readLine();
        if (showMic && line.contains(" on source")) sample.start();
        if (showAudio && line.contains(" on sink #")) update.start();
      }
    });
    QObject::connect(&sample, &QTimer::timeout, [&] {
      if (microphone.state() != QProcess::NotRunning) return sample.start();
      microphone.start(backend, {"session-lock", "microphone-active"});
    });
    QObject::connect(&microphone, &QProcess::finished, [&](int code, QProcess::ExitStatus exit) {
      const auto result = microphone.readAllStandardOutput().trimmed();
      feed.publish("microphoneActive", !code && exit == QProcess::NormalExit && result == "true");
    });
    QObject::connect(&audioEvents, &QProcess::finished, [&] {
      feed.publish("microphoneActive", false);
    });
    audioEvents.setProgram("/usr/bin/pactl");
    audioEvents.setArguments({"subscribe"});
  }
  // Refresh mixed desktop sources on the existing minute tick. No separate
  // idle timer; coalesce notification bursts and never block input on IPC.
  QProcess widgets;
  update.setSingleShot(true);
  update.setInterval(200);
  QFileSystemWatcher alerts;
  QTimer alertUpdate;
  alertUpdate.setSingleShot(true);
  alertUpdate.setInterval(200);
  const bool watchAlerts = options["showDnd"].toBool(true) || options["showNotificationCount"].toBool(true)
    || options["showNotificationPreviews"].toBool(false);
  const auto state = qEnvironmentVariable("XDG_STATE_HOME", QDir::home().filePath(".local/state"));
  const auto history = state + "/dotfiles/notifications.conf";
  QObject::connect(&alerts, &QFileSystemWatcher::fileChanged, [&] { alertUpdate.start(); });
  bool partial = false;
  auto collect = [&](bool alertsOnly) {
    if (widgets.state() != QProcess::NotRunning) {
      (alertsOnly ? alertUpdate : update).start();
      return;
    }
    if (watchAlerts && alerts.files().isEmpty()) alerts.addPath(history);
    partial = alertsOnly;
    widgets.start("/usr/bin/timeout", {"-k", "1", "5", backend, "session-lock",
                                       partial ? "alerts" : "widgets"});
  };
  QObject::connect(&alertUpdate, &QTimer::timeout, [&] { collect(true); });
  QObject::connect(&update, &QTimer::timeout, [&] {
    // Recover after a session audio restart without a tight respawn loop.
    if (!audioEvents.program().isEmpty() && audioEvents.state() == QProcess::NotRunning) {
      audioEvents.start();
      if (showMic) sample.start();
    }
    if (!webcam.program().isEmpty() && webcam.state() == QProcess::NotRunning) webcam.start();
    alertUpdate.stop();
    collect(false);
  });
  auto snapshot = QJsonObject::fromVariantMap(initial);
  QObject::connect(&widgets, &QProcess::finished, [&](int code, QProcess::ExitStatus exit) {
    auto data = QJsonDocument::fromJson(widgets.readAllStandardOutput()).object();
    if (code || exit != QProcess::NormalExit) data = QJsonObject::fromVariantMap(initial);
    if (partial) {
      for (auto key : {"notifications", "previews", "dnd"}) snapshot.insert(key, data.value(key));
    } else {
      if (data.contains("art")) {
        auto url = QUrl::fromLocalFile(data["art"].toString());
        url.setQuery("v=" + data.take("artRevision").toString());
        data["art"] = url.toString();
      }
      snapshot = data;
    }
    feed.publish("widgets", snapshot.toVariantMap());
  });
  feed.start([&] {
    if (options["showMedia"].toBool(true))
      QDBusConnection::sessionBus().connect("", "/org/mpris/MediaPlayer2",
        "org.freedesktop.DBus.Properties", "PropertiesChanged", &update, SLOT(start()));
    QQmlProperty(scene, "now").connectNotifySignal(&update, SLOT(start()));
    update.start();
  });
  // Desktop publication replaces the inode. Re-arm after every rename and
  // watch the directory only while the file is absent.
  const auto source = QDir::home().filePath("wallpaper.png");
  QFileSystemWatcher changes;
  const auto layouts = QStandardPaths::writableLocation(QStandardPaths::GenericDataLocation)
    + "/wallpaper-displays";
  QFileSystemWatcher layoutChanges;
  refresh.setSingleShot(true);
  QProcess worker;
  worker.setProcessChannelMode(QProcess::ForwardedErrorChannel);
  QString revision;
  bool follow = true;
  auto changed = [&] {
    if (follow && (changes.directories().isEmpty() || QFile::exists(source))) {
      dirty = true;
      refresh.start(100);
    }
  };
  // The shared feed already refreshes widgets when the clock changes.
  QTimer resumed;
  resumed.setSingleShot(true);
  QObject::connect(scene, SIGNAL(resumed()), &resumed, SLOT(start()));
  QObject::connect(&resumed, &QTimer::timeout, [&] {
    wake();
    changed();
  });
  QDBusConnection::systemBus().connect("org.freedesktop.login1", "/org/freedesktop/login1",
    "org.freedesktop.login1.Manager", "PrepareForSleep", scene, SLOT(prepareForSleep(bool)));
  QObject::connect(&changes, &QFileSystemWatcher::fileChanged, changed);
  QObject::connect(&changes, &QFileSystemWatcher::directoryChanged, changed);
  QObject::connect(&layoutChanges, &QFileSystemWatcher::directoryChanged, changed);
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
    if (follow && layoutChanges.directories().isEmpty() && QDir(layouts).exists())
      layoutChanges.addPath(layouts);
    worker.start("/usr/bin/timeout", {"-k", "1", "8", app.applicationDirPath() + "/qs-wallpaper", "lock-frame", connector});
  });
  QObject::connect(&worker, &QProcess::finished, [&](int code, QProcess::ExitStatus exit) {
    auto frame = QJsonDocument::fromJson(worker.readAllStandardOutput()).object();
    if (dirty) {
      refresh.start(100);
      return;
    }
    if (code || exit != QProcess::NormalExit || frame["key"].toString().isEmpty()) return;
    follow = frame["options"].toObject()["followWallpaper"].toBool(true);
    const auto variant = frame.take("outputs").toObject().value(connector).toObject();
    const auto selected = variant.isEmpty() ? frame : variant;
    if (revision != selected["key"].toString()) {
      revision = selected["key"].toString();
      auto data = selected.toVariantMap();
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
      case 'N': wake(); scene->setProperty("fingerprint", "retry"); return;
      case 'D': scene->setProperty("fingerprint", ""); return;
      case 'R': scene->setProperty("fingerprint", "recovering"); return;
      case 'Z': scene->setProperty("fingerprint", "unavailable"); return;
      case 'K': scene->setProperty("fingerprint", "password"); return;
      case 'M': wake(); scene->setProperty("fingerprint", "matched"); return;
    }
    if (state >= 0x80 && state <= 0x90) {
      QMetaObject::invokeMethod(scene, "showCount", Q_ARG(int, state - 0x80));
      return;
    }
    scene->setProperty("dotCount", 0);
    if (state == 'I' || state == 'H' || state == 'E' || state == 'Y' || state == 'X')
      scene->setProperty("powerAction", "");
    scene->setProperty("rejected", state == 'E');
    switch (state) {
      case 'S':
      case 'B':
        wake();
        scene->setProperty("powerAction", state == 'S' ? "poweroff" : "reboot");
        scene->setProperty("message", "Enter to confirm · Esc to cancel");
        break;
      case 'Y': scene->setProperty("message", "Power request sent"); break;
      case 'X': scene->setProperty("message", "Power request failed"); break;
      case 'P': scene->setProperty("message", "Password"); break;
      case 'I': scene->setProperty("message", ""); break;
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
  }
  if (!prompt || write(STDOUT_FILENO, "R", 1) == 1) app.exec();
  // QProcess can emit finished during destruction, after its callback's
  // captured frame or widget state has already gone out of scope.
  for (auto *child : {&worker, &widgets, &webcam, &audioEvents, &microphone})
    child->disconnect();
  return 1;
}
