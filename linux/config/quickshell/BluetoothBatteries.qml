pragma ComponentBehavior: Bound

import QtQuick
import "DesignTokens.js" as Design
import "BluetoothDevice.js" as Device

Flow {
  id: strip
  required property var controller
  required property var readings
  spacing: 10
  visible: readings.length > 0

  Repeater {
    model: strip.readings
    delegate: Row {
      id: part
      required property var modelData
      readonly property bool low: Design.bluetoothBatteryLow(modelData)
      readonly property color tint: low ? strip.controller.controlWarningText
        : strip.controller.controlSecondaryText
      spacing: 4
      Accessible.role: Accessible.StaticText
      Accessible.name: label.text + (modelData.stale ? "" :
        (modelData.charging ? ", charging" : "") + (part.low ? ", low battery" : ""))
      LucideIcon {
        anchors.verticalCenter: parent.verticalCenter
        width: 16
        height: 16
        source: strip.controller.icon(Device.componentIcon(part.modelData))
        transform: Scale { origin.x: 8; xScale: part.modelData.side === "R" ? -1 : 1 }
        color: part.tint
      }
      BatteryIcon {
        id: meter
        anchors.verticalCenter: parent.verticalCenter
        height: 16
        visible: !part.modelData.stale
        controller: strip.controller
        percentage: part.modelData.level * 100
        charging: !!part.modelData.charging
        deviceLow: part.low
        color: part.tint
      }
      Text {
        id: label
        anchors.verticalCenter: parent.verticalCenter
        width: Math.max(1, Math.min(implicitWidth, strip.width - 20 - (meter.visible ? meter.width + part.spacing : 0)))
        text: part.modelData.label + " " + Math.round(part.modelData.level * 100) + "%" + (part.modelData.stale ? " (last known)" : "")
        font.bold: !part.modelData.stale
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        font.family: strip.controller.fontFamily
        font.pixelSize: 12
        color: part.tint
      }
    }
  }
}
