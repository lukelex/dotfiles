pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io

Scope {
  id: service
  required property var controller
  readonly property string program: Quickshell.shellPath("backend/target/release/qs-desktop")
  property var snapshot: null
  readonly property var state: snapshot?.state ?? null
  readonly property int count: state?.updates.length ?? 0
  property string operation: ""
  property string target: ""
  readonly property bool canNotify: !!controller.notificationService && !controller.doNotDisturb
  onCanNotifyChanged: if (canNotify && snapshot) Qt.callLater(schedule)
  property string error: ""
  property bool pendingSnooze: false
  readonly property bool busy: operation !== ""

  // One clock per desktop. Read persisted deadlines after login and resume;
  // opening a settings window never starts another scan.
  Timer {
    interval: 15 * 60 * 1000
    running: true
    triggeredOnStart: true
    repeat: true
    onTriggered: service.run("read")
  }
  function run(action, args = {}) {
    if (busy) return
    operation = action
    target = args.id ?? ""
    error = ""
    job.payload = JSON.stringify(args)
    job.command = [program, "firmware", action]
    job.running = true
  }
  function schedule() {
    if (busy) return
    if (pendingSnooze) {
      pendingSnooze = false
      run("snooze")
    } else if (snapshot?.due) {
      run("check")
    } else if (snapshot?.remind && canNotify && !notice.running) {
      notice.running = true
    }
  }
  Process {
    id: job
    property string payload
    stdinEnabled: true
    onStarted: write(payload + "\n")
    stdout: StdioCollector { id: output }
    stderr: StdioCollector { id: errors }
    onExited: (code, status) => {
      service.operation = ""
      if (code || status) {
        service.error = errors.text.trim() || "Firmware request failed."
        if (service.pendingSnooze) Qt.callLater(service.schedule)
        return
      }
      try {
        service.snapshot = JSON.parse(output.text)
        Qt.callLater(service.schedule)
      } catch (_) {
        service.error = "Invalid firmware response."
      }
    }
  }
  Process {
    id: notice
    // An unread notification may stay in history indefinitely. Release its
    // action listener before the next day's reminder becomes eligible.
    command: ["timeout", "86390", service.program, "firmware", "notify"]
    stdinEnabled: true
    onStarted: write("{}\n")
    stdout: StdioCollector { id: response }
    stderr: StdioCollector { id: notificationError }
    onExited: (code, status) => {
      if (code === 124) return
      if (code || status) {
        console.warn("Firmware reminder failed:", notificationError.text.trim())
        return
      }
      const action = JSON.parse(response.text || "null")
      if (action === "default") service.controller.openSystemSettings(null, "firmware")
      if (action === "snooze") {
        service.pendingSnooze = true
        service.schedule()
      }
    }
  }
}
