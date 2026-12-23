pragma ComponentBehavior: Bound

import QtQml
import Quickshell
import Quickshell.Io

QtObject {
  id: lookup
  required property string mode
  property string helper: Quickshell.shellPath("scripts/picker-data.py")
  property var pending: null
  property var current: null
  property var cache: null
  property BackendAction localJob: null

  function request(text, reply) {
    if (cache) return reply(cache)
    pending = { text, reply }
    if (mode === "emoji") start()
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
    if (localJob?.backend?.localLookups && localJob.run(["lookup", mode], 4, current.text ?? "")) return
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
      cache = result
      pending?.reply(result)
      pending = null
    }
    if (job?.reply) job.reply(result)
    if (pending && !debounce.running) Qt.callLater(lookup.start)
  }

  readonly property Timer debounce: Timer { interval: 65; onTriggered: lookup.start() }
  readonly property Process worker: Process {
    command: {
      const mode = lookup.mode
      const limit = ["timeout", "--kill-after=1"]
      if (mode === "catalog") return [...limit, "15", lookup.helper, mode]
      const seconds = ["define", "tr"].includes(mode) ? "7" : "4"
      if (Quickshell.env("QS_BACKEND") === "rust"
          && ["emoji", "unicode", "keywords", "zeal", "file", "base64", "tz", "define", "tr", "fx"].includes(mode)) {
        const binary = mode === "emoji" ? "qs-picker" : "qs-lookup"
        return [...limit, seconds, Quickshell.shellPath("backend/target/release/" + binary), mode]
      }
      return [...limit, seconds, "python3", "-B", lookup.helper, mode]
    }
    stdinEnabled: ["tz", "unicode", "zeal", "file", "base64", "define", "tr"].includes(lookup.mode)
    onStarted: if (stdinEnabled) write(JSON.stringify(lookup.current?.text ?? "") + "\n")
    stdout: StdioCollector { id: output }
    onExited: (code, status) => lookup.finish(!code && !status, output.text)
  }
}
