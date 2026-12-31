import QtQuick
import QtTest
import ".."
import "../DesignTokens.js" as Design

TestCase {
  name: "HeadphoneBattery"
  when: windowShown
  visible: true

  HeadphoneBatteryModule {
    id: bar
    devices: []
    controller: Object.assign({}, Design.palette(true), {
      fontFamily: "Sans", barFontSize: 16,
      icon: name => Qt.resolvedUrl("../../lucide/svg/" + name + ".svg")
    })
  }

  GamepadDetails {
    id: details
    width: 260
    closeButtonItem: null
    popup: ({ controller: bar.controller, service: bar })
  }

  function test_gamepad() {
    bar.deviceIcon = "gamepad-2"
    bar.devices = [{ name: "Gamepad", percentage: null, charging: false }]
    compare(bar.children[0].description, "Gamepad: Battery percentage unavailable")
    const card = details.children[0]
    compare(card.batteryText, "Unavailable")
    verify(card.implicitHeight > 0)
    bar.devices = [{ name: "Gamepad", percentage: 9, charging: false }]
    compare(bar.children[0].description, "Gamepad: 9% · Battery low")
    compare(card.batteryText, "9% · Low")
    bar.devices = [{ name: "Gamepad", percentage: 0, charging: true }]
    compare(card.batteryText, "0% · Charging")
    bar.devices = []
    bar.deviceIcon = "headphones"
  }

  function test_genericGamepads() {
    const wired = { name: "Generic Controller", connection: "USB", percentage: null, charging: false }
    const wireless = { name: "Generic Controller", connection: "Bluetooth", percentage: 67, charging: false }
    bar.devices = [wired, wireless]
    compare(details.children[0].batteryText, "Unavailable")
    compare(details.children[1].batteryText, "67%")
    bar.devices = [wireless]
    compare(details.children[0].batteryText, "67%")
    bar.devices = []
  }

  function test_liveReadings() {
    const first = { name: "Headset", percentage: 90, charging: false }
    bar.devices = [first, { name: "Headset", percentage: 20, charging: false }]
    const second = bar.children[1]
    compare(second.description, "Headset: 20%")
    const bolt = findChild(second, "chargingBolt")
    compare(bolt.opacity, 0)
    const before = second.width
    bar.devices = [first, { name: "Headset", percentage: 20, charging: true }]
    compare(bolt.opacity, 1)
    compare(second.width, before)
    bar.devices = [first, { name: "Headset", percentage: 19, charging: false }]
    compare(bar.children[1], second)
    compare(second.description, "Headset: 19% · Battery low")
    verify(Qt.colorEqual(second.children[0].children[0].color, Design.warningYellow))
    bar.devices = [first, { name: "Headset", percentage: null, charging: true }]
    compare(second.description, "Headset: Battery percentage unavailable · Charging")
    compare(bolt.opacity, 1)
    verify(!findChild(second, "batteryFill"))
    bar.devices = [bar.devices[1]]
    compare(bar.children[0].description, "Headset: Battery percentage unavailable · Charging")
    bar.devices = []
    tryCompare(bar, "implicitWidth", 0)
  }
}
