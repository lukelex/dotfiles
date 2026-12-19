pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts

DesktopPage {
  id: page
  helper: "startup_apps"
  PageText { controller: page.controller; text: "Changes take effect at the next login. Running apps stay open." }
  component Entry: SettingsToggle {
    id: entry
    required property var modelData
    required property string kind
    Layout.fillWidth: true
    controller: page.controller
    text: modelData.label + (modelData.available ? "" : " · Not installed")
    enabled: modelData.available
    checked: modelData.enabled
    onClicked: page.run(kind, { key: modelData.key, enabled: !modelData.enabled })
  }
  SettingsSection {
    Layout.fillWidth: true
    controller: page.controller
    title: "Login applications"
    iconName: "play"
    Repeater {
      model: page.snapshot?.apps ?? []
      delegate: Entry { kind: "app" }
    }
  }
  SettingsSection {
    Layout.fillWidth: true
    controller: page.controller
    title: "User services"
    iconName: "cog"
    collapsible: true
    expanded: false
    onToggled: expanded = !expanded
    SettingsTextField {
      id: filter
      Layout.fillWidth: true
      controller: page.controller
      placeholderText: "Filter services"
      Accessible.name: placeholderText
    }
    Repeater {
      model: page.snapshot?.services.filter(row => row.key.toLowerCase().includes(filter.text.trim().toLowerCase())) ?? []
      delegate: Entry { kind: "service" }
    }
  }
}
