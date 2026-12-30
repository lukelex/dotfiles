pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell.Io
import "DesignTokens.js" as Design

ColumnLayout {
  id: gallery
  required property var controller
  required property var library
  required property string weather
  readonly property var scenes: library.state.daylightScenes ?? []
  readonly property var members: (library.state.landscapeCollections ?? []).find(
    g => g[0] === library.state.landscapeCollection)?.[1] ?? scenes
  readonly property var names: ["Alpine lake", "Anse Source d’Argent", "Sossusvlei", "Iguazú Falls", "Zhangjiajie",
    "Lofoten", "Mount Fuji", "Reynisfjara", "Bora Bora", "Dolomites", "Milford Sound",
    "Scottish Highlands", "Val d’Orcia, Tuscany", "Fitz Roy, Patagonia", "Algonquin, Canada",
    "Geirangerfjord", "Jökulsárlón", "Arashiyama", "Grand Canyon", "Custom photo"]
  readonly property var items: scenes.includes(library.scene) ? scenes : [...scenes, library.scene]
  readonly property bool active: visible && library.browsing && scenes.length > 0
  readonly property bool editable: !library.busy && !library.applying
  property int manual: -1
  property int previewDay: -1
  readonly property bool seasonal: !!library.state.seasonalVariation
  onSeasonalChanged: previewDay = -1
  readonly property int year: instant.getFullYear()
  readonly property int today: (Date.UTC(year, instant.getMonth(), instant.getDate()) - Date.UTC(year, 0, 1)) / 86400000
  readonly property date season: new Date(year, 0, 1 + (previewDay < 0 ? today : previewDay), 12)
  property var frames: []
  property string loaded: ""
  property string problem: ""
  readonly property date instant: {
    const date = new Date(controller.currentDate.getTime())
    if (manual >= 0) date.setHours(Math.floor(manual / 60), manual % 60)
    date.setSeconds(0, 0)
    return date
  }
  readonly property string request: active ? JSON.stringify({
    time: instant.getTime(), latitude: library.latitude, longitude: library.longitude,
    seasonDate: seasonal ? Qt.formatDate(season, "yyyy-MM-dd") : "",
    ambient: !!library.ambient,
    weather, preview: true, source: scenes.includes(library.scene) ? "" : library.scene
  }) : ""
  function command(action, request) {
    return ["timeout", "-k", "2", "15", library.studio, action, request]
  }
  function select(id) {
    if (editable && scenes.includes(id))
      library.run("rule", JSON.stringify(["daylight", id]))
  }
  onRequestChanged: {
    problem = ""
    if (request) debounce.restart()
    else {
      debounce.stop()
      viewer.hide()
      manual = -1
      previewDay = -1
      frames = []
      loaded = ""
    }
  }
  Timer {
    id: debounce
    interval: 150
    onTriggered: {
      if (!gallery.request || samples.running || viewer.visible) return
      samples.key = gallery.request
      samples.command = gallery.command("daylightGallery", samples.key)
      samples.running = true
    }
  }
  Process {
    id: samples
    property string key
    stdout: StdioCollector { id: output }
    onExited: (code, status) => {
      if (!gallery.active) return
      if (key !== gallery.request) { debounce.restart(); return }
      let urls
      try { urls = JSON.parse(output.text) } catch (_) { urls = null }
      if (code || status || !Array.isArray(urls) || urls.length !== gallery.items.length
          || !urls.every(url => typeof url === "string" && (!url || url.startsWith("file:///")))) {
        gallery.problem = "Preview unavailable. Check the location in Displays."
        return
      }
      gallery.frames = []
      gallery.frames = urls
      gallery.loaded = key
    }
  }
  component Caption: Text {
    Layout.fillWidth: true
    Layout.minimumWidth: 0
    color: gallery.controller.controlSecondaryText
    font.family: gallery.controller.fontFamily
    font.pixelSize: Design.typography.body
    textFormat: Text.PlainText
    wrapMode: Text.Wrap
  }
  RowLayout {
    Layout.fillWidth: true
    Caption {
      text: (gallery.manual < 0 ? "Local time · " : "Preview · ") + Qt.formatTime(gallery.instant, "HH:mm")
    }
    SettingsButton {
      controller: gallery.controller
      text: "Now"
      enabled: gallery.manual >= 0
      onClicked: gallery.manual = -1
    }
  }
  LevelSlider {
    Layout.fillWidth: true
    controller: gallery.controller
    Accessible.name: "Gallery preview time"
    Accessible.description: Qt.formatTime(gallery.instant, "HH:mm")
    from: 0
    to: 1439
    stepSize: 1
    value: gallery.instant.getHours() * 60 + gallery.instant.getMinutes()
    onMoved: gallery.manual = Math.round(value)
  }
  RowLayout {
    Layout.fillWidth: true
    visible: gallery.seasonal
    Caption {
      text: (gallery.previewDay < 0 ? "Season today · " : "Season preview · ") + Qt.formatDate(gallery.season, "d MMMM")
    }
    SettingsButton {
      controller: gallery.controller
      text: "Today"
      enabled: gallery.previewDay >= 0
      onClicked: gallery.previewDay = -1
    }
  }
  LevelSlider {
    Layout.fillWidth: true
    visible: gallery.seasonal
    controller: gallery.controller
    Accessible.name: "Season preview date"
    Accessible.description: Qt.formatDate(gallery.season, "d MMMM")
    from: 0
    to: (Date.UTC(gallery.year + 1, 0, 1) - Date.UTC(gallery.year, 0, 1)) / 86400000 - 1
    stepSize: 1
    value: gallery.previewDay < 0 ? gallery.today : gallery.previewDay
    onMoved: gallery.previewDay = Math.round(value)
  }
  Caption {
    text: gallery.problem || "Open an image for fullscreen preview. Preview controls won’t change your desktop."
  }
  GridLayout {
    id: grid
    Layout.fillWidth: true
    columns: Math.max(1, Math.min(3, Math.floor((gallery.width + columnSpacing) / (185 + columnSpacing))))
    columnSpacing: Design.spacing.small
    rowSpacing: Design.spacing.row
    Repeater {
      model: gallery.items.length
      delegate: ColumnLayout {
        id: tile
        required property int index
        readonly property string scene: gallery.items[index] ?? ""
        readonly property bool selected: scene === gallery.library.scene
        readonly property string label: gallery.names[index] ?? ""
        readonly property string url: gallery.frames[index] ?? ""
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        Layout.preferredWidth: 1
        SettingsButton {
          id: open
          Layout.fillWidth: true
          Layout.preferredHeight: width * 9 / 16
          controller: gallery.controller
          description: "Preview " + tile.label + " fullscreen"
          enabled: !!tile.url && gallery.loaded === gallery.request && !large.running
          padding: 3
          primary: tile.selected
          opacity: 1
          contentItem: Image {
            source: tile.url
            cache: false
            fillMode: Image.PreserveAspectFit
          }
          onClicked: viewer.inspect(tile.index)
        }
        Caption {
          text: tile.label
          color: gallery.controller.controlPrimaryText
          font.bold: tile.selected
        }
        SettingsButton {
          Layout.fillWidth: true
          controller: gallery.controller
          text: tile.selected ? "Selected" : gallery.library.mode === "daylight" ? "Apply" : "Select"
          description: text + " · " + tile.label
          primary: tile.selected
          enabled: !tile.selected && gallery.editable && !!tile.url && gallery.loaded === gallery.request
          onClicked: gallery.select(tile.scene)
        }
        SettingsChoice {
          Layout.fillWidth: true
          visible: !!gallery.library.state.midnightRotation && gallery.members.includes(tile.scene)
          controller: gallery.controller
          Accessible.name: "Midnight rotation for " + tile.label
          enabled: gallery.editable
          readonly property var choices: ["include", "favorite", "exclude"]
          model: ["Included", "Favorite", "Excluded"]
          currentIndex: choices.indexOf(gallery.library.state.landscapeChoices?.[tile.scene] ?? "include")
          onActivated: index => gallery.library.run("landscapeChoice", JSON.stringify([tile.scene, choices[index]]))
        }
      }
    }
  }
  Process {
    id: large
    property string key
    stdout: StdioCollector { id: fullOutput }
    onExited: (code, status) => {
      if (!viewer.visible || key !== viewer.request) return
      const url = fullOutput.text.trim()
      if (!code && !status && url.startsWith("file:///")) full.source = url
      else viewer.failed = true
    }
  }
  Window {
    id: viewer
    title: "Daylight preview"
    transientParent: gallery.Window.window
    color: gallery.controller.controlBackground
    property string request: ""
    property bool failed: false
    function inspect(index) {
      const data = JSON.parse(gallery.loaded)
      data.source = gallery.items[index]
      if (gallery.Screen.width && gallery.Screen.height) {
        data.displays = [{ name: gallery.Screen.name,
          width: Math.round(gallery.Screen.width * gallery.Screen.devicePixelRatio),
          height: Math.round(gallery.Screen.height * gallery.Screen.devicePixelRatio) }]
      }
      request = JSON.stringify(data)
      failed = false
      full.source = gallery.frames[index]
      showFullScreen()
      requestActivate()
      large.key = request
      large.command = gallery.command("daylightInspect", request)
      large.running = true
    }
    onVisibleChanged: if (!visible) {
      request = ""
      full.source = ""
      if (gallery.request && gallery.loaded !== gallery.request) debounce.restart()
    }
    Shortcut { sequence: "Escape"; enabled: viewer.visible; onActivated: viewer.hide() }
    Image {
      id: full
      anchors.fill: parent
      fillMode: Image.PreserveAspectFit
      cache: false
      asynchronous: true
      TapHandler { onTapped: viewer.hide() }
    }
    SettingsButton {
      anchors.right: parent.right
      anchors.top: parent.top
      anchors.margins: 16
      controller: gallery.controller
      text: viewer.failed ? "Full resolution unavailable · Close" : "Close"
      onClicked: viewer.hide()
    }
  }
}
