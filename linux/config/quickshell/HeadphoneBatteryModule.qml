pragma ComponentBehavior: Bound

import QtQuick
import "DesignTokens.js" as Design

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
      readonly property bool low: Design.batteryLow(device.percentage, device.charging)
      readonly property string description: device.name + ": "
        + (device.percentage === null ? "Battery percentage unavailable" : device.percentage + "%")
        + (device.charging ? " · Charging" : low ? " · Battery low" : "")
      height: module.controller.barFontSize
      width: deviceRow.width
      Accessible.role: Accessible.StatusBar
      Accessible.name: description

      Row {
        id: deviceRow
        anchors.verticalCenter: parent.verticalCenter
        spacing: 4
        LucideIcon {
          anchors.verticalCenter: parent.verticalCenter
          width: module.controller.barFontSize
          height: module.controller.barFontSize
          source: module.controller.icon(module.deviceIcon)
          color: deviceWidget.low ? Design.warningYellow : module.controller.foreground
        }
        Text {
          anchors.verticalCenter: parent.verticalCenter
          visible: deviceWidget.device.percentage !== null
          text: deviceWidget.device.percentage === null ? "" : deviceWidget.device.percentage + "%"
          font.family: module.controller.fontFamily
          font.pixelSize: module.controller.barFontSize
          color: deviceWidget.low ? Design.warningYellow : module.controller.foreground
        }
        ChargingBolt {
          id: bolt
          opacity: deviceWidget.device.charging ? 1 : 0
          iconSize: module.controller.barFontSize
          controller: module.controller
          color: module.controller.foreground
        }
      }
      Text {
        objectName: "lowCharge"
        anchors.verticalCenter: parent.verticalCenter
        x: bolt.x + (bolt.width - width) / 2
        visible: deviceWidget.low
        text: "!"
        font.family: module.controller.fontFamily
        font.pixelSize: module.controller.barFontSize
        font.bold: true
        color: Design.warningYellow
        Accessible.ignored: true
      }
      MouseArea {
        id: deviceHover
        anchors.fill: parent
        hoverEnabled: module.showTooltip
        acceptedButtons: Qt.NoButton
      }
      SettingsHint {
        objectName: "batteryHint"
        controller: module.controller
        requested: module.showTooltip && deviceHover.containsMouse
        text: deviceWidget.description
      }
    }
  }
}
