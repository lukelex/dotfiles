import QtQuick
import Quickshell
import Quickshell.Io

QtObject {
  id: preferences
  readonly property BackendService backend: BackendService {}
  readonly property string helper: Quickshell.env("HOME") + "/dotfiles/linux/config/system-settings/settings.py"
  readonly property string path: Quickshell.env("DOTFILES_PREFERENCES") || Quickshell.env("HOME") + "/dotfiles/linux/config/system-settings/preferences.json"
  property var data: ({})
  property var fields: []
  property bool ready: false
  property string error: ""
  property var errorKeys: []
  property var retryCommand: []
  function retryApply() {
    if (busy || !error || !retryCommand.length) return
    queue.push(retryCommand)
    runNext()
  }
  property var activeKeys: []
  property var queue: []
  property bool busy: false
  property var x11Input: ({ devices: [], keys: [], error: "Detecting X11 pointing devices…" })

  readonly property bool x11: Quickshell.env("XDG_SESSION_TYPE") === "x11"
  property bool watchingInput: false
  property var current: []
  property int requestId: 0
  property int acceptedDescription: 0
  signal profileFinished(int id, string text, string diagnostics)
  property int profileId: 0
  function profile(action, url, keys) {
    if ((backend.enabled && !settingsChannel.generation) || profileId) return 0
    profileId = ++backend.serial
    queue.push(["profiles", action, url, keys])
    Qt.callLater(preferences.runNext)
    return profileId
  }
  readonly property BackendChannel settingsChannel: BackendChannel {
    backend: preferences.backend
    module: "preferences"
    active: true
    onStarted: {
      preferences.acceptedDescription = 0
      preferences.reloadPending = true
      preferences.runNext()
    }
    onReceived: payload => {
      if (!preferences.current.length || payload?.id !== preferences.requestId) return
      if (typeof payload.text !== "string" || typeof payload.error !== "string")
        preferences.complete("", "Invalid preferences response.")
      else
        preferences.complete(payload.unchanged === true && preferences.acceptedDescription
          ? preferences.lastDescription : payload.text, payload.error)
    }
    onInterrupted: {
      // A lost acknowledgement can follow a committed edit. Re-read, never replay it.
      if (preferences.current.length)
        preferences.complete("", "Preferences service interrupted. Check the saved settings.")
    }
  }
  readonly property BackendChannel inputChannel: BackendChannel {
    backend: preferences.backend
    module: "x11-input"
    active: preferences.x11
    onReceived: payload => {
      if (payload === "ready") preferences.watchingInput = true
      if (payload?.snapshot) {
        inputProbe.reconnected = payload.reconnected === true
        preferences.acceptInput(JSON.stringify(payload.snapshot))
      }
    }
    onInterrupted: preferences.watchingInput = false
  }
  property Process inputEvents: Process {
    command: ["python3", "-S", Quickshell.env("HOME") + "/dotfiles/linux/config/system-settings/x11_input.py"]
    running: preferences.x11 && !preferences.backend.enabled
    stdout: SplitParser {
      onRead: line => {
        if (line === "changed") preferences.hotplug.restart()
      }
    }
  }
  // Reconnecting quickly can reuse both the device ID and the kernel path.
  property Timer hotplug: Timer {
    interval: 250
    onTriggered: {
      if (preferences.inputReader.running) {
        preferences.hotplug.restart()
        return
      }
      inputProbe.reconnected = true
      preferences.inputReader.running = true
    }
  }
  property Timer inputRefresh: Timer {
    interval: (preferences.inputEvents.running || preferences.watchingInput) ? 60000 : 10000
    running: preferences.x11 && (!preferences.backend.enabled || !preferences.watchingInput)
    repeat: true
    triggeredOnStart: !preferences.backend.enabled
    onTriggered: {
      if (preferences.backend.enabled) {
        if (!preferences.current.length && preferences.settingsChannel.generation) {
          preferences.queue.push(["describe-input"])
          preferences.runNext()
        }
      } else if (!preferences.inputReader.running && !preferences.hotplug.running) {
        inputProbe.reconnected = false
        preferences.inputReader.running = true
      }
    }
  }
  property Process inputReader: Process {
    id: inputProbe
    property bool reconnected: false
    command: ["timeout", "--kill-after=1s", "15s", "python3", "-S", preferences.helper, "describe-input"]
    stdout: StdioCollector {
      onStreamFinished: {
        if (!preferences.watchingInput) preferences.acceptInput(text)
      }
    }
  }

  function acceptInput(text) {
    let result
    try {
      result = JSON.parse(text)
      if (!Array.isArray(result.devices) || !Array.isArray(result.keys) || typeof result.error !== "string")
        throw new Error("Invalid input description")
    } catch (_) {
      result = { devices: [], keys: [], error: "Could not detect X11 pointing devices." }
    }
    const previous = preferences.x11Input
    const changed = JSON.stringify(result.devices) !== JSON.stringify(previous.devices)
    if (changed || result.error !== previous.error || JSON.stringify(result.keys) !== JSON.stringify(previous.keys))
      preferences.x11Input = result

    // A matching snapshot after reconnect can still need device settings reapplied.
    if ((changed || inputProbe.reconnected) && preferences.ready && !result.error && result.keys.length > 0
        && !preferences.hotplug.running && !preferences.queue.some(command => command[0] === "apply-x11-input")) {
      preferences.queue.push(["apply-x11-input"])
      preferences.runNext()
    }
  }

  function value(key, fallback) {
    const parts = key.split(".")
    return data[parts[0]]?.[parts[1]] ?? fallback
  }

  function setValue(key, value) {
    const changes = {}
    changes[key] = value
    setMany(changes)
  }

  function applySection(section) {
    queue.push(["apply", section])
    runNext()
  }

  function matches(values) {
    return Object.keys(values).every(key => preferences.value(key, undefined) === values[key])
  }

  function guardedEdit(expected, changes) {
    if (!ready || busy || !matches(expected)) return false
    queue.push(["patch", JSON.stringify(changes), JSON.stringify(expected)])
    Qt.callLater(preferences.runNext)
    return true
  }

  function needsApply(section, previous, next) {
    if (section === "display")
      return ["dayTemperature", "nightTemperature", "latitude", "longitude"]
        .some(key => previous[key] !== next[key])
    return JSON.stringify(previous) !== JSON.stringify(next)
  }

  function setMany(changes) {
    if (!ready || Object.keys(changes).length === 0)
      return
    // Only combine adjacent edits within a section. An explicit apply is a barrier.
    const last = queue[queue.length - 1]
    const pending = last?.[0] === "patch" && last.length === 2 ? JSON.parse(last[1]) : null
    const keys = Object.keys(changes)
    const section = keys[0].split(".")[0]
    if (pending && keys.concat(Object.keys(pending)).every(key => key.startsWith(section + ".")))
      last[1] = JSON.stringify(Object.assign(pending, changes))
    else
      queue.push(["patch", JSON.stringify(changes)])
    Qt.callLater(preferences.runNext)
  }

  function runNext() {
    if (current.length || (!reloadPending && !queue.length)) return
    if (backend.enabled && !settingsChannel.generation) return
    current = reloadPending ? ["describe"] : queue.shift()
    reloadPending = false
    const action = current[0]
    if (action !== "describe" && action !== "describe-input" && action !== "profiles") {
      busy = true
      activeKeys = action === "patch" ? Object.keys(JSON.parse(current[1]))
        : action === "apply" ? [current[1]] : ["input"]
    }
    if (backend.enabled) {
      const request = { id: ++requestId, command: current }
      if (action === "describe" && acceptedDescription)
        request.previous = acceptedDescription
      // Oversized frames are discarded before the server can route a reply.
      const bytes = encodeURIComponent(JSON.stringify(request)).replace(/%../g, "x").length
      if (bytes > 65536 - 128)
        complete("", "Preferences edit is too large. Save fewer changes at once.")
      else if (!settingsChannel.request(request))
        complete("", "Could not send preferences request.")
    } else if (action === "describe") {
      reader.running = true
    } else {
      writer.command = action === "profiles"
        ? ["python3", "-B", Quickshell.env("HOME") + "/dotfiles/linux/config/system-settings/profiles.py"].concat(current.slice(1))
        : ["python3", helper].concat(current)
      writer.running = true
    }
  }

  function complete(text, diagnostics) {
    const action = current[0]
    if (action === "profiles") {
      profileFinished(profileId, text, diagnostics)
      profileId = 0
    } else if (action === "describe") {
      if (acceptSnapshot(text, !!diagnostics, diagnostics) && backend.enabled)
        acceptedDescription = requestId
    } else if (action === "describe-input") {
      if (!watchingInput) {
        inputProbe.reconnected = false
        acceptInput(diagnostics ? JSON.stringify({ devices: [], keys: [], error: diagnostics }) : text)
      }
    } else {
      if (diagnostics) {
        errorKeys = activeKeys.slice()
        retryCommand = action === "patch" ? [] : current
        error = diagnostics.trim()
      } else if (activeKeys.some(key => errorKeys.includes(key))) {
        errorKeys = []
        retryCommand = []
        error = ""
      }
      if (action === "patch") {
        reloadTimer.stop()
        reloadPending = true
      }
    }
    current = []
    if (!reloadPending || (backend.enabled && !settingsChannel.generation)) busy = false
    runNext()
  }

  property bool reloadPending: false
  property FileView watcher: FileView {
    path: preferences.path
    watchChanges: true
    onFileChanged: preferences.reloadTimer.restart()
  }
  property Timer reloadTimer: Timer {
    interval: 100
    onTriggered: {
      preferences.reloadPending = true
      preferences.runNext()
    }
  }
  // The file watcher and a completed patch can report the same validated read.
  property string lastDescription: ""

  function acceptSnapshot(text, failed, diagnostics) {
    const initial = !preferences.ready
    const duplicate = !initial && text === preferences.lastDescription
    let result
    if (!failed && !duplicate) {
      try {
        result = JSON.parse(text)
        if (!initial && result?.reuseFields === true && preferences.acceptedDescription)
          result.fields = preferences.fields
      } catch (_) {
        result = null
      }
    }
    const valid = duplicate || (Array.isArray(result?.fields) && result.fields.length > 0
      && result.data?.version === 1 && result.data.display && result.data.idle && result.data.input)
    if (failed || !valid) {
      preferences.errorKeys = []
      preferences.error = diagnostics.trim() || "Could not load preferences. Check preferences.json and run settings.py validate."
      return
    }

    // Successful reads clear load errors, never errors from a specific edit.
    if (!preferences.errorKeys.length)
      preferences.error = ""
    if (duplicate)
      return true

    const previous = preferences.data
    preferences.fields = result.fields
    preferences.data = result.data
    preferences.ready = true
    preferences.lastDescription = text
    for (const section of ["display", "idle", "input"]) {
      if (initial ? section === "input" : preferences.needsApply(section, previous[section], result.data[section]))
        preferences.queue.push(["apply", section])
    }
    if (preferences.x11 && preferences.x11Input.keys.length > 0
        && (initial || JSON.stringify(previous.input) !== JSON.stringify(result.data.input)))
      preferences.queue.push(["apply-x11-input"])
    return true
  }

  property Process reader: Process {
    command: ["timeout", "--kill-after=1s", "15s", "python3", "-S", preferences.helper, "describe"]
    stdout: StdioCollector { id: descriptionOutput }
    stderr: StdioCollector { id: descriptionErrors }
    onExited: (exitCode, exitStatus) => {
      preferences.complete(descriptionOutput.text, exitCode !== 0 || exitStatus !== 0
        ? descriptionErrors.text.trim() || "Could not load preferences." : "")
    }
  }
  property Process writer: Process {
    stdout: StdioCollector { id: writeOutput }
    stderr: StdioCollector { id: writeErrors }
    onExited: (code, status) => {
      preferences.complete(preferences.current[0] === "profiles" ? writeOutput.text : "", code !== 0 || status !== 0
        ? writeErrors.text.trim() || "Could not update preferences." : "")
    }
  }
  Component.onCompleted: {
    if (!backend.enabled) {
      reloadPending = true
      runNext()
    }
  }
}
