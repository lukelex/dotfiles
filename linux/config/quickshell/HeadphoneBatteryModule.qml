pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls as Controls

Row {
  id: module
  required property var controller
  required property var devices
  property string deviceIcon: "headphones"
  property bool showTooltip: true

  spacing: 8

  Repeater {
    model: module.devices.length

    delegate: Item {
      id: deviceWidget
      required property int index
      readonly property var device: module.devices[index]
      readonly property bool low: device.percentage !== null && device.percentage < 15 && !device.charging
      readonly property string description: device.name + ": "
        + (device.percentage === null ? "Battery percentage unavailable" : device.percentage + "%")
        + (device.charging ? " · Charging" : low ? " · Battery low" : "")
      height: module.controller.barFontSize
      width: deviceRow.width
      Accessible.role: Accessible.StatusBar
      Accessible.name: description

      Row {
        id: deviceRow
        spacing: 4
        LucideIcon {
          width: module.controller.barFontSize
          height: module.controller.barFontSize
          source: module.controller.icon(module.deviceIcon)
          color: deviceWidget.low ? module.controller.urgent : module.controller.foreground
        }
        Text {
          visible: deviceWidget.device.percentage !== null
          text: deviceWidget.device.percentage === null ? "" : deviceWidget.device.percentage + "%"
          font.family: module.controller.fontFamily
          font.pixelSize: module.controller.barFontSize
          color: module.controller.foreground
        }
        BatteryIcon {
          visible: deviceWidget.device.charging
          width: module.controller.barFontSize
          height: module.controller.barFontSize
          controller: module.controller
          percentage: deviceWidget.device.percentage ?? NaN
          charging: true
          color: module.controller.foreground
        }
      }
      MouseArea {
        id: deviceHover
        anchors.fill: parent
        hoverEnabled: module.showTooltip
        acceptedButtons: Qt.NoButton
      }
      Controls.ToolTip {
        visible: deviceHover.containsMouse
        delay: 500
        text: deviceWidget.description
        contentItem: Text {
          text: deviceWidget.description
          textFormat: Text.PlainText
          font.family: module.controller.fontFamily
          font.pixelSize: 11
          color: module.controller.controlPrimaryText
        }
        background: Rectangle {
          radius: 7
          color: module.controller.controlSurface
          border.color: module.controller.controlSurfaceBorder
        }
      }
    }
  }
}
