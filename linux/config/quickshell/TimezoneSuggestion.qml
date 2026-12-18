pragma ComponentBehavior: Bound

import Quickshell
import QtQuick
import QtQuick.Controls.Basic as Controls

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
          font.family: suggestion.controller.fontFamily
          font.pixelSize: 16
          font.bold: true
          color: suggestion.controller.controlPrimaryText
        }
        Controls.Button {
          id: closeButton
          text: "×"
          Accessible.name: "Keep current timezone and close"
          implicitWidth: 32
          implicitHeight: 32
          background: Rectangle {
            radius: 10
            color: closeButton.hovered ? suggestion.controller.controlHover : suggestion.controller.controlSurface
          }
          contentItem: Text {
            text: closeButton.text
            color: suggestion.controller.controlPrimaryText
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
            font.pixelSize: 18
          }
          onClicked: suggestion.service.reject()
        }
      }

      Text {
        width: parent.width
        wrapMode: Text.Wrap
        textFormat: Text.PlainText
        text: "Public IP suggests " + suggestion.service.suggestedZone
          + ". Current: " + suggestion.service.currentZone + ". VPN or proxy locations may differ."
        font.family: suggestion.controller.fontFamily
        font.pixelSize: 13
        color: suggestion.controller.controlSecondaryText
      }

      Text {
        width: parent.width
        visible: !!suggestion.service.error
        wrapMode: Text.Wrap
        text: suggestion.service.error || ""
        font.family: suggestion.controller.fontFamily
        font.pixelSize: 13
        color: suggestion.controller.controlPrimaryText
      }

      Row {
        spacing: 8
        Controls.Button {
          id: acceptButton
          text: suggestion.service.applying ? "Updating…" : "Change timezone"
          enabled: !suggestion.service.applying
          Accessible.name: "Change system timezone to " + suggestion.service.suggestedZone
          background: Rectangle {
            radius: 10
            color: acceptButton.hovered ? suggestion.controller.controlHover : suggestion.controller.controlSurface
          }
          contentItem: Text {
            text: acceptButton.text
            color: suggestion.controller.controlPrimaryText
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
          }
          onClicked: suggestion.service.accept()
        }
        Controls.Button {
          id: keepButton
          text: "Keep current"
          enabled: !suggestion.service.applying
          Accessible.name: "Keep current timezone until next Monday"
          background: Rectangle {
            radius: 10
            color: keepButton.hovered ? suggestion.controller.controlHover : suggestion.controller.controlSurface
          }
          contentItem: Text {
            text: keepButton.text
            color: suggestion.controller.controlPrimaryText
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
          }
          onClicked: suggestion.service.reject()
        }
      }
    }
  }
}
