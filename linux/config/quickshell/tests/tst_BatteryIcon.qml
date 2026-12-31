import QtQuick
import QtTest
import ".."

TestCase {
  name: "BatteryIcon"
  when: windowShown
  visible: true
  width: 36
  height: 24

  BatteryIcon {
    id: icon
    percentage: 0
    charging: false
    controller: ({ icon: name => Qt.resolvedUrl("../../lucide/svg/" + name + ".svg") })
  }

  function test_level() {
    const fill = findChild(icon, "batteryFill")
    const bolt = findChild(icon, "chargingBolt")
    for (const size of [14, 16, 18, 20]) {
      icon.height = size
      const reserved = icon.width
      for (const charging of [false, true]) {
        icon.charging = charging
        compare(icon.width, reserved)
        compare(bolt.visible, charging)
        verify(bolt.x >= size + 2)
        compare(bolt.x + bolt.width, reserved)
        for (const level of [0, 5, 14, 15, 40, 65, 89, 90, 100]) {
          icon.percentage = level
          compare(fill.width, size * level / 200)
          compare(icon.iconName, charging ? "battery-charging" : level < 15 ? "battery-warning" : "battery")
        }
      }
    }
  }

  function test_unknownAndDeviceThreshold() {
    const fill = findChild(icon, "batteryFill")
    icon.percentage = NaN
    icon.charging = true
    compare(fill.width, 0)
    compare(icon.iconName, "battery-charging")
    icon.charging = false
    compare(icon.iconName, "battery")
    icon.percentage = 20
    icon.deviceLow = true
    compare(icon.iconName, "battery-warning")
    compare(fill.width, icon.height / 10)
    icon.deviceLow = undefined
  }
}
