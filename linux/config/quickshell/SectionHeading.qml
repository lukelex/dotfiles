pragma ComponentBehavior: Bound

import QtQuick
import "DesignTokens.js" as Design

Row {
  id: heading
  required property var controller
  required property string iconName
  required property string title
  spacing: Design.spacing.related
  LucideIcon {
    width: Design.icon.section
    height: width
    anchors.verticalCenter: parent.verticalCenter
    source: heading.controller.icon(heading.iconName)
    color: heading.controller.controlActiveIcon
  }
  Text {
    width: Math.max(1, heading.width - Design.icon.section - heading.spacing)
    anchors.verticalCenter: parent.verticalCenter
    text: heading.title
    wrapMode: Text.Wrap
    textFormat: Text.PlainText
    color: heading.controller.controlPrimaryText
    font.family: heading.controller.fontFamily
    font.pixelSize: Design.typography.section
    font.bold: true
  }
}
