import QtQuick
import QtTest
import ".."

TestCase {
  name: "BatteryIcon"
  when: windowShown
  visible: true
  width: 24
  height: 24

  BatteryIcon {
    id: icon
    percentage: 0
    charging: false
    controller: ({ icon: name => Qt.resolvedUrl("../../lucide/svg/" + name + ".svg") })
    contrast: "black"
  }

  function test_level() {
    const fill = findChild(icon, "batteryFill")
    for (const size of [16, 18, 20]) {
      icon.width = icon.height = size
      for (const charging of [false, true]) {
        icon.charging = charging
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
    icon.low = true
    compare(icon.iconName, "battery-warning")
    compare(fill.width, icon.width / 10)
    icon.low = Qt.binding(() => icon.percentage < 15)
  }
}
