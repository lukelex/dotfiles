pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland

PanelWindow {
  id: window
  required property var controller
  readonly property alias picker: content
  visible: false
  color: "transparent"
  surfaceFormat.opaque: false
  exclusionMode: ExclusionMode.Ignore
  WlrLayershell.layer: WlrLayer.Overlay
  WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive
  WlrLayershell.namespace: "quickshell-application-picker"
  implicitWidth: content.preferredWidth
  implicitHeight: content.preferredHeight

  HyprlandFocusGrab {
    windows: [window]
    active: window.backingWindowVisible
    onCleared: content.requestClose()
  }

  ApplicationPicker {
    id: content
    controller: window.controller
    host: window
  }
}
