import QtQuick
import QtTest
import ".."
import "../DesignTokens.js" as Design

TestCase {
  id: fixture
  name: "BatteryThresholds"
  visible: true
  when: windowShown
  width: 600
  height: 260
  property var stored
  property int writes
  property bool ready: true
  property bool busy: false
  property string error: ""
  function value(key, fallback) { return stored?.[key] ?? fallback }
  function setValue(key, next) {
    stored = Object.assign({}, stored, { [key]: next })
    writes++
  }
  BatteryThresholds {
    id: editor
    width: fixture.width
    preferences: fixture
    controller: Object.assign({}, Design.palette(width > 400), {
      fontFamily: Design.typography.family,
      icon: name => Qt.resolvedUrl("../../lucide/svg/" + name + ".svg")
    })
  }
  function init() {
    stored = { "power.lowThreshold": 20, "power.criticalThreshold": 15,
      "power.urgentThreshold": 10, "power.finalThreshold": 5 }
    writes = 0
  }
  function test_drag() {
    const slider = findChild(editor, "power.criticalThreshold")
    const y = slider.height / 2
    mousePress(slider, slider.handle.x + 7, y)
    mouseMove(slider, slider.width - 1, y)
    compare(slider.value, 19)
    compare(writes, 0)
    mouseRelease(slider, slider.width - 1, y)
    compare(stored["power.criticalThreshold"], 19)
    compare(writes, 1)
  }
  function test_narrow() {
    editor.width = 300
    const slider = findChild(editor, "power.lowThreshold")
    tryVerify(() => slider.width > 80 && slider.width < 150)
    verify(editor.reveal(slider.objectName))
    keyClick(Qt.Key_Left)
    compare(stored[slider.objectName], 19)
    verify(editor.reveal("power.lowWarningEnabled"))
    keyClick(Qt.Key_Space)
    compare(slider.enabled, false)
    editor.width = fixture.width
  }
}
