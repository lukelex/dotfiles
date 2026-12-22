pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Io
import "DesignTokens.js" as Design

// One job per submission. The resident picker owns it across visibility changes.
Scope {
  id: job
  required property var controller
  required property var destination
  required property string question
  required property bool search
  required property string delivery
  required property list<string> backend
  property string text: ""
  property string error: ""
  property var sources: []
  property bool busy: true
  property bool cancelled: false
  property bool opened: false
  property string buffer: ""

  function copy() {
    if (text) Quickshell.clipboardText = text
  }
  function detach() {
    if (!busy) destroy()
    else delivery = "window"
  }
  function stop() {
    cancelled = true
    if (busy) worker.running = false
  }
  function flush() {
    text += buffer
    buffer = ""
  }
  function receive(line) {
    if (cancelled || !line) return
    try {
      const event = JSON.parse(line)
      if (typeof event.delta === "string") {
        buffer += event.delta
        if (!batch.running) batch.start()
      } else if (typeof event.error === "string") error = event.error
      else if (event.opened === true) opened = true
      else if (typeof event.source === "string" && /^https?:\/\/[^\s]+$/.test(event.source))
        sources = sources.concat(event.source)
    } catch (_) { error = "Invalid answer from AI backend." }
  }
  function showResult() {
    result.createObject(job)
  }

  Timer { id: batch; interval: 35; onTriggered: job.flush() }
  Process {
    id: worker
    command: ["timeout", "--kill-after=5", "110"].concat(Array.from(job.backend))
    stdinEnabled: true
    onStarted: write(JSON.stringify({question: job.question, search: job.search, tool: job.delivery === "tool"}) + "\n")
    stdout: SplitParser { onRead: data => job.receive(data) }
    onExited: (code, status) => {
      batch.stop()
      job.flush()
      job.busy = false
      if (job.cancelled || job.opened) {
        job.destroy()
        return
      }
      if (!job.error && (code || status || !job.text)) job.error = "AI request failed or timed out."
      if (job.delivery === "window") job.showResult()
      else if (job.delivery !== "inline") notice.running = true
    }
  }
  Component.onCompleted: worker.running = true

  Process {
    id: notice
    command: ["timeout", "600", "notify-send", "-a", "Application picker", "-A", "open=View result",
      "--", job.error ? "AI request failed" : "AI answer ready"]
    stdout: StdioCollector { id: action }
    onExited: (code, status) => {
      if (action.text.trim() === "open" || (code && code !== 124) || status) job.showResult()
      else job.destroy()
    }
  }
  Component {
    id: result
    FloatingWindow {
      id: window
      title: "Quickshell AI Answer"
      screen: job.destination ?? Quickshell.screens[0]
      implicitWidth: Math.min(640, (job.destination?.width ?? 672) - 32)
      implicitHeight: Math.min(480, (job.destination?.height ?? 544) - 64)
      color: job.controller.controlBackground
      visible: true
      onVisibleChanged: if (!visible) job.destroy()
      Text {
        id: heading
        anchors { left: parent.left; right: closeButton.left; top: parent.top; margins: Design.panel.padding }
        height: Design.panel.headerHeight
        verticalAlignment: Text.AlignVCenter
        text: job.question
        textFormat: Text.PlainText
        elide: Text.ElideRight
        color: job.controller.controlPrimaryText
        font.family: job.controller.fontFamily
        font.pixelSize: Design.typography.heading
      }
      NotificationButton {
        id: closeButton
        anchors { top: parent.top; right: parent.right; margins: Design.panel.padding }
        controller: job.controller
        iconName: "x"
        description: "Close AI answer"
        onClicked: window.visible = false
      }
      AiAnswer {
        anchors { left: parent.left; right: parent.right; top: heading.bottom; bottom: parent.bottom; margins: Design.panel.padding }
        controller: window.request.controller
        job: window.request
        onCloseRequested: window.visible = false
      }
      readonly property var request: job
      Shortcut { sequence: "Escape"; onActivated: window.visible = false }
    }
  }
}
