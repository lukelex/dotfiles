pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts

DesktopPage {
  id: page
  helper: "default_apps"
  property string requestedRole: ""
  Connections {
    target: page.settingsWindow
    function onRevealField(key) {
      if (!key.startsWith("role:")) return
      page.requestedRole = key.slice(5)
      page.revealRole()
    }
  }
  function revealRole() {
    if (!requestedRole || busy || !snapshot) return
    const index = snapshot.roles.findIndex(role => role.title === requestedRole)
    requestedRole = ""
    if (index >= 0 && roles.itemAt(index)) settingsWindow.revealRow(roles.itemAt(index))
  }
  onSnapshotChanged: Qt.callLater(page.revealRole)
  SettingsSection {
    id: defaultsCard
    controller: page.controller
    Layout.fillWidth: true
    title: "Open links and files with"
    iconName: "boxes"
    Repeater {
      id: roles
      model: page.snapshot?.roles ?? []
      delegate: SettingsGrid {
        id: role
        required property var modelData
        Layout.fillWidth: true
        PageText {
          controller: page.controller
          text: role.modelData.title
        }
        SettingsChoice {
          Layout.fillWidth: !role.inlineEditors
          Layout.alignment: Qt.AlignRight
          Layout.minimumWidth: 0
          controller: page.controller
          Accessible.name: role.modelData.title
          Accessible.description: role.modelData.detail
          model: role.modelData.options
          enabled: count > 0
          textRole: "name"
          currentIndex: model.findIndex(option => option.id === role.modelData.current)
          displayText: currentIndex >= 0 ? currentText : role.modelData.current || (count ? "Choose an application" : "No compatible apps")
          onActivated: index => page.run("set", { role: role.modelData.title, app: model[index].id }, defaultsCard)
        }
      }
    }
    PageText {
      controller: page.controller
      visible: !!page.snapshot && !page.snapshot.roles.length
      text: "No application roles available."
    }
  }
  SettingsSection {
    visible: !!page.snapshot?.roles.length
    Layout.fillWidth: true
    controller: page.controller
    title: "File types and protocols"
    iconName: "layout-list"
    collapsible: true
    expanded: false
    onToggled: expanded = !expanded
    PageText {
      controller: page.controller
      text: (page.snapshot?.roles ?? []).map(role => role.title + " · " + role.detail).join("\n")
    }
  }
}
