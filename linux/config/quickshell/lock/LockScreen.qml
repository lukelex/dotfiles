import QtQuick
import "../DesignTokens.js" as Design

Rectangle {
  id: scene
  property string message: ""
  property string fingerprint: ""
  onFingerprintChanged: {
    if (fingerprint === "retry")
      retryHint.restart()
    else if (fingerprint !== "ready")
      retryHint.stop()
  }
  Timer {
    id: retryHint
    interval: 1100
  }
  property int dotCount: 0
  readonly property bool editing: message.length > 0
  function showCount(count: int): void {
    if (count >= 16 && dotCount === 16)
      tailPulse.restart()
    dotCount = Math.min(16, count)
  }
  function dismissPrompt(): void {
    dotCount = 0
    message = ""
  }
  // The prompt replaces an already visible saver; don't replay its entrance.
  property bool promptHost: false
  property bool unlocking: false
  property real reveal: promptHost ? 1 : 0
  signal exitFinished()
  Component.onCompleted: {
    if (!promptHost)
      enter.start()
  }
  onUnlockingChanged: {
    if (unlocking) {
      enter.stop()
      leave.start()
    }
  }
  NumberAnimation {
    id: enter
    target: scene
    property: "reveal"
    to: 1
    duration: 300
    easing.type: Easing.OutCubic
  }
  NumberAnimation {
    id: leave
    target: scene
    property: "reveal"
    to: 0
    duration: 180
    easing.type: Easing.InOutQuad
    onFinished: scene.exitFinished()
  }
  property var wallpaper: null
  readonly property bool wallpaperReady: background.current !== null
  onWallpaperChanged: background.present(wallpaper)
  Timer {
    id: instructions
    interval: 5500
    running: !scene.editing
  }
  property date now: new Date()
  property bool liveClock: true
  color: "#25384c"
  Timer {
    interval: Math.max(1, 60000 - (scene.now.getTime() % 60000))
    running: scene.liveClock
    repeat: true
    onTriggered: scene.now = new Date()
  }
  LockBackdrop {
    id: background
    anchors.fill: parent
    editing: scene.editing
  }
  component Caption: Text {
    width: parent.width
    horizontalAlignment: Text.AlignHCenter
    font.family: Design.typography.family
    font.pixelSize: Design.typography.heading
    color: "white"
    style: Text.Raised
    styleColor: "#80000000"
    textFormat: Text.PlainText
    wrapMode: Text.Wrap
  }
  Column {
    id: content
    anchors.centerIn: parent
    anchors.verticalCenterOffset: (1 - scene.reveal) * (scene.unlocking ? -12 : 16)
    width: Math.min(520, parent.width - 32)
    spacing: Design.spacing.section
    Caption {
      text: Qt.formatTime(scene.now, "HH:mm")
      font.pixelSize: Math.min(104, scene.height / 7, width / 4)
    }
    Caption {
      text: Qt.formatDate(scene.now, "dddd, d MMMM")
    }
    Item {
      width: Math.min(parent.width, 340)
      anchors.horizontalCenter: parent.horizontalCenter
      height: Math.max(52, hint.implicitHeight + 28)
      property real progress: scene.editing ? 1 : 0
      Behavior on progress {
        NumberAnimation {
          duration: scene.editing ? 220 : 140
          easing.type: Easing.OutCubic
        }
      }
      Caption {
        id: hint
        anchors.centerIn: parent
        width: parent.width - 32
        text: qsTr("Start typing to unlock")
        property real idleOpacity: instructions.running || scene.wallpaper?.options?.hideInstructions === false ? 1 : 0
        Behavior on idleOpacity { NumberAnimation { duration: 420 } }
        opacity: idleOpacity * Math.max(0, 1 - parent.progress * 2)
        anchors.verticalCenterOffset: -6 * parent.progress
      }
      Rectangle {
        id: field
        objectName: "passwordField"
        anchors.centerIn: parent
        anchors.verticalCenterOffset: 7 * (1 - parent.progress)
        height: parent.height
        width: parent.width * (0.84 + 0.16 * parent.progress)
        radius: height / 2
        clip: true
        opacity: parent.progress
        color: "#66000000"
        border.color: scene.dotCount ? "#c0ffffff" : "#80ffffff"
        Behavior on border.color { ColorAnimation { duration: 130 } }
        Caption {
          anchors.centerIn: parent
          width: parent.width - 24
          text: scene.message
          opacity: scene.dotCount ? 0 : 1
          Behavior on opacity { NumberAnimation { duration: 90 } }
        }
        property real pulse: 1
        NumberAnimation {
          id: tailPulse
          target: field
          property: "pulse"
          from: 0.5
          to: 1
          duration: 140
          easing.type: Easing.OutCubic
        }
        // Follow the expanding field immediately. Only animate the shift
        // caused by adding or removing dots after the first one.
        property real centerIndex: Math.max(0, scene.dotCount - 1) / 2
        // A fast burst can fill the row before centerIndex catches up.
        readonly property real span: Math.max(8, scene.dotCount - centerIndex)
        readonly property real pitch: Math.max(0, Math.min(16, (width / 2 - radius) / span))
        Behavior on centerIndex {
          enabled: scene.dotCount > 0
          NumberAnimation { duration: 115; easing.type: Easing.OutCubic }
        }
        Repeater {
          model: 16
          Rectangle {
            required property int index
            objectName: "maskDot" + index
            property real presence: index < scene.dotCount ? 1 : 0
            width: Math.min(9, field.pitch * 0.6)
            height: width
            radius: width / 2
            color: "white"
            opacity: presence
            scale: (0.4 + 0.6 * presence) * (index === 15 ? field.pulse : 1)
            x: (field.width - width) / 2 + (index - field.centerIndex) * field.pitch
            anchors.verticalCenter: parent.verticalCenter
            Behavior on presence {
              NumberAnimation { duration: 125; easing.type: Easing.OutCubic }
            }
          }
        }
      }
    }
  }
  Row {
    anchors.top: content.bottom
    anchors.topMargin: Design.spacing.section
    anchors.horizontalCenter: parent.horizontalCenter
    spacing: 8
    opacity: scene.fingerprint ? 1 : 0
    Behavior on opacity { NumberAnimation { duration: 130 } }
    Image {
      source: Qt.resolvedUrl("../../lucide/svg/fingerprint.svg")
      sourceSize.width: 24
      sourceSize.height: 24
    }
    Text {
      anchors.verticalCenter: parent.verticalCenter
      font.family: Design.typography.family
      font.pixelSize: Design.typography.section
      color: "white"
      text: scene.fingerprint === "matched" ? qsTr("Fingerprint accepted")
        : retryHint.running || scene.fingerprint === "retry" ? qsTr("Try your finger again")
        : qsTr("Touch the fingerprint reader")
    }
  }
  // Keep the surface opaque throughout both transitions.
  Rectangle {
    anchors.fill: parent
    color: "black"
    opacity: 1 - scene.reveal
    visible: opacity > 0
  }
}
