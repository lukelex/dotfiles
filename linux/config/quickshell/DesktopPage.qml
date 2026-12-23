pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import "DesignTokens.js" as Design

ColumnLayout {
  id: page
  required property var settingsWindow
  readonly property var controller: settingsWindow.controller
  property string helper: ""
  property bool standaloneRust: false
  property bool showStatusRow: true
  property var snapshot: null
  property string error: ""
  property string notice: ""
  readonly property bool busy: resident.running || request.running
  property int timeoutSeconds: 15
  property string payload
  default property alias sections: body.data
  spacing: Design.spacing.card
  function run(action = "read", args = {}) {
    if (!helper || busy) return
    error = ""
    notice = ""
    if (!standaloneRust && resident.run(["desktop", helper, action], timeoutSeconds, args)) return
    payload = JSON.stringify(args)
    const program = standaloneRust || Quickshell.env("QS_BACKEND") === "rust"
      ? [Quickshell.shellPath("backend/target/release/qs-desktop"), helper]
      : ["python3", "-B", Quickshell.env("HOME") + "/dotfiles/linux/config/system-settings/" + helper + ".py"]
    request.command = ["timeout", "--kill-after=2", String(timeoutSeconds), ...program, action]
    request.running = true
  }
  Component.onCompleted: run()
  property Process request: Process {
    stdinEnabled: true
    onStarted: { write(page.payload + "\n"); page.payload = "" }
    stdout: StdioCollector { id: output }
    stderr: StdioCollector { id: errors }
    onExited: (code, status) => page.finish(code || status, output.text, errors.text)
  }
  readonly property BackendAction resident: BackendAction {
    backend: page.controller.preferences?.backend ?? null
    onFinished: (code, text, error) => page.finish(code, text, error)
  }
  function finish(code, text, message) {
    if (code) {
      error = code === 124 ? "Request timed out." : message.trim() || "Request failed."
      return
    }
    try {
      snapshot = JSON.parse(text)
      notice = snapshot.notice ?? ""
    } catch (_) {
      error = "Could not read the response."
    }
  }
  property RowLayout statusRow: RowLayout {
    parent: page
    Layout.fillWidth: true
    visible: page.showStatusRow && !!page.helper
    PageText {
      controller: page.controller
      text: page.busy ? "Working…" : page.error || page.notice
      color: page.error ? page.controller.controlWarningText : page.controller.controlSecondaryText
    }
    SettingsButton {
      controller: page.controller
      text: "Refresh"
      iconName: "refresh-cw"
      enabled: !page.busy
      onClicked: page.run()
    }
  }
  property ColumnLayout content: ColumnLayout {
    id: body
    parent: page
    Layout.fillWidth: true
    spacing: Design.spacing.card
    enabled: !page.busy
  }
}
