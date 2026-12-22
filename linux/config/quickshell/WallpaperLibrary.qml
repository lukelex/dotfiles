pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io

Scope {
  id: library
  required property string folder
  required property bool browsing
  required property bool applying
  signal rotate(string folderUrl)
  property var state: ({})
  property string error: ""
  property string progress: ""
  property bool reload: false
  readonly property bool busy: job.running
  readonly property bool cached: !!state.enabled && !!state.url
  readonly property var favorites: state.favorites ?? []
  readonly property string helper: Quickshell.env("HOME") + "/dotfiles/linux/config/system-settings/wallpaper-mirror.py"

  function refresh() {
    if (!folder) return
    if (busy) reload = true
    else run(browsing ? "status" : "policy")
  }
  function run(action, value = "") {
    if (busy || !folder) return
    error = ""
    progress = action === "sync" ? "Synchronizing…" : ""
    job.sourceFolder = folder
    job.command = ["timeout", "-k", "5", action === "sync" ? "180" : "15",
      "python3", "-B", helper, action, folder, String(value)]
    job.running = true
  }
  onFolderChanged: {
    state = {}
    Qt.callLater(library.refresh)
  }
  onBrowsingChanged: if (browsing) Qt.callLater(library.refresh)
  Process {
    id: job
    property string sourceFolder
    stdout: SplitParser {
      onRead: line => {
        if (job.sourceFolder !== library.folder) return
        try {
          const data = JSON.parse(line)
          if (data.progress) library.progress = "Synchronized " + data.progress + " images…"
          else library.state = data
        } catch (_) {
          library.error = "Invalid wallpaper status."
        }
      }
    }
    stderr: StdioCollector { id: errors }
    onExited: (code, status) => {
      library.progress = ""
      if (job.sourceFolder === library.folder && (code || status))
        library.error = errors.text.trim() || "Wallpaper operation timed out. Check the folder and try again."
      if (library.reload) {
        library.reload = false
        Qt.callLater(library.refresh)
      }
    }
  }
  Timer {
    interval: Math.max(1, library.state.minutes ?? 0) * 60000
    running: (library.state.minutes ?? 0) > 0
    repeat: true
    onTriggered: if (!library.busy && !library.applying)
      library.rotate(library.cached ? library.state.url : "")
  }
}
