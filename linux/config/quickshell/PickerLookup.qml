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

  function request(text, reply) {
    if (cache) return reply(cache)
    pending = { text, reply }
    if (mode === "emoji") start()
    else debounce.restart()
    return () => {
      debounce.stop()
      pending = null
      if (current) {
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
    worker.running = true
  }

  readonly property Timer debounce: Timer { interval: 65; onTriggered: lookup.start() }
  readonly property Process worker: Process {
    command: {
      const mode = lookup.mode
      const limit = ["timeout", "--kill-after=1"]
      if (mode === "catalog") return [...limit, "15", lookup.helper, mode]
      if (Quickshell.env("QS_BACKEND") === "rust"
          && ["emoji", "unicode", "keywords", "zeal", "file", "base64", "tz"].includes(mode)) {
        const binary = mode === "emoji" ? "qs-picker" : "qs-lookup"
        return [...limit, "4", Quickshell.shellPath("backend/target/release/" + binary), mode]
      }
      return [...limit, ["define", "tr"].includes(mode) ? "7" : "4", "python3", "-B", lookup.helper, mode]
    }
    stdinEnabled: ["tz", "unicode", "zeal", "file", "base64", "define", "tr"].includes(lookup.mode)
    onStarted: if (stdinEnabled) write(JSON.stringify(lookup.current?.text ?? "") + "\n")
    stdout: StdioCollector { id: output }
    onExited: (code, status) => {
      let result = null
      if (!code && !status) {
        try { result = JSON.parse(output.text) } catch (_) {}
      }
      const job = lookup.current
      lookup.current = null
      if (lookup.mode === "emoji" && Array.isArray(result)) {
        lookup.cache = result
        lookup.pending?.reply(result)
        lookup.pending = null
      }
      if (job?.reply) job.reply(result)
      if (lookup.pending && !lookup.debounce.running) Qt.callLater(lookup.start)
    }
  }
}
