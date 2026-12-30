pragma ComponentBehavior: Bound
import QtQuick
import "../DesignTokens.js" as Design

Rectangle {
  id: scene
  property string motion: widgets.motion ?? wallpaper?.options?.motion ?? "normal"
  readonly property bool travel: motion === "normal"
  function timing(ms: int): int {
    return motion === "off" ? 0 : travel ? ms : Math.min(100, ms)
  }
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
    objectName: "levelPopup"
    z: 10
    anchors.horizontalCenter: parent.horizontalCenter
    y: Math.min(Design.osd.offset, scene.height * 0.05) - (scene.travel ? 6 : 0) * (1 - opacity)
    width: Math.min(Design.osd.width, scene.width)
    height: 62
    radius: 16
    color: "#ec252b35"
    visible: expiry.running || opacity > 0
    opacity: expiry.running ? 1 : 0
    Behavior on opacity {
      NumberAnimation {
        duration: scene.timing(expiry.running ? Design.motion.enter : Design.motion.exit)
        easing.type: Easing.OutCubic
      }
    }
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
        Behavior on width { NumberAnimation { duration: scene.timing(110); easing.type: Easing.OutCubic } }
      }
    }
  }
  property string message: ""
  property bool rejected: false
  onRejectedChanged: {
    shake.stop()
    field.anchors.horizontalCenterOffset = 0
    if (travel && rejected && !unlocking) shake.start()
  }
  SequentialAnimation {
    id: shake
    NumberAnimation { target: field.anchors; property: "horizontalCenterOffset"; to: -5; duration: scene.timing(55); easing.type: Easing.OutQuad }
    NumberAnimation { target: field.anchors; property: "horizontalCenterOffset"; to: 4; duration: scene.timing(85); easing.type: Easing.InOutQuad }
    NumberAnimation { target: field.anchors; property: "horizontalCenterOffset"; to: 0; duration: scene.timing(90); easing.type: Easing.OutQuad }
  }
  property string idleHint: qsTr("Start typing to unlock")
  property string fingerprint: ""
  property url fingerprintIcon: Qt.resolvedUrl("../../lucide/svg/fingerprint.svg")
  onFingerprintChanged: {
    if (travel && fingerprint && (fingerprint !== "ready" || !retryHint.running))
      scanPulse.restart()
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
  // One short timeline for the corners and footer. The clock leads; the
  // other groups settle before XSecureLock swaps in the fingerprint prompt.
  property real widgetProgress: promptHost ? 1 : 0
  function widgetReveal(delay: real): real {
    const t = Math.max(0, Math.min(1, (widgetProgress - delay) / 0.7))
    return t * t * (3 - 2 * t)
  }
  NumberAnimation {
    id: widgetEntrance
    target: scene
    property: "widgetProgress"
    to: 1
    duration: scene.timing(380)
  }
  // During the X11 surface swap, copy initial readings at full opacity.
  // Later arrivals (including a newly started player) animate normally.
  Timer { id: handoff; interval: 350; running: scene.promptHost }
  signal exitFinished()
  Component.onCompleted: {
    if (!promptHost) {
      enter.start()
      widgetEntrance.start()
    }
  }
  onUnlockingChanged: {
    if (unlocking) {
      shake.stop()
      field.anchors.horizontalCenterOffset = 0
      enter.stop()
      widgetEntrance.stop()
      leave.start()
    }
  }
  NumberAnimation {
    id: enter
    target: scene
    property: "reveal"
    to: 1
    duration: scene.timing(300)
    easing.type: Easing.OutCubic
  }
  NumberAnimation {
    id: leave
    target: scene
    property: "reveal"
    to: 0
    duration: scene.timing(180)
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
  property bool showLayoutWhileIdle: false
  property real footerHeight: 0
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
    motion: scene.motion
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
      NumberAnimation { duration: scene.timing(300); easing.type: Easing.InOutQuad }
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
  // Standalone labels, including private previews, never retain old text.
  component IncomingStatus: Status {
    id: label
    transform: Translate { y: !scene.travel ? 0 : 4 * (1 - label.opacity) }
    Component.onCompleted: if (visible && !handoff.running) appear.restart()
    onVisibleChanged: {
      appear.stop()
      if (visible && !handoff.running) appear.start()
      else opacity = 1
    }
    NumberAnimation {
      id: appear
      target: label
      property: "opacity"
      from: 0
      to: 1
      duration: scene.timing(Design.motion.enter)
      easing.type: Easing.OutCubic
    }
  }
  component Reading: Item {
    id: reading
    property string text: ""
    property alias font: current.font
    property alias horizontalAlignment: current.horizontalAlignment
    property bool initialized: false
    width: parent.width
    implicitHeight: Math.max(current.implicitHeight, outgoing.implicitHeight)
    readonly property bool occupied: text.length > 0 || outgoing.text.length > 0
    visible: occupied
    Component.onCompleted: {
      current.text = text
      initialized = true
    }
    onTextChanged: {
      // Escape can create and dismiss a prompt over an identical saver.
      // Its first asynchronous readings must match the saver immediately.
      if (!initialized || (!current.text && handoff.running && !fade.running)) {
        current.text = text
        return
      }
      // Keep the stronger layer when another snapshot arrives mid-fade.
      fade.stop()
      if (current.opacity >= outgoing.opacity) {
        outgoing.text = current.text
        current.opacity = 1 - current.opacity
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
    Status {
      id: current
      // Slide only when filling an empty slot. Keep ordinary value updates
      // (especially the minute tick) aligned throughout the crossfade.
      transform: Translate { y: !scene.travel ? 0 : outgoing.text ? 0 : 5 * (1 - current.opacity) }
    }
    NumberAnimation {
      id: fade
      target: current
      property: "opacity"
      to: 1
      duration: scene.timing(240)
      easing.type: Easing.InOutQuad
      onFinished: outgoing.text = ""
    }
  }
  component WidgetGroup: Column {
    id: group
    property real delay: 0.1
    opacity: scene.widgetReveal(delay)
    transform: Translate { y: !scene.travel ? 0 : 8 * (1 - group.opacity) + 4 * (1 - margins.opacity) }
    move: Transition {
      enabled: !handoff.running
      NumberAnimation { property: "y"; duration: scene.timing(180); easing.type: Easing.OutCubic }
    }
  }
  Item {
    id: margins
    anchors.fill: parent
    anchors.margins: Math.min(40, scene.width / 24, scene.height / 20)
    visible: height >= 430 && width >= 350
    opacity: scene.editing ? 0 : 1
    Behavior on opacity {
      NumberAnimation { duration: scene.timing(scene.editing ? 160 : 240); easing.type: Easing.InOutQuad }
    }
    WidgetGroup {
      objectName: "greetingGroup"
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
    WidgetGroup {
      objectName: "systemGroup"
      delay: 0.18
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
    WidgetGroup {
      objectName: "bottomGroup"
      delay: 0.26
      height: implicitHeight
      Behavior on height {
        enabled: !handoff.running && scene.widgetProgress === 1
        NumberAnimation { duration: scene.timing(200); easing.type: Easing.OutCubic }
      }
      anchors.bottom: parent.bottom
      anchors.bottomMargin: Math.max(0, scene.footerHeight - margins.anchors.margins)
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
          move: Transition {
            enabled: !handoff.running
            NumberAnimation { property: "x"; duration: scene.timing(180); easing.type: Easing.OutCubic }
          }
          Image {
            id: cover
            width: 48
            height: 48
            visible: status === Image.Ready
            opacity: visible ? 1 : 0
            scale: !scene.travel ? 1 : 0.94 + 0.06 * opacity
            Behavior on opacity {
              enabled: !handoff.running
              NumberAnimation { duration: scene.timing(200); easing.type: Easing.OutCubic }
            }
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
            IncomingStatus {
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
            model: scene.widgets.previews?.length ?? 0
            delegate: IncomingStatus {
              required property int index
              horizontalAlignment: Text.AlignRight
              text: scene.widgets.previews?.[index] ?? ""
            }
          }
        }
      }
    }
  }
  Column {
    id: content
    anchors.centerIn: parent
    anchors.verticalCenterOffset: !scene.travel ? 0 : (1 - scene.reveal) * (scene.unlocking ? -12 : 16)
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
          duration: scene.timing(scene.editing ? 220 : 140)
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
        Behavior on idleOpacity { NumberAnimation { duration: scene.timing(420) } }
        opacity: scene.enabledWidget("showInstructions") ? idleOpacity * Math.max(0, 1 - parent.progress * 2) : 0
        anchors.verticalCenterOffset: !scene.travel ? 0 : -6 * parent.progress
      }
      Rectangle {
        id: field
        objectName: "passwordField"
        anchors.centerIn: parent
        anchors.verticalCenterOffset: !scene.travel ? 0 : 7 * (1 - parent.progress)
        height: parent.height
        width: !scene.travel ? parent.width : parent.width * (0.84 + 0.16 * parent.progress)
        radius: height / 2
        clip: true
        opacity: parent.progress
        color: "#66000000"
        border.color: scene.unlocking ? "#83e6b2" : scene.rejected ? "#ffdb97"
          : scene.dotCount ? "#c0ffffff" : "#80ffffff"
        Behavior on border.color { ColorAnimation { duration: scene.timing(130) } }
        Caption {
          anchors.centerIn: parent
          width: parent.width - 24
          text: scene.unlocking ? qsTr("Accepted") : scene.message
          opacity: scene.dotCount ? 0 : 1
          Behavior on opacity { NumberAnimation { duration: scene.timing(90) } }
        }
        property real pulse: 1
        NumberAnimation {
          id: tailPulse
          target: field
          property: "pulse"
          from: 0.5
          to: 1
          duration: scene.timing(140)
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
          NumberAnimation { duration: scene.timing(115); easing.type: Easing.OutCubic }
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
            scale: !scene.travel ? 1 : (0.4 + 0.6 * presence) * (index === 15 ? field.pulse : 1)
            x: (field.width - width) / 2 + (index - field.centerIndex) * field.pitch
            anchors.verticalCenter: parent.verticalCenter
            Behavior on presence {
              NumberAnimation { duration: scene.timing(125); easing.type: Easing.OutCubic }
            }
          }
        }
      }
    }
  }
  IncomingStatus {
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
  IncomingStatus {
    objectName: "keyboardStatus"
    anchors.horizontalCenter: parent.horizontalCenter
    anchors.bottom: content.top
    anchors.bottomMargin: 8
    width: content.width
    horizontalAlignment: Text.AlignHCenter
    color: scene.capsLock ? "#ffdb97" : "white"
    text: [scene.capsLock ? qsTr("Caps Lock") : "",
           scene.editing || scene.showLayoutWhileIdle ? scene.keyboardLayout : ""].filter(Boolean).join("  ·  ")
  }
  Row {
    objectName: "fingerprintHint"
    anchors.top: content.bottom
    anchors.topMargin: Design.spacing.section
    anchors.horizontalCenter: parent.horizontalCenter
    spacing: 8
    opacity: scene.fingerprint && (scene.fingerprint !== "ready" || retryHint.running
      || scene.enabledWidget("showFingerprintHint")) ? 1 : 0
    Behavior on opacity { NumberAnimation { duration: scene.timing(130) } }
    Image {
      id: readerIcon
      objectName: "readerIcon"
      SequentialAnimation {
        id: scanPulse
        NumberAnimation { target: readerIcon; property: "scale"; to: scene.fingerprint === "retry" ? 0.86 : 1.13; duration: scene.timing(100); easing.type: Easing.OutQuad }
        NumberAnimation { target: readerIcon; property: "scale"; to: 1; duration: scene.timing(155); easing.type: Easing.InOutQuad }
      }
      source: parent.opacity > 0 ? scene.fingerprintIcon : ""
      sourceSize.width: 24
      sourceSize.height: 24
    }
    Text {
      anchors.verticalCenter: parent.verticalCenter
      font.family: Design.typography.family
      font.pixelSize: Design.typography.section
      color: scene.fingerprint === "matched" ? "#83e6b2"
        : retryHint.running || scene.fingerprint === "retry" ? "#ffdb97" : "white"
      Behavior on color { ColorAnimation { duration: scene.timing(100) } }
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
