import QtQuick
import QtQuick.Controls
import QtTest
import ".."
import "../DesignTokens.js" as Design

TestCase {
  id: test
  name: "SettingsHint"
  when: windowShown
  visible: true
  width: 400
  height: 240

  SettingsTextField {
    id: field
    controller: Object.assign({}, Design.palette(true), { fontFamily: "Sans" })
    x: 120
    y: 140
    width: 100
    text: "A long value that needs a hint"
  }

  function hintVisible() {
    return field.Overlay.overlay.children.some(child => child.visible && child.width > 0)
  }

  function test_overflowAndPrivacy() {
    mouseMove(field, 10, 10)
    wait(100)
    verify(!hintVisible())
    mouseMove(test, 10, 10)
    wait(Design.motion.tooltipDelay + 100)
    verify(!hintVisible())
    field.forceActiveFocus()
    tryVerify(hintVisible, 1000)
    field.echoMode = TextInput.Password
    tryVerify(() => !hintVisible())
    wait(Design.motion.tooltipDelay + 100)
    verify(!hintVisible())
    field.echoMode = TextInput.Normal
    tryVerify(hintVisible, 1000)
    field.width = 390
    tryVerify(() => !hintVisible())
    field.width = 100
    tryVerify(hintVisible, 1000)
    field.visible = false
    tryVerify(() => !hintVisible())
  }
}
