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
    readonly property var groups: editor.library.state.landscapeCollections ?? []
    readonly property string group: editor.library.state.landscapeCollection ?? ""
    readonly property var members: groups.find(g => g[0] === group)?.[1] ?? scenes
    readonly property int selected: scenes.indexOf(editor.library.rules.daylight ?? "")
    Layout.fillWidth: true
    visible: editor.draft === "daylight"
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
      text: "Midnight collection"
    }
    SettingsChoice {
      Layout.fillWidth: true
      visible: !!editor.library.state.midnightRotation
      controller: editor.controller
      Accessible.name: "Midnight collection"
      enabled: !editor.library.busy && !editor.library.applying
      model: ["All landscapes", ...daylight.groups.map(g => g[0])]
      currentIndex: daylight.groups.findIndex(g => g[0] === daylight.group) + 1
      onActivated: index => {
        editor.library.run("landscapeCollection", index ? daylight.groups[index - 1][0] : "")
        currentIndex = Qt.binding(() => daylight.groups.findIndex(g => g[0] === daylight.group) + 1)
      }
    }
    Detail {
      visible: !!editor.library.state.midnightRotation
      text: "Keep at least two landscapes in this collection after filtering. A custom photo is replaced at the next change."
    }
    SettingsToggle {
      Layout.fillWidth: true
      visible: !!editor.library.state.midnightRotation
      controller: editor.controller
      text: "Shuffle without consecutive repeats"
      enabled: !editor.library.busy && !editor.library.applying
      checked: !!editor.library.state.landscapeShuffle
      onClicked: editor.library.run("landscapeShuffle", editor.library.state.landscapeShuffle ? 0 : 1)
    }
    SettingsToggle {
      id: weatherShuffle
      Layout.fillWidth: true
      visible: !!editor.library.state.midnightRotation && !!editor.library.state.landscapeShuffle
      controller: editor.controller
      text: "Favor landscapes that match the weather"
      enabled: !editor.library.busy && !editor.library.applying
      checked: !!editor.library.state.landscapeWeather
      onClicked: editor.library.run("landscapeWeather", editor.library.state.landscapeWeather ? 0 : 1)
    }
    Detail {
      visible: weatherShuffle.visible && weatherShuffle.checked
      text: "Matching landscapes are three times as likely to appear. If Clock & weather has no recent reading, all eligible landscapes have equal chances."
    }
    SettingsToggle {
      Layout.fillWidth: true
      visible: !!editor.library.state.midnightRotation
      controller: editor.controller
      text: "Rotate favorites only"
      enabled: !editor.library.busy && !editor.library.applying &&
        (!!editor.library.state.landscapeFavoritesOnly || daylight.members.filter(id => editor.library.state.landscapeChoices?.[id] === "favorite").length >= 2)
      checked: !!editor.library.state.landscapeFavoritesOnly
      onClicked: editor.library.run("landscapeFavoritesOnly", editor.library.state.landscapeFavoritesOnly ? 0 : 1)
    }
    Detail {
      text: daylight.selected < 0 && !!editor.library.rules.daylight
        ? "Adjusts the colors of " + decodeURIComponent(editor.library.rules.daylight.slice(7)) + " with local daylight."
        : "Sunlight, stars and moonlight follow the location in Displays."
    }
    SettingsToggle {
      Layout.fillWidth: true
      controller: editor.controller
      text: "Ambient transitions"
      checked: !!editor.library.state.ambientTransitions
      enabled: !editor.library.busy && !editor.library.applying
      onClicked: editor.library.run("ambientTransitions", editor.library.state.ambientTransitions ? 0 : 1)
    }
    Detail {
      visible: !!editor.library.state.ambientTransitions
      text: editor.library.reduceMotion ? "Paused while Reduce motion is on."
        : editor.library.onBattery ? "Paused on battery."
        : daylight.selected < 0 ? "Ambient transitions apply to built-in landscapes only."
        : "Clouds, mist, reflections and auroras shift gently between still images. Each fade lasts six seconds."
    }
    SettingsToggle {
      Layout.fillWidth: true
      controller: editor.controller
      text: "Seasonal variation"
      checked: !!editor.library.state.seasonalVariation
      enabled: !editor.library.busy && !editor.library.applying
      onClicked: editor.library.run("seasonalVariation", editor.library.state.seasonalVariation ? 0 : 1)
    }
    Detail {
      text: "Built-in landscapes follow the seasons of their own region. Weather is controlled separately."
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
      onVisibleChanged: if (!visible) currentIndex = 0
      controller: editor.controller
      Accessible.name: "Weather preview only"
      readonly property var icons: ["", "sun", "cloud-sun", "cloud", "cloud-fog", "cloud-rain", "cloud-snow"]
      model: ["Preview: wallpaper settings", "Preview: clear", "Preview: scattered clouds", "Preview: overcast",
        "Preview: fog", "Preview: rain", "Preview: snow"]
    }
    DaylightGallery {
      Layout.fillWidth: true
      controller: editor.controller
      library: editor.library
      weather: weatherPreview.icons[weatherPreview.currentIndex] || editor.library.condition
    }
    SettingsButton {
      controller: editor.controller
      enabled: !editor.library.busy
      text: "Choose a photo…"
      onClicked: editor.choose("daylight")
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
