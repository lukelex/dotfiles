pragma ComponentBehavior: Bound
import QtQuick
import "../DesignTokens.js" as Design

Rectangle {
  id: scene
  property bool secondary: false
  property string outputName: ""
  property string personalDetails: "all displays"
  readonly property bool conceal: secondary || (personalDetails !== "all displays"
    && !(personalDetails === "built-in only" && /^(eDP|LVDS|DSI)(-?\d+)*$/i.test(outputName)))
  readonly property var personal: conceal ? {} : widgets
  property url iconDirectory: Qt.resolvedUrl("../../lucide/svg/")
  readonly property var displayedFrame: background.current?.frame ?? wallpaper
  // Map the label's ink, not its full-width container, through the same
  // centered PreserveAspectCrop used by the wallpaper.
  function brightBehind(label: Text): bool {
    const frame = displayedFrame
    if (!frame || frame.options?.adaptiveContrast === false) return false
    if (frame.luma?.length !== 63 || !frame.aspect || !width || !height)
      return (frame.shade ?? 0) > 0.3
    const w = Math.max(width, height * frame.aspect)
    const h = w / frame.aspect
    const span = Math.min(label.width, label.contentWidth)
    let x = label.horizontalAlignment === Text.AlignRight ? label.width - span
      : label.horizontalAlignment === Text.AlignHCenter ? (label.width - span) / 2 : 0
    let y = label.height / 2
    for (let node = label; node && node !== scene; node = node.parent) {
      x += node.x
      y += node.y
    }
    const row = Math.max(0, Math.min(6, Math.floor((0.5 + (y - height / 2) / h) * 7)))
    for (const offset of [0.15, 0.5, 0.85]) {
      const col = Math.max(0, Math.min(8, Math.floor((0.5 + (x + span * offset - width / 2) / w) * 9)))
      if (frame.luma[row * 9 + col] > 140) return true
    }
    return false
  }
  property color accent: displayedFrame?.accent ?? "#c6dcf6"
  Behavior on accent { ColorAnimation { duration: scene.timing(220) } }
  readonly property bool statusLeft: widgets.statusPosition === "left"
  readonly property string clockSize: widgets.clockSize ?? "standard"
  readonly property string placement: widgets.clockPosition ?? "auto"
  readonly property bool upper: placement === "upper" || (placement === "auto" && !!displayedFrame?.upper)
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
    opacity: expiry.running && !scene.unlocking ? 1 : 0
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
          color: scene.accent
        Behavior on width { NumberAnimation { duration: scene.timing(110); easing.type: Easing.OutCubic } }
      }
    }
  }
  property string message: ""
  property string powerAction: ""
  property bool highContrast: false
  property bool largePrompt: false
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
  readonly property bool passwordOnly: fingerprint === "password" || fingerprint === "unavailable"
  property url fingerprintIcon: Qt.resolvedUrl("../../lucide/svg/fingerprint.svg")
  onFingerprintChanged: {
    if (passwordOnly) fallbackHint.restart()
    else fallbackHint.stop()
    if (travel && fingerprint && (fingerprint !== "ready" || !retryHint.running))
      scanPulse.restart()
    if (fingerprint === "retry")
      retryHint.restart()
    else if (fingerprint !== "ready")
      retryHint.stop()
  }
  Timer {
    id: fallbackHint
    interval: 6000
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
  // Both hosts signal the first 15 seconds of inactivity. The remaining
  // 45 seconds need one deadline, with no polling or display power writes.
  property bool quiet: false
  property bool idle: false
  property bool automaticDimming: true
  readonly property bool ambient: (quiet || idle) && !editing && !unlocking
  readonly property bool dimmed: idle && ambient
  property bool oledProtection: false
  property double lockEpoch: 0
  // Saver and authentication surfaces share the launch epoch. Reuse the
  // clock tick for idle movement, without a timer or a continuous animation.
  readonly property bool protect: oledProtection && !loginSurface
  readonly property int shiftStep: {
    if (!protect) return 0
    // Mix seconds and minutes so a daily lock at the same time also moves.
    const seed = lockEpoch ^ Math.floor(lockEpoch / 60) ^ Math.floor(lockEpoch / 86400)
    const minutes = dimmed ? Math.floor(now.getTime() / 60000) - Math.floor(lockEpoch / 60) : 0
    return (seed + minutes) & 15
  }
  property real shiftX: protect ? 8 - 2 * Math.abs(shiftStep - 8) : 0
  property real shiftY: protect ? 4 - Math.abs((shiftStep + 4) % 16 - 8) : 0
  Behavior on shiftX { enabled: scene.travel; NumberAnimation { duration: 240 } }
  Behavior on shiftY { enabled: scene.travel; NumberAnimation { duration: 240 } }
  onQuietChanged: {
    if (!automaticDimming) return
    idle = false
    if (!quiet && liveClock) now = new Date()
    if (quiet) dimDeadline.restart()
    else dimDeadline.stop()
  }
  Timer {
    id: dimDeadline
    objectName: "dimDeadline"
    interval: 45000
    onTriggered: if (scene.quiet) scene.idle = true
  }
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
  property bool loginSurface: false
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
  property alias previewEffect: background.previewEffect
  readonly property bool wallpaperReady: background.current !== null
  onWallpaperChanged: background.present(wallpaper)
  Timer {
    id: instructions
    interval: 5500
    running: !scene.editing
  }
  property date now: new Date()
  signal resumed()
  function prepareForSleep(sleeping: bool): void {
    if (sleeping) return
    if (liveClock) now = new Date()
    resumed()
  }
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
  color: "#111820"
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
    exitProgress: scene.unlocking ? 1 - scene.reveal : 0
  }
  // Decoding can finish after the clock animation. Fade from the opaque
  // fallback only once the first image is ready. The authentication window
  // replaces an already visible landscape and must never replay this fade.
  Rectangle {
    anchors.fill: parent
    color: scene.color
    opacity: scene.promptHost || scene.wallpaperReady ? 0 : 1
    Behavior on opacity {
      enabled: !scene.promptHost && scene.reveal === 1
      NumberAnimation { duration: scene.timing(300); easing.type: Easing.InOutQuad }
    }
  }
  Rectangle {
    anchors.fill: parent
    color: "black"
    opacity: scene.highContrast || (scene.protect && scene.dimmed) ? 1 : 0
    visible: opacity > 0
    Behavior on opacity {
      id: oledFade
      NumberAnimation { duration: scene.timing(oledFade.targetValue > 0 ? 1800 : 140) }
    }
  }
  component Caption: Text {
    id: caption
    width: parent.width
    horizontalAlignment: Text.AlignHCenter
    font.family: Design.typography.family
    font.pixelSize: Design.typography.heading
    color: "white"
    style: scene.brightBehind(caption) ? Text.Outline : Text.Raised
    styleColor: style === Text.Outline ? "#d9000000" : "#99000000"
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
    property real entrance: 1
    opacity: entrance * (scene.unlocking ? scene.reveal : 1)
    transform: Translate { y: !scene.travel ? 0 : 4 * (1 - label.opacity) }
    Component.onCompleted: if (visible && !handoff.running) appear.restart()
    onVisibleChanged: {
      appear.stop()
      if (visible && !handoff.running) appear.start()
      else entrance = 1
    }
    NumberAnimation {
      id: appear
      target: label
      property: "entrance"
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
    property alias ink: current.color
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
      // Never crossfade the last private value onto a newly attached output.
      if (scene.conceal && !text) {
        fade.stop()
        outgoing.text = current.text = ""
        current.opacity = 1
        return
      }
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
      color: current.color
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
  component SystemReading: Item {
    id: systemReading
    required property string value
    required property string symbol
    property bool warning: false
    property color warningInk: "#ffdb97"
    visible: reading.occupied
    width: parent.width
    implicitHeight: Math.max(18, reading.implicitHeight)
    // Loading the shared icon directly keeps the standalone locker from
    // importing the desktop shell and its service dependencies.
    Loader {
      active: !!systemReading.value && !scene.secondary
      width: 18
      height: 18
      x: scene.statusLeft ? 0 : parent.width - width
      anchors.verticalCenter: parent.verticalCenter
      Component.onCompleted: setSource(Qt.resolvedUrl("../LucideIcon.qml"), {
        source: Qt.binding(() => scene.iconDirectory.toString() + systemReading.symbol + ".svg"),
        color: Qt.binding(() => systemReading.warning ? systemReading.warningInk : scene.accent)
      })
    }
    Reading {
      id: reading
      width: parent.width - 26
      x: scene.statusLeft ? 26 : 0
      anchors.verticalCenter: parent.verticalCenter
      horizontalAlignment: scene.statusLeft ? Text.AlignLeft : Text.AlignRight
      text: systemReading.value
      ink: systemReading.warning ? systemReading.warningInk : "white"
    }
  }
  component WidgetGroup: Column {
    id: group
    property real delay: 0.1
    property bool essential: false
    property real presence: scene.dimmed || (scene.ambient && !essential) ? 0 : 1
    Behavior on presence { NumberAnimation { duration: scene.timing(scene.ambient ? 320 : 140) } }
    opacity: scene.widgetReveal(delay) * presence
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
    visible: !scene.secondary && height >= 430 && width >= 350
    opacity: scene.editing ? 0 : scene.unlocking ? scene.reveal : 1
    Behavior on opacity {
      enabled: !scene.unlocking
      NumberAnimation { duration: scene.timing(scene.editing ? 160 : 240); easing.type: Easing.InOutQuad }
    }
    WidgetGroup {
      objectName: "greetingGroup"
      visible: !scene.conceal
      x: scene.statusLeft ? margins.width - width : 0
      width: margins.width * 0.48
      spacing: Design.spacing.small
      Reading {
        text: scene.personal.greeting ?? ""
        horizontalAlignment: scene.statusLeft ? Text.AlignRight : Text.AlignLeft
        font.pixelSize: Design.typography.section
        font.weight: Font.Medium
      }
      Reading { text: scene.personal.weather ?? ""; horizontalAlignment: scene.statusLeft ? Text.AlignRight : Text.AlignLeft }
      Reading { text: scene.personal.security ?? ""; horizontalAlignment: scene.statusLeft ? Text.AlignRight : Text.AlignLeft }
    }
    WidgetGroup {
      objectName: "systemGroup"
      essential: true
      delay: 0.18
      x: scene.statusLeft ? 0 : margins.width - width
      width: margins.width * 0.48
      spacing: Design.spacing.small
      SystemReading {
        objectName: "batteryReading"
        readonly property string raw: scene.widgets.battery ?? ""
        readonly property bool charging: raw.startsWith("󰂄 ") || raw.includes(qsTr("Charging"))
        readonly property string level: raw.replace(/^(󰂄|󰁹) /, "")
        readonly property var indicator: Design.batteryIndicator(parseFloat(level), charging)
        warning: indicator.warning
        warningInk: Design.warningYellow
        symbol: indicator.symbol
        value: warning ? qsTr("Low battery · %1").arg(level.split("·")[0].trim()) : level
      }
      SystemReading {
        readonly property string raw: scene.personal.network ?? ""
        value: raw.replace(/^(󰤭|󰤨|󰈀|󰛳) /, "")
        warning: raw.startsWith("󰤭 ") || raw === qsTr("Offline")
        symbol: warning ? "wifi-off" : raw.startsWith("󰤨 ") || raw === qsTr("Wi-Fi") ? "wifi" : "network"
      }
      Reading {
        horizontalAlignment: scene.statusLeft ? Text.AlignLeft : Text.AlignRight
        text: scene.ambient ? "" : [scene.widgets.vpn, scene.widgets.audio].filter(Boolean).join("  ·  ")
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
        text: margins.height - scene.footerHeight >= 560 ? scene.personal.quote ?? "" : ""
        font.italic: true
        font.pixelSize: Design.typography.body
      }
      Item {
        width: parent.width
        height: Math.max(player.implicitHeight, inbox.implicitHeight)
        visible: track.occupied || alerts.occupied || (scene.personal.previews?.length ?? 0) > 0
        Row {
          id: player
          anchors.bottom: parent.bottom
          width: inbox.visible ? parent.width * 0.48 : parent.width
          visible: !scene.conceal && track.occupied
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
            source: scene.personal.art ?? ""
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
              text: scene.personal.media ?? ""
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
          visible: alerts.occupied || (scene.personal.previews?.length ?? 0) > 0
          width: player.visible ? parent.width * 0.48 : parent.width
          Reading {
            id: alerts
            horizontalAlignment: Text.AlignRight
            text: [scene.widgets.dnd, scene.widgets.notifications].filter(Boolean).join("  ·  ")
          }
          Repeater {
            model: scene.personal.previews?.length ?? 0
            delegate: IncomingStatus {
              required property int index
              horizontalAlignment: Text.AlignRight
              text: scene.personal.previews?.[index] ?? ""
            }
          }
        }
      }
    }
  }
  Column {
    id: content
    opacity: scene.unlocking ? scene.reveal : 1
    anchors.centerIn: parent
    // Keep the prompt centered until the login actions need the space.
    readonly property real roomBelow: (scene.height - height) / 2
    readonly property real clearance: scene.footerHeight + (keyboard.visible ? keyboard.height + 8 : 0)
    anchors.verticalCenterOffset: Math.min(0, Math.max(8 - roomBelow, Math.min(roomBelow - clearance,
      scene.upper && scene.height >= 650 && scene.width >= 850 ? -scene.height * 0.14 : 0)))
      + (!scene.travel ? 0 : (1 - scene.reveal) * (scene.unlocking ? -12 : 16))
    Behavior on anchors.verticalCenterOffset {
      enabled: scene.travel && scene.reveal === 1 && !scene.unlocking && !scene.promptHost
      NumberAnimation { duration: 200; easing.type: Easing.OutCubic }
    }
    width: Math.min(520, parent.width - 32)
    spacing: scene.height < 600 ? Design.spacing.small : Design.spacing.section
    Reading {
      objectName: "lockClock"
      transform: Translate { x: scene.shiftX; y: scene.shiftY }
      horizontalAlignment: Text.AlignHCenter
      visible: scene.enabledWidget("showClock")
      text: Qt.formatTime(scene.now, "HH:mm")
      font.pixelSize: Math.min(128, scene.height / 6.5, width / 4)
        * (scene.clockSize === "compact" ? 0.76 : scene.clockSize === "large" ? 1.16 : 1)
      font.weight: Font.Light
      scale: scene.travel && scene.editing ? 0.88 : 1
      transformOrigin: Item.Bottom
      Behavior on scale { NumberAnimation { duration: scene.timing(220); easing.type: Easing.OutCubic } }
    }
    Reading {
      objectName: "lockDate"
      opacity: scene.dimmed ? 0 : 1
      Behavior on opacity { NumberAnimation { duration: scene.timing(180) } }
      horizontalAlignment: Text.AlignHCenter
      font.pixelSize: Design.typography.section
      font.weight: Font.Medium
      visible: !scene.secondary && scene.enabledWidget("showDate")
      text: Qt.formatDate(scene.now, "dddd, d MMMM")
    }
    Item {
      visible: !scene.secondary
      width: Math.min(parent.width, scene.largePrompt ? 460 : 340)
      anchors.horizontalCenter: parent.horizontalCenter
      height: Math.max(scene.largePrompt ? 76 : 52, hint.implicitHeight + 28, promptText.implicitHeight + 20)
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
        font.pixelSize: scene.largePrompt ? 24 : Design.typography.heading
        property real idleOpacity: !scene.ambient && (instructions.running || scene.wallpaper?.options?.hideInstructions === false) ? 1 : 0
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
        color: scene.highContrast ? "black" : "#99131b26"
        border.width: scene.highContrast ? 3 : 1
        border.color: scene.unlocking ? "#83e6b2" : scene.rejected ? "#ffdb97"
          : scene.highContrast ? "white" : scene.dotCount ? scene.accent : "#80ffffff"
        Behavior on border.color { ColorAnimation { duration: scene.timing(130) } }
        Caption {
          anchors.centerIn: parent
          width: parent.width - 24
          id: promptText
          font.pixelSize: scene.largePrompt ? 24 : Design.typography.heading
          text: scene.unlocking ? qsTr("✓ Accepted") : scene.message
          opacity: scene.dotCount && !scene.unlocking ? 0 : 1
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
            width: scene.largePrompt ? Math.min(13, field.pitch * 0.8) : Math.min(9, field.pitch * 0.6)
            height: width
            radius: width / 2
            color: "white"
            opacity: scene.unlocking ? 0 : presence
            scale: !scene.travel ? 1 : (0.4 + 0.6 * presence) * (index === 15 ? field.pulse : 1)
            x: (field.width - width) / 2 + (index - field.centerIndex) * field.pitch
            y: (field.height - height) / 2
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
    anchors.horizontalCenterOffset: scene.shiftX
    anchors.top: parent.top
    anchors.topMargin: (scene.width < 850 ? 85 : 32) + scene.shiftY
    width: scene.width < 850 ? scene.width - 24 : scene.width * 0.36
    horizontalAlignment: Text.AlignHCenter
    color: "#ffdb97"
    font.bold: true
    text: scene.secondary ? "" : [scene.microphoneActive ? qsTr("Microphone active") : "",
           scene.cameraActive ? qsTr("Camera active") : ""].filter(Boolean).join("  ·  ")
  }
  IncomingStatus {
    id: keyboard
    objectName: "keyboardStatus"
    anchors.horizontalCenter: parent.horizontalCenter
    anchors.top: content.bottom
    anchors.topMargin: 8
    width: content.width
    horizontalAlignment: Text.AlignHCenter
    color: scene.capsLock ? "#ffdb97" : "white"
    text: scene.secondary || scene.dimmed ? "" : [scene.capsLock ? qsTr("Caps Lock") : "",
           scene.editing || scene.showLayoutWhileIdle ? scene.keyboardLayout : ""].filter(Boolean).join("  ·  ")
  }
  Caption {
    objectName: "powerNotice"
    anchors.top: content.bottom
    anchors.topMargin: Design.spacing.section + (keyboard.visible ? keyboard.height + 8 : 0)
    anchors.horizontalCenter: parent.horizontalCenter
    width: content.width
    visible: !scene.secondary && !scene.loginSurface && (!!scene.powerAction
      || (scene.dotCount > 0 && scene.enabledWidget("showInstructions") && !scene.unlocking))
    color: scene.powerAction ? "#ffdb97" : "white"
    font.bold: !!scene.powerAction
    font.pixelSize: scene.largePrompt ? 24 : Design.typography.heading
    text: !scene.powerAction ? qsTr("Enter: Unlock · Ctrl+R: Restart · Ctrl+P: Shut down")
      : scene.powerAction === "reboot" ? qsTr("Restart · Unsaved work may be lost")
      : qsTr("Shut down · Unsaved work may be lost")
  }
  Row {
    objectName: "fingerprintHint"
    visible: !scene.powerAction && (!scene.dotCount || !scene.enabledWidget("showInstructions") || scene.loginSurface)
    anchors.top: content.bottom
    anchors.topMargin: Design.spacing.section + (keyboard.visible ? keyboard.height + 8 : 0)
    anchors.horizontalCenter: parent.horizontalCenter
    spacing: 8
    opacity: !scene.secondary && !scene.ambient && scene.fingerprint
      && (!scene.passwordOnly || (fallbackHint.running && !scene.editing))
      && (scene.fingerprint !== "ready" || retryHint.running
      || scene.enabledWidget("showFingerprintHint")) ? (scene.unlocking ? scene.reveal : 1) : 0
    Behavior on opacity {
      enabled: !scene.unlocking
      NumberAnimation { duration: scene.timing(130) }
    }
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
      objectName: "scannerFeedback"
      anchors.verticalCenter: parent.verticalCenter
      font.family: Design.typography.family
      font.pixelSize: Design.typography.section
      width: Math.min(implicitWidth, Math.max(1, scene.width - 56))
      wrapMode: Text.Wrap
      color: scene.fingerprint === "matched" ? "#83e6b2"
        : scene.passwordOnly || retryHint.running || scene.fingerprint === "retry" ? "#ffdb97" : "white"
      Behavior on color { ColorAnimation { duration: scene.timing(100) } }
      text: scene.fingerprint === "matched" ? qsTr("Fingerprint accepted")
        : scene.fingerprint === "recovering" ? qsTr("Reader reconnecting · You can type your password")
        : scene.fingerprint === "unavailable" ? qsTr("Reader unavailable · Use your password")
        : scene.fingerprint === "password" ? qsTr("Use your password to unlock")
        : retryHint.running || scene.fingerprint === "retry" ? qsTr("Try your finger again")
        : scene.dotCount ? qsTr("Press Enter or touch the reader") : qsTr("Touch the fingerprint reader")
    }
  }
  // Dim the whole scene without repeated DDC writes or changing saved levels.
  Rectangle {
    objectName: "idleShade"
    anchors.fill: parent
    z: 9
    color: "black"
    opacity: scene.dimmed ? 0.45 : 0
    visible: opacity > 0
    Behavior on opacity {
      id: shadeChange
      NumberAnimation {
        duration: scene.timing(shadeChange.targetValue > 0 ? 1800 : 140)
        easing.type: Easing.InOutQuad
      }
    }
  }
  // Keep the surface opaque throughout both transitions.
  Rectangle {
    objectName: "transitionCover"
    anchors.fill: parent
    color: scene.loginSurface ? scene.color : "black"
    // On success leave the opaque landscape in place until the compositor
    // removes the secure surface, instead of inserting a black frame.
    opacity: !scene.loginSurface && scene.unlocking && scene.wallpaperReady ? 0 : 1 - scene.reveal
    visible: opacity > 0
  }
}
