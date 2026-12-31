import QtQuick
import QtTest
import ".."

TestCase {
  name: "BatteryFlow"
  BatteryFlow {
    id: flow
    width: 300
    controller: QtObject {
      property string batteryState: "charging"
      property bool batteryRateAvailable: true
      property real batteryWatts: 9
      property string fontFamily: "Sans"
      property color controlPrimaryText: "white"
      property color controlSecondaryText: "gray"
      property var powerService: ({ onBattery: false, panelData: { input: { limit: 15 } } })
    }
  }

  function test_flow() {
    compare(flow.watts(flow.usage), "Unavailable")
    flow.controller.powerService = { onBattery: false, panelData: { input: { watts: 15 } } }
    compare(flow.usage, 6)
    flow.controller.batteryState = "discharging"
    compare(flow.usage, 24)
    flow.controller.powerService = { onBattery: true }
    compare(flow.usage, 9)
    flow.controller.batteryRateAvailable = false
    compare(flow.watts(flow.usage), "Unavailable")
  }
}
