pragma ComponentBehavior: Bound

import QtQuick
import "DesignTokens.js" as Design

// The desktop bar is transparent. Scale its three regions to the preview
// without creating live panel services or copying notification content.
Item {
  id: bar
  required property var controller
  required property real desktopWidth
  required property date instant
  readonly property var metrics: controller.barMetrics ?? Design.barMetrics(false)
  readonly property real factor: width / Math.max(1, desktopWidth)
  height: metrics.height * factor
  clip: true
  component Sample: Text {
    anchors.verticalCenter: parent.verticalCenter
    font.family: bar.controller.fontFamily
    font.pixelSize: bar.metrics.fontSize
    color: bar.controller.foreground ?? bar.controller.controlPrimaryText
  }
  Item {
    width: bar.desktopWidth
    height: bar.metrics.height
    scale: bar.factor
    transformOrigin: Item.TopLeft
    Sample { x: 16; text: "●   2   3   4" }
    Sample { anchors.horizontalCenter: parent.horizontalCenter; text: Qt.formatDateTime(bar.instant, "ddd  d MMM   HH:mm") }
    Row {
      anchors.right: parent.right
      anchors.rightMargin: 16
      anchors.verticalCenter: parent.verticalCenter
      spacing: 16
      Repeater {
        model: ["volume-2", "wifi", "bell", "sliders"]
        delegate: LucideIcon {
          required property string modelData
          width: bar.metrics.fontSize
          height: width
          source: bar.controller.icon(modelData)
          color: bar.controller.foreground ?? bar.controller.controlPrimaryText
        }
      }
    }
  }
}
