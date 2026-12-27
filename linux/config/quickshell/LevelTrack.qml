pragma ComponentBehavior: Bound

import QtQuick
import "DesignTokens.js" as Design

// Shared paint for native sliders and the release-only brightness control.
Rectangle {
  id: track
  required property var controller
  required property real position
  required property bool hovered
  required property bool pressed
  property bool focused: false
  property bool mirrored: false
  readonly property real thumbSize: 14
  readonly property real fraction: Math.max(0, Math.min(1, position))
  height: 6
  radius: height / 2
  color: controller.controlSliderTrack
  Rectangle {
    width: track.width * track.fraction
    x: track.mirrored ? track.width - width : 0
    height: track.height
    radius: track.radius
    color: track.controller.controlSliderFill
  }
  Rectangle {
    anchors.verticalCenter: parent.verticalCenter
    x: (track.mirrored ? 1 - track.fraction : track.fraction) * (track.width - width)
    width: track.thumbSize
    height: width
    radius: width / 2
    color: track.controller.controlSliderFill
    scale: track.pressed ? 1.28 : track.hovered ? 1.14 : 1
    Behavior on scale {
      enabled: track.visible && !(track.controller.notificationService?.reduceMotion ?? true)
      NumberAnimation { duration: track.pressed ? Design.motion.press : Design.motion.hover }
    }
    Rectangle {
      anchors.fill: parent
      anchors.margins: -4
      visible: track.focused
      radius: width / 2
      color: "transparent"
      border.color: track.controller.controlActiveIcon
      border.width: Design.stroke.focus
    }
  }
}
