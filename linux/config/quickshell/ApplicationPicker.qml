pragma ComponentBehavior: Bound

import QtCore
import QtQuick
import Quickshell
import "plugins"
import "ApplicationSearch.js" as Search
import "DesignTokens.js" as Design

ApplicationPickerView {
  id: popup
  required property var host
  property var panel: null
  readonly property int screenHeight: panel?.screen?.height ?? 768
  readonly property int preferredWidth: Math.max(1, Math.min(implicitWidth, (panel?.width ?? 544) - 2 * Design.panel.gap))
  readonly property int preferredHeight: Math.max(1, Math.min(implicitHeight, screenHeight - (panel?.height ?? 0) - 2 * Design.panel.gap))
  width: host.width
  height: host.height
  reducedMotion: controller.notificationService?.reduceMotion ?? true
  opacity: 0
  y: -3 * (1 - opacity)
  iconPath: icon => icon.startsWith("/") ? "file://" + icon : Quickshell.iconPath(icon, true)

  registry: PickerRegistry {
    Calculator { onCopyRequested: text => Quickshell.clipboardText = text }
  }

  Settings {
    id: store
    location: "file://" + (Quickshell.env("XDG_STATE_HOME") || Quickshell.env("HOME") + "/.local/state")
      + "/dotfiles/application-picker.conf"
    property string history: "[]"
  }

  // DesktopEntries delivers the first scan on the event loop. Build the
  // index outside the shortcut path and freeze it for each opening.
  readonly property var catalog: Search.catalog(DesktopEntries.applications.values, Search.readHistory(store.history))
  onCatalogChanged: if (!host?.visible) apps = catalog

  function open(destination) {
    if (!catalog.length) return false
    if (host.visible && panel !== destination) requestClose()
    panel = destination
    host.screen = panel.screen
    dismissAnimation.stop()
    // Quickshell polishes the contents when it maps the window. Give it
    // the fully visible shelf before it can submit the first frame.
    start(catalog)
    host.visible = true
    return host.visible
  }

  // Immediate for handoffs and launches: the new destination needs the grab.
  function requestClose() {
    host.visible = false
  }

  Connections {
    target: popup.host
    function onVisibleChanged() {
      if (popup.host.visible) return
      dismissAnimation.stop()
      popup.prepare(popup.catalog)
    }
  }

  NumberAnimation {
    id: dismissAnimation
    target: popup
    property: "opacity"
    to: 0
    duration: popup.reducedMotion ? 0 : Design.motion.morphExit
    onFinished: popup.requestClose()
  }

  onDismiss: {
    registry.stop()
    dismissAnimation.start()
  }
  onLaunch: choice => {
    if (!host.visible || dismissAnimation.running) return
    const plugin = registry.plugin
    if (plugin) {
      requestClose()
      plugin.activate(choice)
      return
    }
    const entry = DesktopEntries.byId(choice.id)
    const target = choice.action ? Array.from(entry?.actions ?? []).find(a => a.id === choice.action) : entry
    if (!target?.command.length || entry.noDisplay || entry.id !== choice.id) {
      error = "Application or action no longer available"
      return
    }
    requestClose()
    // Quickshell's execute() honors Path but ignores Terminal=true.
    if (entry.runInTerminal) {
      Quickshell.execDetached({ command: ["kitty", "-e", ...target.command], workingDirectory: entry.workingDirectory })
    } else {
      target.execute()
    }
    store.history = JSON.stringify(Search.record(Search.readHistory(store.history), choice.id))
  }
}
