pragma ComponentBehavior: Bound

import QtQuick
import "DesignTokens.js" as Design

Rectangle {
  id: section
  required property var controller
  default property alias content: body.data
  property alias spacing: body.spacing
  implicitHeight: body.implicitHeight + 2 * Design.spacing.card
  radius: Design.radius.card
  color: controller.controlSurface
  readonly property Column layout: Column {
    id: body
    parent: section
    x: Design.spacing.card
    y: Design.spacing.card
    width: Math.max(0, section.width - 2 * x)
    spacing: Design.spacing.small
  }
}
