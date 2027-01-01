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
      if (!service.applying) service.finishQuery(code === 0 ? text : "")
    }
  }

  readonly property bool applying: action.running || resident.running
  property bool available: false
  property bool bypass: false
  property bool pending: false
  property bool waitingForQuery: false
  property string error: ""
  property bool targetBypass: false
  readonly property string description: pending ? (waitingForQuery ? "OpenEffects: checking status…"
    : targetBypass ? "OpenEffects: bypassing effects…" : "OpenEffects: enabling effects…")
    : !available ? "OpenEffects unavailable — click to check again"
    : (error ? error + "\n" : "OpenEffects: ") + (bypass ? "Bypassed — click to enable effects"
      : "Effects active — click to bypass")

  function refresh() {
    if (probe.enabled) {
      if (!applying) probe.refresh()
      return
    }
    if (!query.running && !applying)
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
    const flag = targetBypass ? "--on" : "--off"
    if (service.probe.enabled && resident.run(["helper", "open-effects", flag], 6)) return
    action.command = service.probe.enabled
      ? [Quickshell.shellPath("backend/target/release/qs-backend"), "helper", "open-effects", flag]
      : ["timeout", "--kill-after=1s", "5s", "openeffectsctl", "passthrough", flag]
    action.running = true
  }

  function finishQuery(state) {
    const recovering = !available && !pending
    available = state === "passthrough off (effects active)" || state === "passthrough on (all effects bypassed)"
    if (recovering && available) error = ""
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

  function finishToggle(code) {
    if (code !== 0) {
      error = "OpenEffects: toggle failed"
      pending = false
    }
    refresh()
  }

  readonly property BackendAction resident: BackendAction {
    backend: service.backend
    onFinished: (code, text, error) => service.finishToggle(code)
  }

  property Process action: Process {
    stdout: StdioCollector {}
    stderr: StdioCollector {}
    onExited: exitCode => service.finishToggle(exitCode)
  }
}
