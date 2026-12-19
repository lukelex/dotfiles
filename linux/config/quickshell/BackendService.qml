pragma ComponentBehavior: Bound

import QtQml
import Quickshell
import Quickshell.Io

QtObject {
  id: service
  readonly property bool enabled: Quickshell.env("QS_BACKEND") === "rust"
  property bool ready: false
  property int serial: 0
  signal frame(var message)

  function send(module, generation, op, data = null) {
    if (!ready || !process.running) return false
    process.write(JSON.stringify({ module, generation, op, data }) + "\n")
    return true
  }

  function accept(line) {
    let message
    try { message = JSON.parse(line) } catch (_) { return }
    if (!message || typeof message !== "object") return
    if (message.event === "ready" && message.version === 1) {
      startup.stop()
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
