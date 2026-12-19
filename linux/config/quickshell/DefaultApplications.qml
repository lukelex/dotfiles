pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts

DesktopPage {
  id: page
  helper: "default_apps"
  PageText {
    controller: page.controller
    text: "Choose how desktop apps open links and files. Shell variables and launch shortcuts are separate."
  }
  Repeater {
    model: page.snapshot?.roles ?? []
    delegate: SettingsSection {
      id: role
      required property var modelData
      controller: page.controller
      Layout.fillWidth: true
      title: modelData.title
      iconName: "box"
      SettingsChoice {
        Layout.fillWidth: true
        controller: page.controller
        Accessible.name: role.title
        model: role.modelData.options
        textRole: "name"
        currentIndex: model.findIndex(option => option.id === role.modelData.current)
        displayText: currentIndex < 0 ? role.modelData.current || "Choose an application" : currentText
        onActivated: index => page.run("set", { role: role.modelData.title, app: model[index].id })
      }
      PageText {
        controller: page.controller
        color: page.controller.controlSecondaryText
        text: role.modelData.detail
      }
    }
  }
}
