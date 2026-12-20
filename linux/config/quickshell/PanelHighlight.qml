import QtQuick
import "DesignTokens.js" as Design

Rectangle {
  id: highlight
  required property var controller
  required property bool open
  anchors.centerIn: parent
  width: parent.width + 8
  height: parent.height + 8
  radius: Design.radius.control
  color: controller.foreground
  opacity: open ? 0.14 : 0
  Behavior on opacity {
    enabled: !(highlight.controller.notificationService?.reduceMotion ?? true)
    NumberAnimation { duration: Design.motion.exit }
  }
}
