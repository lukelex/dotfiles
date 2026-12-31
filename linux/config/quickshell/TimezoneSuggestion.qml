pragma ComponentBehavior: Bound

import Quickshell
import QtQuick

LazyLoader {
  id: suggestion
  required property var controller
  required property var panel
  required property var service
  required property bool primary
  function label(zone: string): string {
    const prefs = controller.preferences
    if (zone && zone === prefs.value("dateTime.homeZone", "")) return zone + " (Home)"
    if (zone && zone === prefs.value("dateTime.awayZone", "")) return zone + " (Away)"
    return zone
  }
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

    Column {
      id: content
      anchors.fill: parent
      anchors.margins: 16
      spacing: 12
      focus: true
      Keys.onEscapePressed: suggestion.service.reject()

      Row {
        width: parent.width
        spacing: 8
        Text {
          width: parent.width - closeButton.width - parent.spacing
          text: "Update system timezone?"
          wrapMode: Text.Wrap
          font.family: suggestion.controller.fontFamily
          font.pixelSize: 16
          font.bold: true
          color: suggestion.controller.controlPrimaryText
        }
        SettingsButton {
          id: closeButton
          controller: suggestion.controller
          iconName: "x"
          description: "Keep current timezone and close"
          implicitWidth: 32
          implicitHeight: 32
          onClicked: suggestion.service.reject()
        }
      }

      Text {
        width: parent.width
        wrapMode: Text.Wrap
        textFormat: Text.PlainText
        text: "Public IP suggests " + suggestion.label(suggestion.service.suggestedZone)
          + ". Current: " + suggestion.label(suggestion.service.currentZone) + ". VPN or proxy locations may differ."
        font.family: suggestion.controller.fontFamily
        font.pixelSize: 13
        color: suggestion.controller.controlSecondaryText
      }

      Text {
        width: parent.width
        visible: !!suggestion.service.error
        wrapMode: Text.Wrap
        text: suggestion.service.error || ""
        textFormat: Text.PlainText
        font.family: suggestion.controller.fontFamily
        font.pixelSize: 13
        color: suggestion.controller.controlWarningText
      }

      Flow {
        width: parent.width
        spacing: 8
        SettingsButton {
          id: acceptButton
          controller: suggestion.controller
          primary: true
          text: suggestion.service.applying ? "Updating…" : "Change timezone"
          enabled: !suggestion.service.applying
          description: "Change system timezone to " + suggestion.service.suggestedZone
          onClicked: suggestion.service.accept()
        }
        SettingsButton {
          id: keepButton
          controller: suggestion.controller
          text: "Keep current"
          enabled: !suggestion.service.applying
          description: "Keep current timezone until next Monday"
          onClicked: suggestion.service.reject()
        }
      }
    }
  }
}
