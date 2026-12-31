pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts

DesktopPage {
  id: page
  helper: "user_environment"
  property var editing: null
  function edit(row) {
    editing = row
    variable.text = row?.name ?? ""
    value.text = row?.value ?? ""
    shared.checked = row?.shared ?? false
  }
  onSnapshotChanged: if (operation !== "read") edit(null)
  SettingsSection {
    id: variableCard
    Layout.fillWidth: true
    controller: page.controller
    title: page.editing ? "Edit variable" : "Add variable"
    iconName: "cog"
    GridLayout {
      Layout.fillWidth: true
      columns: 2
      columnSpacing: 12
      PageText { controller: page.controller; Layout.fillWidth: false; text: "Name" }
      SettingsTextField {
        id: variable
        Layout.fillWidth: true
        controller: page.controller
        readOnly: !!page.editing
        placeholderText: "Variable name"
        Accessible.name: placeholderText
      }
      PageText { controller: page.controller; Layout.fillWidth: false; text: "Value" }
      SettingsTextField {
        id: value
        Layout.fillWidth: true
        controller: page.controller
        placeholderText: "Literal value"
        Accessible.name: placeholderText
        Accessible.description: "Never enter secrets."
      }
    }
    PageText {
      controller: page.controller
      text: "Never enter secrets."
      font.bold: true
    }
    SettingsToggle {
      id: shared
      Layout.fillWidth: true
      controller: page.controller
      text: "Also use in desktop apps and zsh"
    }
    PageText {
      controller: page.controller
      color: page.controller.controlSecondaryText
      text: "User services: after user manager restart." + (shared.checked ? "\nAlso applies to new interactive zsh shells and your next desktop login." : "")
    }
    RowLayout {
      SettingsButton {
        controller: page.controller
        text: "Save"
        primary: true
        enabled: !!variable.text && !!value.text && !!page.snapshot
        onClicked: page.run("save", { name: variable.text, value: value.text, previous: page.editing?.value ?? null,
          shared: shared.checked, wasShared: page.editing?.shared ?? false }, variableCard)
      }
      SettingsButton {
        controller: page.controller
        visible: !!page.editing
        text: "Cancel"
        onClicked: page.edit(null)
      }
      SettingsButton {
        controller: page.controller
        visible: !!page.editing
        text: "Remove"
        destructive: true
        description: "Remove " + variable.text
        onClicked: page.run("remove", { name: variable.text, previous: page.editing.value, wasShared: page.editing.shared }, variableCard)
      }
    }
  }
  Repeater {
    model: page.snapshot?.variables ?? []
    delegate: SettingsButton {
      required property var modelData
      Layout.fillWidth: true
      controller: page.controller
      text: modelData.name + (modelData.shared ? " · Desktop" : "")
      description: "Edit " + text
      iconName: "chevron-right"
      quiet: true
      onClicked: { page.edit(modelData); value.forceActiveFocus() }
    }
  }
}
