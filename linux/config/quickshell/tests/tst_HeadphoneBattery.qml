import QtQuick
import QtTest
import ".."
import "../DesignTokens.js" as Design

TestCase {
  id: test
  width: 420
  height: 300
  property string destination: ""
  name: "HeadphoneBattery"
  when: windowShown
  visible: true

  HeadphoneBatteryModule {
    id: bar
    devices: []
    controller: Object.assign({}, Design.palette(true), {
      fontFamily: "Sans", barFontSize: 16,
      openSystemSettings: (screen, section, field) => test.destination = field,
      icon: name => Qt.resolvedUrl("../../lucide/svg/" + name + ".svg")
    })
  }

  Item { id: closeButton }
  GamepadDetails {
    id: details
    width: 260
    closeButtonItem: closeButton
    popup: ({ controller: bar.controller, service: bar, panel: { screen: null }, visible: true, pinned: true })
  }

  function test_identity() {
    const pad = id => ({ id, name: "Generic controller", connection: "USB", percentage: null, charging: false })
    bar.devices = [pad("A")]
    waitForRendering(details)
    const action = findChild(details, "inputTest")
    action.forceActiveFocus()
    const point = action.mapToItem(details, action.width / 2, action.height / 2)
    mousePress(action)
    verify(action.pressed)
    bar.devices = [pad("B")]
    waitForRendering(details)
    mouseRelease(details, point.x, point.y)
    compare(destination, "")
    verify(closeButton.activeFocus)
    const remaining = findChild(findChild(details, "gamepad:B"), "inputTest")
    remaining.forceActiveFocus()
    bar.devices = [pad("A"), Object.assign(pad("B"), { percentage: 52 })]
    verify(remaining.activeFocus)
    compare(findChild(details, "gamepad:B").batteryText, "52%")
    keyClick(Qt.Key_Space)
    compare(destination, "pad:B")
    bar.devices = []
  }

  function test_gamepad() {
    bar.deviceIcon = "gamepad-2"
    bar.devices = [{ name: "Gamepad", percentage: null, charging: false }]
    compare(bar.children[0].description, "Gamepad: Battery percentage unavailable")
    const card = findChild(details, "gamepad:Gamepad")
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
    compare(findChild(details, "gamepad:USB").batteryText, "Unavailable")
    compare(findChild(details, "gamepad:Bluetooth").batteryText, "67%")
    bar.devices = [wireless]
    compare(findChild(details, "gamepad:Bluetooth").batteryText, "67%")
    bar.devices = []
  }

  function test_longHint() {
    failOnWarning(/.*/)
    details.visible = false
    bar.devices = [{ name: "Wireless noise cancelling headset with a long model name", percentage: 8, charging: false }]
    waitForRendering(bar)
    const hint = findChild(bar, "batteryHint")
    mouseMove(bar, 5, 5)
    tryCompare(hint, "active", true)
    verify(hint.item.width <= 320)
    verify(hint.item.contentItem.lineCount > 1)
    verify(hint.text.includes("Battery low"))
    bar.showTooltip = false
    tryCompare(hint, "active", false)
    bar.devices = []
    bar.showTooltip = true
    details.visible = true
  }

  function test_liveReadings() {
    const first = { name: "Headset", percentage: 90, charging: false }
    bar.devices = [first, { name: "Headset", percentage: 20, charging: false }]
    const second = bar.children[1]
    compare(second.description, "Headset: 20%")
    const bolt = findChild(second, "chargingBolt")
    const warning = findChild(second, "lowCharge")
    verify(!warning.visible)
    compare(bolt.opacity, 0)
    const before = second.width
    bar.devices = [first, { name: "Headset", percentage: 20, charging: true }]
    compare(bolt.opacity, 1)
    compare(second.width, before)
    bar.devices = [first, { name: "Headset", percentage: 19, charging: false }]
    compare(bar.children[1], second)
    compare(second.description, "Headset: 19% · Battery low")
    verify(warning.visible)
    compare(bolt.opacity, 0)
    compare(second.width, before)
    verify(Qt.colorEqual(second.children[0].children[0].color, Design.warningYellow))
    bar.devices = [first, { name: "Headset", percentage: null, charging: true }]
    compare(second.description, "Headset: Battery percentage unavailable · Charging")
    verify(!warning.visible)
    compare(bolt.opacity, 1)
    verify(!findChild(second, "batteryFill"))
    bar.devices = [bar.devices[1]]
    compare(bar.children[0].description, "Headset: Battery percentage unavailable · Charging")
    bar.devices = []
    tryCompare(bar, "implicitWidth", 0)
  }
}
