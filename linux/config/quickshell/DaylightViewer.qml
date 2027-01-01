pragma ComponentBehavior: Bound

import QtQuick
import Quickshell.Io

Window {
  id: viewer
  required property var browser
  required property bool playbackActive
  readonly property bool busy: large.running
  readonly property bool canOpen: !busy && !playbackActive && !!browser.selectedFrame
  title: "Daylight preview"
  transientParent: browser.Window.window
  color: browser.controller.controlBackground
  property string request: ""
  property bool failed: false
  property string key: ""
  property var navigation: []
  function move(step) {
    const target = navigation[navigation.indexOf(key) + step]
    if (target !== undefined) inspect(target)
  }
  function inspect(source) {
    if (busy || playbackActive || !browser.loaded || (!visible && !browser.selectedFrame)) return
    const builtIn = browser.scenes.includes(source)
    if (source !== browser.scene && !builtIn) return
    // Keep the original browsing order while favorites change in fullscreen.
    if (!visible) {
      navigation = browser.shown.includes(source) ? browser.shown
        : builtIn ? browser.scenes : [...browser.scenes, source]
    }
    const data = JSON.parse(browser.loaded)
    key = source
    data.source = key
    const screen = browser.Screen
    if (screen.width && screen.height) {
      data.displays = [{ name: screen.name,
        width: Math.round(screen.width * screen.devicePixelRatio),
        height: Math.round(screen.height * screen.devicePixelRatio) }]
    }
    request = JSON.stringify(data)
    failed = false
    full.source = browser.image(key)
    showFullScreen()
    requestActivate()
    large.key = request
    large.command = browser.command("daylightInspect", request)
    large.running = true
  }
  onVisibleChanged: if (!visible) {
    request = ""
    full.source = ""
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
        viewer.browser.favorite(viewer.key)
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
    controller: viewer.browser.controller
    caption: viewer.browser.label(viewer.key) + (viewer.failed ? " · Full resolution unavailable" : "")
    showFavorite: viewer.browser.scenes.includes(viewer.key)
    liked: viewer.browser.library.isLandscapeFavorite(viewer.key)
    editable: viewer.browser.editable
    ready: (viewer.key === viewer.browser.scene || showFavorite) && full.status === Image.Ready
    canMove: !large.running && viewer.navigation.length > 1
    onNavigate: step => viewer.move(step)
    onFavorite: viewer.browser.favorite(viewer.key)
    onSelectImage: { viewer.hide(); viewer.browser.picked(viewer.key) }
    onClosePreview: viewer.hide()
  }
}
