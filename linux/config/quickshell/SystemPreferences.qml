import QtQuick
import Quickshell
import Quickshell.Io

QtObject {
  id: preferences
  readonly property string helper: Quickshell.env("HOME") + "/dotfiles/linux/config/system-settings/settings.py"
  readonly property string path: Quickshell.env("DOTFILES_PREFERENCES") || Quickshell.env("HOME") + "/dotfiles/linux/config/system-settings/preferences.json"
  property var data: ({})
  property var fields: []
  property bool ready: false
  property string error: ""
  property var errorKeys: []
  property var activeKeys: []
  property var queue: []
  property bool busy: false
  property var x11Input: ({ devices: [], keys: [], error: "Detecting X11 pointing devices…" })

  // Re-enumerate after hotplug; never retain device IDs in portable preferences.
  property Timer inputRefresh: Timer {
    interval: 10000
    running: Quickshell.env("XDG_SESSION_TYPE") === "x11"
    repeat: true
    triggeredOnStart: true
    onTriggered: { if (!preferences.inputReader.running) preferences.inputReader.running = true }
  }
  property Process inputReader: Process {
    command: ["python3", preferences.helper, "describe-input"]
    stdout: StdioCollector {
      onStreamFinished: {
        try {
          const result = JSON.parse(text)
          const changed = JSON.stringify(result.devices) !== JSON.stringify(preferences.x11Input.devices)
          preferences.x11Input = result
          if (changed && preferences.ready && result.keys.length > 0) {
            preferences.queue.push(["apply-x11-input"])
            preferences.runNext()
          }
        } catch (_) {
          preferences.x11Input = { devices: [], keys: [], error: "Could not detect X11 pointing devices." }
        }
      }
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

  function needsApply(section, previous, next) {
    if (section === "display")
      return ["dayTemperature", "nightTemperature", "latitude", "longitude"]
        .some(key => previous[key] !== next[key])
    return JSON.stringify(previous) !== JSON.stringify(next)
  }

  function setMany(changes) {
    if (!ready || Object.keys(changes).length === 0)
      return
    queue.push(["patch", JSON.stringify(changes)])
    runNext()
  }

  function runNext() {
    if (writer.running || reader.running || queue.length === 0)
      return
    busy = true
    writer.command = ["python3", helper].concat(queue.shift())
    activeKeys = writer.command[2] === "patch" ? Object.keys(JSON.parse(writer.command[3]))
      : writer.command[2] === "apply" ? [writer.command[3]] : ["input"]
    writer.running = true
  }

  function reload() {
    if (!reader.running)
      reader.running = true
  }

  property FileView watcher: FileView {
    path: preferences.path
    watchChanges: true
    onFileChanged: {
      reload()
      preferences.reloadTimer.restart()
    }
  }
  property Timer reloadTimer: Timer {
    interval: 100
    onTriggered: preferences.reload()
  }
  property Process reader: Process {
    command: ["python3", preferences.helper, "describe"]
    running: true
    stdout: StdioCollector {
      onStreamFinished: {
        try {
          const result = JSON.parse(text)
          const previous = preferences.data
          const initial = !preferences.ready
          preferences.fields = result.fields
          preferences.data = result.data
          preferences.ready = true
          for (const section of ["display", "idle", "input"]) {
            if (initial ? section === "input" : preferences.needsApply(section, previous[section], result.data[section]))
              preferences.queue.push(["apply", section])
          }
          if (Quickshell.env("XDG_SESSION_TYPE") === "x11" && preferences.x11Input.keys.length > 0
              && (initial || JSON.stringify(previous.input) !== JSON.stringify(result.data.input)))
            preferences.queue.push(["apply-x11-input"])
        } catch (_) {
          preferences.errorKeys = []
          preferences.error = "Could not load preferences. Check preferences.json and run settings.py validate."
        }
      }
    }
    stderr: StdioCollector { onStreamFinished: {
      if (text.trim()) {
        preferences.errorKeys = []
        preferences.error = text.trim()
      }
    } }
    onExited: {
      preferences.busy = false
      preferences.runNext()
    }
  }
  property Process writer: Process {
    stderr: StdioCollector { onStreamFinished: {
      if (text.trim()) {
        preferences.errorKeys = preferences.activeKeys.slice()
        preferences.error = text.trim()
      }
    } }
    onExited: code => {
      preferences.busy = false
      if (code === 0)
        preferences.error = ""
      preferences.reload()
    }
  }
}
