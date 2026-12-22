pragma ComponentBehavior: Bound

import QtQuick
import Quickshell

// i3 manages normal Quickshell windows as borderless floats. Let it assign
// keyboard focus and restore the previous client on dismissal.
FloatingWindow {
  id: window
  required property var controller
  readonly property alias picker: content
  title: "Quickshell Application Picker"
  color: "transparent"
  surfaceFormat.opaque: false
  visible: false
  implicitWidth: content.preferredWidth
  implicitHeight: content.preferredHeight

  ApplicationPicker {
    id: content
    controller: window.controller
    host: window
    Window.onActiveChanged: if (window.visible && !Window.active) requestClose()
  }
}
