import QtQuick
import QtQuick.Controls
import QtTest
import ".."
import "../DesignTokens.js" as Design

TestCase {
  id: test
  name: "NotificationButton"
  when: windowShown
  visible: true
  width: 400
  height: 240

  NotificationButton {
    id: button
    controller: Object.assign({}, Design.palette(true), { fontFamily: "Sans" })
    text: "Copy"
    description: "Copy notification text"
    x: 240
    y: 160
  }
  SignalSpy { id: clicks; target: button; signalName: "clicked" }

  function hintVisible() {
    return button.Overlay.overlay.children.some(child => child.visible && child.width > 0)
  }

  function test_hoverAndFocus() {
    mouseMove(button, 10, 10)
    wait(100)
    verify(!hintVisible())
    mouseMove(test, 10, 10)
    wait(550)
    verify(!hintVisible())
    button.forceActiveFocus()
    tryVerify(hintVisible, 1000)
    keyClick(Qt.Key_Return)
    compare(clicks.count, 1)
    button.enabled = false
    tryVerify(() => !hintVisible())
    button.enabled = true
    test.forceActiveFocus()
    mouseMove(button, 10, 10)
    tryVerify(hintVisible, 1000)
    mouseClick(button, 10, 10)
    compare(clicks.count, 2)
    button.description = ""
    tryVerify(() => !hintVisible())
  }
}
