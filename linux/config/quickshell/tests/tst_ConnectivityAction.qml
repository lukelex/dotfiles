import QtQuick
import QtQuick.Controls
import QtTest
import ".."
import "../DesignTokens.js" as Design

TestCase {
  id: test
  name: "ConnectivityAction"
  when: windowShown
  visible: true
  width: 400
  height: 240
  property bool pinned: true
  property var controller: Object.assign({}, Design.palette(true), { fontFamily: "Sans" })

  ConnectivityAction {
    id: action
    host: test
    width: 300
    y: 100
    title: "Saved network"
    subtitle: "Saved / 80%"
  }
  SignalSpy { id: clicks; target: action; signalName: "activated" }

  function popupVisible() {
    return action.Overlay.overlay.children.some(child => child.visible && child.width > 0)
  }

  function test_labelHoverAndClick() {
    mouseMove(action, 50, 30)
    tryCompare(action, "color", Qt.color(test.controller.controlHover), 100)
    wait(150)
    verify(!popupVisible())
    tryVerify(popupVisible, 1000)
    mouseClick(action, 50, 30)
    compare(clicks.count, 1)
    mouseMove(test, 380, 220)
    tryVerify(() => !popupVisible())
  }

  function test_switchLabelShowsHintWithoutToggling() {
    action.radioSwitch = true
    clicks.clear()
    mouseMove(action, 50, 30)
    tryVerify(popupVisible, 1000)
    mouseClick(action, 50, 30)
    compare(clicks.count, 0)
    mouseMove(action, 265, 30)
    tryVerify(() => !popupVisible())
    mouseClick(action, 265, 30)
    compare(clicks.count, 1)
    action.radioSwitch = false
  }
}
