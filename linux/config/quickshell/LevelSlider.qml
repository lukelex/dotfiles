pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls.Basic as Controls

Controls.Slider {
  id: slider
  required property var controller
  implicitHeight: 32
  hoverEnabled: true
  background: LevelTrack {
    id: track
    x: slider.leftPadding
    y: (slider.height - height) / 2
    width: slider.availableWidth
    controller: slider.controller
    position: slider.position
    mirrored: slider.mirrored
    hovered: slider.hovered
    pressed: slider.pressed
    focused: slider.visualFocus
  }
  // Qt uses this extent to map pointer coordinates. The painted thumb can
  // grow without changing the range or moving the value under the pointer.
  handle: Item {
    implicitWidth: track.thumbSize
    implicitHeight: implicitWidth
    x: slider.leftPadding + slider.visualPosition * (slider.availableWidth - width)
    y: (slider.height - height) / 2
  }
}
