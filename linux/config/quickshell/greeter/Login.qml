pragma ComponentBehavior: Bound
import QtQuick
import "Sessions.js" as Sessions
import QtQuick.Controls
import "../lock" as Lock
import "../DesignTokens.js" as Design

FocusScope {
  id: login
  focus: true
  required property bool available
  property alias wallpaper: scene.wallpaper
  property alias capsLock: scene.capsLock
  property alias keyboardLayout: scene.keyboardLayout
  readonly property alias now: scene.now
  property string battery: ""
  property string network: ""
  property string audio: ""
  property var show: ({})
  property list<string> quotes: []
  property string defaultUser: ""
  property string selected: ""
  property bool launching: false
  property bool launchRequested: false
  property bool submitted: false
  property bool rejected: false
  readonly property bool canSwitch: sessions.length > 1 && !submitted && (!inSession || account === defaultUser)
  property list<string> actions: []
  property string confirmation: ""
  property bool powerPending: false
  readonly property var choices: [
    { action: "Suspend", key: Qt.Key_F8, label: qsTr("F8 Suspend") },
    { action: "Reboot", key: Qt.Key_F9, label: qsTr("F9 Restart") },
    { action: "PowerOff", key: Qt.Key_F10, label: qsTr("F10 Shut down") }
  ]
  property string account: ""
  property string notice: ""
  property string question: ""
  property bool secret: false
  property bool cancelling: false
  property list<string> sessions: Sessions.available
  property int sessionIndex: 0
  readonly property string session: sessions[sessionIndex]
  readonly property bool debugSession: session === "debug"
  readonly property string sessionName: debugSession ? qsTr("i3 (debug log)") : session === "i3" ? "i3" : "Hyprland"
  readonly property bool inSession: account !== ""
  signal identify(string user)
  signal answer(string response)
  signal cancel()
  signal power(string action)
  signal brightness(int steps)
  signal volume(int steps)
  function volumeLevel(percent: int, muted: bool): void {
    scene.showLevel("Volume", percent, muted, 1400)
  }
  signal faded()

  function level(percent: int): void {
    scene.showLevel("Brightness", percent, false, 1400)
  }

  function begin(user: string): void {
    if (!user || !available || inSession || launching || confirmation || powerPending) return
    input.clear()
    notice = ""
    rejected = false
    selected = ""
    account = user
    identify(user)
  }

  function failed(reason, denied = true) {
    if (cancelling) {
      cancelled()
      return
    }
    const user = account
    const choice = sessionIndex
    reset(reason)
    selected = user
    rejected = denied && !!user
    sessionIndex = choice
  }

  function cancelled(): void {
    const pending = confirmation
    const user = selected
    reset("")
    selected = user
    confirmation = pending
  }

  function askPower(action: string): void {
    if (!actions.includes(action) || powerPending || launchRequested || cancelling || confirmation) return
    abandon()
    confirmation = action
    selected = defaultUser
  }

  function confirmPower(): void {
    if (cancelling || powerPending || !confirmation || inSession) return
    powerPending = true
    power(confirmation)
  }

  function abandon(): void {
    if (launchRequested || powerPending) return
    input.clear()
    if (!inSession) {
      const restore = confirmation ? selected : ""
      reset("")
      selected = restore
      return
    }
    if (cancelling) return
    cancelling = true
    cancel()
  }

  Timer {
    id: expiry
    objectName: "expiry"
    interval: 60000
    running: !login.cancelling && !login.launchRequested && !login.powerPending
      && (login.inSession || input.length > 0 || login.sessionIndex !== 0 || !!login.confirmation
          || (!!login.selected && login.selected !== login.defaultUser) || !!login.notice)
    onTriggered: {
      login.abandon()
      login.selected = login.defaultUser
    }
  }

  function reset(reason: string): void {
    rejected = false
    input.clear()
    selected = ""
    launchRequested = false
    submitted = false
    confirmation = ""
    powerPending = false
    question = ""
    account = ""
    secret = false
    cancelling = false
    sessionIndex = 0
    notice = reason
  }

  function prompt(message: string, requiredAnswer: bool, echo: bool): void {
    if (cancelling || !inSession) return
    if (!requiredAnswer) {
      notice = message
      return
    }
    input.clear()
    // A new challenge supersedes the previous reader instructions.
    notice = ""
    secret = !echo
    question = message.trim() || qsTr("Response")
    expiry.restart()
  }

  Lock.LockScreen {
    id: scene
    anchors.fill: parent
    unlocking: login.launching
    rejected: login.rejected
    onExitFinished: login.faded()
    footerHeight: footer.height + 2 * Design.spacing.section
    showLayoutWhileIdle: true
    widgets: ({
      motion: login.show.motion ?? "normal",
      showClock: login.show.clock !== false,
      showDate: login.show.date !== false,
      network: login.show.network !== false ? login.network : "",
      audio: login.show.audio !== false ? login.audio : "",
      greeting: login.show.greeting === false ? "" : now.getHours() < 12 ? qsTr("Good morning")
        : now.getHours() < 18 ? qsTr("Good afternoon") : qsTr("Good evening"),
      battery: login.show.battery !== false ? login.battery : "",
      quote: login.show.quote !== false && login.quotes.length ? login.quotes[Math.floor(Date.UTC(now.getFullYear(),
        now.getMonth(), now.getDate()) / 86400000) % login.quotes.length] : ""
    })
    idleHint: login.selected ? qsTr("Press Enter to sign in")
      : login.question ? login.question : qsTr("Type your username to sign in")
    message: login.cancelling ? qsTr("Cancelling…")
      : login.powerPending ? qsTr("Please wait…")
      : login.confirmation ? (login.confirmation === "Suspend" ? qsTr("Suspend?")
        : login.confirmation === "Reboot" ? qsTr("Restart?") : qsTr("Shut down?"))
      : !login.available ? qsTr("Login unavailable")
      : login.rejected ? qsTr("Press Enter to retry")
      : !login.inSession ? input.text
      : !login.question ? qsTr("Signing in…")
      : login.secret ? (input.length ? login.question : "") : input.text || login.question
  }

  component Action: AbstractButton {
    id: button
    focusPolicy: Qt.NoFocus
    implicitWidth: label.implicitWidth + 16
    implicitHeight: 32
    background: Rectangle {
      color: Design.actionFill(Design.palette(true, ""), false, button.hovered, button.down, "#66000000")
      radius: Design.radius.control
      Behavior on color { ColorAnimation { duration: scene.timing(Design.motion.hover) } }
    }
    contentItem: Text {
      id: label
      text: button.text
      color: "white"
      font.family: Design.typography.family
      font.pixelSize: Design.typography.body
      horizontalAlignment: Text.AlignHCenter
      verticalAlignment: Text.AlignVCenter
    }
  }
  Column {
    id: footer
    objectName: "loginFooter"
    anchors.bottom: parent.bottom
    anchors.bottomMargin: Design.spacing.section
    anchors.horizontalCenter: parent.horizontalCenter
    width: parent.width - 32
    spacing: Design.spacing.small
    opacity: scene.widgetReveal(0.3) * (scene.unlocking ? scene.reveal : 1)
    transform: Translate { y: !scene.travel ? 0 : 8 * (1 - footer.opacity) }
    // Actions arrive after logind responds. Ease the hint and quote up to
    // make room instead of jumping by a full row.
    height: implicitHeight
    Behavior on height {
      enabled: !login.confirmation
      NumberAnimation { duration: scene.timing(180); easing.type: Easing.OutCubic }
    }
    add: Transition {
      NumberAnimation { property: "opacity"; from: 0; to: 1; duration: scene.timing(Design.motion.enter) }
    }
    enabled: !login.launchRequested && !login.cancelling && !login.powerPending
    Text {
      width: parent.width
      horizontalAlignment: Text.AlignHCenter
      font.family: Design.typography.family
      font.pixelSize: Design.typography.section
      color: "white"
      textFormat: Text.PlainText
      wrapMode: Text.Wrap
      maximumLineCount: 4
      elide: Text.ElideRight
      visible: !login.confirmation
      text: [login.notice, [login.account || login.selected, login.sessionName,
        login.account || login.selected ? qsTr("Esc to change user") : "",
        login.canSwitch ? qsTr("F2 to change session") : ""].filter(Boolean).join("  ·  ")]
        .filter(Boolean).join("\n")
    }
    Grid {
      anchors.horizontalCenter: parent.horizontalCenter
      columns: Math.max(1, Math.min(3, Math.floor(parent.width / 103)))
      spacing: Design.spacing.small
      visible: !login.confirmation && login.actions.length > 0
      Repeater {
        model: login.choices
        delegate: Action {
          required property var modelData
          visible: login.actions.includes(modelData.action)
          text: modelData.label
          onClicked: login.askPower(modelData.action)
        }
      }
    }
    Row {
      anchors.horizontalCenter: parent.horizontalCenter
      visible: !!login.confirmation && !login.powerPending
      spacing: Design.spacing.small
      Action { text: qsTr("Esc Cancel"); onClicked: login.abandon() }
      Action { text: qsTr("Enter Confirm"); onClicked: login.confirmPower() }
    }
  }

  TextInput {
    id: input
    objectName: "loginInput"
    focus: true
    opacity: 0
    readOnly: !login.available || login.cancelling || login.launchRequested || !!login.selected
      || !!login.confirmation || (login.inSession && !login.question)
    echoMode: login.secret ? TextInput.NoEcho : TextInput.Normal
    inputMethodHints: Qt.ImhNoPredictiveText | Qt.ImhNoAutoUppercase
      | (login.secret ? Qt.ImhHiddenText | Qt.ImhSensitiveData : 0)
    onLengthChanged: scene.showCount(login.secret ? length : 0)
    onTextEdited: if (expiry.running) expiry.restart()
    Keys.onPressed: event => {
      const enter = event.key === Qt.Key_Return || event.key === Qt.Key_Enter
      if ([Qt.Key_VolumeUp, Qt.Key_VolumeDown, Qt.Key_VolumeMute].includes(event.key)) {
        event.accepted = true
        if (login.show.audio !== false && !(event.isAutoRepeat && event.key === Qt.Key_VolumeMute))
          login.volume(event.key === Qt.Key_VolumeUp ? 1 : event.key === Qt.Key_VolumeDown ? -1 : 0)
        return
      }
      if (event.key === Qt.Key_MonBrightnessUp || event.key === Qt.Key_MonBrightnessDown) {
        event.accepted = true
        login.brightness(event.key === Qt.Key_MonBrightnessUp ? 1 : -1)
        return
      }
      if (login.launchRequested || login.cancelling || login.powerPending || (event.isAutoRepeat && enter)) {
        event.accepted = true
        return
      }
      if (event.key === Qt.Key_Escape || login.confirmation) {
        event.accepted = true
        if (event.isAutoRepeat) return
        if (event.key === Qt.Key_Escape) login.abandon()
        else if (enter) login.confirmPower()
        return
      }
      const choice = event.modifiers === Qt.NoModifier && login.choices.find(item => item.key === event.key)
      if (choice) {
        event.accepted = true
        if (!event.isAutoRepeat) login.askPower(choice.action)
        return
      }
      if (enter && login.selected) {
        event.accepted = true
        login.begin(login.selected)
        return
      }
      if (event.key === Qt.Key_F2) {
        event.accepted = true
        if (!event.isAutoRepeat && login.canSwitch && login.available)
          login.sessionIndex = (login.sessionIndex + 1) % login.sessions.length
        return
      }
      if (event.matches(StandardKey.Paste) || event.matches(StandardKey.Copy)
          || event.matches(StandardKey.Cut))
        event.accepted = true
    }
    onAccepted: {
      if (readOnly) return
      login.notice = ""
      if (!login.inSession) {
        login.begin(text.trim())
      } else {
        login.submitted = true
        login.question = ""
        const response = text
        clear()
        login.answer(response)
      }
    }
  }
}
