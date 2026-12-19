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
  }
  onSnapshotChanged: edit(null)
  SettingsSection {
    Layout.fillWidth: true
    controller: page.controller
    title: page.editing ? "Edit variable" : "Add variable"
    iconName: "cog"
    PageText {
      controller: page.controller
      text: "For systemd user services after the user manager restarts. Values are stored in plain text in environment.d/90-quickshell.conf. Keep secrets in 1Password."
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
    RowLayout {
      SettingsButton {
        controller: page.controller
        text: "Save"
        enabled: !!variable.text && !!value.text && !!page.snapshot
        onClicked: page.run("save", { name: variable.text, value: value.text, previous: page.editing?.value ?? null })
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
        onClicked: page.run("remove", { name: variable.text, previous: page.editing.value })
      }
    }
  }
  Repeater {
    model: page.snapshot?.variables ?? []
    delegate: SettingsButton {
      required property var modelData
      Layout.fillWidth: true
      controller: page.controller
      text: "Edit " + modelData.name
      onClicked: { page.edit(modelData); value.forceActiveFocus() }
    }
  }
}
