pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Effects

Rectangle {
  id: circle
  radius: width / 2
  layer.enabled: true
  layer.effect: MultiEffect {
    maskEnabled: true
    maskSource: mask
  }
  Rectangle {
    id: mask
    anchors.fill: parent
    visible: false
    radius: circle.radius
    layer.enabled: true
  }
}
