pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import "DesignTokens.js" as Design

DesktopPage {
  id: page
  helper: "appearance"
  SettingsSection {
    controller: page.controller
    Layout.fillWidth: true
    title: "Desktop theme"
    iconName: "sun"
    RowLayout {
      Layout.fillWidth: true
      Repeater {
        model: ["light", "dark"]
        delegate: ColumnLayout {
          id: sample
          required property string modelData
          readonly property var colors: Design.palette(modelData === "dark")
          Layout.fillWidth: true
          Layout.preferredWidth: 1
          Rectangle {
            Layout.fillWidth: true
            implicitHeight: 72
            radius: Design.radius.control
            color: sample.colors.controlBackground
            border.color: sample.colors.controlSurfaceBorder
            Rectangle {
              anchors.centerIn: parent
              width: parent.width - 32
              height: 40
              radius: Design.radius.control
              color: sample.colors.controlActive
              PageText {
                controller: page.controller
                anchors.centerIn: parent
                color: sample.colors.controlPrimaryText
                text: "Aa"
              }
            }
          }
          SettingsButton {
            Layout.fillWidth: true
            controller: page.controller
            text: sample.modelData === "dark" ? "Dark" : "Light"
            primary: page.snapshot?.mode === sample.modelData
            iconName: primary ? "circle-check" : ""
            Accessible.checkable: true
            Accessible.checked: primary
            onClicked: if (!primary) page.run("mode", { mode: sample.modelData })
          }
        }
      }
    }
  }
  SettingsSection {
    Layout.fillWidth: true
    controller: page.controller
    visible: !!page.snapshot?.choices.length
    title: "Application appearance"
    iconName: "sparkles"
    PageText {
      controller: page.controller
      text: "Fonts and icons apply to GTK and qt5ct/qt6ct apps. Quickshell uses the font and accent. Sign in again for session cursors and Hyprland borders."
    }
    Repeater {
      model: page.snapshot?.choices ?? []
      delegate: ColumnLayout {
        id: option
        required property var modelData
        Layout.fillWidth: true
        PageText { controller: page.controller; text: option.modelData.label }
        SettingsChoice {
          Layout.fillWidth: true
          controller: page.controller
          enabled: option.modelData.writable
          Accessible.name: option.modelData.label
          model: option.modelData.options
          currentIndex: model.indexOf(option.modelData.current)
          onActivated: index => page.run("set", { key: option.modelData.key, value: model[index] })
        }
      }
    }
  }
}
