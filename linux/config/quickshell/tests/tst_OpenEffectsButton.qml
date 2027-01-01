import QtQuick
import QtTest
import ".."
import "../DesignTokens.js" as Design

TestCase {
  id: fixture
  name: "OpenEffectsButton"
  visible: true
  when: windowShown
  width: 160
  height: 80
  property bool available: true
  property bool pending: false
  property bool bypass: false
  property string error: ""
  property string description: "Effects"
  property int toggles: 0
  property int checks: 0
  function toggle() { toggles++ }
  function refresh() { checks++ }
  OpenEffectsButton {
    id: button
    anchors.centerIn: parent
    service: fixture
    controller: Object.assign({}, Design.palette(true), {
      fontFamily: Design.typography.family, barFontSize: 16,
      icon: name => Qt.resolvedUrl("../../lucide/svg/" + name + ".svg")
    })
  }
  function test_actions() {
    failOnWarning(/.*/)
    mouseMove(button, 8, 8)
    tryCompare(fixture, "checks", 1)
    mouseClick(button, -2, 8)
    compare(toggles, 1)
    pending = true
    mousePress(button)
    pending = false
    mouseRelease(button)
    compare(toggles, 1)
    available = false
    error = "Unavailable"
    verify(button.available)
    mouseClick(button)
    compare(checks, 2)
    mousePress(button)
    available = true
    error = ""
    mouseRelease(button)
    compare(toggles, 1)
    bypass = true
    mouseClick(button)
    compare(toggles, 2)
    available = false
    verify(!button.available)
  }
}
