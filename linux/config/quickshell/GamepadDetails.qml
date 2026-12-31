pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import "DesignTokens.js" as Design

Column {
  id: details
  required property var popup
  required property var closeButtonItem
  readonly property var controller: popup.controller
  spacing: Design.spacing.related

  component Label: ConnectivityLabel {
    host: details.popup
    Layout.fillWidth: true
    wrapMode: Text.Wrap
    elide: Text.ElideNone
  }

  Repeater {
    model: details.popup.service.devices.length
    delegate: Rectangle {
      id: card
      required property int index
      readonly property var device: details.popup.service.devices[index]
      readonly property bool low: device.percentage !== null && device.percentage < 15 && !device.charging
      readonly property string batteryText: {
        const parts = []
        if (device.percentage !== null) parts.push(device.percentage + "%")
        if (device.charging) parts.push("Charging")
        else if (low) parts.push("Low")
        return parts.length ? parts.join(" · ") : "Unavailable"
      }
      width: details.width
      implicitHeight: fields.implicitHeight + 2 * Design.spacing.card
      radius: Design.radius.card
      color: details.controller.controlSurface
      border.color: details.controller.controlSurfaceBorder

      ColumnLayout {
        id: fields
        anchors.fill: parent
        anchors.margins: Design.spacing.card
        spacing: Design.spacing.small
        RowLayout {
          LucideIcon {
            implicitWidth: 20
            implicitHeight: 20
            source: details.controller.icon("gamepad-2")
            color: details.controller.controlPrimaryText
          }
          Label {
            text: card.device.name
            font.pixelSize: 14
            font.bold: true
            color: details.controller.controlPrimaryText
          }
        }
        Label {
          text: [card.device.connection, card.device.hardwareId].filter(Boolean).join(" · ")
          visible: text.length > 0
        }
        Rectangle {
          Layout.fillWidth: true
          implicitHeight: 1
          color: details.controller.controlSurfaceBorder
        }
        RowLayout {
          Label { text: "Battery" }
          Label {
            Layout.fillWidth: false
            color: card.low ? details.controller.controlWarningText : details.controller.controlPrimaryText
            text: card.batteryText
          }
        }
        Label {
          visible: card.device.connection === "2.4 GHz USB receiver"
            && card.device.hardwareId === "2dc8:3013" && card.device.percentage === null
          text: "This receiver doesn’t report battery level. Connect over Bluetooth to check the charge."
        }
        SettingsButton {
          visible: !!card.device.id
          controller: details.controller
          text: "View input test…"
          description: "View input test for " + card.device.name
          onClicked: details.controller.openSystemSettings(details.popup.panel.screen, "gamepads", "pad:" + card.device.id)
        }
      }
    }
  }
}
