pragma ComponentBehavior: Bound

import QtQuick
import "DesignTokens.js" as Design

Column {
  id: flow
  required property var controller
  readonly property bool unplugged: controller.powerService?.onBattery ?? (controller.batteryState === "discharging")
  readonly property var input: unplugged ? null : controller.powerService?.panelData?.input
  readonly property bool charging: controller.batteryState === "charging"
  readonly property bool draining: controller.batteryState === "discharging"
  readonly property real rate: controller.batteryRateAvailable && (charging || draining)
    ? controller.batteryWatts : NaN
  readonly property real usage: unplugged ? (draining ? rate : NaN)
    : (input?.watts ?? NaN) + (draining ? rate : -rate)
  spacing: Design.spacing.small

  function watts(value: real): string {
    return Number.isFinite(value) && value >= 0 ? value.toFixed(1) + " W" : "Unavailable"
  }

  Repeater {
    model: [
      ["Charger input", flow.unplugged ? "Disconnected" : flow.watts(flow.input?.watts ?? NaN)],
      ["USB-C limit", flow.watts(flow.input?.limit ?? NaN), !!flow.input?.limit],
      [flow.charging ? "Into battery" : "From battery", flow.watts(flow.rate),
        flow.charging || (flow.draining && !flow.unplugged)],
      [flow.unplugged ? "System use from battery" : "Estimated system use", flow.watts(flow.usage)]
    ]
    delegate: Row {
      required property var modelData
      visible: modelData[2] ?? true
      width: flow.width
      spacing: Design.spacing.small
      Text {
        width: Math.max(1, parent.width - reading.width - parent.spacing)
        text: parent.modelData[0]
        color: flow.controller.controlSecondaryText
        font.family: flow.controller.fontFamily
        font.pixelSize: Design.typography.body
        wrapMode: Text.WordWrap
      }
      Text {
        id: reading
        text: parent.modelData[1]
        color: flow.controller.controlPrimaryText
        font.family: flow.controller.fontFamily
        font.pixelSize: Design.typography.body
        font.bold: text.endsWith(" W")
      }
    }
  }
}
