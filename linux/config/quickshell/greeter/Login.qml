import QtQuick
import "../lock" as Lock
import "../DesignTokens.js" as Design

FocusScope {
  id: login
  focus: true
  required property bool available
  property alias wallpaper: scene.wallpaper
  property string account: ""
  property string notice: ""
  property string question: ""
  property bool secret: false
  property bool cancelling: false
  property bool debugSession: false
  readonly property string sessionName: debugSession ? qsTr("i3 (debug log)") : "i3"
  readonly property bool inSession: account !== ""
  signal identify(string user)
  signal answer(string response)
  signal cancel()

  function abandon(): void {
    input.clear()
    if (!inSession) {
      reset("")
      return
    }
    if (cancelling) return
    cancelling = true
    cancel()
  }

  Timer {
    id: expiry
    interval: 60000
    running: !login.cancelling && (login.inSession || input.length > 0 || login.debugSession)
    onTriggered: login.abandon()
  }

  function reset(reason: string): void {
    input.clear()
    question = ""
    account = ""
    secret = false
    cancelling = false
    debugSession = false
    notice = reason
  }

  function prompt(message: string, requiredAnswer: bool, echo: bool): void {
    if (cancelling || !inSession) return
    if (!requiredAnswer) {
      notice = message
      return
    }
    input.clear()
    secret = !echo
    question = message.trim() || qsTr("Response")
    expiry.restart()
  }

  Lock.LockScreen {
    id: scene
    anchors.fill: parent
    idleHint: qsTr("Type your username to sign in")
    message: !login.available ? qsTr("Login unavailable")
      : login.cancelling ? qsTr("Cancelling…")
      : !login.inSession ? input.text
      : !login.question ? qsTr("Signing in…")
      : login.secret ? login.question : input.text || login.question
  }

  Text {
    anchors.bottom: parent.bottom
    anchors.bottomMargin: Design.spacing.section
    anchors.horizontalCenter: parent.horizontalCenter
    width: parent.width - 32
    horizontalAlignment: Text.AlignHCenter
    font.family: Design.typography.family
    font.pixelSize: Design.typography.section
    color: "white"
    textFormat: Text.PlainText
    wrapMode: Text.Wrap
    maximumLineCount: 3
    elide: Text.ElideRight
    text: [login.notice, login.inSession
      ? login.account + "  ·  " + login.sessionName + "  ·  " + qsTr("Esc to change user")
      : login.sessionName + "  ·  " + qsTr("F2 to change session")].filter(Boolean).join("\n")
  }

  TextInput {
    id: input
    objectName: "loginInput"
    focus: true
    opacity: 0
    readOnly: !login.available || login.cancelling || (login.inSession && !login.question)
    echoMode: login.secret ? TextInput.NoEcho : TextInput.Normal
    inputMethodHints: Qt.ImhNoPredictiveText | Qt.ImhNoAutoUppercase
      | (login.secret ? Qt.ImhHiddenText | Qt.ImhSensitiveData : 0)
    onLengthChanged: scene.showCount(login.secret ? length : 0)
    onTextEdited: if (expiry.running) expiry.restart()
    Keys.onEscapePressed: login.abandon()
    Keys.onPressed: event => {
      if (event.key === Qt.Key_F2) {
        event.accepted = true
        if (!event.isAutoRepeat && !login.inSession && login.available)
          login.debugSession = !login.debugSession
        return
      }
      if (event.matches(StandardKey.Paste) || event.matches(StandardKey.Copy)
          || event.matches(StandardKey.Cut) || event.isAutoRepeat && (event.key === Qt.Key_Return || event.key === Qt.Key_Enter))
        event.accepted = true
    }
    onAccepted: {
      if (readOnly) return
      login.notice = ""
      if (!login.inSession) {
        const user = text.trim()
        if (!user) return
        clear()
        login.account = user
        login.identify(user)
      } else {
        login.question = ""
        const response = text
        clear()
        login.answer(response)
      }
    }
  }
}
