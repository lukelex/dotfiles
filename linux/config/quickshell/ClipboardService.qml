pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Io

Scope {
  id: service
  required property var preferences
  readonly property bool wayland: Quickshell.env("XDG_SESSION_TYPE") === "wayland"
  readonly property bool enabled: preferences.ready && preferences.value("desktop.clipboardEnabled", true)
  readonly property int limit: preferences.value("desktop.clipboardLimit", 100)
  readonly property int mib: preferences.value("desktop.clipboardMiB", 128)
  property bool ready: false
  property bool nativeWatch: false
  property bool sharedWatch: false
  property int subscription: 0
  property int offer: 0
  property int count: 0
  property int size: 0
  property bool busy: false
  property string error: ""
  readonly property string problem: watchRetry.running ? "Wayland clipboard capture unavailable. Retrying…" : error
  property int serial: 0
  signal listed(int request, var rows)
  signal changed(string action)

  function send(request) {
    worker.write(JSON.stringify(request) + "\n")
  }
  function list() {
    if (!ready) return 0
    send({action: "list", id: ++serial})
    return serial
  }
  function change(action, key = "") {
    if (!ready || busy) return
    busy = true
    send({action, key})
  }
  function configure() {
    if (worker.running && preferences.ready)
      send({action: "configure", count: limit, mib})
  }
  onLimitChanged: Qt.callLater(configure)
  onMibChanged: Qt.callLater(configure)
  onEnabledChanged: if (ready) {
    if (!enabled) {
      ++subscription
      capture.stop()
      send({action: "pause"})
    } else if (sharedWatch) send({action: "watch", id: ++subscription})
  }
  Connections {
    target: service.preferences
    function onReadyChanged() { Qt.callLater(service.configure) }
  }
  function receive(line) {
    let reply
    try { reply = JSON.parse(line) } catch (_) { return }
    const action = reply.action
    if (action === "watch") {
      if (!enabled || reply.id !== subscription) return
      capture.stop()
      send({action: "invalidate"})
      if (reply.fallback) {
        sharedWatch = false
        nativeWatch = false
      } else if (reply.data) {
        offer = reply.offer
        capture.restart()
      }
      return
    }
    if (action === "list") {
      listed(reply.id, reply.rows ?? null)
      return
    }
    if (action !== "capture" && action !== "configure") busy = false
    if (reply.failed) {
      error = action === "copyFile" ? "Could not copy to clipboard." : "Could not update clipboard history."
      if (action !== "capture" && action !== "configure") {
        const title = action === "restore" ? "Could not restore clipboard entry" : error
        const body = "Check that the entry or file still exists."
        if (!preferences.backend?.postNotice("clipboard", title, body))
          Quickshell.execDetached(["timeout", "5", "notify-send", "-a", "Clipboard history", title, body])
      }
      return
    }
    if (action === "configure" && !ready) {
      nativeWatch = reply.nativeWatch === true
      sharedWatch = reply.sharedWatch === true
      if (enabled && sharedWatch) send({action: "watch", id: ++subscription})
    }
    ready = true
    count = reply.count
    size = reply.size
    error = reply.full ? "Pinned entries fill the history. Unpin or delete some to resume saving." : ""
    if (["pin", "unpin", "delete", "clear"].includes(action)) changed(action)
  }
  Process {
    id: worker
    command: [Quickshell.shellPath("scripts/backend"), "run", "clipboard"]
    running: true
    stdinEnabled: true
    onStarted: service.configure()
    stdout: SplitParser { onRead: line => service.receive(line) }
    onExited: {
      capture.stop()
      service.ready = false
      service.busy = false
      service.error = "Clipboard history unavailable."
      service.listed(service.serial, null)
      retry.restart()
    }
  }
  Timer { id: retry; interval: 5000; onTriggered: worker.running = true }
  Connections {
    target: Quickshell
    enabled: !service.wayland && service.enabled && service.ready
    function onClipboardTextChanged() { capture.restart() }
  }
  Timer {
    id: capture
    interval: 25
    onTriggered: if (service.enabled && service.ready)
      service.send({action: "capture", offer: service.sharedWatch ? service.offer : 0})
  }
  // Subscribe only to selection changes. The worker requests the preferred target.
  Process {
    id: watcher
    // Data control reports the current selection on subscription, even if
    // nothing changed. Don't re-save a deleted entry or a copy made on pause.
    property bool initial: true
    onStarted: initial = true
    running: service.wayland && service.enabled && service.ready && !service.sharedWatch && !watchRetry.running
    command: service.nativeWatch ? [Quickshell.shellPath("scripts/backend"), "run", "clipboard", "watch"]
      : ["wl-paste", "--watch", "sh", "-c", "printf '%s\\n' \"$CLIPBOARD_STATE\""]
    stdout: SplitParser {
      onRead: state => {
        if (watcher.initial) {
          watcher.initial = false
          return
        }
        if (state === "data") capture.restart()
        else {
          capture.stop()
          if (service.ready) service.send({action: "pause"})
        }
      }
    }
    onExited: if (service.enabled && service.ready) watchRetry.restart()
  }
  Timer { id: watchRetry; interval: 5000 }
}
