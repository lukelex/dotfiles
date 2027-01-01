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

  ConnectionDeviceList {
    id: pads
    width: details.width
    entries: details.popup.service.devices
    // Unidentified devices only display readings; they have no input-test action.
    keyForEntry: (device, index) => device.id ? "pad:" + device.id : "reading:" + index
    panelVisible: details.popup.visible
    keyboardEnabled: details.popup.pinned
    focusFallback: details.closeButtonItem
    focusNeighborOnRemoval: false
    rowSpacing: details.spacing
    maximumHeight: contentHeight
    interactive: false
    delegate: FocusScope {
      id: card
      required property var entry
      readonly property var device: entry
      objectName: "gamepad:" + (device.id || device.connection || device.name)
      readonly property bool low: Design.batteryLow(device.percentage, device.charging)
      readonly property string batteryText: {
        const parts = []
        if (device.percentage !== null) parts.push(device.percentage + "%")
        if (device.charging) parts.push("Charging")
        else if (low) parts.push("Low")
        return parts.length ? parts.join(" · ") : "Unavailable"
      }
      width: details.width
      implicitHeight: fields.implicitHeight + 2 * Design.spacing.card
      Rectangle {
        anchors.fill: parent
        radius: Design.radius.card
        color: details.controller.controlSurface
        border.color: details.controller.controlSurfaceBorder
      }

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
          SettingsButton {
            objectName: "inputTest"
            visible: !!card.device.id
            controller: details.controller
            focusPolicy: details.popup.pinned ? Qt.StrongFocus : Qt.NoFocus
            iconName: "arrow-right"
            quiet: true
            text: card.width >= 340 ? "Input test…" : ""
            description: "View input test for " + card.device.name
            onClicked: details.controller.openSystemSettings(details.popup.panel.screen, "gamepads", "pad:" + card.device.id)
          }
        }
        GridLayout {
          Layout.fillWidth: true
          columns: width >= connection.implicitWidth + battery.implicitWidth + columnSpacing ? 2 : 1
          columnSpacing: Design.spacing.small
          rowSpacing: Design.spacing.tight
          Label { id: connection; text: card.device.connection || "Connection unknown" }
          Label {
            id: battery
            horizontalAlignment: parent.columns === 2 ? Text.AlignRight : Text.AlignLeft
            color: card.low ? details.controller.controlWarningText : details.controller.controlPrimaryText
            text: "Battery: " + card.batteryText
          }
        }
        Label {
          visible: card.device.connection === "2.4 GHz USB receiver"
            && card.device.hardwareId === "2dc8:3013" && card.device.percentage === null
          text: "Connect over Bluetooth to check the charge."
        }
      }
    }
  }
  RowLayout {
    width: parent.width
    visible: details.popup.service.devices.length === 0
    readonly property bool failed: details.popup.service.available === false
    Label {
      color: parent.failed ? details.controller.controlWarningText : details.controller.controlSecondaryText
      text: parent.failed ? "Gamepad status unavailable" : "No gamepads connected"
    }
    SettingsButton {
      objectName: "retryGamepads"
      controller: details.controller
      visible: parent.failed
      focusPolicy: details.popup.pinned ? Qt.StrongFocus : Qt.NoFocus
      enabled: !details.popup.service.reading
      text: enabled ? "Retry" : "Checking…"
      onClicked: details.popup.service.refresh()
    }
  }
}
