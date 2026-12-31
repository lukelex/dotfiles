pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts

DesktopPage {
  id: page
  helper: "startup_apps"
  PageText { controller: page.controller; text: "Applies at next login. Running apps stay open." }
  component Entry: SettingsToggle {
    id: entry
    required property var modelData
    required property string kind
    Layout.fillWidth: true
    controller: page.controller
    text: modelData.label + (modelData.available ? "" : " · Not installed")
    enabled: modelData.available
    checked: modelData.enabled
    onClicked: page.run(kind, { key: modelData.key, enabled: !modelData.enabled }, kind === "app" ? appsCard : servicesCard)
  }
  SettingsSection {
    id: appsCard
    Layout.fillWidth: true
    controller: page.controller
    title: "Login apps"
    iconName: "play"
    Repeater {
      model: page.snapshot?.apps ?? []
      delegate: Entry { kind: "app" }
    }
    PageText {
      controller: page.controller
      visible: !!page.snapshot && !page.snapshot.apps.length
      text: "No login apps configured."
    }
  }
  SettingsSection {
    id: servicesCard
    Layout.fillWidth: true
    controller: page.controller
    title: "User services"
    searchKey: "services"
    summary: page.snapshot ? page.snapshot.services.filter(row => row.enabled).length + " enabled" : ""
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
      id: serviceRows
      model: page.snapshot?.services.filter(row => row.key.toLowerCase().includes(filter.text.trim().toLowerCase())) ?? []
      delegate: Entry { kind: "service" }
    }
    PageText {
      controller: page.controller
      visible: !!page.snapshot && !serviceRows.count
      text: filter.text.trim() ? "No matching services." : "No user services available."
    }
  }
}
