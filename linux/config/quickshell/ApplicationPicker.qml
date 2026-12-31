pragma ComponentBehavior: Bound

import QtCore
import QtQuick
import Quickshell
import Quickshell.Io
import "plugins"
import "plugins/Alarms.js" as Alarms
import "ApplicationSearch.js" as Search
import "StatePaths.js" as State
import "DesignTokens.js" as Design

ApplicationPickerView {
  id: popup
  required property var host
  property var panel: null
  readonly property AiHistory questionHistory: AiHistory {}
  questions: questionHistory.remember ? questionHistory.entries : []
  readonly property int screenHeight: panel?.screen?.height ?? 768
  readonly property int preferredWidth: Math.max(1, Math.min(implicitWidth, (panel?.width ?? 544) - 2 * Design.panel.gap))
  readonly property int preferredHeight: Math.max(1, Math.min(implicitHeight, screenHeight - (panel?.height ?? 0) - 2 * Design.panel.gap))
  width: host.width
  height: host.height
  reducedMotion: controller.notificationService?.reduceMotion ?? true
  opacity: 0
  y: -3 * (1 - opacity)
  iconPath: icon => icon.startsWith("/") ? "file://" + icon : Quickshell.iconPath(icon, true)
  function share(mode, source) {
    Quickshell.execDetached([Quickshell.shellPath("backend/target/release/qs-share"), mode, source])
  }

  registry: PickerRegistry {
    DevicePlugin {
      displays: true
      active: popup.registry.prefix === "display:"
      controller: popup.controller
      targetScreen: popup.panel?.screen ?? null
    }
    DevicePlugin {
      displays: false
      active: popup.registry.prefix === "vpn:"
      controller: popup.controller
      targetScreen: popup.panel?.screen ?? null
    }
    PickerTool { keyword: "file"; name: "File search"; icon: "hard-drive"; description: "Search home by name · Ctrl+Enter opens the containing folder" }
    PickerTool { keyword: "define"; name: "English dictionary"; icon: "layout-list"; description: "Enter an English word"; providerName: "dictionaryapi.dev" }
    PickerTool {
      keyword: "base64"
      name: "Base64"
      icon: "copy"
      description: "Encode text or decode Base64 · Try decode SGVsbG8="
      localJob: BackendAction { backend: popup.controller.preferences?.backend }
    }
    PickerTool { keyword: "tr"; name: "Translation"; icon: "globe"; description: "Source, target and text · Try en pt hello"; providerName: "MyMemory" }
    Calculator { onCopyRequested: text => Quickshell.clipboardText = text }
    PickerPlugin {
      keyword: "share"
      name: "Share"
      description: "Upload clipboard items or files and copy a link"
      icon: "send"
      globalSearch: true
      matchesGlobal: text => /^share(\s|$)/i.test(text)
      query: (text, respond) => {
        const filter = text.replace(/^share\b/i, "").trim().toLowerCase()
        respond([
          {name: "Share clipboard", key: "current", detail: "Current text, image or copied files", symbol: "copy"},
          {name: "Share files", key: "files", detail: "Choose one or more files", symbol: "hard-drive"},
          {name: "Share from history", key: "history", detail: "Choose a saved clipboard item", symbol: "copy"}
        ].filter(row => row.name.toLowerCase().includes(filter)), "No matching share options")
      }
      activate: row => popup.share("share", row.key)
    }
    ClipboardPlugin {
      active: popup.registry.prefix === "clip:"
      service: popup.controller.clipboardService
    }
    SettingsPlugin {
      controller: popup.controller
      targetScreen: popup.panel?.screen ?? null
    }
    SessionActions {
      onRunRequested: action => Quickshell.execDetached(["u_exit", action])
    }
    Wallpapers {
      active: popup.registry.prefix === "wall:"
      lookup: PickerLookup {
        mode: "catalog"
        helper: Quickshell.shellPath("backend/target/release/qs-wallpaper")
      }
      onApplyRequested: url => wallpaper.apply(url)
    }
    UnicodePicker {
      lookup: PickerLookup {
        mode: "unicode"
        localJob: BackendAction { backend: popup.controller.preferences?.backend }
      }
      onCopyRequested: text => Quickshell.clipboardText = text
    }
    Emoji {
      lookup: PickerLookup { mode: "emoji" }
      onCopyRequested: text => Quickshell.clipboardText = text
    }
    WebSearch { onOpenRequested: url => Qt.openUrlExternally(url) }
    Documentation {
      id: docs
      lookup: PickerLookup { mode: "zeal" }
      PickerLookup {
        id: docsetLookup
        mode: "keywords"
      }
      Component.onCompleted: docsetLookup.request("", keys => {
        if (Array.isArray(keys)) docs.docsets = keys
      })
      onSearchRequested: argument => Quickshell.execDetached(["zeal", "--", argument])
    }
    Units { onCopyRequested: text => Quickshell.clipboardText = text }
    Currency {
      lookup: PickerLookup { mode: "fx" }
      onCopyRequested: text => Quickshell.clipboardText = text
    }
    TimeZones {
      lookup: PickerLookup {
        mode: "tz"
        localJob: BackendAction { backend: popup.controller.preferences?.backend }
      }
      onCopyRequested: text => Quickshell.clipboardText = text
    }
    AlarmPlugin { reminder: false; store: alarms }
    AlarmPlugin { reminder: true; store: alarms }
    AiPlugin { research: false; onSubmit: (question, search, delivery) => popup.ask(question, search, delivery) }
    AiPlugin { research: true; onSubmit: (question, search, delivery) => popup.ask(question, search, delivery) }
  }

  Process {
    id: wallpaper
    function apply(url) {
      if (running) return alarms.notify("Already applying a wallpaper", "")
      command = ["timeout", "-k", "2", "60",
        Quickshell.shellPath("backend/target/release/qs-wallpaper"), "choose", url, "--remember"]
      running = true
    }
    onExited: (code, status) => {
      if (code || status) alarms.notify("Could not apply wallpaper", "")
    }
  }

  Component {
    id: request
    AiRequest {
      controller: popup.controller
      backend: [Quickshell.shellPath("backend/target/release/qs-opencode")]
    }
  }
  function ask(question, search, delivery) {
    if (!host.visible || dismissAnimation.running || answer) return
    questionHistory.record(question, registry.prefix)
    const destination = panel?.screen ?? null
    if (delivery !== "inline") requestClose()
    const job = request.createObject(popup, {question, search, delivery, destination})
    if (delivery === "inline") answer = job
  }

  PickerAlarms {
    id: alarms
    function notify(title, body) {
      if (!popup.controller.preferences?.backend?.postNotice("alarm", title, body))
        Quickshell.execDetached(["timeout", "5", "notify-send", "-a", "Application picker", "--", title, body])
    }
    onTimerStarted: (label, durationMs) => notify("Timer started", Alarms.timerLabel(label, durationMs))
    onExpired: (kind, label, durationMs) => {
      if (kind === "timer" && popup.registry.rows[0]?.timerDue) {
        const rows = popup.registry.rows
        const surviving = rows.filter(row => pending.some(item => item.id === row.cancelId))
        if (surviving.length !== rows.length) {
          const selected = surviving.indexOf(popup.current)
          popup.registry.rows = surviving
          popup.selected = Math.max(0, selected)
        }
      }
      if (kind === "timer") notify("Timer finished", Alarms.timerLabel(label, durationMs))
      else notify("Reminder: " + label, "")
    }
    onFailure: message => notify(message, "")
  }

  Settings {
    id: store
    location: State.local("application-picker.conf")
    property string history: "[]"
  }

  // DesktopEntries delivers the first scan on the event loop. Build the
  // index outside the shortcut path and freeze it for each opening.
  readonly property var catalog: Search.catalog(DesktopEntries.applications.values, Search.readHistory(store.history))
  onCatalogChanged: if (!host?.visible) apps = catalog

  function open(destination, prefix = "") {
    if (!catalog.length && !prefix) return false
    if (host.visible && panel !== destination) requestClose()
    panel = destination
    host.screen = panel.screen
    dismissAnimation.stop()
    if (host.visible) {
      opacity = 1
      switchMode(prefix)
      return true
    }
    // Quickshell polishes the contents when it maps the window. Give it
    // the fully visible shelf before it can submit the first frame.
    start(catalog)
    if (prefix) complete({completion: prefix})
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
    detachAnswer()
    registry.stop()
    dismissAnimation.start()
  }
  onSecondary: (operation, value) => {
    if (!host.visible || dismissAnimation.running) return
    if (operation === "copyFile") {
      const clipboard = controller.clipboardService
      if (!clipboard.ready || clipboard.busy) {
        error = "Clipboard unavailable. Try again."
        return
      }
      clipboard.change(operation, value)
    }
    const screen = panel?.screen ?? null
    requestClose()
    if (operation === "copy") Quickshell.clipboardText = value
    else if (operation === "quickShare") share("quick", value)
    else if (operation === "open") Qt.openUrlExternally(value)
    else if (operation === "terminal") Quickshell.execDetached(["kitty", "--directory", value])
    else if (operation === "edit") Quickshell.execDetached(["kitty", "-e", "nvim", "--", value])
    else if (operation === "settings") controller.openSystemSettings(screen, value)
  }
  onLaunch: choice => {
    if (!host.visible || dismissAnimation.running) return
    const plugin = registry.plugin ?? choice.provider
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
