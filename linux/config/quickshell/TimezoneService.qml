pragma ComponentBehavior: Bound

import QtCore
import QtQml
import Quickshell
import Quickshell.Io
import "StatePaths.js" as State

QtObject {
  id: service

  property string suggestedZone: ""
  property string currentZone: ""
  property string detectedZone: ""
  property bool checked: false
  readonly property bool checking: checkRunner.running || checkAction.running
  // A manual change invalidates the original current zone captured by Accept.
  function observeZone(zone: string): void {
    if (!zone || zone === currentZone || applying) return
    suggestedZone = ""
    error = ""
    currentZone = zone
  }
  property string error: ""
  property bool applying: false
  required property var backend
  readonly property var helper: [Quickshell.shellPath("backend/target/release/qs-backend"), "timezone"]

  // Machine-local history, not a portable clock preference.
  readonly property Settings history: Settings {
    id: historySettings
    location: State.existing("timezone-suggestions.conf")
    property string declined: "{}"
  }

  function suppressed(zone: string): bool {
    try {
      const entries = JSON.parse(historySettings.declined)
      return entries !== null && typeof entries === "object"
        && Object.prototype.hasOwnProperty.call(entries, zone) && entries[zone] > Date.now()
    } catch (e) {
      return false
    }
  }

  function reject(): void {
    const zone = service.suggestedZone
    if (!zone || service.applying)
      return
    let declined = {}
    try {
      const entries = JSON.parse(historySettings.declined)
      if (entries !== null && typeof entries === "object" && !Array.isArray(entries))
        declined = entries
    } catch (e) {}
    const now = new Date()
    const monday = new Date(now.getFullYear(), now.getMonth(), now.getDate() + (8 - now.getDay()) % 7)
    // On Monday, retry next Monday rather than immediately reoffering.
    if (monday.getTime() <= now.getTime())
      monday.setDate(monday.getDate() + 7)
    declined[zone] = monday.getTime()
    historySettings.declined = JSON.stringify(declined)
    service.suggestedZone = ""
    service.error = ""
  }

  function check(): void {
    if (checkRunner.running || service.checkAction.running || service.applying)
      return
    if (!service.checkAction.run(["timezone", "check"], 25))
      checkRunner.running = true
  }

  function accept(): void {
    if (!service.suggestedZone || service.applying || checkRunner.running || service.checkAction.running || applyRunner.running)
      return
    service.error = ""
    service.applying = true
    if (service.applyAction.run(["timezone", "apply", service.suggestedZone, service.currentZone], 60))
      return
    applyRunner.command = ["timeout", "--kill-after=2s", "60s", ...service.helper,
      "apply", service.suggestedZone, service.currentZone]
    applyRunner.running = true
  }

  function result(text: string): var {
    try { return JSON.parse(text) } catch (e) { return {} }
  }

  readonly property Process checkProcess: Process {
    id: checkRunner
    command: ["timeout", "--kill-after=2s", "25s", ...service.helper, "check"]
    stdout: StdioCollector { id: checkOutput }
    onExited: (code, status) => service.checkFinished(code === 0 && status === 0 ? checkOutput.text : "")
  }

  readonly property BackendAction checkAction: BackendAction {
    backend: service.backend
    onFinished: (code, text, error) => service.checkFinished(code === 0 ? text : "")
  }

  function checkFinished(text: string): void {
    const result = service.result(text) || {}
    service.checked = true
    service.detectedZone = ""
    if (result.safe === false) {
      service.suggestedZone = ""
      service.error = ""
    } else if (result.safe === true && result.zone && result.current) {
      service.currentZone = result.current
      service.detectedZone = result.zone
      const candidate = result.zone !== result.current && !service.suppressed(result.zone) ? result.zone : ""
      service.suggestedZone = candidate
      if (!candidate)
        service.error = ""
    } else {
      service.suggestedZone = ""
      service.error = ""
    }
  }

  readonly property BackendProbe safety: BackendProbe {
    backend: service.backend
    module: "timezone-safety"
    active: !!service.suggestedZone
    onSampled: (text, code) => {
      if (code !== 0 || service.result(text)?.safe !== true) {
        service.detectedZone = ""
        service.suggestedZone = ""
        service.error = ""
      }
    }
  }
  readonly property Process safetyProcess: Process {
    id: safetyProcess
    command: ["timeout", "--kill-after=2s", "15s", ...service.helper, "safe"]
    stdout: StdioCollector { id: safetyOutput }
    onExited: (code, status) => {
      const result = code === 0 && status === 0 ? service.result(safetyOutput.text) : {}
      if (result.safe !== true) {
        service.detectedZone = ""
        service.suggestedZone = ""
        service.error = ""
      }
    }
  }

  readonly property Process applyProcess: Process {
    id: applyRunner
    stdout: StdioCollector { id: applyOutput }
    onExited: (code, status) => service.applyFinished(code === 0 && status === 0 ? applyOutput.text : "")
  }

  readonly property BackendAction applyAction: BackendAction {
    backend: service.backend
    onFinished: (code, text, error) => service.applyFinished(code === 0 ? text : "")
  }

  function applyFinished(text: string): void {
    service.applying = false
    const result = service.result(text) || {}
    if (result.safe === false) {
      service.detectedZone = ""
      service.suggestedZone = ""
      service.error = ""
    } else if (result.applied) {
      service.suggestedZone = ""
      service.error = ""
      service.currentZone = result.applied
    } else {
      service.error = result.error || "Could not change the timezone. Try again."
    }
  }

  readonly property Timer checkTimer: Timer {
    interval: 20 * 60 * 1000
    repeat: true
    running: true
    onTriggered: service.check()
  }

  readonly property Timer safetyTimer: Timer {
    interval: 10000
    repeat: true
    running: !!service.suggestedZone && !service.safety.wanted
    onTriggered: {
      if (!safetyProcess.running)
        safetyProcess.running = true
    }
  }

  // Give the resident process its startup window before using the CLI.
  readonly property Timer initialCheck: Timer {
    interval: 5000
    onTriggered: service.check()
  }
  readonly property Connections startup: Connections {
    target: service.backend
    function onReadyChanged() {
      if (!service.backend.ready || !service.initialCheck.running) return
      service.initialCheck.stop()
      service.check()
    }
  }
  Component.onCompleted: {
    if (backend.enabled && !backend.ready) initialCheck.start()
    else service.check()
  }
}
