// Qt owns the focused Wayland connection. Observe its seat's modifier state;
// a separate process wouldn't receive updates while the password field has focus.
#include <QGuiApplication>
#include <QQmlExtensionPlugin>
#include <QtQml/qqml.h>
#include <QFile>
#include <wayland-client.h>
#include <xkbcommon/xkbcommon.h>
#include <unistd.h>

class KeyboardState : public QObject {
  Q_OBJECT
  Q_PROPERTY(bool capsLock MEMBER capsLock NOTIFY changed)
  Q_PROPERTY(QString layout MEMBER layout NOTIFY changed)
  wl_keyboard *keyboard = nullptr;
  xkb_state *state = nullptr;
  bool capsLock = false;
  QString layout;

  void update() {
    capsLock = state && xkb_state_led_name_is_active(state, XKB_LED_NAME_CAPS) > 0;
    layout.clear();
    if (state) {
      auto group = xkb_state_serialize_layout(state, XKB_STATE_LAYOUT_EFFECTIVE);
      layout = QString::fromUtf8(xkb_keymap_layout_get_name(xkb_state_get_keymap(state), group));
    }
    emit changed();
  }

  static void keymap(void *data, wl_keyboard *, uint32_t format, int fd, uint32_t size) {
    auto self = static_cast<KeyboardState *>(data);
    QFile file;
    if (!file.open(fd, QIODevice::ReadOnly, QFileDevice::AutoCloseHandle)) {
      close(fd);
      return;
    }
    xkb_state_unref(self->state);
    self->state = nullptr;
    if (format == WL_KEYBOARD_KEYMAP_FORMAT_XKB_V1 && size && size <= 4 * 1024 * 1024) {
      auto bytes = file.read(size);
      auto context = xkb_context_new(XKB_CONTEXT_NO_FLAGS);
      if (context) {
        auto map = xkb_keymap_new_from_string(context, bytes.constData(),
          XKB_KEYMAP_FORMAT_TEXT_V1, XKB_KEYMAP_COMPILE_NO_FLAGS);
        if (map) self->state = xkb_state_new(map);
        xkb_keymap_unref(map);
        xkb_context_unref(context);
      }
    }
    self->update();
  }
  static void modifiers(void *data, wl_keyboard *, uint32_t, uint32_t depressed,
                        uint32_t latched, uint32_t locked, uint32_t group) {
    auto self = static_cast<KeyboardState *>(data);
    if (!self->state) return;
    xkb_state_update_mask(self->state, depressed, latched, locked, 0, 0, group);
    self->update();
  }
public:
  KeyboardState() {
    auto wayland = qGuiApp->nativeInterface<QNativeInterface::QWaylandApplication>();
    if (!wayland || !wayland->seat() || !wayland->keyboard()) return;
    static const wl_keyboard_listener listener = {
      keymap,
      [](void *, wl_keyboard *, uint32_t, wl_surface *, wl_array *) {},
      [](void *, wl_keyboard *, uint32_t, wl_surface *) {},
      [](void *, wl_keyboard *, uint32_t, uint32_t, uint32_t, uint32_t) {},
      modifiers,
      [](void *, wl_keyboard *, int32_t, int32_t) {}
    };
    keyboard = wl_seat_get_keyboard(wayland->seat());
    wl_keyboard_add_listener(keyboard, &listener, this);
  }
  ~KeyboardState() override {
    if (keyboard) {
      if (wl_keyboard_get_version(keyboard) >= WL_KEYBOARD_RELEASE_SINCE_VERSION)
        wl_keyboard_release(keyboard);
      else wl_keyboard_destroy(keyboard);
    }
    xkb_state_unref(state);
  }
signals:
  void changed();
};

class KeyboardPlugin : public QQmlExtensionPlugin {
  Q_OBJECT
  Q_PLUGIN_METADATA(IID QQmlExtensionInterface_iid)
public:
  void registerTypes(const char *uri) override {
    qmlRegisterType<KeyboardState>(uri, 1, 0, "KeyboardState");
  }
};

#include "keyboard.moc"
