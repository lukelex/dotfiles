pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Io

Scope {
  id: service
  property var users: []
  readonly property var current: users.find(u => u.current)
  readonly property string backend: Quickshell.shellPath("backend/target/release/qs-backend")
  property var sessionInfo: null
  property string sessionBusy: ""
  property string sessionError: ""
  signal sessionCompleted()

  function refreshSession() { probe.running = true }
  Process {
    id: probe
    running: true
    command: ["timeout", "5", service.backend, "session-info"]
    stdout: StdioCollector {
      onStreamFinished: {
        try {
          service.sessionInfo = JSON.parse(text)
        } catch (error) {
          service.sessionInfo = {}
        }
      }
    }
  }

  function runSession(entry) {
    if (sessionBusy) return
    sessionError = ""
    sessionBusy = entry.name
    // Wait for the lock supervisor's readiness, not for the user to unlock.
    const args = entry.action === "lock" ? ["session-lock", "ready"] : ["helper", "exit", entry.action]
    runner.command = ["timeout", "30", backend, ...args]
    runner.running = true
  }
  Process {
    id: runner
    stderr: StdioCollector { id: errors }
    onExited: code => {
      const name = service.sessionBusy
      service.sessionBusy = ""
      if (code === 0) service.sessionCompleted()
      else service.sessionError = name + " failed. " + (code === 124
        ? "Request timed out. Check your session before retrying."
        : errors.text.trim().slice(0, 240) || "Check your session permissions and try again.")
    }
  }
  function refresh() { debounce.restart() }
  Timer {
    id: debounce
    interval: 200
    onTriggered: {
      if (request.running) restart()
      else request.running = true
    }
  }
  Process {
    id: request
    command: ["timeout", "5", Quickshell.shellPath("backend/target/release/qs-desktop"), "users", "read"]
    running: true
    stdinEnabled: true
    onStarted: write("{}\n")
    stdout: StdioCollector {
      onStreamFinished: if (text.trim()) service.users = JSON.parse(text).users
    }
  }
  FileView {
    path: "/etc/passwd"
    watchChanges: true
    onFileChanged: { reload(); service.refresh() }
  }
  FileView {
    path: "/etc/group"
    watchChanges: true
    onFileChanged: { reload(); service.refresh() }
  }
  Process {
    command: ["gdbus", "monitor", "--system", "--dest", "org.freedesktop.Accounts"]
    running: true
    stdout: SplitParser {
      onRead: data => {
        if (data.includes(".Changed") || data.includes("is owned by")) service.refresh()
      }
    }
  }
}
