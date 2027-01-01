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
    controller: Object.assign({}, Design.palette(true), { fontFamily: "Sans",
      icon: name => Qt.resolvedUrl("../../lucide/svg/" + name + ".svg") })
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
    failOnWarning(/.*/)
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
    button.description = button.text
    tryVerify(() => !hintVisible())
    button.text = ""
    button.iconName = "copy"
    tryVerify(hintVisible, 1000)
    button.description = ""
    tryVerify(() => !hintVisible())
  }
}
