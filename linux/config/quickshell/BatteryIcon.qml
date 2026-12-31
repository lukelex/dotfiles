import QtQuick
import "DesignTokens.js" as Design

Item {
  id: battery

  required property var controller
  required property real percentage
  required property bool charging
  // Bluetooth devices supply their own warning state.
  property var deviceLow
  property color color: "white"
  implicitHeight: 18
  implicitWidth: height + 2 + bolt.width

  readonly property var indicator: Design.batteryIndicator(percentage, charging, deviceLow)
  readonly property bool low: indicator.warning
  readonly property string iconName: indicator.symbol

  LucideIcon {
    id: body
    x: battery.charging ? 0 : Math.round((battery.width - width) / 2)
    width: battery.height
    height: width
    source: battery.controller.icon(battery.low ? "battery-warning" : "battery")
    color: battery.color
  }

  ChargingBolt {
    id: bolt
    controller: battery.controller
    iconSize: battery.height
    visible: battery.charging
    anchors.right: parent.right
    color: battery.color
  }

  // Keep a one-unit gap inside the stroke in Lucide's 24×24 viewBox.
  Rectangle {
    id: fill
    objectName: "batteryFill"
    x: body.x + body.width * 4 / 24
    y: battery.height * 8 / 24
    width: Number.isFinite(battery.percentage)
      ? body.width * 12 / 24 * Math.max(0, Math.min(100, battery.percentage)) / 100 : 0
    height: battery.height * 8 / 24
    color: battery.color
  }
}
