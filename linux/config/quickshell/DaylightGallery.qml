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
  required property var viewport
  property var selection: null
  readonly property string scene: selection ?? library.scene
  readonly property string weather: weatherPreview.icons[weatherPreview.currentIndex] || library.condition
  readonly property int selectedIndex: items.indexOf(scene)
  readonly property string selectedName: label(scene)
  readonly property string selectedFrame: loaded === request ? sample : ""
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
  property int mode: 0
  property string category: ""
  property real discoverOffset: -1
  function switchView(next, filter = "") {
    if (discovering) discoverOffset = viewport.contentY - viewport.originY
    category = filter
    mode = next
    search.clear()
    reposition.restart()
  }
  Timer {
    id: reposition
    interval: 16
    onTriggered: {
      const view = gallery.viewport
      if (!gallery.active || view.moving) return
      const top = filters.mapToItem(view.contentItem, 0, 0).y - 12
      const target = gallery.discovering && gallery.discoverOffset >= 0
        ? view.originY + gallery.discoverOffset : Math.min(top, view.contentY)
      view.contentY = Math.max(view.originY, Math.min(target, view.originY + view.contentHeight - view.height))
    }
  }
  property string sample: ""
  readonly property var categories: catalogue.entries?.categories ?? []
  readonly property string query: search.text.trim().toLowerCase()
  readonly property bool discovering: !!catalogue.entries && mode === 0 && !query
  readonly property int columns: Math.max(1, Math.floor((width + Design.spacing.small)
    / ([108, 130, 200][library.state.density ?? 1] + Design.spacing.small)))
  function label(key) {
    const row = catalogue.entries?.byKey[key]
    if (row) return row.name
    if (!scenes.includes(key)) return "Custom photo"
    const id = key ? key.slice(6) : "alpine-lake"
    return id.charAt(0).toUpperCase() + id.slice(1).replace(/-/g, " ")
  }
  function image(key) {
    return catalogue.images[key] ?? ""
  }
  readonly property var groups: {
    const data = catalogue.entries
    if (!data) return []
    if (discovering) return categories.map(c => ({id: c.id, name: c.name, keys: data.keys.filter(k => {
      const row = data.byKey[k]
      return row.featured && row.categories[0] === c.id
    })})).filter(g => g.keys.length)
    const keys = data.keys.filter(k => {
      const row = data.byKey[k]
      return (mode !== 1 || library.state.landscapeChoices?.[k] === "favorite")
        && (mode !== 2 || !category || row.categories.includes(category))
        && (row.name + " " + row.location).toLowerCase().includes(query)
    })
    return [{keys: keys.sort((a, b) => label(a).localeCompare(label(b)))}]
  }
  readonly property var shown: groups.reduce((list, group) => list.concat(group.keys), [])
  DaylightCatalogue {
    id: catalogue
    objectName: "daylightCatalogue"
    active: gallery.active
    studio: gallery.library.studio
    scenes: gallery.scenes
    requested: gallery.shown
    pixels: Math.ceil(gallery.width / (gallery.discovering ? Math.min(3, gallery.columns) : gallery.columns)
      * gallery.Screen.devicePixelRatio)
  }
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
    weather, preview: true, source: scene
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
      sample = ""
      loaded = ""
    }
  }
  Timer {
    id: debounce
    interval: 150
    onTriggered: {
      if (!gallery.request || samples.running || viewer.visible || playback.playing) return
      samples.key = gallery.request
      samples.command = gallery.command("daylight", samples.key)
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
      const url = output.text.trim()
      if (code || status || !url.startsWith("file:///")) {
        gallery.problem = "Landscape preview unavailable."
        return
      }
      gallery.sample = ""
      gallery.loaded = key
      gallery.sample = url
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
  onVisibleChanged: if (!visible) {
    photo.close()
    discoverOffset = -1
  }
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
  SettingsButton {
    visible: !!gallery.problem
    text: "Retry preview"
    controller: gallery.controller
    enabled: !samples.running
    onClicked: { gallery.problem = ""; debounce.restart() }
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
  Flow {
    id: filters
    Layout.fillWidth: true
    visible: !!catalogue.entries
    spacing: Design.spacing.small
    Repeater {
      model: ["Discover", "Favorites", "All scenes"]
      delegate: SettingsButton {
        required property int index
        required property string modelData
        controller: gallery.controller
        text: (primary ? "✓ " : "") + modelData
        primary: gallery.mode === index
        Accessible.role: Accessible.RadioButton
        Accessible.checked: primary
        onClicked: gallery.switchView(index)
      }
    }
    SettingsChoice {
      visible: gallery.mode === 2
      controller: gallery.controller
      Accessible.name: "Landscape category"
      model: ["All categories", ...gallery.categories.map(c => c.name)]
      currentIndex: gallery.categories.findIndex(c => c.id === gallery.category) + 1
      onActivated: index => gallery.category = gallery.categories[index - 1]?.id ?? ""
    }
    SettingsTextField {
      id: search
      objectName: "sceneSearch"
      width: Math.min(210, gallery.width)
      controller: gallery.controller
      placeholderText: "Search scenes or locations"
      Accessible.name: placeholderText
    }
  }
  RowLayout {
    Layout.fillWidth: true
    visible: !!notice.text
    Caption {
      id: notice
      text: catalogue.problem || (catalogue.busy ? "Loading landscapes…"
        : catalogue.entries && !gallery.shown.length ? gallery.mode === 1 && !gallery.query
          ? "Use the heart on a landscape to add a favorite." : "No matching landscapes." : "")
    }
    SettingsButton {
      controller: gallery.controller
      visible: !!catalogue.problem
      text: "Retry"
      onClicked: catalogue.retry()
    }
  }
  Repeater {
    model: gallery.groups
    delegate: ColumnLayout {
      id: section
      required property var modelData
      Layout.fillWidth: true
      RowLayout {
        visible: gallery.discovering
        Layout.fillWidth: true
        Caption {
          text: section.modelData.name ?? ""
          color: gallery.controller.controlPrimaryText
          font.bold: true
        }
        SettingsButton {
          controller: gallery.controller
          text: "See all"
          description: "See all " + (section.modelData.name ?? "")
          quiet: true
          onClicked: {
            gallery.switchView(2, section.modelData.id)
            search.forceActiveFocus(Qt.TabFocusReason)
          }
        }
      }
      GridLayout {
        id: grid
        Layout.fillWidth: true
        columns: gallery.discovering ? Math.min(3, gallery.columns) : gallery.columns
        columnSpacing: Design.spacing.small
        rowSpacing: Design.spacing.row
        Repeater {
          id: tiles
          model: section.modelData.keys.length
          delegate: ColumnLayout {
            id: tile
            onActiveFocusChanged: if (activeFocus && !open.activeFocus && focus) open.forceActiveFocus(Qt.TabFocusReason)
            required property int index
            readonly property string scene: section.modelData.keys[index] ?? ""
            readonly property bool selected: scene === gallery.scene && (gallery.selection !== null || gallery.library.mode === "daylight")
            readonly property string label: gallery.label(scene)
            readonly property string url: gallery.image(scene)
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            Layout.preferredWidth: Math.max(1, (gallery.width - (grid.columns - 1) * grid.columnSpacing) / grid.columns)
            Layout.maximumWidth: Layout.preferredWidth
            Layout.alignment: Qt.AlignTop
            WallpaperTile {
              id: open
              Layout.fillWidth: true
              Layout.preferredHeight: width * 0.62
              controller: gallery.controller
              objectName: "sceneTile" + gallery.items.indexOf(tile.scene)
              path: tile.scene
              frame: tile.url
              frameSize: Qt.size(catalogue.pixels, Math.ceil(catalogue.pixels * 9 / 16))
              failed: !!catalogue.problem && !tile.url
              applied: gallery.library.mode === "daylight" && tile.scene === gallery.library.scene
              showFavorite: gallery.scenes.includes(tile.scene)
              canFavorite: gallery.editable
              liked: gallery.library.state.landscapeChoices?.[tile.scene] === "favorite"
              onToggleFavorite: key => gallery.favorite(key)
              onOpenActions: sceneMenu.openFor(open)
              Accessible.name: tile.label
              Accessible.description: [applied ? "Saved wallpaper" : "", liked ? "Favorite" : ""].filter(Boolean).join(" · ")
              Accessible.selected: tile.selected
              enabled: gallery.editable && !large.running
              Keys.onPressed: event => {
                if (event.key === Qt.Key_F && open.showFavorite) {
                  gallery.favorite(tile.scene)
                  event.accepted = true
                  return
                }
                if (event.key === Qt.Key_Space) {
                  viewer.inspect(gallery.items.indexOf(tile.scene))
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
            RowLayout {
              Layout.fillWidth: true
              Caption {
                text: [catalogue.entries?.byKey[tile.scene]?.location,
                  gallery.library.state.landscapeChoices?.[tile.scene] === "exclude" ? "Excluded" : ""].filter(Boolean).join(" · ")
              }
              SettingsButton {
                controller: gallery.controller
                quiet: true
                text: "…"
                description: "Actions for " + tile.label
                onClicked: sceneMenu.openFor(open)
              }
            }
          }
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
    Controls.MenuItem {
      readonly property bool excluded: gallery.library.state.landscapeChoices?.[sceneMenu.key] === "exclude"
      visible: !!gallery.library.state.midnightRotation && gallery.members.includes(sceneMenu.key)
      height: visible ? implicitHeight : 0
      enabled: visible && gallery.editable
      text: excluded ? "Include in rotation" : "Exclude from rotation"
      onTriggered: gallery.library.run("landscapeChoice", JSON.stringify([sceneMenu.key, excluded ? "include" : "exclude"]))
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
      const keys = gallery.shown.includes(key) ? gallery.shown : gallery.items
      const target = keys[keys.indexOf(key) + step]
      if (target !== undefined) inspect(gallery.items.indexOf(target))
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
      full.source = gallery.image(key)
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
      caption: gallery.label(viewer.key) + (viewer.failed ? " · Full resolution unavailable" : "")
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
