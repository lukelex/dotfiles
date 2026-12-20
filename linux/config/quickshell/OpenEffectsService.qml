import QtQml
import Quickshell
import Quickshell.Io

QtObject {
  id: service
  property var backend: null
  readonly property BackendProbe probe: BackendProbe {
    backend: service.backend
    module: "open-effects"
    active: true
    onSampled: (text, code) => {
      if (!service.action.running) service.finishQuery(code === 0 ? text : "")
    }
  }

  property bool available: false
  property bool bypass: false
  property bool pending: false
  property bool waitingForQuery: false
  property string error: ""
  property bool targetBypass: false
  readonly property string description: error || (pending ? "OpenEffects: applying…"
    : !available ? "OpenEffects unavailable"
    : bypass ? "OpenEffects: bypassed — click to enable effects"
    : "OpenEffects: effects active — click to bypass")

  function refresh() {
    if (probe.enabled) {
      if (!action.running) probe.refresh()
      return
    }
    if (!query.running && !action.running)
      query.running = true
  }

  function toggle() {
    if (!available || pending)
      return
    error = ""
    pending = true
    waitingForQuery = query.running || service.probe.reading
    if (!waitingForQuery)
      startToggle()
  }

  function startToggle() {
    targetBypass = !bypass
    action.command = service.probe.enabled
      ? [Quickshell.shellPath("backend/target/release/qs-backend"), "helper", "open-effects", targetBypass ? "--on" : "--off"]
      : ["timeout", "--kill-after=1s", "5s", "openeffectsctl", "passthrough", targetBypass ? "--on" : "--off"]
    action.running = true
  }

  function finishQuery(state) {
    available = state === "passthrough off (effects active)" || state === "passthrough on (all effects bypassed)"
    if (available)
      bypass = state === "passthrough on (all effects bypassed)"
    if (waitingForQuery) {
      waitingForQuery = false
      if (available) {
        startToggle()
        return
      }
    }
    if (pending && (!available || bypass !== targetBypass))
      error = "OpenEffects: could not confirm effects toggle"
    pending = false
  }

  Component.onCompleted: if (!probe.enabled) refresh()

  // Shared across screens; hover refreshes immediately, while this catches
  // external changes and daemon restarts without frequent background queries.
  property Timer polling: Timer {
    interval: 15000
    running: !service.probe.enabled
    repeat: true
    onTriggered: service.refresh()
  }

  property Process query: Process {
    command: ["timeout", "--kill-after=1s", "5s", "openeffectsctl", "passthrough"]
    stdout: StdioCollector { id: output }
    stderr: StdioCollector {}
    onExited: (code, status) => service.finishQuery(code === 0 && status === 0 ? output.text.trim() : "")
  }

  property Process action: Process {
    stdout: StdioCollector {}
    stderr: StdioCollector {}
    onExited: (exitCode) => {
      if (exitCode !== 0) {
        service.error = "OpenEffects: toggle failed — click to retry"
        service.pending = false
      }
      service.refresh()
    }
  }
}
