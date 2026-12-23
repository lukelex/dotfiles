pragma ComponentBehavior: Bound

import QtQuick
import QtCore
import Quickshell
import Quickshell.Io
import "Kmonad.js" as Kmonad
import "StatePaths.js" as State

QtObject {
  id: root
  readonly property string binary: Quickshell.env("HOME") + "/.local/bin/kmonad-device-manager"
  property var backend: null
  readonly property bool resident: backend?.enabled ?? false
  property bool pendingRequest: false
  property bool pendingRecovery: false
  property bool pendingSnapshot: false
  readonly property BackendChannel channel: BackendChannel {
    backend: root.backend
    module: "kmonad"
    active: true
    onStarted: { if (root.pageActive) root.refresh() }
    onReceived: message => root.receive(message)
    onInterrupted: {
      if (root.pendingRequest) root.complete(null, "Keyboard request interrupted.")
      if (root.pendingRecovery) root.recoveryError = "Service request interrupted."
      root.pendingSnapshot = false
      root.pendingRecovery = false
      root.pendingRequest = false
      root.recovery = ""
      root.receive({ kind: "disconnected" })
    }
  }
  property bool pageActive: false
  property var failedMappings: null
  readonly property Settings local: Settings {
    id: store
    location: State.local("kmonad.conf")
    property string namesJson: "{}"
  }
  readonly property var names: Kmonad.parse(store.namesJson) || ({})
  property string health: "Checking KMonad Device Manager…"
  property string missing: ""
  property var report: null
  readonly property int identifyTimeout: 15
  property double deadline: 0
  property int secondsLeft: 0
  property bool failed: false
  property string targetId: ""
  property string feedback: ""
  property string operationId: ""
  property bool available: false
  property string serverId: ""
  property var capabilities: []
  readonly property string unit: "kmonad-device-manager.service"
  property string recovery: ""
  property string recoveryError: ""
  property int retryDelay: 1500
  property int generation: 0
  property bool healthy: false
  property bool busy: requesting || operationId !== "" || recovering
  property var entries: []
  readonly property bool refreshing: pendingSnapshot || snapshot.running
  readonly property bool recovering: pendingRecovery || serviceJob.running
  readonly property bool requesting: pendingRequest || request.running
  property int snapshotEpoch: 0
  property int unitEpoch: 0
  property string requestServer: ""
  property bool diagnosticRequest: false
  readonly property bool diagnosing: requesting && diagnosticRequest

  function rename(id, text) {
    if (!entries.some(row => !row.mapping && row.id === id)) return
    store.namesJson = JSON.stringify(Kmonad.renamed(names, id, text))
    store.sync()
  }

  function observeFailures(rows) {
    const changes = Kmonad.failures(failedMappings, rows)
    failedMappings = changes.ids
    if (!changes.added.length) return
    const title = changes.added.length === 1 ? "Keyboard mapping failed" : "Keyboard mappings failed"
    const body = Kmonad.failureMessage(changes.added)
    if (!backend?.postNotice("keyboard", title, body))
      Quickshell.execDetached(["timeout", "5", "notify-send", "-a", "KMonad", "-u", "normal", "--", title, body])
  }

  function identify(id) {
    run(id, ["identify", "start", id, "--timeout", String(identifyTimeout)])
  }

  function cancelIdentification() {
    if (operationId) run(targetId, ["identify", "cancel", operationId])
  }

  function toggleMapping(row) {
    if (row.managed) run(row.id, ["config", row.enabled ? "disable" : "enable", row.id, String(row.revision)])
  }

  function diagnose() { run("", ["--doctor"]) }

  function refresh() {
    if (recovering) return
    if (resident) {
      channel.request({ kind: "refresh", active: pageActive })
      return
    }
    reconnect.stop()
    if (snapshot.running) {
      refreshTimer.restart()
      return
    }
    snapshotEpoch = generation
    snapshot.running = true
  }

  function showSetup(packages) {
    ++generation
    missing = packages
    reconnect.stop()
    refreshTimer.stop()
    expiry.stop()
    events.running = false
    available = false
    healthy = false
    recovery = ""
    recoveryError = ""
    report = null
    operationId = ""
    serverId = ""
    capabilities = []
    entries = []
  }

  function retry() {
    reconnect.interval = retryDelay
    reconnect.restart()
    retryDelay = Math.min(pageActive ? 15000 : 60000, retryDelay * 2)
  }

  function recover() {
    if (!recovery || busy || healthy) return
    ++generation
    reconnect.stop()
    refreshTimer.stop()
    recoveryError = ""
    report = null
    health = recovery === "start" ? "Starting KMonad Device Manager…" : "Restarting KMonad Device Manager…"
    if (resident) {
      pendingRecovery = channel.request({ kind: "recover", action: recovery })
      recovery = ""
      available = false
      if (!pendingRecovery) recoveryError = "Service request unavailable."
      return
    }
    serviceJob.command = ["timeout", "45", "systemctl", "--user", recovery, unit]
    recovery = ""
    available = false
    serviceJob.running = true
    events.running = false
  }

  function accept(data) {
    const rows = Kmonad.rows(data)
    available = !!rows
    healthy = available && data.health.healthy
    if (healthy) {
      recovery = ""
      recoveryError = ""
      retryDelay = 1500
      reconnect.stop()
    } else if (!resident) {
      if (pageActive && !unitState.running) {
        unitEpoch = generation
        unitState.running = true
      }
      retry()
    }
    if (!rows) {
      serverId = ""
      capabilities = []
      health = "KMonad Device Manager unavailable. Retrying automatically…"
      return
    }
    health = data.health.healthy ? "Running"
      : data.health.reason || "KMonad Device Manager needs attention."
    entries = rows
    observeFailures(rows)
    if (operationId) {
      const op = data.operations?.find(item => item.id === operationId)
      if (op) finish(op)
    }
    const cursor = data.event_cursor
    if (serverId !== cursor.server_id) {
      serverId = cursor.server_id
      capabilities = []
      operationId = ""
      expiry.stop()
      feedback = ""
      if (events.running) events.running = false
    }
    if (resident) return
    if (pageActive && !metadata.running && !capabilities.length) metadata.running = true
    if (!events.running) {
      // The rollback path must also survive abrupt shell exits. Check for
      // reparenting before setpriv armed the signal; exec keeps the same PID.
      events.command = ["setpriv", "--pdeathsig", "KILL", "/bin/sh", "-c",
        'test "$PPID" = "$0" && exec "$@"', String(Quickshell.processId),
        binary, "events", "subscribe", "--after", String(cursor.event_id),
        "--server", cursor.server_id, "--json"]
      events.running = true
    }
  }

  function run(id, args) {
    if (requesting || (operationId && args[1] !== "cancel")) return
    if (id) {
      clearFeedback.stop()
      targetId = id
      failed = false
      feedback = "Working…"
    }
    diagnosticRequest = !id
    requestServer = serverId
    if (resident) {
      pendingRequest = channel.request({ kind: "request", server: serverId, args: args })
      if (!pendingRequest) complete(null, "Keyboard request unavailable.")
      return
    }
    request.command = ["timeout", "15", binary, ...args, "--json"]
    request.running = true
  }

  function receive(message) {
    switch (message.kind) {
    case "refreshing":
      pendingSnapshot = true
      break
    case "snapshot":
      pendingSnapshot = false
      if (pendingRecovery) return
      if (message.missing) {
        showSetup(message.missing)
        return
      }
      missing = ""
      accept(message.data)
      recovery = message.recovery
      capabilities = message.capabilities
      break
    case "disconnected":
      available = false
      healthy = false
      health = "Reconnecting to KMonad Device Manager…"
      break
    case "result":
      pendingRequest = false
      complete(message.data, message.error)
      break
    case "recovered":
      pendingRecovery = false
      recoveryError = message.error
      health = "Checking KMonad Device Manager…"
      break
    }
  }

  function complete(data, error) {
    if (missing) return
    if (diagnosticRequest) {
      if (pageActive) report = Kmonad.diagnostics(data)
    } else if (requestServer === serverId) {
      if (data?.operation) {
        const starting = !operationId
        finish(data.operation)
        if (starting && operationId && !pageActive) Qt.callLater(cancelIdentification)
      } else {
        failed = true
        feedback = error || "Keyboard action failed."
      }
      if (!resident) refreshTimer.restart()
    }
  }

  function finish(op) {
    if (op.resource?.id !== targetId || !op.id || (operationId && operationId !== op.id)) {
      failed = true
      feedback = "Unexpected operation response."
      return
    }
    if (op.kind === "identify" && ["queued", "running", "waiting", "cancelling"].includes(op.state)) {
      if (!operationId) {
        deadline = (Date.parse(op.started_at) || Date.now()) + identifyTimeout * 1000
        secondsLeft = Math.max(0, Math.ceil((deadline - Date.now()) / 1000))
        expiry.restart()
      }
      operationId = op.id
      feedback = ""
    } else {
      expiry.stop()
      operationId = ""
      failed = !["succeeded", "cancelled"].includes(op.state)
      feedback = op.state === "cancelled" ? "Identification cancelled"
        : failed ? (/timeout|timed_out/.test(op.reason_code) ? "No keypress detected." : op.reason || "Action failed.")
        : op.kind === "identify" ? "Keyboard identified" : ""
      if (!failed) clearFeedback.restart()
    }
  }

  // Keep one event stream for failure alerts. Interactive work belongs to the page.
  Component.onCompleted: { if (!resident) refresh() }
  onPageActiveChanged: {
    if (pageActive) {
      retryDelay = 1500
      refresh()
    } else {
      cancelIdentification()
      if (resident) channel.request({ kind: "page", active: false })
      report = null
      feedback = ""
    }
  }
  Component.onDestruction: {
    if (events.running) events.signal(9)
    if (!resident && operationId)
      Quickshell.execDetached(["timeout", "3", binary, "identify", "cancel", operationId])
  }
  property Timer refreshTimer: Timer { interval: 150; onTriggered: root.refresh() }
  property Timer clearFeedback: Timer { interval: 3500; onTriggered: root.feedback = "" }
  property Timer countdown: Timer {
    running: root.operationId !== ""
    interval: 250
    repeat: true
    onTriggered: root.secondsLeft = Math.max(0, Math.ceil((root.deadline - Date.now()) / 1000))
  }
  property Process unitState: Process {
    command: ["timeout", "3", "systemctl", "--user", "show", root.unit,
      "--property=LoadState,ActiveState,CanStart,CanStop"]
    stdout: StdioCollector { id: properties }
    onExited: code => {
      if (root.unitEpoch === root.generation && !root.healthy)
        root.recovery = code === 0 ? Kmonad.recoveryAction(properties.text, root.available) : ""
    }
  }
  property Process serviceJob: Process {
    stderr: StdioCollector { id: serviceErrors }
    onExited: code => {
      if (code !== 0)
        root.recoveryError = serviceErrors.text.trim() || "Service action failed or timed out."
      root.retryDelay = 1500
      root.health = "Checking KMonad Device Manager…"
      root.refreshTimer.restart()
    }
  }
  property Timer expiry: Timer {
    interval: (root.identifyTimeout + 2) * 1000
    onTriggered: {
      root.operationId = ""
      root.failed = true
      root.feedback = "Identification result unavailable."
      root.refresh()
    }
  }
  property Process metadata: Process {
    command: ["timeout", "5", root.binary, "manager", "get", "--json"]
    stdout: StdioCollector { id: info }
    onExited: code => {
      const data = Kmonad.parse(info.text)
      if (!code && data?.server_id === root.serverId && Array.isArray(data.capabilities))
        root.capabilities = data.capabilities.filter(c => c.available === true).map(c => c.name)
      else if (root.available && data?.server_id && data.server_id !== root.serverId)
        root.refreshTimer.restart()
    }
  }
  property Process snapshot: Process {
    // Check both prerequisites even when the manager cannot start. Keep normal
    // CLI failures distinct from an incomplete installation.
    command: ["timeout", "5", "/bin/sh", "-c",
      'missing=0; command -v kmonad >/dev/null || missing=1; '
      + 'test -x "$1" || missing=$((missing + 2)); '
      + 'if test "$missing" != 0; then exit $((80 + missing)); fi; '
      + 'exec "$1" snapshot --json', "kmonad-check", root.binary]
    stdout: StdioCollector { id: state }
    onExited: code => {
      if (root.snapshotEpoch !== root.generation) return
      if (code >= 81 && code <= 83) {
        root.showSetup(["KMonad", "KMonad Device Manager", "KMonad and KMonad Device Manager"][code - 81])
        return
      }
      root.missing = ""
      root.accept(code === 0 ? Kmonad.parse(state.text) : null)
    }
  }
  property Process events: Process {
    stdout: SplitParser {
      onRead: line => {
        if (!root.refreshTimer.running) root.refreshTimer.start()
      }
    }
    onExited: {
      if (root.serviceJob.running || root.missing) return
      root.available = false
      root.healthy = false
      root.health = "Reconnecting to KMonad Device Manager…"
      root.retry()
    }
  }
  property Timer reconnect: Timer { interval: 1500; onTriggered: root.refresh() }
  property Process request: Process {
    stdout: StdioCollector { id: result }
    stderr: StdioCollector { id: errors }
    onExited: code => {
      root.complete(Kmonad.parse(result.text), Kmonad.parse(errors.text)?.error?.message)
    }
  }
}
