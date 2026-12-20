pragma ComponentBehavior: Bound

import QtQuick
import "DesignTokens.js" as Design

Rectangle {
  id: sample
  required property var controller
  property bool compact: controller.preferences.value("desktop.density", "comfortable") === "compact"
  readonly property var metrics: Design.barMetrics(compact)
  implicitHeight: metrics.height
  radius: Design.radius.control
  color: hover.hovered ? controller.controlHover : controller.controlBackground
  HoverHandler { id: hover }
  Accessible.name: (compact ? "Compact" : "Comfortable") + " bar preview"
  component Caption: Text {
    color: sample.controller.controlPrimaryText
    font.family: sample.controller.fontFamily
    font.pixelSize: sample.metrics.fontSize
    anchors.verticalCenter: parent.verticalCenter
  }
  Caption {
    anchors.left: parent.left
    anchors.leftMargin: 12
    text: sample.width > 340 ? "1  2  3" : "1"
  }
  Caption {
    anchors.horizontalCenter: parent.horizontalCenter
    font.bold: true
    text: Qt.formatTime(sample.controller.currentDate,
      sample.controller.preferences.value("clock.hourFormat", "24") === "12" ? "h:mm AP" : "HH:mm")
  }
  Row {
    anchors.right: parent.right
    anchors.rightMargin: 12
    anchors.verticalCenter: parent.verticalCenter
    spacing: Design.spacing.small
    Repeater {
      model: sample.width > 340 ? ["wifi", "volume-2", "battery"] : ["volume-2"]
      delegate: LucideIcon {
        required property string modelData
        width: sample.metrics.fontSize
        height: width
        source: sample.controller.icon(modelData)
        color: sample.controller.controlPrimaryText
      }
    }
  }
}
