pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls.Basic as Controls
import QtQuick.Window
import "DesignTokens.js" as Design

Column {
  id: gallery
  required property var controller
  required property url folderUrl
  required property string selected
  property var records: []
  property var thumbnails: ({})
  property bool loading: false
  property bool editing: false
  property var outputs: []
  property var excluded: []
  property var favorites: []
  property var albums: ({})
  property var sizes: ({})
  property int density: 1
  property string album: ""
  property bool showFilters: false
  signal membership(string name, string url)
  signal setDensity(int index)
  signal measure(var urls)
  signal dragging(bool active)
  required property var recent
  signal preview(string url)
  signal apply(string url, string output)
  signal favorite(string url)
  signal exclude(string url)
  signal copyPath(string path)
  signal demand(var urls)
  signal enlarged(bool open)
  signal reload()
  property string saved: ""
  property int filter: 0
  property int rows: 3
  readonly property var collection: records.map(row => row.url)
  readonly property var names: Object.keys(albums).sort()
  readonly property var images: album ? albums[album] ?? [] : [collection, favorites, recent, excluded][filter]
  readonly property bool filtering: orientation.currentIndex > 0 || resolution.currentIndex > 0
  readonly property bool measuring: filtering && images.some(url => !sizes[url])
  readonly property var requested: filtering ? images : []
  onRequestedChanged: measure(requested)
  onNamesChanged: if (album && !names.includes(album)) album = ""
  readonly property var dates: {
    const result = {}
    for (const row of records) result[row.url] = row.modified
    return result
  }
  readonly property var displayed: matches.slice(0, grid.columns * rows)
  onDisplayedChanged: demand(displayed)
  Component.onCompleted: demand(displayed)
  readonly property var matches: {
    const query = search.text.trim().toLowerCase()
    const result = images.filter(url => {
      if (query && !filename(url).toLowerCase().includes(query)) return false
      if (!filtering) return true
      const size = sizes[url]
      if (!size || !size[0] || !size[1]) return false
      const [w, h] = size
      const ratio = w / h
      const min = [[0, 0], [1920, 1080], [2560, 1440], [3840, 2160]][resolution.currentIndex]
      return Math.max(w, h) >= min[0] && Math.min(w, h) >= min[1]
        && [true, w > h, h > w, w === h, ratio >= 2][orientation.currentIndex]
    })
    if (order.currentIndex === 1) result.sort((a, b) => filename(a).localeCompare(filename(b)))
    if (order.currentIndex === 2) result.sort((a, b) => (dates[b] ?? 0) - (dates[a] ?? 0))
    if (order.currentIndex === 3) result.sort((a, b) => (dates[a] ?? Infinity) - (dates[b] ?? Infinity))
    return result
  }
  function filename(url) { return decodeURIComponent(url.split("/").pop()) }
  function inspect(url) {
    viewer.path = url
    viewer.showFullScreen()
    viewer.requestActivate()
  }
  onFilterChanged: rows = 3
  onAlbumChanged: rows = 3
  onFolderUrlChanged: { rows = 3; actions.close(); viewer.hide() }
  onVisibleChanged: if (!visible) viewer.hide()
  spacing: Design.spacing.small
  Flow {
    width: parent.width
    spacing: Design.spacing.small
    Repeater {
      model: ["All", "Favorites", "Recent", "Excluded"]
      delegate: SettingsButton {
        required property int index
        required property string modelData
        controller: gallery.controller
        visible: index !== 3 || gallery.excluded.length > 0 || gallery.filter === 3
        text: modelData + " (" + [gallery.collection, gallery.favorites, gallery.recent, gallery.excluded][index].length + ")"
        primary: !gallery.album && gallery.filter === index
        Accessible.selected: primary
        onClicked: { gallery.album = ""; gallery.filter = index }
      }
    }
    SettingsChoice {
      visible: gallery.names.length > 0
      controller: gallery.controller
      width: Math.min(implicitWidth, gallery.width)
      Accessible.name: "Browse custom collection"
      model: ["Collections…"].concat(gallery.names)
      currentIndex: gallery.names.indexOf(gallery.album) + 1
      onActivated: index => gallery.album = index ? gallery.names[index - 1] : ""
    }
  }
  SettingsTextField {
    id: search
    objectName: "wallpaperSearch"
    controller: gallery.controller
    width: parent.width
    placeholderText: "Search wallpapers by filename…"
    Accessible.name: "Search wallpapers by filename"
    onTextChanged: gallery.rows = 3
  }
  Flow {
    width: parent.width
    spacing: Design.spacing.small
    SettingsChoice {
      id: order
      objectName: "wallpaperOrder"
      controller: gallery.controller
      Accessible.name: "Sort wallpapers"
      model: ["Default order", "Filename", "Newest first", "Oldest first"]
    }
    SettingsChoice {
      controller: gallery.controller
      Accessible.name: "Thumbnail size"
      model: ["Small images", "Medium images", "Large images"]
      currentIndex: gallery.density
      enabled: !gallery.editing
      onActivated: index => gallery.setDensity(index)
    }
    SettingsButton {
      controller: gallery.controller
      text: gallery.showFilters ? "Hide filters" : gallery.filtering ? "Filters · On" : "Filters"
      iconName: "sliders"
      onClicked: gallery.showFilters = !gallery.showFilters
    }
    SettingsButton {
      controller: gallery.controller
      text: "Refresh"
      iconName: "refresh-cw"
      enabled: !gallery.loading
      onClicked: gallery.reload()
    }
  }
  Flow {
    visible: gallery.showFilters
    width: parent.width
    spacing: Design.spacing.small
    SettingsChoice {
      id: orientation
      objectName: "wallpaperOrientation"
      controller: gallery.controller
      Accessible.name: "Orientation"
      model: ["All orientations", "Landscape", "Portrait", "Square", "Ultrawide (2:1+)"]
    }
    SettingsChoice {
      id: resolution
      objectName: "wallpaperResolution"
      controller: gallery.controller
      Accessible.name: "Minimum resolution"
      model: ["Any resolution", "Full HD or larger", "QHD or larger", "4K or larger"]
    }
    SettingsButton {
      controller: gallery.controller
      visible: gallery.filtering
      text: "Clear filters"
      onClicked: { orientation.currentIndex = 0; resolution.currentIndex = 0 }
    }
  }
  Text {
    width: parent.width
    horizontalAlignment: Text.AlignHCenter
    wrapMode: Text.Wrap
    visible: !gallery.matches.length || gallery.measuring
    text: gallery.measuring ? "Reading image dimensions…"
      : search.text.trim() || gallery.filtering ? "No matching wallpapers."
      : gallery.album ? "Use an image’s actions menu to add it to this collection."
      : gallery.filter === 1 ? "Select an image and choose Add favorite."
      : gallery.filter === 2 ? "Recently applied images will appear here."
      : gallery.filter === 3 ? "No images excluded from shuffle."
      : !gallery.folderUrl.toString() ? "Choose a folder to browse and shuffle wallpapers."
      : gallery.loading ? "Loading images…" : "No readable images in this folder."
    font.family: gallery.controller.fontFamily
    font.pixelSize: Design.typography.body
    color: gallery.controller.controlSecondaryText
  }
  Grid {
    id: grid
    width: parent.width
    spacing: Design.spacing.small
    columns: Math.max(1, Math.floor((width + spacing) / ([108, 130, 200][gallery.density] + spacing)))
    Repeater {
      id: tiles
      model: gallery.displayed.length
      delegate: Thumbnail {
        required property int index
        path: gallery.displayed[index] ?? ""
        objectName: "wallpaperTile" + index
        Keys.onPressed: event => {
          if (event.key === Qt.Key_F && !gallery.editing) {
            gallery.favorite(gallery.displayed[index])
            event.accepted = true
            return
          }
          if (event.key === Qt.Key_Space) {
            gallery.inspect(gallery.displayed[index])
            event.accepted = true
            return
          }
          const offset = ({[Qt.Key_Left]: -1, [Qt.Key_Right]: 1,
            [Qt.Key_Up]: -grid.columns, [Qt.Key_Down]: grid.columns})[event.key]
          if (offset) {
            tiles.itemAt(index + offset)?.forceActiveFocus(Qt.TabFocusReason)
            event.accepted = true
          }
        }
      }
    }
  }
  SettingsButton {
    controller: gallery.controller
    visible: gallery.matches.length > tiles.count
    text: "Show more"
    onClicked: gallery.rows += 3
  }
  component Thumbnail: Controls.Button {
    id: thumb
    required property string path
    property string pressedUrl
    readonly property bool liked: gallery.favorites.includes(path)
    readonly property var cached: gallery.thumbnails[path]
    DragHandler {
      id: moveImage
      enabled: gallery.outputs.length > 1 && !gallery.editing
      target: null
      acceptedDevices: PointerDevice.Mouse | PointerDevice.Stylus
    }
    Drag.active: moveImage.active
    Drag.dragType: Drag.Automatic
    Drag.supportedActions: Qt.CopyAction
    Drag.mimeData: ({ "text/uri-list": thumb.pressedUrl })
    Drag.imageSource: thumb.cached?.url ?? ""
    Drag.onDragStarted: gallery.dragging(true)
    Drag.onDragFinished: gallery.dragging(false)
    width: Math.floor((grid.width + grid.spacing) / grid.columns) - grid.spacing
    height: Math.round(width * 0.62)
    padding: 4
    Accessible.name: gallery.filename(path)
    Accessible.description: [path === gallery.saved ? "Saved wallpaper" : "", liked ? "Favorite" : "",
      gallery.excluded.includes(path) ? "Excluded from shuffle" : "", cached?.size ?? ""].filter(Boolean).join(". ")
    Accessible.selected: path === gallery.selected
    onPressed: pressedUrl = path
    onClicked: if (pressedUrl === path) gallery.preview(path)
    onDoubleClicked: if (pressedUrl === path && !gallery.editing) gallery.apply(path, "")
    Keys.onMenuPressed: actions.openFor(thumb)
    Keys.onShortcutOverride: event => {
      if (event.key === Qt.Key_Space) event.accepted = true
    }
    TapHandler {
      acceptedButtons: Qt.RightButton
      onTapped: actions.openFor(thumb)
    }
    Keys.onReturnPressed: gallery.preview(path)
    Keys.onEnterPressed: gallery.preview(path)
    contentItem: Item {
      Image {
        id: previewImage
        anchors.fill: parent
        source: thumb.cached?.url ?? ""
        asynchronous: true
        sourceSize: Qt.size(256, 160)
        fillMode: Image.PreserveAspectCrop
        clip: true
      }
      Text {
        anchors.centerIn: parent
        width: parent.width
        visible: previewImage.status === Image.Error || (!!thumb.cached && !thumb.cached.url)
        text: "Preview unavailable"
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.Wrap
        font.family: gallery.controller.fontFamily
        font.pixelSize: Design.typography.caption
        color: gallery.controller.controlSecondaryText
      }
      Rectangle {
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: 4
        visible: thumb.path === gallery.saved
        width: 24
        height: 24
        radius: 12
        color: gallery.controller.controlSurface
        LucideIcon {
          anchors.centerIn: parent
          width: 16
          height: 16
          source: gallery.controller.icon("circle-check")
          color: gallery.controller.controlPrimaryText
        }
      }
      Controls.Button {
        id: heart
        objectName: "favorite-" + thumb.path
        anchors.left: parent.left
        anchors.top: parent.top
        anchors.margins: 4
        width: 30
        height: 30
        enabled: !gallery.editing
        Accessible.name: (thumb.liked ? "Remove favorite: " : "Favorite: ") + thumb.Accessible.name
        Accessible.checked: thumb.liked
        property string captured
        onPressed: captured = thumb.path
        onClicked: if (captured === thumb.path) gallery.favorite(captured)
        background: Rectangle {
          radius: Design.radius.control
          color: heart.hovered ? gallery.controller.controlHover : gallery.controller.controlSurface
          border.width: heart.activeFocus ? 2 : 0
          border.color: gallery.controller.controlActiveIcon
        }
        contentItem: Text {
          text: thumb.liked ? "♥" : "♡"
          font.pixelSize: 19
          color: thumb.liked ? gallery.controller.controlActiveIcon : gallery.controller.controlPrimaryText
          horizontalAlignment: Text.AlignHCenter
          verticalAlignment: Text.AlignVCenter
        }
      }
      SettingsButton {
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.margins: 4
        width: 30
        height: 30
        padding: 6
        iconName: "ellipsis"
        description: "Actions for " + thumb.Accessible.name
        controller: gallery.controller
        onClicked: actions.openFor(thumb)
      }
    }
    background: Rectangle {
      radius: Design.radius.control
      color: thumb.hovered ? gallery.controller.controlHover : "transparent"
      border.width: thumb.activeFocus || thumb.Accessible.selected ? 2 : 0
      border.color: gallery.controller.controlActiveIcon
    }
    SettingsHint {
      controller: gallery.controller
      requested: thumb.hovered || thumb.activeFocus
      text: [thumb.Accessible.name, thumb.cached?.size].filter(Boolean).join(" · ")
    }
  }
  Controls.Menu {
    id: actions
    property string path: ""
    function openFor(tile) {
      path = tile.path
      popup(tile, 0, tile.height)
    }
    Controls.MenuItem {
      text: "Set as wallpaper"
      enabled: !gallery.editing
      onTriggered: gallery.apply(actions.path, "")
    }
    Instantiator {
      model: gallery.outputs.length > 1 ? gallery.outputs : []
      delegate: Controls.MenuItem {
        required property string modelData
        text: "Set on " + modelData
        enabled: !gallery.editing
        onTriggered: gallery.apply(actions.path, modelData)
      }
      onObjectAdded: (index, item) => actions.insertItem(index + 1, item)
      onObjectRemoved: (index, item) => actions.removeItem(item)
    }
    Controls.MenuItem { text: "Fullscreen preview    Space"; onTriggered: gallery.inspect(actions.path) }
    Controls.MenuItem {
      text: gallery.favorites.includes(actions.path) ? "Remove favorite    F" : "Add favorite    F"
      enabled: !gallery.editing
      onTriggered: gallery.favorite(actions.path)
    }
    Controls.MenuItem {
      text: gallery.excluded.includes(actions.path) ? "Include in shuffle" : "Exclude from shuffle"
      enabled: !gallery.editing
      onTriggered: gallery.exclude(actions.path)
    }
    Controls.Menu {
      id: collectionMenu
      title: "Collections"
      enabled: gallery.names.length > 0 && !gallery.editing
      Instantiator {
        model: gallery.names
        delegate: Controls.MenuItem {
          required property string modelData
          text: (gallery.albums[modelData]?.includes(actions.path) ? "Remove from " : "Add to ") + modelData
          onTriggered: gallery.membership(modelData, actions.path)
        }
        onObjectAdded: (index, item) => collectionMenu.insertItem(index, item)
        onObjectRemoved: (index, item) => collectionMenu.removeItem(item)
      }
    }
    Controls.MenuSeparator {}
    Controls.MenuItem { text: "Open image"; onTriggered: Qt.openUrlExternally(actions.path) }
    Controls.MenuItem { text: "Open containing folder"; onTriggered: Qt.openUrlExternally(actions.path.slice(0, actions.path.lastIndexOf("/") + 1)) }
    Controls.MenuItem { text: "Copy file path"; onTriggered: gallery.copyPath(decodeURIComponent(actions.path.slice(7))) }
  }
  Window {
    id: viewer
    property string path: ""
    title: "Wallpaper preview"
    color: gallery.controller.controlBackground
    transientParent: gallery.Window.window
    onVisibleChanged: gallery.enlarged(visible)
    Shortcut { sequence: "Escape"; enabled: viewer.visible; onActivated: viewer.hide() }
    function move(step) {
      const index = gallery.matches.indexOf(path) + step
      if (gallery.matches[index]) path = gallery.matches[index]
    }
    Image {
      id: large
      anchors.fill: parent
      anchors.bottomMargin: tools.height + 28
      source: viewer.visible ? viewer.path : ""
      asynchronous: true
      autoTransform: true
      fillMode: Image.PreserveAspectFit
      focus: true
      Keys.onEscapePressed: viewer.hide()
      Keys.onSpacePressed: viewer.hide()
      Keys.onLeftPressed: viewer.move(-1)
      Keys.onRightPressed: viewer.move(1)
      Keys.onPressed: event => {
        if (event.key === Qt.Key_F && !gallery.editing) {
          gallery.favorite(viewer.path)
          event.accepted = true
        }
      }
    }
    Column {
      id: tools
      width: parent.width - 24
      anchors.horizontalCenter: parent.horizontalCenter
      anchors.bottom: parent.bottom
      anchors.bottomMargin: 12
      spacing: Design.spacing.small
      Text {
        width: parent.width
        horizontalAlignment: Text.AlignHCenter
        elide: Text.ElideMiddle
        textFormat: Text.PlainText
        text: gallery.filename(viewer.path) + (large.status === Image.Ready
          ? " · " + large.sourceSize.width + " × " + large.sourceSize.height
          : large.status === Image.Error ? " · Preview unavailable" : "")
        color: gallery.controller.controlPrimaryText
        font.family: gallery.controller.fontFamily
      }
      Flow {
        width: parent.width
        spacing: Design.spacing.small
        SettingsButton { controller: gallery.controller; text: "Previous"; onClicked: viewer.move(-1) }
        SettingsButton { controller: gallery.controller; text: "Next"; onClicked: viewer.move(1) }
        SettingsButton {
          controller: gallery.controller
          enabled: !gallery.editing
          text: gallery.favorites.includes(viewer.path) ? "Remove favorite" : "Add favorite"
          onClicked: gallery.favorite(viewer.path)
        }
        SettingsButton {
          controller: gallery.controller
          primary: true
          enabled: large.status === Image.Ready && !gallery.editing
          text: "Set as wallpaper"
          onClicked: { viewer.hide(); gallery.apply(viewer.path, "") }
        }
        SettingsButton { controller: gallery.controller; text: "Close"; onClicked: viewer.hide() }
      }
    }
  }
}
