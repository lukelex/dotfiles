pragma ComponentBehavior: Bound

import QtQuick
import "DesignTokens.js" as Design

// Paint behind the glyph, outside layout. BarMorph owns the open capsule.
MouseArea {
  id: pointer
  required property var controller
  required property bool panelOpen
  anchors.fill: parent
  anchors.margins: -4
  hoverEnabled: true
  cursorShape: Qt.PointingHandCursor
  Rectangle {
    parent: pointer.parent
    z: -1
    anchors.centerIn: parent
    width: pointer.width
    height: pointer.height
    radius: height / 2
    color: pointer.controller.foreground
    opacity: pointer.panelOpen || !pointer.containsMouse ? 0 : pointer.pressed ? 0.22 : 0.13
    Behavior on opacity {
      enabled: !pointer.panelOpen && !(pointer.controller.notificationService?.reduceMotion ?? true)
      NumberAnimation { duration: pointer.pressed ? Design.motion.press : Design.motion.hover }
    }
  }
}
