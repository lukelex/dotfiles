pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Io

Scope {
  id: service
  property var users: []
  readonly property var current: users.find(u => u.current)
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
