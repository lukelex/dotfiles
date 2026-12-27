pragma ComponentBehavior: Bound

import QtQml
import Quickshell
import Quickshell.Io

QtObject {
  id: service
  readonly property bool enabled: true
  property bool ready: false
  property bool actions: false
  property bool localLookups: false
  property bool unicodeLookup: false
  property int serial: 0
  signal frame(var message)
  signal noticeFinished(int id, string action)
  signal noticesInterrupted()

  readonly property BackendChannel notices: BackendChannel {
    backend: service
    module: "notices"
    active: false
    onReceived: reply => service.noticeFinished(reply.id, reply.action)
    onInterrupted: {
      active = false
      service.noticesInterrupted()
    }
  }

  function postNotice(kind, title, body, target = "") {
    if (!enabled || !ready) return 0
    notices.active = true
    notices.start()
    const id = ++serial
    return notices.request({ id, kind, title, body, target }) ? id : 0
  }

  function send(module, generation, op, data = null) {
    if (!ready || !process.running) return false
    const line = JSON.stringify({ module, generation, op, data })
    // The server bounds frames at 64 KiB. Large settings payloads can
    // still use the CLI's stdin before dispatch.
    if ((module === "action" || module === "notices") && line.length > 21845
        && encodeURIComponent(line).replace(/%[0-9A-F]{2}/g, "_").length > 65536) return false
    process.write(line + "\n")
    return true
  }

  function accept(line) {
    let message
    try { message = JSON.parse(line) } catch (_) { return }
    if (!message || typeof message !== "object") return
    if (message.event === "ready" && message.version === 1) {
      startup.stop()
      actions = message.actions === true
      localLookups = message.localLookups === true
      unicodeLookup = message.unicodeLookup === true
      ready = true
    } else if (ready && typeof message.module === "string" && Number.isInteger(message.generation)) {
      frame(message)
    }
  }

  function launch() {
    if (!enabled || process.running) return
    startup.restart()
    process.running = true
  }

  function restart() {
    ready = false
    if (process.running) process.signal(9)
    else retry.restart()
  }

  readonly property Process process: Process {
    command: [Quickshell.shellPath("backend/target/release/qs-backend"), "serve"]
    stdinEnabled: true
    stdout: SplitParser { onRead: line => service.accept(line) }
    stderr: StdioCollector {}
    onExited: {
      service.ready = false
      service.startup.stop()
      if (service.enabled) service.retry.restart()
    }
  }
  readonly property Timer startup: Timer { interval: 5000; onTriggered: service.restart() }
  readonly property Timer retry: Timer { interval: 1500; onTriggered: service.launch() }
  Component.onCompleted: launch()
}
