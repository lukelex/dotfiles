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
  property var requestOptions: null
  property bool standaloneRust: false
  property bool showStatusRow: true
  property bool headerRefresh: false
  property string operation: ""
  property SettingsSection feedbackCard: null
  readonly property string feedback: busy ? progress : error || notice
  Binding {
    target: page.feedbackCard
    when: !!page.feedbackCard
    property: "statusText"
    value: page.feedback
  }
  Binding {
    target: page.feedbackCard
    when: !!page.feedbackCard
    property: "statusError"
    value: !!page.error
  }
  readonly property string progress: operation === "read" ? "Refreshing…"
    : operation === "check" ? "Checking repositories…" : operation === "aur" ? "Checking AUR…"
    : operation === "remove" ? "Removing…" : "Saving changes…"
  property var snapshot: null
  property string error: ""
  property string notice: ""
  readonly property bool busy: resident.running || request.running
  property int timeoutSeconds: 15
  property string payload
  default property alias sections: body.data
  spacing: Design.spacing.card
  function run(action = "read", args = {}, card = null) {
    if (!helper || busy) return
    feedbackCard = card
    operation = action
    if (requestOptions) args = Object.assign({}, requestOptions, args)
    error = ""
    notice = ""
    if (!standaloneRust && resident.run(["desktop", helper, action], timeoutSeconds, args)) return
    payload = JSON.stringify(args)
    const program = [Quickshell.shellPath("backend/target/release/qs-desktop"), helper]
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
    visible: page.showStatusRow && !!page.helper && (!page.headerRefresh || (!page.feedbackCard?.visible && !!page.feedback))
    PageText {
      controller: page.controller
      text: page.feedbackCard?.visible ? "" : page.feedback
      color: page.error ? page.controller.controlWarningText : page.controller.controlSecondaryText
    }
    SettingsButton {
      visible: !page.headerRefresh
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
