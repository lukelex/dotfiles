import QtQuick
import QtTest
import "../greeter"

TestCase {
  name: "Greeter"
  when: windowShown
  visible: true
  width: 640
  height: 480
  Login {
    id: login
    anchors.fill: parent
    available: true
  }
  SignalSpy { id: identified; target: login; signalName: "identify" }
  SignalSpy { id: answered; target: login; signalName: "answer" }
  SignalSpy { id: cancelled; target: login; signalName: "cancel" }

  function init() {
    login.reset("")
    login.forceActiveFocus()
    identified.clear()
    answered.clear()
    cancelled.clear()
    keyClick(Qt.Key_A)
    keyClick(Qt.Key_Return)
    compare(identified.count, 1)
    compare(identified.signalArguments[0][0], "a")
  }
  function test_prompts() {
    const field = findChild(login, "loginInput")
    login.prompt("Info", false, false)
    keyClick(Qt.Key_Return)
    compare(answered.count, 0)
    login.prompt("Password", true, false)
    keyClick(Qt.Key_B)
    compare(field.echoMode, TextInput.NoEcho)
    keyClick(Qt.Key_Return)
    keyClick(Qt.Key_Return)
    compare(field.text, "")
    compare(answered.count, 1)
    compare(answered.signalArguments[0][0], "b")
    login.prompt("Code", true, true)
    compare(field.echoMode, TextInput.Normal)
    keyClick(Qt.Key_C)
    keyClick(Qt.Key_Return)
    compare(answered.count, 2)
    compare(answered.signalArguments[1][0], "c")
  }
  function test_session() {
    login.reset("")
    keyClick(Qt.Key_A)
    keyClick(Qt.Key_F2)
    verify(login.debugSession)
    keyClick(Qt.Key_Return)
    compare(login.account, "a")
    keyClick(Qt.Key_F2)
    verify(login.debugSession)
    login.reset("Failed")
    verify(!login.debugSession)
  }
  function test_cancel() {
    login.prompt("Password", true, false)
    keyClick(Qt.Key_B)
    keyClick(Qt.Key_Escape)
    keyClick(Qt.Key_Escape)
    login.prompt("Late", true, true)
    keyClick(Qt.Key_Return)
    compare(cancelled.count, 1)
    compare(answered.count, 0)
    compare(findChild(login, "loginInput").text, "")
    login.reset("Failed")
    compare(login.account, "")
    compare(login.notice, "Failed")
  }
}
