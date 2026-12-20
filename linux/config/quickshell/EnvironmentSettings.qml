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
  onSnapshotChanged: edit(null)
  SettingsSection {
    Layout.fillWidth: true
    controller: page.controller
    title: page.editing ? "Edit variable" : "Add variable"
    iconName: "cog"
    PageText {
      controller: page.controller
      text: "For systemd user services after the user manager restarts. Store only non-secret values here. Desktop variables also apply to new interactive zsh shells and the next i3 or Hyprland login."
    }
    SettingsTextField {
      id: variable
      Layout.fillWidth: true
      controller: page.controller
      readOnly: !!page.editing
      placeholderText: "Variable name"
      Accessible.name: placeholderText
    }
    SettingsTextField {
      id: value
      Layout.fillWidth: true
      controller: page.controller
      placeholderText: "Literal value"
      Accessible.name: placeholderText
    }
    SettingsToggle {
      id: shared
      Layout.fillWidth: true
      controller: page.controller
      text: "Also use in desktop apps and zsh"
    }
    RowLayout {
      SettingsButton {
        controller: page.controller
        text: "Save"
        primary: true
        enabled: !!variable.text && !!value.text && !!page.snapshot
        onClicked: page.run("save", { name: variable.text, value: value.text, previous: page.editing?.value ?? null,
          shared: shared.checked, wasShared: page.editing?.shared ?? false })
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
        onClicked: page.run("remove", { name: variable.text, previous: page.editing.value, wasShared: page.editing.shared })
      }
    }
  }
  Repeater {
    model: page.snapshot?.variables ?? []
    delegate: SettingsButton {
      required property var modelData
      Layout.fillWidth: true
      controller: page.controller
      text: "Edit " + modelData.name + (modelData.shared ? " · Desktop" : "")
      onClicked: { page.edit(modelData); value.forceActiveFocus() }
    }
  }
}
