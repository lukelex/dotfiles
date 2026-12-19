pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Effects
import QtQuick.Layouts
import "DesignTokens.js" as Design

SettingsSection {
  id: preview
  required property url wallpaper
  title: "Lock screen sample"
  iconName: "lock"
  function setting(name, fallback = true) {
    return controller.preferences.value("lockScreen." + name, fallback)
  }
  component Caption: Text {
    Layout.fillWidth: true
    horizontalAlignment: Text.AlignHCenter
    wrapMode: Text.Wrap
    font.family: preview.controller.fontFamily
    font.pixelSize: Design.typography.body
    color: "white"
    textFormat: Text.PlainText
  }
  Rectangle {
    Layout.fillWidth: true
    implicitHeight: Math.max(200, contents.implicitHeight + 32)
    clip: true
    color: "black"
    Image {
      anchors.fill: parent
      source: preview.wallpaper
      sourceSize.width: 768
      asynchronous: true
      fillMode: Image.PreserveAspectCrop
      opacity: 0.65 * preview.setting("wallpaperBrightness", 78) / 100
      layer.enabled: true
      layer.effect: MultiEffect {
        blurEnabled: true
        blur: Math.min(1, preview.setting("wallpaperBlur", 7) * Math.sqrt(preview.setting("wallpaperBlurPasses", 3)) / 48)
      }
    }
    ColumnLayout {
      id: contents
      anchors.centerIn: parent
      width: parent.width - 24
      spacing: Design.spacing.small
      Caption {
        text: Qt.formatTime(preview.controller.currentDate, "HH:mm")
        font.pixelSize: 26
        font.bold: true
      }
      Caption { text: Qt.formatDate(preview.controller.currentDate, "dddd, d MMMM") }
      Caption { visible: preview.setting("showGreeting"); text: "Welcome back" }
      Caption { visible: preview.setting("showQuote"); text: "“Every day is a new beginning.”" }
      Caption {
        text: ["Battery", "Network", "Vpn", "Audio", "Dnd", "Privacy", "Security", "Weather"]
          .filter(name => preview.setting("show" + name))
          .map(name => name === "Vpn" ? "VPN" : name === "Dnd" ? "Do Not Disturb" : name).join(" · ")
        visible: text !== ""
      }
      Caption {
        visible: preview.setting("showMedia")
        text: (preview.setting("showMediaArtwork") ? "▣  " : "") + "Track title — Artist"
      }
    }
  }
}
