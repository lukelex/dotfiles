pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls

Loader {
  required property var host
  required property string text
  id: hint
  active: false
  onVisibleChanged: if (!visible) active = false

  // Crossing a row shouldn't construct a popup or lay out its wrapped text.
  Timer {
    interval: 500
    running: hint.visible && !hint.active
    onTriggered: hint.active = true
  }
  sourceComponent: ToolTip {
    parent: hint.parent
    visible: true
    delay: 0
    padding: 10
    width: Math.min(340, hint.host.width - 24)
    text: hint.text
    contentItem: ConnectivityLabel {
      host: hint.host
      text: hint.text
      color: hint.host.controller.controlPrimaryText
      wrapMode: Text.Wrap
      elide: Text.ElideNone
    }
    background: Rectangle {
      radius: 10
      color: hint.host.controller.controlSurface
      border.width: 1
      border.color: hint.host.controller.controlSurfaceBorder
    }
  }
}
