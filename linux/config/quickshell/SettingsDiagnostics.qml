pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell
import "DesignTokens.js" as Design

ColumnLayout {
  id: page
  required property var settingsWindow
  readonly property var controller: settingsWindow.controller
  readonly property var audio: controller.audioService
  readonly property var wifi: settingsWindow.connectivity
  readonly property var bt: settingsWindow.bluetooth
  readonly property var prefs: controller.preferences
  readonly property var checks: [
    ["Desktop session", Quickshell.env("XDG_SESSION_TYPE") || "Unknown", "system"],
    ["Preferences", prefs.error ? "Error · " + prefs.error : prefs.ready ? "Loaded" : "Loading…", "modified"],
    ["Audio", audio?.error || (audio?.loaded ? "Connected" : "Unavailable"), "audio"],
    ["Wi-Fi", wifi?.wifiError || (!wifi?.wifiAvailable ? "No adapter detected" : !wifi.wifiHardwareEnabled
      ? "Hardware switch off" : !wifi.wifiEnabled ? "Off" : wifi.wifiConnected ? "Connected" : "Disconnected"), "connectivity"],
    ["Bluetooth", bt?.bluetoothError || (!bt?.bluetoothAvailable ? "No adapter detected"
      : bt.bluetoothBlocked ? "Hardware switch off" : bt.bluetoothEnabled ? "On" : "Off"), "bluetooth"],
    ["Notifications", !settingsWindow.service ? "Unavailable" : settingsWindow.service.doNotDisturb
      ? "Do Not Disturb" : "Enabled", "notifications"]
  ]
  spacing: Design.spacing.card
  SettingsSection {
    Layout.fillWidth: true
    title: "Live status"
    iconName: "info"
    controller: page.controller
    Repeater {
      model: page.checks.length
      delegate: RowLayout {
        id: row
        required property int index
        readonly property var modelData: page.checks[index]
        Layout.fillWidth: true
        GridLayout {
          Layout.fillWidth: true
          Layout.minimumWidth: 0
          columns: width > 320 ? 2 : 1
          rowSpacing: Design.spacing.tight
          PageText {
            controller: page.controller
            text: row.modelData[0]
            Layout.preferredWidth: 150
            Layout.fillWidth: parent.columns === 1
            color: page.controller.controlSecondaryText
          }
          PageText { controller: page.controller; text: row.modelData[1] }
        }
        SettingsButton {
          controller: page.controller
          iconName: "chevron-right"
          quiet: true
          description: "Open " + row.modelData[0] + " settings"
          onClicked: page.settingsWindow.navigate(row.modelData[2])
        }
      }
    }
    SettingsButton {
      controller: page.controller
      iconName: copied.running ? "circle-check" : "copy"
      text: copied.running ? "Copied" : "Copy diagnostic report"
      onClicked: {
        Quickshell.clipboardText = page.checks.map(row => row[0] + ": " + row[1]).join("\n")
        copied.restart()
      }
      Timer { id: copied; interval: 1600 }
    }
  }
}
