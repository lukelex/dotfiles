import QtQuick
import QtQuick.Controls
import QtTest
import ".."
import "../DesignTokens.js" as Design

TestCase {
  id: test
  name: "SettingsSearch"
  when: windowShown
  visible: true
  width: 420
  height: 480
  property bool battery: true

  SettingsSearch {
    id: search
    x: 160
    y: 10
    width: 200
    controller: Object.assign({}, Design.palette(true), { fontFamily: "Sans", batteryAvailable: test.battery })
    sections: [{ key: "power", label: "Power" }, { key: "monitors", label: "Displays" }]
    fields: [{ key: "power.lowThreshold", label: "Low threshold" },
      { key: "display.lockBrightness", label: "Lock brightness" }]
  }
  SignalSpy { id: chosen; target: search; signalName: "chosen" }

  function test_liveCapabilities() {
    search.forceActiveFocus()
    keyClick(Qt.Key_L)
    compare(search.matches.length, 3)
    tryVerify(() => search.Overlay.overlay.children.some(child => child.visible && child.width > 0))
    keyClick(Qt.Key_Down)
    keyClick(Qt.Key_Return)
    compare(chosen.count, 1)
    compare(chosen.signalArguments[0][0].key, "power.lowThreshold")
    compare(search.text, "")
    search.text = "low"
    compare(search.matches.length, 1)
    test.battery = false
    compare(search.matches.length, 0)
    keyClick(Qt.Key_Return)
    compare(chosen.count, 1)
    search.text = "lock"
    compare(search.matches[0].section, "display")
    keyClick(Qt.Key_Escape)
    compare(search.text, "")
  }

  function test_mouseTarget() {
    test.battery = true
    chosen.clear()
    search.forceActiveFocus()
    search.text = "low"
    waitForRendering(search)
    mousePress(search, 20, search.height + 24)
    search.text = "lock"
    mouseRelease(search, 20, search.height + 24)
    compare(chosen.count, 0)
    compare(search.text, "lock")
    mouseClick(search, 20, search.height + 24)
    compare(chosen.count, 1)
    compare(chosen.signalArguments[0][0].key, "display.lockBrightness")
  }
}
