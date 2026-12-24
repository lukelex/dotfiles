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

  function run(action, path = "", identity = "") {
    if (!ready || busy) return
    busy = true
    actionError = ""
    result = ""
    pendingPath = action === "automount" ? (automount ? "off" : "on") : path
    if (!channel.request({ action, path: pendingPath, identity, id: ++requestId })) interrupt()
  }

  function acceptSnapshot(text) {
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
  onVisibleChanged: ready = false
}
