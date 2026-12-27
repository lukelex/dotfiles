pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Effects

Rectangle {
  id: circle
  radius: width / 2
  antialiasing: true
  layer.enabled: true
  layer.smooth: true
  layer.effect: MultiEffect {
    maskEnabled: true
    maskSource: mask
    // Preserve partial coverage along the antialiased rim.
    maskThresholdMin: 0.5
    maskSpreadAtMin: 1
  }
  Rectangle {
    id: mask
    anchors.fill: parent
    visible: false
    radius: circle.radius
    antialiasing: true
    layer.enabled: true
    layer.smooth: true
  }
}
