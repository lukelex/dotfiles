pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import "DesignTokens.js" as Design

DesktopPage {
  id: page
  helper: "appearance"
  SettingsSection {
    id: themeCard
    controller: page.controller
    Layout.fillWidth: true
    title: "Desktop theme"
    searchKey: "theme"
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
            onClicked: if (!primary) page.run("mode", { mode: sample.modelData }, themeCard)
          }
        }
      }
    }
  }
  SettingsSection {
    id: appCard
    Layout.fillWidth: true
    controller: page.controller
    visible: !!page.snapshot?.choices.length
    title: "Application appearance"
    iconName: "sparkles"
    Repeater {
      model: page.snapshot?.choices ?? []
      delegate: ColumnLayout {
        id: option
        required property var modelData
        Layout.fillWidth: true
        SettingsGrid {
          id: optionGrid
          Layout.fillWidth: true
          PageText { controller: page.controller; text: option.modelData.label }
          SettingsChoice {
            Layout.fillWidth: !optionGrid.inlineEditors
            Layout.alignment: Qt.AlignRight
            controller: page.controller
            enabled: option.modelData.writable
            Accessible.name: option.modelData.label
            model: option.modelData.options
            currentIndex: model.indexOf(option.modelData.current)
            onActivated: index => page.run("set", { key: option.modelData.key, value: model[index] }, appCard)
          }
        }
        PageText {
          controller: page.controller
          color: page.controller.controlSecondaryText
          text: option.modelData.key.startsWith("cursor") ? "Session cursor changes at next login."
            : option.modelData.key === "accent-color" ? "Quickshell updates now. Hyprland borders change at next login."
            : option.modelData.key.includes("font") ? "Quickshell, GTK and qt5ct/qt6ct apps."
            : option.modelData.key.includes("icon") ? "GTK and qt5ct/qt6ct apps." : ""
          visible: !!text
        }
      }
    }
  }
}
