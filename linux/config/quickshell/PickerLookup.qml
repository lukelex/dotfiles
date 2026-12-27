pragma ComponentBehavior: Bound

import QtQml
import Quickshell
import Quickshell.Io

QtObject {
  id: lookup
  required property string mode
  property string helper: ""
  property var pending: null
  property var current: null
  property BackendAction localJob: null
  readonly property bool localAvailable: {
    const backend = localJob?.backend
    // Older backends advertise local lookups for time zones and Base64 only.
    return !!(backend?.ready && backend.actions && backend.localLookups
      && (mode !== "unicode" || backend.unicodeLookup))
  }

  function request(text, reply) {
    pending = { text, reply }
    // Catalogs are independent of the text being typed.
    if (mode === "emoji" || mode === "catalog") start()
    else debounce.restart()
    return () => {
      debounce.stop()
      pending = null
      if (current) {
        if (localJob?.running) {
          localJob.cancel()
          current = null
          return
        }
        // Keep ownership until onExited drains this process's output.
        current.reply = null
        if (mode !== "emoji" && worker.running) worker.running = false
      }
    }
  }

  function start() {
    if (!pending || current || worker.running) return
    current = pending
    pending = null
    if (localAvailable && localJob.run(["lookup", mode], 4, current.text ?? "")) return
    worker.running = true
  }

  readonly property Connections localResult: Connections {
    target: lookup.localJob
    function onFinished(code, text, error) {
      lookup.finish(code === 0, text)
    }
  }

  function finish(success, text) {
    let result = null
    if (success) {
      try { result = JSON.parse(text) } catch (_) {}
    }
    const job = current
    current = null
    if (mode === "emoji" && Array.isArray(result)) {
      // All emoji requests share the same catalog. Only the latest query
      // needs the result; the plugin retains its searchable index.
      pending?.reply(result)
      pending = null
    }
    if (job?.reply) job.reply(result)
    if (pending && !debounce.running) Qt.callLater(lookup.start)
  }

  readonly property Timer debounce: Timer {
    // Batch quick edits for the running backend. Starting a helper or
    // contacting a provider warrants a longer pause.
    interval: lookup.localAvailable ? 16 : 65
    onTriggered: lookup.start()
  }
  readonly property Process worker: Process {
    command: {
      const mode = lookup.mode
      const limit = ["timeout", "--kill-after=1"]
      if (mode === "catalog") return [...limit, "15", lookup.helper, mode]
      const seconds = ["define", "tr"].includes(mode) ? "7" : "4"
      const binary = mode === "emoji" ? "qs-picker" : "qs-lookup"
      return [...limit, seconds, Quickshell.shellPath("backend/target/release/" + binary), mode]
    }
    stdinEnabled: ["tz", "unicode", "zeal", "file", "base64", "define", "tr"].includes(lookup.mode)
    onStarted: if (stdinEnabled) write(JSON.stringify(lookup.current?.text ?? "") + "\n")
    stdout: StdioCollector { id: output }
    onExited: (code, status) => lookup.finish(!code && !status, output.text)
  }
}
