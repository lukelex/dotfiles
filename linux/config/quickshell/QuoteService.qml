pragma ComponentBehavior: Bound

import QtQml
import Quickshell
import Quickshell.Io

QtObject {
  id: service

  required property var backend

  readonly property bool available: quote !== ""
  readonly property string quote: _snapshot.quote || ""
  readonly property string date: _snapshot.date || ""
  readonly property bool stale: available && date !== Qt.formatDate(new Date(_now * 1000), "yyyy-MM-dd")
  readonly property string error: _failure
  property bool panelVisible: false
  readonly property int retryAfter: Math.max(0, Math.ceil(_lastAttempt + 60 - _now))
  onPanelVisibleChanged: service._now = Date.now() / 1000
  property bool loading: false
  property var _snapshot: ({})
  property string _failure: ""
  property real _lastAttempt: 0
  property real _now: Date.now() / 1000

  function refresh(force = false) {
    const now = Date.now() / 1000
    service._now = now
    if (service.loading || now - service._lastAttempt < 60)
      return
    if (!force && service.available && service._snapshot.date === Qt.formatDate(new Date(now * 1000), "yyyy-MM-dd"))
      return
    service._lastAttempt = now
    service.loading = true
    service._failure = ""
    if (!service._action?.run(["quote"], 15))
      service._process.running = true
  }

  readonly property BackendAction _action: BackendAction {
    backend: service.backend
    onFinished: (code, text, error) => service._finish(text, code !== 0)
  }

  function _accept(text) {
    try {
      const quote = text.trim()
      if (!quote || quote.length > 1000 || /[<>\u0000-\u001f\u007f]/.test(quote))
        throw new Error("Invalid quote")
      service._snapshot = { quote, date: Qt.formatDate(new Date(Date.now()), "yyyy-MM-dd") }
      service._failure = ""
    } catch (_) {
      service._failure = "Quote snapshot unavailable."
    }
    service.loading = false
    service._now = Date.now() / 1000
  }

  readonly property string _quoteScript: Quickshell.env("HOME") + "/dotfiles/linux/scripts/lock-quote"
  readonly property Process _process: Process {
    command: Quickshell.env("QS_BACKEND") === "rust"
      ? [Quickshell.shellPath("backend/target/release/qs-backend"), "session-lock", "quote"]
      : [service._quoteScript]
    stdout: StdioCollector { id: output }
    onExited: (exitCode, exitStatus) => service._finish(output.text, exitCode !== 0 || exitStatus !== 0)
  }

  function _finish(text, failed) {
    if (!service.loading) return
    service._now = Date.now() / 1000
    if (!failed)
      service._accept(text)
    else {
      service._failure = "Quote unavailable."
      service.loading = false
    }
  }

  readonly property Timer _countdown: Timer {
    interval: 1000
    running: service.panelVisible && !service.loading && !!service.error && service.retryAfter > 0
    repeat: true
    onTriggered: service._now = Date.now() / 1000
  }

  function _refreshDelay() {
    const now = service._now * 1000
    const today = new Date(now)
    if (!service.available || service._snapshot.date !== Qt.formatDate(today, "yyyy-MM-dd"))
      return Math.max(1, Math.ceil((service._lastAttempt + 60) * 1000 - now))
    const midnight = new Date(today.getFullYear(), today.getMonth(), today.getDate() + 1)
    return Math.max(1, midnight.getTime() - now)
  }

  // Local midnight (including DST), or the retry deadline after a failed fetch.
  readonly property Timer _clock: Timer {
    interval: service._refreshDelay()
    running: service._lastAttempt > 0 && !service.loading
    repeat: true
    onTriggered: {
      service.refresh()
    }
  }

  readonly property Timer _timeout: Timer {
    interval: 15000
    running: service.loading && !service._action.running
    onTriggered: {
      service._process.running = false
      service._now = Date.now() / 1000
      service._failure = "Quote lookup timed out."
      service.loading = false
    }
  }
}
