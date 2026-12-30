pragma ComponentBehavior: Bound
import QtQuick
import "../DesignTokens.js" as Design

Rectangle {
  id: scene
  function showLevel(kind: string, level: int, muted: bool, duration: int): void {
    if (!["Brightness", "Volume", "Microphone"].includes(kind) || level < 0 || level > 999)
      return
    const silent = muted && kind !== "Brightness"
    levelText.text = kind + "  " + (silent ? "Muted" : level + "%")
    fill.width = trackLevel.width * (silent ? 0 : Math.min(level, 100) / 100)
    expiry.interval = duration
    expiry.restart()
  }
  Timer { id: expiry }
  Rectangle {
    z: 10
    anchors.horizontalCenter: parent.horizontalCenter
    y: Math.min(Design.osd.offset, scene.height * 0.05)
    width: Math.min(Design.osd.width, scene.width)
    height: 62
    radius: 16
    color: "#ec252b35"
    visible: expiry.running
    Caption {
      id: levelText
      objectName: "lockLevel"
      y: 10
    }
    Rectangle {
      id: trackLevel
      x: Design.osd.padding
      y: 40
      width: parent.width - 2 * x
      height: Design.osd.track
      radius: height / 2
      color: "#40ffffff"
      Rectangle {
        id: fill
        height: parent.height
        radius: parent.radius
        color: "#8caed8"
      }
    }
  }
  property string message: ""
  property string idleHint: qsTr("Start typing to unlock")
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
  property var widgets: ({})
  property bool capsLock: false
  property string keyboardLayout: ""
  property bool cameraActive: false
  property bool microphoneActive: false
  function enabledWidget(key) {
    return (widgets[key] ?? wallpaper?.options?.[key]) !== false
  }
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
  // Decoding can finish after the clock animation. Fade from the opaque
  // fallback only once the first image is ready. The authentication window
  // replaces an already visible landscape and must never replay this fade.
  Rectangle {
    anchors.fill: parent
    color: scene.color
    opacity: scene.promptHost || scene.wallpaperReady ? 0 : 1
    Behavior on opacity {
      enabled: !scene.promptHost
      NumberAnimation { duration: 300; easing.type: Easing.InOutQuad }
    }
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
  component Status: Caption {
    visible: text.length > 0
    horizontalAlignment: Text.AlignLeft
    font.pixelSize: Design.typography.section
    wrapMode: Text.NoWrap
    elide: Text.ElideRight
    maximumLineCount: 1
  }
  component Reading: Item {
    id: reading
    property string text: ""
    property alias font: current.font
    property alias horizontalAlignment: current.horizontalAlignment
    property bool hasReading: false
    width: parent.width
    implicitHeight: Math.max(current.implicitHeight, outgoing.implicitHeight)
    readonly property bool occupied: text.length > 0 || outgoing.text.length > 0
    visible: occupied
    Component.onCompleted: {
      current.text = text
      hasReading = !scene.promptHost || text.length > 0
    }
    onTextChanged: {
      // Escape can create and dismiss a prompt over an identical saver.
      // Its first asynchronous readings must match the saver immediately.
      if (!hasReading) {
        current.text = text
        hasReading = text.length > 0
        return
      }
      // Keep the stronger layer when another snapshot arrives mid-fade.
      fade.stop()
      if (current.opacity >= outgoing.opacity) {
        outgoing.text = current.text
        current.opacity = 0
      }
      current.text = text
      fade.restart()
    }
    Status {
      id: outgoing
      font: current.font
      horizontalAlignment: current.horizontalAlignment
      opacity: 1 - current.opacity
    }
    Status { id: current }
    NumberAnimation {
      id: fade
      target: current
      property: "opacity"
      to: 1
      duration: 240
      easing.type: Easing.InOutQuad
      onFinished: outgoing.text = ""
    }
  }
  Item {
    id: margins
    anchors.fill: parent
    anchors.margins: Math.min(40, scene.width / 24, scene.height / 20)
    visible: height >= 430 && width >= 350
    opacity: scene.editing ? 0 : 1
    Behavior on opacity { NumberAnimation { duration: 220 } }
    Column {
      width: margins.width * 0.48
      spacing: Design.spacing.small
      Reading {
        text: scene.widgets.greeting ?? ""
        font.pixelSize: Design.typography.heading
        font.bold: true
      }
      Reading { text: scene.widgets.weather ?? "" }
      Reading { text: scene.widgets.security ?? "" }
    }
    Column {
      anchors.right: parent.right
      width: margins.width * 0.48
      spacing: Design.spacing.small
      Reading {
        horizontalAlignment: Text.AlignRight
        text: scene.widgets.battery ?? ""
      }
      Reading {
        horizontalAlignment: Text.AlignRight
        text: scene.widgets.network ?? ""
      }
      Reading {
        horizontalAlignment: Text.AlignRight
        text: [scene.widgets.vpn, scene.widgets.audio].filter(Boolean).join("  ·  ")
      }
    }
    Column {
      anchors.bottom: parent.bottom
      width: parent.width
      spacing: Design.spacing.section
      Reading {
        horizontalAlignment: Text.AlignHCenter
        text: margins.height >= 560 ? scene.widgets.quote ?? "" : ""
        font.italic: true
      }
      Item {
        width: parent.width
        height: Math.max(player.implicitHeight, inbox.implicitHeight)
        visible: track.occupied || alerts.occupied || (scene.widgets.previews?.length ?? 0) > 0
        Row {
          id: player
          anchors.bottom: parent.bottom
          width: inbox.visible ? parent.width * 0.48 : parent.width
          visible: track.occupied
          spacing: Design.spacing.related
          Image {
            id: cover
            width: 48
            height: width
            visible: status === Image.Ready
            source: scene.widgets.art ?? ""
            sourceSize.width: 96
            asynchronous: true
            cache: false
            fillMode: Image.PreserveAspectCrop
          }
          Column {
            width: player.width - (cover.visible ? cover.width + player.spacing : 0)
            anchors.verticalCenter: parent.verticalCenter
            spacing: Design.spacing.tight
            Reading {
              id: track
              text: scene.widgets.media ?? ""
            }
            Status {
              text: scene.widgets.mediaKeys ? qsTr("Media keys: previous · play/pause · next") : ""
              font.pixelSize: Design.typography.body
            }
          }
        }
        Column {
          id: inbox
          anchors.right: parent.right
          anchors.bottom: parent.bottom
          spacing: Design.spacing.tight
          visible: alerts.occupied || (scene.widgets.previews?.length ?? 0) > 0
          width: player.visible ? parent.width * 0.48 : parent.width
          Reading {
            id: alerts
            horizontalAlignment: Text.AlignRight
            text: [scene.widgets.dnd, scene.widgets.notifications].filter(Boolean).join("  ·  ")
          }
          Repeater {
            model: scene.widgets.previews ?? []
            delegate: Status {
              required property string modelData
              horizontalAlignment: Text.AlignRight
              text: modelData
            }
          }
        }
      }
    }
  }
  Column {
    id: content
    anchors.centerIn: parent
    anchors.verticalCenterOffset: (1 - scene.reveal) * (scene.unlocking ? -12 : 16)
    width: Math.min(520, parent.width - 32)
    spacing: Design.spacing.section
    Reading {
      objectName: "lockClock"
      horizontalAlignment: Text.AlignHCenter
      visible: scene.enabledWidget("showClock")
      text: Qt.formatTime(scene.now, "HH:mm")
      font.pixelSize: Math.min(104, scene.height / 7, width / 4)
    }
    Reading {
      objectName: "lockDate"
      horizontalAlignment: Text.AlignHCenter
      font.pixelSize: Design.typography.heading
      visible: scene.enabledWidget("showDate")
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
        objectName: "typingHint"
        anchors.centerIn: parent
        width: parent.width - 32
        text: scene.idleHint
        property real idleOpacity: instructions.running || scene.wallpaper?.options?.hideInstructions === false ? 1 : 0
        Behavior on idleOpacity { NumberAnimation { duration: 420 } }
        opacity: scene.enabledWidget("showInstructions") ? idleOpacity * Math.max(0, 1 - parent.progress * 2) : 0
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
  Status {
    objectName: "captureStatus"
    anchors.horizontalCenter: parent.horizontalCenter
    anchors.top: parent.top
    anchors.topMargin: scene.width < 850 ? 85 : 32
    width: scene.width < 850 ? scene.width - 24 : scene.width * 0.36
    horizontalAlignment: Text.AlignHCenter
    color: "#ffdb97"
    font.bold: true
    text: [scene.microphoneActive ? qsTr("Microphone active") : "",
           scene.cameraActive ? qsTr("Camera active") : ""].filter(Boolean).join("  ·  ")
  }
  Status {
    objectName: "keyboardStatus"
    anchors.horizontalCenter: parent.horizontalCenter
    anchors.bottom: content.top
    anchors.bottomMargin: 8
    width: content.width
    horizontalAlignment: Text.AlignHCenter
    color: scene.capsLock ? "#ffdb97" : "white"
    text: [scene.capsLock ? qsTr("Caps Lock") : "",
           scene.editing ? scene.keyboardLayout : ""].filter(Boolean).join("  ·  ")
  }
  Row {
    objectName: "fingerprintHint"
    anchors.top: content.bottom
    anchors.topMargin: Design.spacing.section
    anchors.horizontalCenter: parent.horizontalCenter
    spacing: 8
    opacity: scene.fingerprint && (scene.fingerprint !== "ready" || retryHint.running
      || scene.enabledWidget("showFingerprintHint")) ? 1 : 0
    Behavior on opacity { NumberAnimation { duration: 130 } }
    Image {
      source: parent.opacity > 0 ? Qt.resolvedUrl("../../lucide/svg/fingerprint.svg") : ""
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
