pragma ComponentBehavior: Bound

import QtQml

QtObject {
  id: job
  required property var backend
  property int generation: 0
  readonly property bool running: generation !== 0
  signal finished(int code, string text, string error)

  // A false return means nothing was dispatched. Never retry a lost reply:
  // the original operation may already have changed desktop state.
  function run(args, timeoutSeconds, payload = {}) {
    if (running || !backend?.ready || !backend.actions) return false
    const id = ++backend.serial
    if (!backend.send("action", id, "start", { args, payload })) return false
    generation = id
    deadline.interval = timeoutSeconds * 1000
    deadline.restart()
    return true
  }

  function cancel() {
    if (!running) return
    const id = generation
    generation = 0
    deadline.stop()
    if (backend?.ready) backend.send("action", id, "stop")
  }

  function complete(code, text, error) {
    if (!running) return
    deadline.stop()
    generation = 0
    finished(code, text, error)
  }

  readonly property Timer deadline: Timer {
    onTriggered: {
      job.cancel()
      job.finished(124, "", "Request timed out.")
    }
  }
  readonly property Connections events: Connections {
    target: job.running ? job.backend : null
    function onReadyChanged() {
      if (!job.backend?.ready) job.complete(1, "", "Backend disconnected.")
    }
    function onFrame(message) {
      if (message.module !== "action" || message.generation !== job.generation) return
      if (message.event === "data") {
        const result = message.data
        job.complete(result.code, result.text, result.error)
      } else {
        job.complete(1, "", "Backend action failed.")
      }
    }
  }
  Component.onDestruction: cancel()
}
