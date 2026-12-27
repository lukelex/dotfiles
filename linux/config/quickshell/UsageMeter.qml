pragma ComponentBehavior: Bound

import QtQuick

// Fractions in [0,1]. An unavailable reading has no track.
Rectangle {
  id: meter
  required property var controller
  required property real fraction
  property real limit: NaN
  property color fill: controller.controlSliderFill
  visible: Number.isFinite(fraction) && fraction >= 0
  height: 6
  radius: height / 2
  color: controller.controlSliderTrack
  Rectangle {
    width: meter.visible ? meter.width * Math.min(1, meter.fraction) : 0
    height: meter.height
    radius: meter.radius
    color: meter.fill
  }
  Rectangle {
    visible: meter.limit > 0 && meter.limit < 1
    x: visible ? Math.round((meter.width - width) * meter.limit) : 0
    anchors.verticalCenter: parent.verticalCenter
    width: 4
    height: meter.height + 6
    radius: 2
    color: meter.controller.controlPrimaryText
    border.color: meter.controller.controlSurface
  }
}
