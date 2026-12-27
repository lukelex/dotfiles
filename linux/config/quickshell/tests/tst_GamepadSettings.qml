import QtQuick
import QtTest
import ".."
import "../DesignTokens.js" as Design

TestCase {
  id: test
  name: "GamepadSettings"
  when: windowShown
  visible: true
  property bool dark: true
  property var devices: []
  property string section: "gamepads"
  property var controller: Object.assign({}, Design.palette(dark), {
    fontFamily: "Sans", preferences: { backend: backendMock },
    gamepadService: { devices, available: true },
    icon: name => Qt.resolvedUrl("../../lucide/svg/" + name + ".svg")
  })
  QtObject {
    id: backendMock
    property bool ready: true
    property bool enabled: true
    property int serial: 0
    property string last: ""
    signal frame(var message)
    function send(module, generation, op) {
      last = op
      return true
    }
  }
  GamepadSettings {
    id: page
    settingsWindow: test
    width: 280
  }
  function test_live() {
    compare(backendMock.serial, 0)
    devices = [{ id: "input1", name: "Generic Gamepad", connection: "USB", percentage: null }]
    tryCompare(backendMock, "last", "start")
    const sample = {
      axes: [{ name: "Left trigger", min: 0, max: 255, value: 128 }],
      buttons: [{ name: "South", pressed: true }]
    }
    backendMock.frame({ module: "gamepad-test", generation: backendMock.serial,
      event: "data", data: { id: "input1", sample } })
    tryVerify(() => page.implicitHeight > 100)
    compare(page.children[1].axes[0].value, 128)
    compare(page.children[1].buttons[0].pressed, true)
    dark = false
    page.width = 650
    waitForRendering(page)
    devices = [{ id: "input2", name: "Other pad", connection: "Bluetooth", percentage: 10 }]
    compare(backendMock.last, "request")
    compare(page.children[1].axes.length, 0)
    section = "system"
    compare(backendMock.last, "stop")
  }
}
