import QtQuick
import QtQuick.Controls.impl

Item {
  id: root

  required property url source
  property color color: "white"

  implicitHeight: 18
  implicitWidth: 18

  // Tint the SVG at rasterization size instead of allocating an effect per icon.
  ColorImage {
    anchors.fill: parent
    source: root.source
    sourceSize: Qt.size(root.width, root.height)
    color: root.color
  }
}
