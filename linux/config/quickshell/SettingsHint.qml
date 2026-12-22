pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Window
import QtQuick.Controls.Basic as Controls
import "DesignTokens.js" as Design

Loader {
  id: hint
  required property var controller
  required property string text
  required property bool requested
  property bool below: false
  readonly property bool pending: requested && !!parent?.visible && !!Window.window?.visible

  // Stay out of the host layout, including while the popup is open.
  visible: false
  active: false
  onPendingChanged: if (!pending) active = false

  Timer {
    interval: Design.motion.tooltipDelay
    running: hint.pending && !hint.active
    onTriggered: hint.active = true
  }

  sourceComponent: Controls.ToolTip {
    parent: hint.parent
    Binding on y {
      when: hint.below
      value: hint.parent.height + Design.spacing.tight
    }
    delay: 0
    visible: true
    padding: Design.spacing.small
    implicitWidth: Math.min(320, (parent?.Window.window?.width ?? 352) - 32, contentItem.implicitWidth + padding * 2)
    text: hint.text
    contentItem: Text {
      text: hint.text
      textFormat: Text.PlainText
      wrapMode: Text.Wrap
      font.family: hint.controller.fontFamily
      font.pixelSize: Design.typography.caption
      color: hint.controller.controlPrimaryText
    }
    background: Rectangle {
      radius: Design.radius.tooltip
      color: hint.controller.controlSurface
      border.color: hint.controller.controlSurfaceBorder
    }
  }
}
