pragma ComponentBehavior: Bound

import Quickshell
import Quickshell.Io
import QtQuick

QtObject {
  id: manager
  required property var backend
  readonly property BackendChannel channel: BackendChannel {
    backend: manager.backend
    module: "bluetooth"
    active: manager.active
    onReceived: payload => manager.accept(JSON.stringify(payload))
    onInterrupted: manager.interrupt()
  }
  property bool active: false
  property bool ready: false
  property bool closing: false
  property bool scanning: false
  property var seen: []
  property var prompt: null
  property string pendingPath: ""
  property string pendingAction: ""
  property string resultPath: ""
  property string resultAction: ""
  property string error: ""
  property string message: ""
  property string scanError: ""
  property int serial: 0
  property int pendingId: 0
  property int scanId: 0

  function send(request) {
    if (backend?.enabled) {
      if (!channel.request(request)) interrupt()
      return
    }
    if (!process.running || closing) return
    // PINs/passkeys go through stdin only, never argv, preferences or logs.
    process.write(JSON.stringify(request) + "\n")
  }

  function interrupt() {
    ready = false
    scanning = false
    seen = []
    prompt = null
    pendingPath = ""
    pendingAction = ""
    pendingId = 0
    scanId = 0
    startup.stop()
    if (active) error = "Bluetooth helper stopped. Reconnecting…"
  }

  function run(action, path = "") {
    if (!ready || pendingPath || !active) return
    error = ""
    message = ""
    resultPath = path
    resultAction = action
    pendingPath = path
    pendingAction = action
    pendingId = ++serial
    send({ id: pendingId, action, path })
  }

  function scan() {
    if (!ready || scanning || !active) return
    scanError = ""
    scanId = ++serial
    scanning = true
    seen = []
    send({ id: scanId, action: "scan" })
  }

  function stopScan() { send({ action: "stopScan" }) }
  function cancelPair() { send({ action: "cancel" }) }
  function answer(token, accept, value = "") {
    if (!prompt || prompt.token !== token) return
    send({ action: "reply", token, accept, value })
    prompt = null
  }

  function accept(line) {
    let event
    try { event = JSON.parse(line) } catch (_) { return }
    if (closing || !active || !event || typeof event !== "object") return
    if (event.event === "ready") {
      error = ""
      ready = true
      startup.stop()
    } else if (event.event === "fatal") {
      ready = false
      error = event.error
      resultPath = ""
    } else if (!ready) {
      return
    } else if (event.event === "scan") {
      scanning = event.active === true
      seen = Array.isArray(event.seen) ? event.seen : []
    } else if (event.event === "scanError") {
      scanError = event.error || "Bluetooth discovery could not stop."
    } else if (event.event === "prompt") {
      prompt = event.prompt
    } else if (event.event === "result") {
      if (event.id === scanId) {
        scanError = event.error || ""
      } else if (event.id === pendingId) {
        pendingPath = ""
        pendingAction = ""
        prompt = null
        resultPath = event.path || ""
        error = event.error || ""
        message = error ? "" : event.message || ""
      }
    }
  }

  function start() {
    if (process.running || closing || !active) return
    ready = false
    prompt = null
    pendingPath = ""
    pendingAction = ""
    resultPath = ""
    error = ""
    message = ""
    scanError = ""
    scanning = false
    seen = []
    if (!backend?.enabled) process.running = true
    startup.restart()
  }

  onActiveChanged: {
    if (active) start()
    else {
      ready = false
      prompt = null
      scanning = false
      pendingId = 0
      scanId = 0
      startup.stop()
      if (process.running) {
        process.write(JSON.stringify({ action: "shutdown" }) + "\n")
        closing = true
        shutdown.restart()
      }
    }
  }
  property Timer startup: Timer {
    interval: 20000
    onTriggered: {
      manager.error = "Bluetooth helper did not respond. Reopen Bluetooth settings to retry."
      if (manager.backend?.enabled) manager.channel.stop()
      else manager.process.running = false
    }
  }
  property Timer shutdown: Timer { interval: 2000; onTriggered: manager.process.running = false }
  property Process process: Process {
    command: [Quickshell.shellPath("backend/target/release/qs-backend"), "bluetooth"]
    stdinEnabled: true
    stdout: SplitParser { onRead: line => manager.accept(line) }
    // Do not forward helper diagnostics or pairing payloads into shell logs.
    stderr: StdioCollector {}
    onExited: {
      const restart = manager.closing && manager.active
      manager.closing = false
      manager.ready = false
      manager.prompt = null
      manager.pendingPath = ""
      manager.pendingAction = ""
      manager.scanning = false
      manager.startup.stop()
      manager.shutdown.stop()
      if (restart) Qt.callLater(manager.start)
      else if (manager.active && !manager.error)
        manager.error = "Bluetooth helper stopped. Reopen Bluetooth settings to retry."
    }
  }
}
