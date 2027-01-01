pragma ComponentBehavior: Bound

import Quickshell
import QtQuick

LazyLoader {
  id: suggestion
  required property var controller
  required property var panel
  required property var service
  required property bool primary
  active: primary && !!service?.suggestedZone
  readonly property int popupWidth: Math.max(1, Math.min(370, (panel.screen ? panel.screen.width : panel.width) - 24))

  PopupWindow {
    id: window
    visible: true
    anchor.window: suggestion.panel
    anchor.rect.x: Math.max(0, (suggestion.panel.width - suggestion.popupWidth) / 2)
    anchor.rect.y: suggestion.panel.height + 12
    implicitWidth: suggestion.popupWidth
    implicitHeight: content.implicitHeight + 32
    color: "transparent"
    surfaceFormat.opaque: false
    grabFocus: true

    PanelSurface {
      anchors.fill: parent
      controller: suggestion.controller
    }

    TimezonePrompt {
      id: content
      controller: suggestion.controller
      service: suggestion.service
      anchors.fill: parent
      anchors.margins: 16
    }
  }
}
