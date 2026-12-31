pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland
import Quickshell.Services.Mpris
import "lock"

ShellRoot {
  id: root
  settings.watchFiles: false
  readonly property string bin: Quickshell.shellPath("backend/target/release/")
  readonly property string home: Quickshell.env("HOME")
  property bool authenticated: false
  // One deadline for all outputs, including ones added while locked.
  Timer { id: activePeriod; interval: 15000; running: true }
  onScannerChanged: if (scanner === "retry" || scanner === "matched") activePeriod.restart()
  onLevel: activePeriod.restart()
  property string entry: ""
  property string powerAction: ""
  function cancelPower(): void {
    powerAction = ""
    entry = ""
    feedback = ""
    pinned = ""
  }
  property string feedback: ""
  property string scanner: ""
  property var frame: null
  readonly property var connectors: Quickshell.screens.map(s => s.name)
  onConnectorsChanged: {
    if (frame) schedule.restart()
    if (pinned && connectors.length && !connectors.includes(pinned))
      pinned = preferred?.name ?? connectors[0]
  }
  property string pinned: ""
  readonly property string focused: hypr ? Hyprland.focusedMonitor?.name ?? "" : ""
  readonly property string targetOutput: preferences.promptOutput ?? "focused"
  readonly property var preferred: targetOutput === "primary" ? Quickshell.screens[0]
    : Quickshell.screens.find(s => s.name === targetOutput)
      ?? Quickshell.screens.find(s => s.name === focused) ?? Quickshell.screens[0]
  readonly property var primary: Quickshell.screens.find(s => s.name === pinned && !!pinned) ?? preferred
  onEntryChanged: {
    if (entry && !pinned) pinned = primary?.name ?? ""
    if (!entry && !password.running && !authenticated && !powerAction) pinned = ""
  }
  property var status: ({})
  readonly property var options: frame?.options ?? preferences
  property var preferences: ({})
  property int levelDuration: 1500
  signal level(string kind, int value, bool muted)
  signal resumed()
  onResumed: {
    if (powerAction && !password.running) cancelPower()
    activePeriod.restart()
    update.restart()
    if (hypr) keyboardUpdate.restart()
    if (privacy && options.showMicrophone) mic.running = true
    if (options.followWallpaper !== false) schedule.restart()
  }
  FileView {
    path: Quickshell.env("QS_LOCK_EPOCH") ? Quickshell.env("XDG_RUNTIME_DIR") + "/qs-lock-osd/wayland" : ""
    watchChanges: true
    onFileChanged: reload()
    onLoaded: {
      const reading = JSON.parse(text() || "{}")
      if (reading.wake === true) root.resumed()
      if (Number.isInteger(reading.level)) root.level(reading.kind, reading.level, !!reading.muted)
    }
  }
  readonly property bool hypr: !!Quickshell.env("HYPRLAND_INSTANCE_SIGNATURE")
  readonly property bool privacy: options.showPrivacy !== false
  Connections {
    target: root.hypr ? Hyprland : null
    function onRawEvent(event) {
      if (event.name === "activelayout") keyboardUpdate.restart()
    }
  }
  Timer {
    id: keyboardUpdate
    interval: 80
    running: root.hypr
    onTriggered: if (!keyboard.running) keyboard.running = true
  }
  Process {
    id: keyboard
    property var state: ({})
    command: ["/usr/bin/timeout", "1", "hyprctl", "-j", "devices"]
    stdout: StdioCollector {
      onStreamFinished: {
        const devices = JSON.parse(text.trim() || "{}").keyboards ?? []
        keyboard.state = devices.find(k => k.main) ?? devices[0] ?? ({})
      }
    }
  }
  Variants {
    model: root.options.showMedia ? Mpris.players.values : []
    delegate: Connections {
      required property var modelData
      target: modelData
      function onMetadataChanged() { update.restart() }
      function onPlaybackStateChanged() { update.restart() }
      Component.onCompleted: update.restart()
      Component.onDestruction: update.restart()
    }
  }
  FileView {
    path: Quickshell.env("DOTFILES_PREFERENCES") || root.home + "/dotfiles/linux/config/system-settings/preferences.json"
    onLoaded: {
      const prefs = JSON.parse(text())
      root.preferences = prefs.lockScreen ?? ({})
      root.levelDuration = Math.max(500, Math.min(10000, prefs.display?.osdDurationMs ?? 1500))
    }
  }

  function accept(): void {
    if (!session.secure || authenticated || powerAction || power.running) return
    authenticated = true
    entry = ""
    dismiss.start()
  }
  Timer {
    // Leave time for Hyprlock inside the supervisor's readiness budget.
    interval: 3500
    running: !session.secure && !root.authenticated
    onTriggered: Qt.exit(1)
  }
  Timer {
    id: dismiss
    interval: 210
    onTriggered: {
      session.locked = false
      Qt.callLater(() => Qt.exit(42))
    }
  }
  Timer {
    id: clear
    interval: 15000
    onTriggered: {
      root.cancelPower()
    }
  }
  function key(event): void {
    event.accepted = true
    if (hypr && event.key === Qt.Key_CapsLock) keyboardUpdate.restart()
    const action = ({
      [Qt.Key_MediaPlay]: "toggle", [Qt.Key_MediaPause]: "pause",
      [Qt.Key_MediaTogglePlayPause]: "toggle", [Qt.Key_MediaNext]: "next",
      [Qt.Key_MediaPrevious]: "previous"
    })[event.key]
    if (action) {
      if (options.allowMediaKeys && !event.isAutoRepeat && !playback.running) {
        playback.command = [bin + "qs-backend", "session-lock", "media-" + action]
        playback.running = true
      }
      return
    }
    // A locked desktop shortcut can still deliver printable text to Qt.
    // Keep Super chords out of the password while preserving AltGr input.
    if (authenticated || password.running || power.running || (event.modifiers & Qt.MetaModifier)) return
    if (entry && !powerAction && session.secure && !event.isAutoRepeat
        && event.modifiers === Qt.ControlModifier && [Qt.Key_R, Qt.Key_P].includes(event.key)) {
      powerAction = event.key === Qt.Key_R ? "reboot" : "poweroff"
      pinned = primary?.name ?? ""
      feedback = qsTr("Enter to confirm · Esc to cancel")
      clear.restart()
      return
    }
    if (event.key === Qt.Key_Escape) {
      cancelPower()
    } else if (powerAction && ![Qt.Key_Return, Qt.Key_Enter].includes(event.key)) {
      if (![Qt.Key_Control, Qt.Key_Shift].includes(event.key)) cancelPower()
      return
    } else if (event.key === Qt.Key_Backspace) {
      entry = Array.from(entry).slice(0, -1).join("")
    } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
      if (!entry || event.isAutoRepeat || !session.secure) return
      clear.stop()
      feedback = qsTr("Verifying…")
      password.running = true
      return
    } else if (event.text && !/[\x00-\x1f\x7f]/.test(event.text) && entry.length < 512) {
      entry += event.text
    } else return
    feedback = ""
    clear.restart()
  }
  Process {
    id: playback
    onExited: update.restart()
  }
  Process {
    id: power
    onExited: (code, status) => {
      root.cancelPower()
      root.feedback = code === 0 && status === 0 ? qsTr("Power request sent") : qsTr("Power request failed")
      clear.restart()
    }
  }
  Process {
    id: password
    command: [root.bin + "qs-lock-pam", "--password"]
    stdinEnabled: true
    onStarted: {
      write(root.entry + "\n")
      root.entry = ""
    }
    onExited: (code, status) => {
      if (code === 0 && status === 0) {
        if (!root.powerAction) root.accept()
        else if (session.secure) {
          power.command = ["/usr/bin/systemctl", "--no-ask-password", "--no-block", root.powerAction]
          power.running = true
        }
      } else {
        root.cancelPower()
        root.feedback = status !== 0 || code === 2 ? qsTr("Authentication unavailable")
          : code === 3 ? qsTr("Attempt limit reached") : qsTr("Authentication failed")
        clear.restart()
      }
    }
  }
  Process {
    id: recover
    command: ["/usr/bin/systemctl", "--no-ask-password", "--no-block", "start", "dotfiles-fprint-recovery.service"]
  }
  Timer {
    id: retry
    onTriggered: if (session.secure && !root.authenticated) fingerprint.running = true
  }
  Process {
    id: fingerprint
    property int outages: 0
    readonly property list<int> backoff: [350, 1000, 2000, 4000]
    command: [root.bin + "qs-lock-pam", root.bin + "lock-pam"]
    stdout: SplitParser {
      splitMarker: ""
      onRead: data => root.scanner = data.endsWith("F") ? "ready" : "retry"
    }
    onExited: (code, status) => {
      root.scanner = status !== 0 ? "unavailable" : code === 0 ? "matched"
        : code === 2 ? (outages < backoff.length ? "recovering" : "unavailable") : "password"
      if (code === 0 && status === 0) root.accept()
      // Only PAM_AUTHINFO_UNAVAIL maps to 2. Never repeat an account
      // denial, failed match, signal or unexpected process exit.
      if (status === 0 && code === 2 && outages < backoff.length && !root.authenticated) {
        if (!outages) recover.running = true
        retry.interval = backoff[outages++]
        retry.restart()
      }
    }
  }
  WlSessionLock {
    id: session
    locked: true
    onSecureStateChanged: if (secure) fingerprint.running = true
    WlSessionLockSurface {
      id: surface
      LockScreen {
        id: scene
        secondary: surface.screen !== root.primary
        Connections {
          target: root
          function onResumed() { scene.now = new Date() }
          function onLevel(kind, value, muted) {
            if (!scene.secondary) scene.showLevel(kind, value, muted, root.levelDuration)
          }
        }
        anchors.fill: parent
        focus: true
        quiet: !activePeriod.running
        Keys.onPressed: event => {
          activePeriod.restart()
          root.key(event)
        }
        HoverHandler { onPointChanged: activePeriod.restart() }
        TapHandler { onPressedChanged: if (pressed) activePeriod.restart() }
        WheelHandler { onWheel: activePeriod.restart() }
        readonly property string connector: root.connectors[Quickshell.screens.indexOf(surface.screen)] ?? ""
        outputName: connector
        oledProtection: root.preferences.oledProtection === true
        highContrast: root.preferences.highContrast === true
        largePrompt: root.preferences.largePrompt === true
        powerAction: secondary ? "" : root.powerAction
        lockEpoch: Number(Quickshell.env("QS_LOCK_EPOCH")) || 0
        personalDetails: root.preferences.personalDetails ?? "built-in only"
        wallpaper: root.frame?.outputs?.[connector] ?? root.frame
        widgets: secondary ? root.preferences : Object.assign({}, root.preferences, root.status)
        fingerprint: secondary ? "" : root.scanner
        fingerprintIcon: "file://" + Quickshell.shellPath("../lucide/svg/fingerprint.svg")
        iconDirectory: "file://" + Quickshell.shellPath("../lucide/svg") + "/"
        unlocking: root.authenticated
        rejected: !secondary && !root.powerAction && !!root.feedback && root.feedback !== qsTr("Power request sent")
          && !password.running && !root.entry && !root.authenticated
        message: secondary ? "" : root.entry && !root.powerAction ? qsTr("Password") : root.feedback
        dotCount: secondary || root.powerAction ? 0 : Math.min(16, Array.from(root.entry).length)
        capsLock: root.options.showCapsLock !== false && !!keyboard.state.capsLock
        keyboardLayout: root.options.showLayout !== false ? keyboard.state.active_keymap ?? "" : ""
        cameraActive: root.privacy && root.options.showCamera === true && camera.active
        microphoneActive: root.privacy && root.options.showMicrophone === true && mic.active
      }
    }
  }
  Timer {
    id: refresh
    interval: 60000
    repeat: true
    running: true
    triggeredOnStart: true
    onTriggered: {
      widgets.collect(false)
      if (!root.frame) wallpaper.running = true
      if (root.privacy && root.options.showMicrophone) mic.running = true
    }
  }
  FileView {
    path: (Quickshell.env("XDG_DATA_HOME") || root.home + "/.local/share") + "/wallpaper-displays/layout.json"
    printErrors: false
    preload: false
    watchChanges: root.options.followWallpaper !== false
    onFileChanged: schedule.restart()
  }
  FileView {
    path: root.home + "/wallpaper.png"
    // Only watch replacements. The frame helper decodes the image.
    preload: false
    watchChanges: root.options.followWallpaper !== false
    onFileChanged: schedule.restart()
  }
  Timer {
    id: schedule
    interval: 200
    onTriggered: {
      if (wallpaper.running) restart()
      else wallpaper.running = true
    }
  }
  Timer {
    id: nextFrame
    onTriggered: schedule.restart()
  }
  Process {
    id: wallpaper
    command: ["/usr/bin/timeout", "-k", "1", "8", root.bin + "qs-wallpaper", "lock-frame", ...root.connectors]
    stdout: StdioCollector {
      onStreamFinished: {
        if (!text.trim()) return
        // A killed renderer can leave a partial frame on stdout. Keep the
        // last usable image (or the opaque background) until the next update.
        let value
        try { value = JSON.parse(text) }
        catch (_) { return }
        if (!value || typeof value !== "object") return
        if (value.key) {
          for (const item of [value, ...Object.values(value.outputs ?? {})]) {
            item.sharp = "file://" + item.sharp
            item.blur = "file://" + item.blur
          }
          root.frame = value
        }
        if (value.next > 0) {
          nextFrame.interval = Math.max(250, Math.min(60000, value.next * 1000 - Date.now()))
          nextFrame.restart()
        }
      }
    }
  }
  FileView {
    path: (Quickshell.env("XDG_STATE_HOME") || root.home + "/.local/state") + "/dotfiles/notifications.conf"
    // Leave private history in the helper, which applies the preview policy.
    preload: false
    watchChanges: !!(root.options.showDnd || root.options.showNotificationCount || root.options.showNotificationPreviews)
    onFileChanged: alerts.restart()
  }
  Timer {
    id: alerts
    interval: 200
    onTriggered: widgets.collect(true)
  }
  Timer {
    id: update
    interval: 200
    onTriggered: widgets.collect(false)
  }
  Process {
    id: widgets
    property bool partial: false
    function collect(onlyAlerts: bool): void {
      if (running) {
        if (onlyAlerts) alerts.restart()
        else update.restart()
        return
      }
      if (!onlyAlerts) alerts.stop()
      partial = onlyAlerts
      running = true
    }
    command: ["/usr/bin/timeout", "-k", "1", "5", root.bin + "qs-backend", "session-lock", partial ? "alerts" : "widgets"]
    stdout: StdioCollector {
      onStreamFinished: {
        let data = {}
        try { data = JSON.parse(text.trim() || "{}") }
        catch (_) { /* Clear stale notification content on invalid output. */ }
        if (!data || typeof data !== "object" || Array.isArray(data)) data = {}
        if (widgets.partial) {
          root.status = Object.assign({}, root.status, {
            notifications: data.notifications ?? "", previews: data.previews ?? [], dnd: data.dnd ?? ""
          })
          return
        }
        if (data.art) data.art = "file://" + data.art + "?v=" + encodeURIComponent(data.artRevision)
        root.status = data
      }
    }
  }
  Process {
    id: camera
    property bool active: false
    running: root.privacy && root.options.showCamera === true
    command: [root.bin + "qs-backend", "session-lock", "camera-activity"]
    stdout: SplitParser { onRead: data => camera.active = data.trim() === "true" }
  }
  Process {
    id: mic
    property bool active: false
    command: [root.bin + "qs-backend", "session-lock", "microphone-active"]
    stdout: StdioCollector { onStreamFinished: mic.active = text.trim() === "true" }
  }
  Process {
    running: (root.privacy && root.options.showMicrophone === true) || root.options.showAudio === true
    onStarted: if (root.privacy && root.options.showMicrophone) mic.running = true
    command: ["/usr/bin/env", "LC_ALL=C", "pactl", "subscribe"]
    stdout: SplitParser {
      onRead: data => {
        if (root.privacy && root.options.showMicrophone && data.includes(" on source")) mic.running = true
        if (root.options.showAudio && data.includes(" on sink #")) update.restart()
      }
    }
  }
}
