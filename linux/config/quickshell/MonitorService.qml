import QtQuick
import Quickshell
import Quickshell.Io

QtObject {
  id: service
  property var backend: null
  property bool watching: false
  property bool refreshQueued: false
  readonly property BackendChannel events: BackendChannel {
    backend: service.backend
    module: "displays"
    active: service.visible || service.pending
    onReceived: event => {
      service.watching = true
      if (event === "changed" && service.reading) service.refreshQueued = true
      else service.refresh()
    }
    onInterrupted: service.watching = false
    onActiveChanged: if (!active) service.watching = false
  }
  readonly property var helper: Quickshell.env("QS_BACKEND") === "rust"
    ? [Quickshell.shellPath("backend/target/release/qs-backend"), "monitors"]
    : ["python3", Quickshell.env("HOME") + "/dotfiles/linux/config/system-settings/monitors.py"]
  property bool visible: false
  property bool busy: false
  property string error: ""
  property string action: ""
  property var linkDetails: null
  property var snapshot: ({ outputs: [], profiles: [], automatic: true, pending: null, session: Quickshell.env("XDG_SESSION_TYPE") || "x11" })
  property var draft: []
  property bool dirty: false
  property string selectedProfile: ""
  property int selectedOutput: 0
  onSelectedOutputChanged: linkDetails = null
  property double now: Date.now() / 1000
  readonly property int secondsLeft: snapshot.pending ? Math.max(0, Math.ceil(snapshot.pending.deadline - now)) : 0
  readonly property var output: draft[selectedOutput] || null
  readonly property var connectedOutput: output ? snapshot.outputs.find(o => o.connector === output.connector || output.identity && o.identity === output.identity) : null
  readonly property bool pending: !!snapshot.pending
  property bool resetAfterRead: false
  property bool preserveProfileAfterRead: false
  property var queuedCommand: null
  property string previousTopology: ""
  property string lastSnapshotText: ""
  onVisibleChanged: { if (visible && !events.enabled) refresh() }

  property bool awaitingSnapshot: false
  readonly property bool reading: awaitingSnapshot || reader.running
  readonly property BackendChannel snapshots: BackendChannel {
    backend: service.backend
    module: "monitor-snapshot"
    active: service.visible || service.pending || service.awaitingSnapshot
    onReceived: reply => {
      if (!service.awaitingSnapshot) return
      service.awaitingSnapshot = false
      service.finishRead(reply?.text ?? "", typeof reply?.text !== "string", reply?.error ?? "")
    }
    onInterrupted: {
      if (!service.awaitingSnapshot) return
      service.awaitingSnapshot = false
      service.reader.running = true
    }
  }

  function refresh() {
    if (reading || writer.running) return
    if (snapshots.request({})) awaitingSnapshot = true
    else reader.running = true
  }

  function resetDraft(preserveProfile = false) {
    const initial = draft.length === 0
    // Edits and moves replace output objects. Share read-only mode lists.
    draft = snapshot.outputs.slice()
    dirty = false
    if (!preserveProfile) selectedProfile = ""
    selectedOutput = Math.min(selectedOutput, Math.max(0, draft.length - 1))
    if (initial) selectedOutput = Math.max(0, draft.findIndex(o => o.enabled))
  }

  function chooseProfile(name) {
    const profile = snapshot.profiles.find(p => p.name === name)
    if (!profile)
      return
    draft = profile.outputs.map(saved => {
      const actual = snapshot.outputs.find(o => saved.identity ? o.identity === saved.identity : o.connector === saved.connector)
      return Object.assign({}, saved, { connector: actual ? actual.connector : saved.connector })
    })
    selectedProfile = name
    selectedOutput = 0
    dirty = profile.current !== true
  }

  function activateProfile(name) {
    if (busy || pending || dirty)
      return
    const profile = snapshot.profiles.find(p => p.name === name)
    if (!profile || !profile.available || profile.session !== snapshot.session) {
      action = "apply"
      error = profile?.reason || "This profile's displays are not detected."
      return
    }
    if (profile.current)
      return
    chooseProfile(name)
    run("apply", JSON.stringify(draft))
  }

  function edit(key, value) {
    if (!output || busy || pending || output[key] === value)
      return
    draft = draft.map((o, index) => index === selectedOutput ? Object.assign({}, o, { [key]: value })
      : key === "primary" && value ? Object.assign({}, o, { primary: false }) : o)
    dirty = true
  }

  function size(output) {
    const dimensions = output.mode.split("x").map(Number)
    const rotated = output.rotation === "left" || output.rotation === "right"
    return { width: dimensions[rotated ? 1 : 0] / output.scale, height: dimensions[rotated ? 0 : 1] / output.scale }
  }

  function snap(index, x, y) {
    const current = draft[index]
    const dimensions = size(current)
    x = Math.max(0, Math.round(x))
    y = Math.max(0, Math.round(y))
    for (let i = 0; i < draft.length; i++) {
      if (i === index || !draft[i].enabled)
        continue
      const other = draft[i]
      const bounds = size(other)
      for (const edge of [other.x, other.x + bounds.width, other.x - dimensions.width])
        if (Math.abs(edge - x) < 100) x = Math.max(0, Math.round(edge))
      for (const edge of [other.y, other.y + bounds.height, other.y - dimensions.height])
        if (Math.abs(edge - y) < 100) y = Math.max(0, Math.round(edge))
    }
    return { x, y }
  }

  function move(index, x, y) {
    const position = snap(index, x, y)
    draft = draft.map((o, i) => i === index ? Object.assign({}, o, position) : o)
    dirty = true
  }

  function run(action, value = "", extra = "") {
    if (busy || writer.running)
      return
    error = ""
    service.action = action
    busy = true
    queuedCommand = [...helper, action, value, extra]
    writer.action = action
    if (!reading) {
      writer.command = queuedCommand
      queuedCommand = null
      writer.running = true
    }
  }

  function save(name, replaceName, preferred) {
    run("save", JSON.stringify({ name: name.trim(), session: snapshot.session, preferred: preferred,
      outputs: draft.map(o => ({ connector: o.connector, identity: o.identity, enabled: o.enabled,
        mode: o.mode, rate: o.rate, scale: o.scale, rotation: o.rotation, x: o.x, y: o.y, primary: o.primary,
        bitDepth: o.bitDepth })) }), replaceName)
  }

  function acceptSnapshot(text, failed, diagnostics) {
    const duplicate = text && text === service.lastSnapshotText
    let next = duplicate ? service.snapshot : null
    if (!failed && !duplicate) {
      try { next = JSON.parse(text) }
      catch (_) { next = null }
    }
    if (failed || !Array.isArray(next?.outputs) || !Array.isArray(next.profiles)
        || next.session !== service.snapshot.session
        || (next.pending !== null && (typeof next.pending?.token !== "string" || !next.pending.token || !Number.isFinite(next.pending.deadline)))
        || (!duplicate && next.outputs.some(o => !o?.connector || typeof o.mode !== "string" || !(o.scale > 0)))) {
      if (!service.busy && (!service.error || service.action === "read")) {
        service.action = "read"
        service.error = diagnostics.trim() || "Could not read monitor configuration."
      }
      return
    }
    if (service.action === "read") {
      service.error = ""
      service.action = ""
    }

    // A requested reload must reset the draft even if the hardware hasn't changed.
    if (!duplicate) {
      const topology = JSON.stringify(next.outputs.map(o => o.identity || o.connector).sort())
      if (service.dirty && service.previousTopology && topology !== service.previousTopology) {
        service.action = ""
        service.error = "Connected displays changed. Reload the current layout before applying."
      }
      const ended = service.snapshot.pending && !next.pending
      const outputsChanged = JSON.stringify(service.snapshot.outputs) !== JSON.stringify(next.outputs)
      if (outputsChanged)
        service.linkDetails = null
      service.snapshot = next
      service.lastSnapshotText = text
      service.previousTopology = topology
      if (!service.resetAfterRead && (ended || (!service.dirty && outputsChanged)))
        service.resetDraft(!ended)
    }
    if (service.resetAfterRead) {
      service.resetDraft(service.preserveProfileAfterRead)
      if (!service.action)
        service.error = ""
      service.resetAfterRead = false
      service.preserveProfileAfterRead = false
    }
  }

  function finishRead(text, failed, diagnostics) {
    acceptSnapshot(text, failed, diagnostics)
    const again = refreshQueued
    refreshQueued = false
    if (queuedCommand) {
      writer.command = queuedCommand
      queuedCommand = null
      writer.running = true
    } else if (again) refresh()
  }

  property Process reader: Process {
    command: [...service.helper, "snapshot"]
    stdout: StdioCollector { id: snapshotOutput }
    stderr: StdioCollector { id: snapshotErrors }
    onExited: (code, status) => {
      service.finishRead(snapshotOutput.text, code !== 0 || status !== 0, snapshotErrors.text)
    }
  }
  property Process writer: Process {
    property string action: ""
    stdout: StdioCollector {
      onStreamFinished: {
        if (service.writer.action === "details") {
          try { service.linkDetails = JSON.parse(text) }
          catch (_) { service.error = "Could not read display link details." }
        }
      }
    }
    stderr: StdioCollector { onStreamFinished: { if (text.trim()) service.error = text.trim() } }
    onExited: code => {
      service.busy = false
      if (code === 0 && ["keep", "revert", "delete", "import", "rename"].includes(action))
        service.resetAfterRead = true
      service.preserveProfileAfterRead = code === 0 && action === "keep"
      service.refresh()
    }
  }
  property Timer poll: Timer {
    interval: 2000
    running: (service.visible || service.pending) && (!service.watching || service.action === "read")
    repeat: true
    onTriggered: service.refresh()
  }
  property Timer countdown: Timer {
    interval: 250
    running: service.pending
    repeat: true
    onTriggered: service.now = Date.now() / 1000
  }
}
