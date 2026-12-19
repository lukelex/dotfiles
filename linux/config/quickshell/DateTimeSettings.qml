pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts

DesktopPage {
  id: page
  helper: "date_time"
  timeoutSeconds: 65
  PageText { controller: page.controller; text: "These changes affect all users and may require authentication." }
  SettingsSection {
    controller: page.controller
    Layout.fillWidth: true
    title: "Automatic time"
    iconName: "clock"
    SettingsToggle {
      controller: page.controller
      Layout.fillWidth: true
      text: "Use network time"
      enabled: !!page.snapshot?.canNtp
      checked: !!page.snapshot?.ntp
      onClicked: page.run("ntp", { value: !page.snapshot.ntp })
    }
    PageText {
      controller: page.controller
      visible: !!page.snapshot
      text: !page.snapshot?.canNtp ? "No network time service available."
        : page.snapshot.synced ? "Clock synchronized" : "Clock not synchronized"
    }
  }
  Repeater {
    model: page.snapshot ? ["zone", "locale"] : []
    delegate: SettingsSection {
      id: setting
      required property string modelData
      readonly property string current: page.snapshot[modelData]
      readonly property var choices: page.snapshot[modelData + "s"]
      Layout.fillWidth: true
      controller: page.controller
      title: modelData === "zone" ? "Time zone" : "System locale"
      iconName: "globe"
      PageText { controller: page.controller; text: "Current: " + (setting.current || "Not set") }
      SettingsTextField {
        id: filter
        Layout.fillWidth: true
        controller: page.controller
        placeholderText: "Filter " + setting.title.toLowerCase() + "s"
        Accessible.name: placeholderText
      }
      SettingsChoice {
        id: options
        Layout.fillWidth: true
        controller: page.controller
        Accessible.name: setting.title
        model: setting.choices.filter(name => name.toLowerCase().includes(filter.text.trim().toLowerCase()))
        currentIndex: model.indexOf(setting.current)
        displayText: currentIndex >= 0 ? currentText : count ? "Select…" : "No matches"
      }
      PageText {
        visible: setting.modelData === "locale"
        controller: page.controller
        text: "New sessions use the selected language and regional formats."
      }
      SettingsButton {
        controller: page.controller
        text: "Apply " + setting.title.toLowerCase()
        enabled: !!options.currentText && options.currentText !== setting.current
        onClicked: page.run(setting.modelData, { value: options.currentText })
      }
    }
  }
}
