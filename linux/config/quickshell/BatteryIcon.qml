import QtQuick
import "DesignTokens.js" as Design

LucideIcon {
  id: battery

  required property var controller
  required property real percentage
  required property bool charging
  // Bluetooth devices supply their own warning state.
  property var deviceLow
  property color contrast: controller.controlBackground

  readonly property var indicator: Design.batteryIndicator(percentage, charging, deviceLow)
  readonly property bool low: indicator.warning
  readonly property string iconName: indicator.symbol
  source: controller.icon(iconName)

  // Keep a one-unit gap inside the stroke in Lucide's 24×24 viewBox.
  Rectangle {
    id: fill
    objectName: "batteryFill"
    x: battery.width * 4 / 24
    y: battery.height * 8 / 24
    width: Number.isFinite(battery.percentage)
      ? battery.width * 12 / 24 * Math.max(0, Math.min(100, battery.percentage)) / 100 : 0
    height: battery.height * 8 / 24
    color: battery.color
    clip: battery.charging

    // Invert only the part of the lightning bolt covered by the fill.
    LucideIcon {
      visible: battery.charging
      x: -fill.x
      y: -fill.y
      width: battery.width
      height: battery.height
      source: battery.source
      color: battery.contrast
    }
  }
}
