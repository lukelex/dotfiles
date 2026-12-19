pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import "DesignTokens.js" as Design

GridLayout {
  id: item
  required property var controller
  required property KmonadService service
  required property var row
  required property bool unmatched
  required property bool firstOffline
  required property color activeText
  signal detailsToggled()
  component Label: Text {
    Layout.fillWidth: true
    Layout.minimumWidth: 0
    textFormat: Text.PlainText
    wrapMode: Text.Wrap
    font.family: item.controller.fontFamily
    font.pixelSize: 12
    color: item.controller.controlSecondaryText
  }

  required property string uid
  readonly property string nickname: row.mapping ? "" : service.names[uid] || ""
  readonly property string displayName: nickname || row.name || ""
  readonly property bool selected: item.service.targetId === uid
  readonly property bool identifying: selected && item.service.operationId !== ""
  Layout.fillWidth: true
  readonly property bool showSwitch: !!row.managed && item.service.capabilities.includes("managed_configurations")
  readonly property bool showIdentify: (!!row.identify && item.service.capabilities.includes("device_identification")) || identifying
  readonly property bool stacked: width < nameLabel.implicitWidth + actions.implicitWidth + Design.spacing.row
  columns: stacked ? 1 : 2
  rowSpacing: Design.spacing.tight
  columnSpacing: Design.spacing.row
  Rectangle {
    Layout.topMargin: Design.spacing.small
    Layout.bottomMargin: Design.spacing.small
    Layout.columnSpan: item.columns
    Layout.fillWidth: true
    visible: !item.row.parent && !item.firstOffline
    implicitHeight: 1
    color: item.controller.controlSurfaceBorder
  }
  Label {
    Layout.columnSpan: item.columns
    Layout.bottomMargin: Design.spacing.small
    visible: item.unmatched
    text: "Unmatched configurations"
    font.bold: true
    color: item.controller.controlPrimaryText
  }
  ColumnLayout {
    Layout.fillWidth: true
    Layout.minimumWidth: 0
    spacing: Design.spacing.tight
    Label {
      id: nameLabel
      readonly property var controllerRef: item.controller
      readonly property bool external: item.row.ownership === "External"
      Accessible.description: external ? "This mapping is managed outside System Settings." : ""
      color: item.row.parent ? item.controller.controlSecondaryText : item.controller.controlPrimaryText
      font.pixelSize: item.row.parent ? Design.typography.body : Design.settings.label
      font.weight: item.row.parent ? Font.Normal : Font.DemiBold
      text: item.displayName + (item.row.mapping ? " · " + item.row.ownership : "")
      SettingsHint {
        controller: nameLabel.controllerRef
        requested: mappingHover.hovered && nameLabel.external
        text: nameLabel.Accessible.description
      }
      HoverHandler { id: mappingHover }
    }
    Label {
      visible: !!item.row.detail
      text: item.row.detail || ""
      color: item.row.warning ? item.controller.controlWarningText : item.controller.controlSecondaryText
    }
    Label {
      visible: item.selected && text !== ""
      text: item.identifying && !item.service.feedback
        ? (item.service.secondsLeft ? "Press a key on this keyboard · " + item.service.secondsLeft + "s" : "Checking result…")
        : item.service.feedback
      color: item.service.failed ? item.controller.controlWarningText : item.activeText
    }
  }
  RowLayout {
    id: actions
    visible: !!item.row.mapping || !!item.row.details
    Layout.fillWidth: item.stacked
    spacing: Design.spacing.small
    Label {
      visible: !!item.row.mapping
      text: item.service.available ? item.row.status || "" : "Status unknown"
      font.weight: Font.Medium
      color: item.row.warning ? item.controller.controlWarningText
        : item.row.active && item.service.available ? item.activeText : item.controller.controlSecondaryText
    }
    SettingsButton {
      id: disclosure
      controller: item.controller
      visible: !!item.row.details
      checkable: true
      quiet: true
      iconName: "chevron-right"
      rotation: checked ? 90 : 0
      description: (checked ? "Hide details for " : "Show details for ") + item.displayName
      onClicked: item.detailsToggled()
    }
    SettingsButton {
      controller: item.controller
      visible: item.showIdentify
      enabled: item.service.available && (!item.service.busy || (item.identifying && !item.service.requesting))
      text: item.identifying ? "Cancel" : item.selected && item.service.failed ? "Try again" : "Identify"
      description: text + " " + item.displayName + ". Identification temporarily pauses this keyboard’s mapping."
      onClicked: item.identifying ? item.service.cancelIdentification() : item.service.identify(item.uid)
    }
    SettingsToggle {
      controller: item.controller
      visible: item.showSwitch
      enabled: item.service.available && !item.service.busy
      checked: !!item.row.enabled
      focusPolicy: Qt.StrongFocus
      description: "Enable mapping " + item.row.name
      Accessible.name: description
      onToggled: {
        // A request is not confirmation. Keep the last observed state until the next snapshot.
        checked = Qt.binding(() => !!item.row.enabled)
        item.service.toggleMapping(item.row)
      }
    }
  }
  ColumnLayout {
    Layout.columnSpan: item.columns
    Layout.fillWidth: true
    visible: disclosure.checked
    spacing: Design.spacing.tight
    Label {
      text: "Keyboard name"
      color: item.controller.controlPrimaryText
    }
    GridLayout {
      Layout.fillWidth: true
      columns: width >= 150 + saveName.implicitWidth + columnSpacing ? 2 : 1
      SettingsTextField {
        id: nicknameInput
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        controller: item.controller
        Accessible.name: "Keyboard name for " + item.displayName
        placeholderText: item.row.name || ""
        maximumLength: 64
        text: item.nickname
        onAccepted: if (saveName.enabled) saveName.click()
      }
      SettingsButton {
        id: saveName
        controller: item.controller
        enabled: nicknameInput.text.trim() !== item.nickname
        text: item.nickname && !nicknameInput.text.trim() ? "Reset name" : "Save name"
        onClicked: item.service.rename(item.uid, nicknameInput.text)
      }
    }
    Label {
      Layout.bottomMargin: Design.spacing.small
      text: (item.row.locationBased ? "This name follows the connection location on this computer."
        : "This name is saved on this computer.") + (item.nickname ? " Clear it to reset." : "")
    }
    Repeater {
      model: disclosure.checked ? item.row.details || [] : []
      delegate: GridLayout {
        id: fact
        required property var modelData
        Layout.fillWidth: true
        columns: width >= 300 ? 2 : 1
        rowSpacing: Design.spacing.tight
        Label {
          text: fact.modelData[0]
          Layout.preferredWidth: 110
          Layout.fillWidth: fact.columns === 1
        }
        Label {
          text: fact.modelData[1]
          color: item.controller.controlPrimaryText
        }
      }
    }
  }
}
