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

  function test_liveReadings() {
    const first = { name: "Headset", percentage: 90, charging: false }
    bar.devices = [first, { name: "Headset", percentage: 15, charging: false }]
    const second = bar.children[1]
    compare(second.description, "Headset: 15%")
    bar.devices = [first, { name: "Headset", percentage: 14, charging: false }]
    compare(bar.children[1], second)
    compare(second.description, "Headset: 14% · Battery low")
    bar.devices = [first, { name: "Headset", percentage: null, charging: true }]
    compare(second.description, "Headset: Battery percentage unavailable · Charging")
    bar.devices = [bar.devices[1]]
    compare(bar.children[0].description, "Headset: Battery percentage unavailable · Charging")
    bar.devices = []
    tryCompare(bar, "implicitWidth", 0)
  }
}
