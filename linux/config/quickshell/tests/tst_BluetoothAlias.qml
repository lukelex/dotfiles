import QtQuick
import QtTest
import ".."
import "../DesignTokens.js" as Design

TestCase {
  id: test
  name: "BluetoothAlias"
  visible: true
  when: windowShown
  width: 360
  height: 260
  property int confirmed: 0
  QtObject {
    id: headset
    property string name: "Travel"
    property string deviceName: "Original"
  }
  BluetoothAlias {
    id: editor
    width: 300
    controller: Object.assign({}, Design.palette(true), { fontFamily: Design.typography.family })
    device: headset
    onDone: test.confirmed++
  }
  function test_alias() {
    const field = editor.children[0]
    const save = editor.children[2].children[0]
    compare(field.text, "Travel")
    field.text = "    "
    verify(!save.enabled)
    field.text = "  Personal  "
    compare(headset.name, "Travel")
    mouseClick(save)
    compare(headset.name, "Personal")
    compare(confirmed, 1)
    compare(headset.deviceName, "Original")
  }
}
