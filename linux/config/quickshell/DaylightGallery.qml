pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import QtQuick.Dialogs
import QtQuick.Controls.Basic as Controls
import Quickshell.Io
import "DesignTokens.js" as Design

ColumnLayout {
  id: gallery
  required property var controller
  required property var library
  property var selection: null
  readonly property string scene: selection ?? library.scene
  readonly property string weather: weatherPreview.icons[weatherPreview.currentIndex] || library.condition
  readonly property int selectedIndex: items.indexOf(scene)
  readonly property string selectedName: names[selectedIndex] ?? "Custom photo"
  readonly property string selectedFrame: frames[selectedIndex] ?? ""
  readonly property string previewFrame: playback.frame || selectedFrame
  readonly property date previewTime: {
    const time = new Date(instant.getTime())
    if (playback.shown >= 0) time.setHours(playback.shown, 0, 0, 0)
    return time
  }
  onSelectionChanged: playback.stop()
  function favorite(key) {
    if (!editable || !scenes.includes(key)) return
    const liked = library.state.landscapeChoices?.[key] === "favorite"
    library.run("landscapeChoice", JSON.stringify([key, liked ? "include" : "favorite"]))
  }
  signal picked(string source)
  readonly property var scenes: library.state.daylightScenes ?? []
  readonly property var members: (library.state.landscapeCollections ?? []).find(
    g => g[0] === library.state.landscapeCollection)?.[1] ?? scenes
  readonly property var names: ["Alpine lake", "Anse Source d’Argent", "Sossusvlei", "Iguazú Falls", "Zhangjiajie",
    "Lofoten", "Mount Fuji", "Reynisfjara", "Bora Bora", "Dolomites", "Milford Sound",
    "Scottish Highlands", "Val d’Orcia, Tuscany", "Fitz Roy, Patagonia", "Algonquin, Canada",
    "Geirangerfjord", "Jökulsárlón", "Arashiyama", "Grand Canyon", "Custom photo"]
  readonly property var items: scenes.includes(scene) ? scenes : [...scenes, scene]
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
    const date = new Date(playback.playing ? JSON.parse(playback.original).time : controller.currentDate.getTime())
    if (manual >= 0) date.setHours(Math.floor(manual / 60), manual % 60)
    date.setSeconds(0, 0)
    return date
  }
  readonly property string request: active ? JSON.stringify({
    time: instant.getTime(),
    seasonDate: seasonal ? Qt.formatDate(season, "yyyy-MM-dd") : "",
    ambient: !!library.ambient,
    weather, preview: true, source: scenes.includes(scene) ? "" : scene
  }) : ""
  function command(action, request) {
    return ["timeout", "-k", "2", "15", library.studio, action, request]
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
      if (!gallery.request || samples.running || viewer.visible || playback.playing) return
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
        gallery.problem = "Landscape previews are unavailable."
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
  FileDialog {
    id: photo
    title: "Choose a dynamic photo"
    nameFilters: ["Images (*.png *.jpg *.jpeg *.webp *.bmp *.gif)"]
    onAccepted: gallery.picked(selectedFile.toString())
  }
  onVisibleChanged: if (!visible) photo.close()
  DaylightPlayback {
    id: playback
    objectName: "dayPlayback"
    visible: false
    browser: gallery
  }
  GridLayout {
    id: galleryHost
    Layout.fillWidth: true
    columns: width >= 540 ? 2 : 1
    columnSpacing: Design.spacing.row
    Image {
      id: simulation
      Layout.fillWidth: true
      Layout.minimumWidth: 0
      Layout.preferredWidth: 240
      Layout.maximumWidth: 320
      Layout.alignment: Qt.AlignHCenter
      Layout.preferredHeight: width * 9 / 16
      source: gallery.previewFrame
      cache: false
      fillMode: Image.PreserveAspectCrop
      clip: true
      WallpaperBar {
        width: parent.width
        controller: gallery.controller
        desktopWidth: 1440
        instant: gallery.previewTime
      }
    }
    ColumnLayout {
      Layout.fillWidth: true
      Layout.minimumWidth: 0
      Layout.preferredWidth: 330
      spacing: Design.spacing.small
      RowLayout {
        Layout.fillWidth: true
        Caption {
          text: Qt.formatTime(gallery.previewTime, "HH:mm")
          color: gallery.controller.controlPrimaryText
          font.bold: true
        }
        SettingsButton {
          objectName: "playDay"
          controller: gallery.controller
          text: playback.playing ? "Stop" : "Play day"
          enabled: playback.playing || (playback.allowed && !playback.busy && !large.running
            && !!gallery.selectedFrame && gallery.loaded === gallery.request)
          onClicked: {
            if (playback.playing) playback.stop()
            else playback.start()
          }
        }
        SettingsButton {
          controller: gallery.controller
          text: "Reset"
          onClicked: {
            playback.stop()
            gallery.manual = -1
            gallery.previewDay = -1
            weatherPreview.currentIndex = 0
          }
        }
      }
      Item {
        Layout.fillWidth: true
        implicitHeight: Design.typography.body + 2
        Repeater {
          model: ["00", "06", "12", "18", "24"]
          delegate: Text {
            required property int index
            required property string modelData
            text: modelData
            font.family: gallery.controller.fontFamily
            font.pixelSize: Design.typography.caption
            color: gallery.controller.controlSecondaryText
            x: (parent.width - width) * index / 4
          }
        }
      }
      LevelSlider {
        Layout.fillWidth: true
        controller: gallery.controller
        Accessible.name: "Gallery preview time"
        Accessible.description: Qt.formatTime(gallery.previewTime, "HH:mm")
        from: 0
        to: 1439
        stepSize: 1
        value: gallery.previewTime.getHours() * 60 + gallery.previewTime.getMinutes()
        onMoved: { const minute = Math.round(value); playback.stop(); gallery.manual = minute }
      }
      SettingsChoice {
        id: weatherPreview
        Layout.fillWidth: true
        onVisibleChanged: if (!visible) currentIndex = 0
        controller: gallery.controller
        Accessible.name: "Weather preview only"
        readonly property var icons: ["", "sun", "cloud-sun", "cloud", "cloud-fog", "cloud-rain", "cloud-snow"]
        model: ["Current weather settings", "Clear", "Scattered clouds", "Overcast", "Fog", "Rain", "Snow"]
      }
      RowLayout {
        Layout.fillWidth: true
        visible: gallery.seasonal
        Caption { text: Qt.formatDate(gallery.season, "d MMM"); Layout.maximumWidth: 72 }
        LevelSlider {
          Layout.fillWidth: true
          controller: gallery.controller
          Accessible.name: "Season preview date"
          Accessible.description: Qt.formatDate(gallery.season, "d MMMM")
          from: 0
          to: (Date.UTC(gallery.year + 1, 0, 1) - Date.UTC(gallery.year, 0, 1)) / 86400000 - 1
          stepSize: 1
          value: gallery.previewDay < 0 ? gallery.today : gallery.previewDay
          onMoved: gallery.previewDay = Math.round(value)
        }
      }
    }
  }
  Caption {
    text: gallery.problem || (gallery.selectedName + " · Preview only. Apply follows local time and your weather settings."
      + (gallery.library.reduceMotion ? " Play day is off while Reduce motion is on."
        : gallery.library.onBattery ? " Play day is off on battery." : ""))
  }
  Flow {
    Layout.fillWidth: true
    spacing: Design.spacing.small
    SettingsButton {
      controller: gallery.controller
      text: "Use a custom photo…"
      enabled: gallery.editable
      onClicked: photo.open()
    }
    SettingsButton {
      controller: gallery.controller
      text: "Fullscreen preview"
      enabled: !!gallery.selectedFrame && gallery.loaded === gallery.request && !large.running && !playback.busy && !playback.playing
      onClicked: viewer.inspect(gallery.selectedIndex)
    }
    SettingsChoice {
      controller: gallery.controller
      Accessible.name: "Thumbnail size"
      model: ["Small images", "Medium images", "Large images"]
      currentIndex: gallery.library.state.density ?? 1
      enabled: gallery.editable
      onActivated: index => gallery.library.run("density", index)
    }
  }
  GridLayout {
    id: grid
    Layout.fillWidth: true
    columns: Math.max(1, Math.floor((gallery.width + columnSpacing) / ([108, 130, 200][gallery.library.state.density ?? 1] + columnSpacing)))
    columnSpacing: Design.spacing.small
    rowSpacing: Design.spacing.row
    Repeater {
      id: tiles
      model: gallery.items.length
      delegate: ColumnLayout {
        id: tile
        onActiveFocusChanged: if (activeFocus && !open.activeFocus && focus) open.forceActiveFocus(Qt.TabFocusReason)
        required property int index
        readonly property string scene: gallery.items[index] ?? ""
        readonly property bool selected: scene === gallery.scene && (gallery.selection !== null || gallery.library.mode === "daylight")
        readonly property string label: gallery.names[index] ?? ""
        readonly property string url: gallery.frames[index] ?? ""
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        Layout.preferredWidth: 1
        WallpaperTile {
          id: open
          Layout.fillWidth: true
          Layout.preferredHeight: width * 0.62
          controller: gallery.controller
          objectName: "sceneTile" + tile.index
          path: tile.scene
          frame: tile.url
          cacheFrame: false
          applied: gallery.library.mode === "daylight" && tile.scene === gallery.library.scene
          showFavorite: gallery.scenes.includes(tile.scene)
          canFavorite: gallery.editable
          liked: gallery.library.state.landscapeChoices?.[tile.scene] === "favorite"
          onToggleFavorite: key => gallery.favorite(key)
          onOpenActions: sceneMenu.openFor(open)
          Accessible.name: tile.label
          Accessible.description: [applied ? "Saved wallpaper" : "", liked ? "Favorite" : ""].filter(Boolean).join(" · ")
          Accessible.selected: tile.selected
          enabled: gallery.editable && !!tile.url && gallery.loaded === gallery.request && !large.running
          Keys.onPressed: event => {
            if (event.key === Qt.Key_F && open.showFavorite) {
              gallery.favorite(tile.scene)
              event.accepted = true
              return
            }
            if (event.key === Qt.Key_Space) {
              viewer.inspect(tile.index)
              event.accepted = true
              return
            }
            const offset = ({[Qt.Key_Left]: -1, [Qt.Key_Right]: 1,
              [Qt.Key_Up]: -grid.columns, [Qt.Key_Down]: grid.columns})[event.key]
            if (offset) {
              tiles.itemAt(tile.index + offset)?.forceActiveFocus(Qt.TabFocusReason)
              event.accepted = true
            }
          }
          Keys.onReturnPressed: gallery.picked(tile.scene)
          Keys.onEnterPressed: gallery.picked(tile.scene)
          onClicked: gallery.picked(tile.scene)
        }
        Caption {
          text: (tile.selected ? "✓ " : "") + tile.label
          color: gallery.controller.controlPrimaryText
          font.bold: tile.selected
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
  Controls.Menu {
    id: sceneMenu
    property string key: ""
    readonly property int index: gallery.items.indexOf(key)
    function openFor(tile) {
      key = tile.path
      popup(tile, 0, tile.height)
    }
    Controls.MenuItem {
      text: "Select wallpaper"
      enabled: gallery.editable && sceneMenu.index >= 0
      onTriggered: gallery.picked(sceneMenu.key)
    }
    Controls.MenuItem {
      text: "Fullscreen preview    Space"
      enabled: sceneMenu.index >= 0 && !playback.playing && !playback.busy
      onTriggered: viewer.inspect(sceneMenu.index)
    }
    Controls.MenuItem {
      text: gallery.library.state.landscapeChoices?.[sceneMenu.key] === "favorite" ? "Remove favorite    F" : "Add favorite    F"
      enabled: gallery.editable && gallery.scenes.includes(sceneMenu.key)
      onTriggered: gallery.favorite(sceneMenu.key)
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
    property string key: ""
    readonly property int index: gallery.items.indexOf(key)
    function move(step) {
      const target = index + step
      if (target >= 0 && target < gallery.items.length && gallery.frames[target]) inspect(target)
    }
    function inspect(index) {
      if (playback.busy || playback.playing || large.running || !gallery.loaded || (!visible && gallery.loaded !== gallery.request)) return
      const data = JSON.parse(gallery.loaded)
      key = gallery.items[index]
      data.source = key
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
      anchors.bottomMargin: tools.height + 28
      focus: true
      Keys.onSpacePressed: viewer.hide()
      Keys.onLeftPressed: viewer.move(-1)
      Keys.onRightPressed: viewer.move(1)
      Keys.onPressed: event => {
        if (event.key === Qt.Key_F) {
          gallery.favorite(viewer.key)
          event.accepted = true
        }
      }
      fillMode: Image.PreserveAspectFit
      cache: false
      asynchronous: true
      TapHandler { onTapped: viewer.hide() }
    }
    WallpaperPreviewTools {
      id: tools
      controller: gallery.controller
      caption: (gallery.names[viewer.index] ?? "Custom photo") + (viewer.failed ? " · Full resolution unavailable" : "")
      showFavorite: gallery.scenes.includes(viewer.key)
      liked: gallery.library.state.landscapeChoices?.[viewer.key] === "favorite"
      editable: gallery.editable
      ready: viewer.index >= 0 && full.status === Image.Ready
      canMove: !large.running
      onNavigate: step => viewer.move(step)
      onFavorite: gallery.favorite(viewer.key)
      onSelectImage: { viewer.hide(); gallery.picked(viewer.key) }
      onClosePreview: viewer.hide()
    }
  }
}
