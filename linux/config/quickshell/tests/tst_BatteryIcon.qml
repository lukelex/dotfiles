import QtQuick
import QtTest
import ".."
import "../DesignTokens.js" as Design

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

  NotificationIcon {
    id: notice
    height: 20
    controller: ({ icon: name => Qt.resolvedUrl("../../lucide/svg/" + name + ".svg") })
    record: ({ tag: "battery-charging", value: 15 })
    icon: ({ kind: "lucide", source: "battery" })
    colors: Design.notificationColors(Design.palette(true), record)
  }

  function test_notificationLevel() {
    compare(notice.item.iconName, "battery")
    compare(findChild(notice, "batteryFill").width, 1.5)
    notice.icon = { kind: "lucide", source: "battery-charging" }
    compare(notice.item.iconName, "battery-charging")
    notice.record = { tag: "battery-charging", value: 60 }
    compare(findChild(notice, "batteryFill").width, 6)
    notice.record = { tag: "battery-charging", value: -1 }
    verify(!notice.measured)
    notice.record = null
    verify(!notice.measured)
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
        for (const level of [0, 5, 19, 20, 40, 65, 89, 90, 100]) {
          icon.percentage = level
          compare(fill.width, size * level / 200)
          compare(icon.iconName, charging ? "battery-charging" : level < 20 ? "battery-warning" : "battery")
        }
      }
    }
  }

  function test_bluetoothWarnings() {
    verify(Design.bluetoothBatteryLow({ level: 0.19, low: false }))
    verify(!Design.bluetoothBatteryLow({ level: 0.20, low: false }))
    verify(Design.bluetoothBatteryLow({ level: 0.25, low: true }))
    verify(!Design.bluetoothBatteryLow({ level: 0.12, low: true, charging: true }))
    verify(!Design.bluetoothBatteryLow({ level: 0.12, low: true, stale: true }))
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
