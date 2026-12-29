pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import QtQuick.Dialogs
import Quickshell.Io
import "DesignTokens.js" as Design

ColumnLayout {
  id: editor
  required property var collectionService
  readonly property var library: collectionService
  required property var controller
  readonly property var modes: ["shuffle", "appearance", "time", "daylight"]
  readonly property var labels: ["Interval shuffle", "Light and dark", "Time of day", "Dynamic daylight"]
  property string draft: library.mode
  readonly property bool ready: draft === "shuffle" || draft === "daylight" || (draft === "appearance"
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
    visible: editor.draft === "appearance" || editor.draft === "time"
    text: editor.draft === "appearance"
      ? "Choose an image for each desktop appearance. Changes to the active image apply immediately."
      : "Use local 24-hour times. The last entry carries over past midnight. Changes to the active image apply immediately."
  }
  ColumnLayout {
    id: daylight
    readonly property var scenes: editor.library.state.daylightScenes ?? []
    readonly property int selected: scenes.indexOf(editor.library.rules.daylight ?? "")
    Layout.fillWidth: true
    visible: editor.draft === "daylight"
    readonly property string request: {
      if (!visible || !editor.library.browsing) return ""
      const date = new Date()
      date.setHours(Math.floor(hour.value / 60), hour.value % 60, 0, 0)
      const weather = editor.library.state.dynamicWeather ? weatherPreview.icons[weatherPreview.currentIndex] : ""
      return JSON.stringify(editor.library.daylightCommand(date.getTime(), true, weather || editor.library.condition))
    }
    onRequestChanged: debounce.restart()
    Timer {
      id: debounce
      interval: 150
      onTriggered: {
        if (!daylight.request || sample.running) return
        sample.key = daylight.request
        sample.command = JSON.parse(sample.key)
        sample.running = true
      }
    }
    Process {
      id: sample
      property string key
      stdout: StdioCollector { id: output }
      onExited: (code, status) => {
        if (key !== daylight.request) { debounce.restart(); return }
        picture.source = ""
        if (!code && !status) picture.source = output.text.trim()
      }
    }
    SettingsChoice {
      Layout.fillWidth: true
      controller: editor.controller
      Accessible.name: "Daylight landscape"
      enabled: daylight.scenes.length > 0 && !editor.library.busy && !editor.library.applying
      model: ["Alpine lake", "Anse Source d’Argent", "Sossusvlei", "Iguazú Falls", "Zhangjiajie"]
      currentIndex: daylight.selected
      displayText: currentIndex < 0 ? "Custom photo" : currentText
      onActivated: index => editor.library.run("rule", JSON.stringify(["daylight", daylight.scenes[index]]))
    }
    SettingsToggle {
      Layout.fillWidth: true
      controller: editor.controller
      text: "Change landscape at midnight"
      enabled: !editor.library.busy && !editor.library.applying
      checked: !!editor.library.state.midnightRotation
      onClicked: editor.library.run("midnightRotation", editor.library.state.midnightRotation ? 0 : 1)
    }
    Detail {
      visible: !!editor.library.state.midnightRotation
      text: "Cycles through the built-in landscapes in order at local midnight. Custom photos are replaced at the next change."
    }
    Detail {
      text: daylight.selected < 0 && !!editor.library.rules.daylight
        ? "Adjusts the colors of " + decodeURIComponent(editor.library.rules.daylight.slice(7)) + " with local daylight."
        : "Sunlight, stars and moonlight follow the location in Displays."
    }
    SettingsToggle {
      Layout.fillWidth: true
      controller: editor.controller
      text: "Dynamic weather"
      checked: !!editor.library.state.dynamicWeather
      enabled: !editor.library.busy && !editor.library.applying
      onClicked: editor.library.run("dynamicWeather", editor.library.state.dynamicWeather ? 0 : 1)
    }
    Detail {
      visible: !!editor.library.state.dynamicWeather
      text: editor.library.condition
        ? "Using Clock & weather: " + editor.library.weatherService.city + " · " + editor.library.weatherService.description
        : "Current weather unavailable. Using daylight and moonlight only."
    }
    SettingsChoice {
      id: weatherPreview
      Layout.fillWidth: true
      visible: !!editor.library.state.dynamicWeather
      onVisibleChanged: if (!visible) currentIndex = 0
      controller: editor.controller
      Accessible.name: "Weather preview only"
      readonly property var icons: ["", "sun", "cloud-sun", "cloud", "cloud-fog", "cloud-rain", "cloud-snow"]
      model: ["Preview: current", "Preview: clear", "Preview: scattered clouds", "Preview: overcast",
        "Preview: fog", "Preview: rain", "Preview: snow"]
    }
    Image {
      id: picture
      Layout.fillWidth: true
      Layout.preferredHeight: 180
      fillMode: Image.PreserveAspectFit
      cache: false
      Accessible.name: "Daylight preview"
    }
    Detail {
      visible: !sample.running && (!picture.source.toString() || picture.status === Image.Error)
      text: "Preview unavailable. Check the image and location in Displays."
    }
    Detail {
      text: "Preview at " + String(Math.floor(hour.value / 60)).padStart(2, "0") + ":" + String(hour.value % 60).padStart(2, "0")
    }
    LevelSlider {
      id: hour
      Layout.fillWidth: true
      controller: editor.controller
      Accessible.name: "Daylight preview time in minutes after midnight"
      from: 0
      to: 1435
      stepSize: 5
      snapMode: LevelSlider.SnapAlways
      value: 720
    }
    SettingsButton {
      controller: editor.controller
      enabled: !editor.library.busy
      text: "Choose a photo…"
      onClicked: editor.choose("daylight")
    }
    Detail {
      visible: editor.library.mode === "daylight"
      text: "Changing the scene applies it immediately. The time slider only changes the preview."
    }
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
