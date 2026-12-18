pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls.Basic as Controls
import "DesignTokens.js" as Design

Loader {
  id: hint
  required property var controller
  required property string text
  property real maximumWidth: 296

  active: false
  onVisibleChanged: if (!visible) active = false

  Timer {
    interval: Design.motion.tooltipDelay
    running: hint.visible && !hint.active
    onTriggered: hint.active = true
  }

  sourceComponent: Controls.ToolTip {
    parent: hint.parent
    x: hint.parent.width - implicitWidth
    y: -implicitHeight - 6
    delay: 0
    padding: 8
    visible: true
    text: hint.text
    implicitWidth: Math.min(hint.maximumWidth, contentItem.implicitWidth + 16)
    contentItem: Text {
      text: hint.text
      textFormat: Text.PlainText
      wrapMode: Text.Wrap
      color: hint.controller.controlPrimaryText
      font.family: hint.controller.fontFamily
      font.pixelSize: 11
    }
    background: Rectangle {
      color: hint.controller.controlSurface
      border.color: hint.controller.controlSurfaceBorder
      radius: 7
    }
  }
}
