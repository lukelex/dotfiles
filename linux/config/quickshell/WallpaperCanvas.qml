pragma ComponentBehavior: Bound

import QtQuick
import Quickshell.Io

Item {
  id: canvas
  objectName: "wallpaperCanvas"
  required property var action
  required property var collectionService
  required property var controller
  readonly property bool adjusting: !!action.preview && action.framing === "crop"
  readonly property bool padding: !!action.preview && ["color", "blur"].includes(action.framing)
  readonly property string request: padding ? JSON.stringify([action.preview, action.frame]) : ""
  property string rendered: ""
  property string failure: ""
  clip: true
  activeFocusOnTab: adjusting
  Accessible.name: adjusting ? "Crop position. Use arrow keys to move the image." : "Wallpaper preview"
  onRequestChanged: {
    rendered = ""
    failure = ""
    if (request) debounce.restart()
  }
  Timer {
    id: debounce
    interval: 160
    onTriggered: {
      if (!canvas.request || paddingJob.running) return
      paddingJob.key = canvas.request
      paddingJob.command = ["timeout", "18", canvas.collectionService.studio, "padding",
        canvas.action.preview, JSON.stringify(canvas.action.frame)]
      paddingJob.running = true
    }
  }
  Process {
    id: paddingJob
    property string key
    stdout: StdioCollector { id: result }
    onExited: (code, status) => {
      if (key !== canvas.request) {
        if (canvas.request) debounce.restart()
      } else if (code || status) canvas.failure = "Unable to preview background"
      else canvas.rendered = result.text.trim()
    }
  }
  Image {
    id: image
    objectName: "wallpaperPreview"
    autoTransform: true
    asynchronous: true
    cache: false
    sourceSize.width: 1280
    source: canvas.padding ? canvas.rendered
      : canvas.action.preview || canvas.collectionService.state.previews?.[canvas.action.savedKey] || ""
    readonly property int mode: canvas.action.preview ? canvas.action.placement
      : Math.max(0, canvas.action.positions.indexOf(canvas.action.layout.outputs[canvas.action.output] ?? canvas.action.layout.position))
    readonly property real aspect: sourceSize.height > 0 ? sourceSize.width / sourceSize.height : 1
    width: canvas.adjusting ? Math.max(canvas.width, canvas.height * aspect) * canvas.action.zoom : canvas.width
    height: canvas.adjusting ? width / aspect : canvas.height
    x: (canvas.width - width) * canvas.action.panX
    y: (canvas.height - height) * canvas.action.panY
    fillMode: canvas.adjusting || canvas.padding ? Image.Stretch
      : [Image.PreserveAspectCrop, Image.PreserveAspectFit, Image.Pad, Image.Stretch][mode]
    Accessible.name: canvas.action.preview ? "Selected wallpaper preview" : "Saved wallpaper preview"
  }
  Text {
    anchors.centerIn: parent
    width: parent.width
    horizontalAlignment: Text.AlignHCenter
    wrapMode: Text.Wrap
    visible: image.status === Image.Error || image.status === Image.Null
    text: canvas.failure || (canvas.padding && !canvas.rendered ? "Preparing preview…" : "No preview available")
    color: canvas.controller.controlSecondaryText
    font.family: canvas.controller.fontFamily
  }
  function clamp(value) { return Math.max(0, Math.min(1, value)) }
  function pan(x, y, dx, dy) {
    if (image.width > width) action.panX = clamp(x - dx / (image.width - width))
    if (image.height > height) action.panY = clamp(y - dy / (image.height - height))
  }
  Keys.onPressed: event => {
    if (!adjusting) return
    const step = event.modifiers & Qt.ShiftModifier ? 16 : 3
    const moves = {[Qt.Key_Left]: [-step, 0], [Qt.Key_Right]: [step, 0],
      [Qt.Key_Up]: [0, -step], [Qt.Key_Down]: [0, step]}
    const move = moves[event.key]
    if (move) {
      pan(action.panX, action.panY, move[0], move[1])
      event.accepted = true
    }
  }
  MouseArea {
    id: dragArea
    anchors.fill: parent
    enabled: canvas.adjusting
    preventStealing: true
    cursorShape: pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor
    property point origin
    property point start
    onPressed: mouse => {
      canvas.forceActiveFocus()
      origin = Qt.point(mouse.x, mouse.y)
      start = Qt.point(canvas.action.panX, canvas.action.panY)
    }
    onPositionChanged: mouse => {
      if (pressed) canvas.pan(start.x, start.y, mouse.x - origin.x, mouse.y - origin.y)
    }
    onWheel: wheel => {
      canvas.action.zoom = Math.max(1, Math.min(4, canvas.action.zoom + wheel.angleDelta.y / 1200))
      wheel.accepted = true
    }
  }
  Repeater {
    model: canvas.action.span ? canvas.action.geometry : []
    delegate: Rectangle {
      id: monitor
      required property var modelData
      x: (modelData.x - canvas.action.bounds.x) * canvas.width / canvas.action.bounds.width
      y: (modelData.y - canvas.action.bounds.y) * canvas.height / canvas.action.bounds.height
      width: modelData.width * canvas.width / canvas.action.bounds.width
      height: modelData.height * canvas.height / canvas.action.bounds.height
      color: "transparent"
      border.color: canvas.controller.controlPrimaryText
      border.width: 1
      WallpaperBar {
        width: parent.width
        desktopWidth: monitor.modelData.width
        instant: canvas.controller.currentDate
        controller: canvas.controller
      }
    }
  }
  Rectangle {
    anchors.fill: parent
    visible: canvas.activeFocus && canvas.adjusting
    color: "transparent"
    border.width: 2
    border.color: canvas.controller.controlActiveIcon
  }
  DropArea {
    anchors.fill: parent
    onDropped: drop => canvas.action.acceptDrop(drop, canvas.action.output)
  }
}
