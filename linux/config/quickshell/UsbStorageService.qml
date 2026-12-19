import Quickshell
import Quickshell.Io
import QtQuick

QtObject {
  id: service
  required property var backend
  property int requestId: 0
  property string pendingPath: ""
  readonly property BackendChannel channel: BackendChannel {
    backend: service.backend
    module: "usb-storage"
    active: service.visible || service.busy
    onReceived: payload => service.receive(payload)
    onInterrupted: service.interrupt()
  }
  readonly property string helper: Quickshell.env("HOME") + "/dotfiles/linux/config/system-settings/usb-storage.py"
  property bool visible: false
  property bool busy: false
  property string readError: ""
  property string actionError: ""
  readonly property string error: actionError || readError
  property string result: ""
  property var devices: []
  property var fstabMounts: []
  property bool ready: false
  property bool automount: false
  property bool obsolete: false
  signal changing(var state)

  function interrupt() {
    ready = false
    if (busy) actionError = "Storage helper stopped. Check the device before retrying."
    busy = false
    pendingPath = ""
    readError = "Storage helper unavailable. Reconnecting…"
  }

  function receive(payload) {
    if (payload?.event === "result") {
      if (!busy || payload.id !== requestId || payload.path !== pendingPath) return
      if (typeof payload.error !== "string" || typeof payload.message !== "string") {
        interrupt()
        return
      }
      actionError = payload.error
      result = actionError ? "" : payload.message
      pendingPath = ""
      ready = false
      busy = false
    } else if (!busy && visible) {
      acceptSnapshot(JSON.stringify(payload))
    }
  }

  function refresh() {
    if (backend?.enabled) return
    if (!reader.running && !writer.running) reader.running = true
  }
  function run(action, path = "", identity = "") {
    if (!ready || busy || writer.running) return
    busy = true
    actionError = ""
    result = ""
    if (backend?.enabled) {
      pendingPath = action === "automount" ? (automount ? "off" : "on") : path
      if (!channel.request({ action, path: pendingPath, identity, id: ++requestId })) interrupt()
      return
    }
    obsolete = reader.running
    writer.command = action === "automount"
      ? ["python3", helper, action, automount ? "off" : "on"]
      : ["python3", helper, action, path]
    writer.running = true
  }

  function acceptSnapshot(text) {
    if (obsolete) {
      obsolete = false
      if (!busy) Qt.callLater(service.refresh)
      return
    }
    try {
      const state = JSON.parse(text)
      if (!Array.isArray(state.devices) || !Array.isArray(state.fstabMounts) || typeof state.automount !== "boolean")
        throw new Error("Invalid USB snapshot")
      readError = ""
      ready = true
      automount = state.automount
      const drivesChanged = JSON.stringify(devices) !== JSON.stringify(state.devices)
      const mountsChanged = JSON.stringify(fstabMounts) !== JSON.stringify(state.fstabMounts)
      if (drivesChanged || mountsChanged) changing(state)
      if (drivesChanged) devices = state.devices
      if (mountsChanged) fstabMounts = state.fstabMounts
    } catch (_) {
      readError = "Could not read USB storage devices."
    }
  }
  property Process reader: Process {
    command: ["timeout", "--kill-after=1s", "15s", "python3", "-S", service.helper, "snapshot"]
    stdout: StdioCollector { id: snapshot }
    stderr: StdioCollector { id: readErrors }
    onExited: (code, status) => {
      if (!service.obsolete && (code || status))
        service.readError = readErrors.text.trim() || "Could not read USB storage devices."
      else
        service.acceptSnapshot(snapshot.text)
    }
  }
  property Process writer: Process {
    stdout: StdioCollector { id: response }
    stderr: StdioCollector { id: actionErrors }
    onExited: (code, status) => {
      service.busy = false
      if (code || status)
        service.actionError = actionErrors.text.trim() || "The USB storage action failed."
      else
        service.result = response.text.trim()
      service.refresh()
    }
  }
  property Timer poll: Timer {
    interval: 2500
    running: service.visible && !service.backend?.enabled
    repeat: true
    onTriggered: service.refresh()
  }
  onVisibleChanged: {
    if (backend?.enabled) ready = false
    else if (visible) refresh()
  }
}
