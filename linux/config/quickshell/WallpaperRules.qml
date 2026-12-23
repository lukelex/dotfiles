pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import QtQuick.Dialogs
import "DesignTokens.js" as Design

ColumnLayout {
  id: editor
  required property var collectionService
  readonly property var library: collectionService
  required property var controller
  readonly property var modes: ["shuffle", "appearance", "time"]
  readonly property var labels: ["Interval shuffle", "Light and dark", "Time of day"]
  property string draft: library.mode
  readonly property bool ready: draft === "shuffle" || (draft === "appearance"
    ? !!library.rules.light && !!library.rules.dark : library.times.length > 0)
  spacing: Design.spacing.small
  onVisibleChanged: if (!visible) { picker.close(); draft = library.mode }
  Connections {
    target: editor.library
    function onModeChanged() { editor.draft = editor.library.mode }
    function onFolderChanged() { picker.close(); editor.draft = editor.library.mode }
  }
  function choose(key) {
    picker.slot = key
    picker.open()
  }
  FileDialog {
    id: picker
    property string slot
    title: "Choose wallpaper · " + slot
    fileMode: FileDialog.OpenFile
    nameFilters: ["Images (*.png *.jpg *.jpeg *.webp *.bmp *.gif)"]
    onAccepted: editor.library.run("rule", JSON.stringify([slot, selectedFile.toString()]))
  }
  component Detail: Text {
    Layout.fillWidth: true
    Layout.minimumWidth: 0
    textFormat: Text.PlainText
    wrapMode: Text.Wrap
    font.family: editor.controller.fontFamily
    font.pixelSize: Design.typography.body
    color: editor.controller.controlSecondaryText
  }
  SettingsChoice {
    Layout.fillWidth: true
    controller: editor.controller
    Accessible.name: "Default wallpaper rotation mode"
    enabled: !editor.library.busy
    model: editor.labels
    currentIndex: editor.modes.indexOf(editor.draft)
    onActivated: index => editor.draft = editor.modes[index]
  }
  Detail {
    visible: editor.draft !== "shuffle"
    text: editor.draft === "appearance"
      ? "Choose an image for each desktop appearance. Changes to the active image apply immediately."
      : "Use local 24-hour times. The last entry carries over past midnight. Changes to the active image apply immediately."
  }
  Repeater {
    model: editor.draft === "appearance" ? ["light", "dark"] : editor.draft === "time" ? editor.library.times : []
    delegate: ColumnLayout {
      id: rule
      required property string modelData
      readonly property string url: editor.library.rules[modelData] ?? ""
      Layout.fillWidth: true
      RowLayout {
        Layout.fillWidth: true
        Detail {
          text: rule.modelData === "light" ? "Light" : rule.modelData === "dark" ? "Dark" : rule.modelData
          color: editor.controller.controlPrimaryText
        }
        SettingsButton {
          controller: editor.controller
          enabled: !editor.library.busy
          text: rule.url ? "Replace…" : "Choose…"
          description: "Choose wallpaper for " + rule.modelData
          onClicked: editor.choose(rule.modelData)
        }
        SettingsButton {
          controller: editor.controller
          visible: !!rule.url
          enabled: !editor.library.busy
          iconName: "trash"
          description: "Remove " + rule.modelData + " assignment"
          onClicked: editor.library.run("rule", JSON.stringify([rule.modelData, ""]))
        }
      }
      Detail { visible: !!rule.url; text: decodeURIComponent(rule.url.slice(7)) }
    }
  }
  RowLayout {
    visible: editor.draft === "time"
    Layout.fillWidth: true
    SettingsTextField {
      id: time
      Layout.fillWidth: true
      Layout.minimumWidth: 0
      controller: editor.controller
      placeholderText: "HH:mm"
      Accessible.name: "New wallpaper time, 24-hour clock"
      maximumLength: 5
      validator: RegularExpressionValidator { regularExpression: /([01][0-9]|2[0-3]):[0-5][0-9]/ }
    }
    SettingsButton {
      enabled: !editor.library.busy && time.acceptableInput && !editor.library.times.includes(time.text)
      controller: editor.controller
      text: "Add image…"
      onClicked: editor.choose(time.text)
    }
  }
  Detail {
    visible: editor.draft !== editor.library.mode
    text: "Active: " + editor.labels[editor.modes.indexOf(editor.library.mode)]
      + (editor.draft !== "shuffle" ? ". Starting applies the matching default image." : "")
  }
  SettingsButton {
    visible: editor.draft !== editor.library.mode
    enabled: editor.ready && !editor.library.busy && !editor.library.applying
    controller: editor.controller
    primary: true
    text: editor.draft === "shuffle" ? "Use interval settings" : "Start schedule"
    onClicked: editor.library.run("mode", editor.draft)
  }
  Detail {
    visible: !!editor.library.error
    color: editor.controller.controlWarningText
    text: editor.library.error
  }
}
