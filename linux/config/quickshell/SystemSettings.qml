pragma ComponentBehavior: Bound

import Quickshell
import Quickshell.Io
import QtQuick
import QtQuick.Layouts
import QtQuick.Dialogs
import QtQuick.Controls.Basic as Controls
import "SettingsRegistry.js" as Registry
import "DesignTokens.js" as Design
import "SettingsInput.js" as Input

FloatingWindow {
  id: window

  required property var controller
  required property var service
  required property var connectivity
  required property var bluetooth
  readonly property var monitors: monitorLoader.page?.monitorService ?? null
  function prepareMonitors() {
    if (!visited.includes("monitors")) visited = visited.concat(["monitors"])
  }
  property string section: "system"
  // Keep visited stateful pages alive for drafts, device actions and display rollback.
  property var visited: []
  property var navigation: []
  property int position: 0
  readonly property var currentPage: section === "notifications" ? notificationLoader.item
    : section === "monitors" ? monitorLoader.item
    : ["system", "storage"].includes(section) ? informationLoader.item : preferencesLoader.item
  readonly property var viewport: currentPage?.viewport ?? null
  readonly property bool displayPage: section === "monitors" || section === "display"
  readonly property string sidebarSection: displayPage ? "monitors" : section
  property string connectivityAnchor: "networks"
  property bool connectivityAdvanced: false
  readonly property bool wifiDiscoveryActive: visible && section === "connectivity"
  KmonadService {
    id: keyboardManager
    backend: window.controller.preferences?.backend ?? null
    pageActive: window.visible && window.section === "input"
  }
  onSectionChanged: {
    searchReveal.waiting = false
    cardReveal.stop()
    edits.clearFeedback()
    restorePage.stop()
    if (visible && service?.reduceMotion === false) pageFade.restart()
    if (visible && navigation[position]?.section !== section) {
      navigation = navigation.slice(0, position + 1).concat([{ section }]).slice(-50)
      position = navigation.length - 1
    }
    if (!visited.includes(section)) visited = visited.concat([section])
    connectivityAnchor = "networks"
    connectivityAdvanced = false
  }
  readonly property var sections: Registry.pages(hasLockAppearance)
  readonly property bool hasLockAppearance: ["wayland", "x11"].includes(Quickshell.env("XDG_SESSION_TYPE"))
  function sidebarStatus(key) {
    switch (key) {
    case "firmware": return controller.firmware?.count ? String(controller.firmware.count) : ""
    case "power": return controller.batteryAvailable ? controller.batteryPercentage + "%" : ""
    case "connectivity": return connectivity?.wifiSsid || (connectivity?.wifiAvailable ? connectivity.wifiEnabled ? "Offline" : "Off" : "")
    case "bluetooth": return bluetooth?.bluetoothEnabled ? (bluetooth.connectedBluetoothDevices?.length ?? 0) + " connected"
      : bluetooth?.bluetoothAvailable ? "Off" : ""
    case "audio": return controller.audioService?.outputs.find(output => output.name === controller.audioService.defaultSink)?.description ?? ""
    case "notifications": return service?.doNotDisturb ? "Do Not Disturb" : ""
    default: return ""
    }
  }
  readonly property var supportedFields: controller.preferences.fields.filter(field =>
    !field.session || field.session === Quickshell.env("XDG_SESSION_TYPE")
    || Quickshell.env("XDG_SESSION_TYPE") === "x11" && field.key.startsWith("input.")
      && controller.preferences.x11Input.keys.includes(field.key.split(".")[1]))
  signal revealField(string key)
  signal revealRow(Item row)
  SettingsEdits {
    id: edits
    preferences: window.controller.preferences
    active: window.visible
  }
  // A newly selected page needs a layout pass before the row has scroll coordinates.
  Timer {
    id: searchReveal
    property string destination
    property string key
    property bool waiting: false
    readonly property bool reading: !!window.currentPage?.desktopPage?.busy
    onReadingChanged: if (waiting && !reading) {
      waiting = false
      if (window.visible && content.activeFocus && !settingsSearch.activeFocus) restart()
    }
    interval: 32
    onTriggered: {
      if (!window.visible || window.section !== destination) return
      if (reading && (key.startsWith("card:") || key.startsWith("role:"))) waiting = true
      else window.revealField(key)
    }
  }

  title: "Quickshell System Settings"
  visible: false
  readonly property var targetScreen: screen
  implicitWidth: Math.max(420, Math.min(960, (targetScreen?.width ?? 1024) - 64))
  implicitHeight: Math.max(480, Math.min(760, (targetScreen?.height ?? 856) - 96))
  property int zoomPercent: 100
  property bool compactSpacing: false
  readonly property real zoom: zoomPercent / 100
  minimumSize: Qt.size(Math.ceil(388 * zoom) + 32, Math.ceil(448 * zoom) + 32)
  function adjustZoom(delta) {
    const limit = Math.min(150, Math.floor((targetScreen.width - 96) / 388 * 10) * 10,
      Math.floor((targetScreen.height - 128) / 448 * 10) * 10)
    zoomPercent = delta ? Math.max(100, Math.min(limit, zoomPercent + delta)) : 100
  }
  Shortcut { sequences: ["Ctrl++", "Ctrl+="]; onActivated: window.adjustZoom(10) }
  Shortcut { sequence: "Ctrl+-"; onActivated: window.adjustZoom(-10) }
  Shortcut { sequence: "Ctrl+0"; onActivated: window.adjustZoom(0) }
  Shortcut { sequence: "Ctrl+/"; onActivated: shortcutHelp.open() }
  readonly property bool scrollablePage: !!viewport && viewport.contentHeight > viewport.height + 1
  function jumpToEdge(bottom) {
    const view = viewport
    if (!view || view.dragging) return
    restorePage.stop()
    searchReveal.stop()
    cardReveal.stop()
    view.cancelFlick()
    if (view instanceof ListView) {
      if (bottom) view.positionViewAtEnd()
      else view.positionViewAtBeginning()
    } else {
      view.contentY = view.originY + (bottom ? Math.max(0, view.contentHeight - view.height) : 0)
    }
  }
  Shortcut {
    sequence: "Alt+Home"
    enabled: window.visible && window.scrollablePage && !shortcutHelp.visible
    onActivated: window.jumpToEdge(false)
  }
  Shortcut {
    sequence: "Alt+End"
    enabled: window.visible && window.scrollablePage && !shortcutHelp.visible
    onActivated: window.jumpToEdge(true)
  }
  color: Qt.rgba(controller.controlBackground.r, controller.controlBackground.g, controller.controlBackground.b, 1)
  onVisibleChanged: {
    if (!visible) {
      shortcutHelp.close()
      soundFileDialog.close()
      wallpaperFileDialog.close()
      wallpaperFolderDialog.close()
      additionalWallpaperFolder.close()
      service?.stopSoundPreview()
    }
  }

  Binding {
    when: !!window.controller.audioService
    target: window.controller.audioService
    property: "mixerSettingsActive"
    value: (window.visible && window.section === "audio") || !!window.controller.audioOutputTarget?.pinned
  }
  Process {
    id: advancedAudioSettings
    command: ["pavucontrol"]
  }

  function open(targetScreen) {
    searchReveal.waiting = false
    searchReveal.stop()
    restorePage.stop()
    settingsSearch.clear()
    if (!visible) {
      navigation = [{ section }]
      position = 0
    }
    if (targetScreen)
      screen = targetScreen
    minimized = false
    visible = true
    content.Window.window?.requestActivate()
    content.forceActiveFocus()
  }

  function resolveRoute(name) {
    return Registry.destination(name, sections, supportedFields, controller.batteryAvailable, service?.applications ?? [])
  }
  function startSearch(query) {
    settingsSearch.local = false
    settingsSearch.forceActiveFocus(Qt.ShortcutFocusReason)
    settingsSearch.text = query
    settingsSearch.selectAll()
  }
  // Only inspect the active page during page search. Never index input values.
  function visibleCards(item) {
    if (!item || !item.visible) return []
    if (item instanceof SettingsSection) return [item]
    const cards = []
    for (const child of item.children)
      cards.push(...visibleCards(child))
    return cards
  }
  function revealCard(card) {
    if (!card?.visible) return
    const view = viewport
    if (card.enabled && card.collapsible && !card.expanded && card.expandOnSearch) card.toggled()
    cardReveal.targetCard = card
    cardReveal.view = view
    cardReveal.restart()
  }
  Timer {
    id: cardReveal
    property SettingsSection targetCard
    property Flickable view
    interval: 32
    onTriggered: {
      const card = targetCard
      if (!card?.visible || !view || view !== window.viewport || view.moving) return
      if (window.currentPage === preferencesLoader.item) window.revealRow(card)
      else {
        const y = card.mapToItem(view.contentItem, 0, 0).y
        view.contentY = Math.max(view.originY, Math.min(y - 12, view.originY + view.contentHeight - view.height))
        if (card.collapsible) card.heading.forceActiveFocus(Qt.ShortcutFocusReason)
        else card.forceActiveFocus(Qt.ShortcutFocusReason)
      }
    }
  }
  function showSetting(destination, key) {
    searchReveal.waiting = false
    content.forceActiveFocus()
    navigate(destination)
    if (destination === "connectivity" && key.startsWith("connectivity.") && key !== "connectivity.wifiSuggestions")
      connectivityAdvanced = true
    searchReveal.destination = destination
    searchReveal.key = key === "weather.city" && controller.preferences.value("weather.locationMode", "automatic") !== "fixed"
      ? "weather.locationMode" : key
    searchReveal.restart()
  }
  function remember() {
    if (viewport && navigation[position])
      navigation[position].offset = Math.max(0, viewport.contentY - viewport.originY)
  }
  function navigate(destination) {
    remember()
    section = destination
  }
  function go(offset) {
    if (!navigation[position + offset]) return
    remember()
    searchReveal.stop()
    settingsSearch.clear()
    content.forceActiveFocus()
    position += offset
    section = navigation[position].section
    restorePage.restart()
  }
  Timer {
    id: restorePage
    interval: 32
    onTriggered: {
      const view = window.viewport
      if (!window.visible || !view || view.moving || view.dragging) return
      const offset = window.navigation[window.position]?.offset ?? 0
      view.contentY = view.originY + Math.min(offset, Math.max(0, view.contentHeight - view.height))
    }
  }
  Shortcut {
    sequence: "Alt+Left"
    enabled: window.visible && window.position > 0
    onActivated: window.go(-1)
  }
  Shortcut {
    sequence: "Alt+Right"
    enabled: window.visible && window.position + 1 < window.navigation.length
    onActivated: window.go(1)
  }

  component Label: Text {
    color: window.controller.controlPrimaryText
    font.family: window.controller.fontFamily
    font.pixelSize: 12
    font.underline: activeFocus
    textFormat: Text.PlainText
    wrapMode: Text.Wrap
  }

  component Hint: SettingsHint {
    controller: window.controller
  }

  component Toggle: SettingsToggle {
    controller: window.controller
    reduceMotion: window.service?.reduceMotion ?? true
  }

  component SoundButton: SettingsButton {
    controller: window.controller
  }

  Controls.Popup {
    id: shortcutHelp
    parent: Controls.Overlay.overlay
    anchors.centerIn: Controls.Overlay.overlay
    implicitWidth: Math.min(380, content.width)
    scale: window.zoom
    padding: 16
    modal: true
    focus: true
    background: Rectangle {
      color: window.controller.controlSurface
      radius: Design.radius.card
      border.color: window.controller.controlSurfaceBorder
    }
    contentItem: ColumnLayout {
      spacing: 12
      Label { text: "Keyboard shortcuts"; font.bold: true; Accessible.role: Accessible.Heading }
      Label {
        Layout.fillWidth: true
        visible: window.section === "lockScreen"
        text: "On the lock screen, type your password, then Ctrl+R to restart or Ctrl+P to shut down. Enter confirms; Esc cancels."
      }
      Repeater {
        model: [["Find settings", "Ctrl+F"], ["Find on page", "Ctrl+Shift+F"], ["Back / forward", "Alt+← / →"],
          ["Page top / bottom", "Alt+Home / End"],
          ["Reset focused setting", "Ctrl+Shift+R"], ["Zoom in / out", "Ctrl++ / −"],
          ["Reset zoom", "Ctrl+0"], ["Show shortcuts", "Ctrl+/"], ["Close", "Esc"]]
        delegate: RowLayout {
          id: shortcutRow
          required property var modelData
          Layout.fillWidth: true
          Label { Layout.fillWidth: true; text: shortcutRow.modelData[0] }
          Label { text: shortcutRow.modelData[1]; font.bold: true }
        }
      }
      Toggle {
        Layout.fillWidth: true
        text: "Compact settings spacing"
        checked: window.compactSpacing
        onClicked: window.compactSpacing = !window.compactSpacing
      }
      RowLayout {
        SoundButton { text: "−"; description: "Zoom out"; onClicked: window.adjustZoom(-10) }
        SoundButton { text: window.zoomPercent + "%"; description: "Reset zoom"; onClicked: window.adjustZoom(0) }
        SoundButton { text: "+"; description: "Zoom in"; onClicked: window.adjustZoom(10) }
        Item { Layout.fillWidth: true }
        SoundButton { text: "Close"; onClicked: shortcutHelp.close() }
      }
    }
  }

  ColumnLayout {
    id: content
    FileDialog {
      id: wallpaperFileDialog
      title: "Choose wallpaper"
      fileMode: FileDialog.OpenFile
      nameFilters: ["Images (*.png *.jpg *.jpeg *.webp *.bmp *.gif)"]
      currentFolder: "file://" + Quickshell.env("HOME")
      onAccepted: wallpaperAction.preview = selectedFile.toString()
    }
    FolderDialog {
      id: wallpaperFolderDialog
      title: "Choose wallpaper folder"
      onAccepted: {
        const path = decodeURIComponent(selectedFolder.toString().replace(/^file:\/\//, ""))
        window.controller.preferences.setValue("wallpaper.folder", path.startsWith(Quickshell.env("HOME") + "/")
          ? "~" + path.slice(Quickshell.env("HOME").length) : path)
      }
    }
    FolderDialog {
      id: additionalWallpaperFolder
      title: "Add wallpaper folder"
      onAccepted: library.run("addFolder", selectedFolder.toString())
    }
    WallpaperLibrary {
      id: library
      weatherService: window.controller.weatherService
      folder: wallpaperAction.folder
      systemZone: window.controller.timezoneService?.currentZone ?? ""
      browsing: window.visible && window.section === "wallpaper"
      applying: wallpaperAction.busy
      browseOriginal: wallpaperAction.browseSource
      onBattery: window.controller.batteryState === "discharging"
      reduceMotion: window.service?.reduceMotion ?? true
      previewing: browsing && (wallpaperAction.editing || wallpaperAction.enlarged)
      onDaylightSaved: wallpaperAction.sceneDraft = null
      onBrowsingChanged: if (!browsing) wallpaperAction.cancel()
      outputs: wallpaperAction.screens.map(screen => screen.name)
      dark: window.controller.darkMode ?? true
      onSetDefault: (url, nativeFrames) => wallpaperAction.run("choose", url, "", true, nativeFrames)
      onRotate: (folderUrl, output) => wallpaperAction.run("random", folderUrl, output, true)
    }
    QtObject {
      id: wallpaperAction
      property bool browseSource: false
      onFolderChanged: { browseSource = false; cancel() }
      readonly property bool offline: library.offline
      property bool enlarged: false
      property bool dragging: false
      property string error: ""
      property string preview: ""
      // The first landscape has an empty ID. Only null means no draft.
      property var sceneDraft: null
      readonly property bool editing: !!preview || sceneDraft !== null
      readonly property bool replacesSchedule: !output && (library.mode !== "shuffle" || !!library.state.minutes)
      function cancel() {
        preview = ""
        sceneDraft = null
        error = ""
      }
      property string output: ""
      property int placement: 0
      readonly property var positions: ["fill", "fit", "center", "stretch"]
      readonly property var screens: Quickshell.screens.filter(screen => !!screen.name)
      readonly property var geometry: screens.map(screen => ({name: screen.name, x: screen.x,
        y: screen.y, width: screen.width, height: screen.height}))
      readonly property var bounds: {
        if (!geometry.length) return {x: 0, y: 0, width: 1, height: 1}
        const x = Math.min(...geometry.map(s => s.x))
        const y = Math.min(...geometry.map(s => s.y))
        return {x, y, width: Math.max(...geometry.map(s => s.x + s.width)) - x,
          height: Math.max(...geometry.map(s => s.y + s.height)) - y}
      }
      readonly property var display: output ? screens.find(screen => screen.name === output) : window.targetScreen
      readonly property var layout: library.state.layout ?? ({ position: "fill", outputs: {} })
      readonly property string savedKey: layout.outputs[output] ? output : ""
      readonly property string saved: library.resolve(library.state.sources?.[savedKey] ?? "")
      readonly property string image: preview || saved
      readonly property bool individual: Object.keys(layout.outputs).length > 0
      readonly property var fields: window.section === "wallpaper" ? window.supportedFields : []
      property bool changed: false
      function selectOutput(name) {
        output = name
        span = false
        placement = Math.max(0, positions.indexOf(layout.outputs[name] ?? layout.position))
        const savedFrame = library.state.frames?.[library.original(preview)]?.[name]
        framing = savedFrame?.mode ?? ""
        zoom = savedFrame?.zoom ?? 1
        panX = savedFrame?.x ?? 0.5
        panY = savedFrame?.y ?? 0.5
        if (framing) placement = framing === "crop" ? 0 : 1
      }
      property string framing: ""
      property bool span: false
      property real zoom: 1
      property real panX: 0.5
      property real panY: 0.5
      readonly property var canvas: span ? bounds : display
      readonly property real scale: span ? 1 : display?.devicePixelRatio ?? 1
      readonly property var frame: ({mode: framing, width: Math.round((canvas?.width ?? 0) * scale),
        height: Math.round((canvas?.height ?? 0) * scale),
        x: panX, y: panY, zoom})
      function resetCrop() { zoom = 1; panX = 0.5; panY = 0.5 }
      function acceptDrop(drop, name) {
        if (busy || drop.urls.length !== 1) return
        const url = drop.urls[0].toString()
        if (!/^file:\/\/\/.*\.(png|jpe?g|webp|bmp|gif)$/i.test(url)) {
          error = "Drop a local PNG, JPEG, WebP, BMP or GIF image."
          return
        }
        preview = url
        selectOutput(name)
        error = ""
        drop.accept(Qt.CopyAction)
      }
      onPreviewChanged: {
        if (preview) sceneDraft = null
        selectOutput(output)
        changed = false
      }
      onGeometryChanged: if (span) { selectOutput(""); error = "Displays changed. Review the layout before applying." }
      property string dimensions: ""
      property int previewId: 0
      readonly property BackendChannel metadata: BackendChannel {
        backend: window.controller.preferences?.backend ?? null
        module: "wallpaper-preview"
        active: window.visible && window.section === "wallpaper"
          && !!wallpaperAction.localPreview
        onStarted: wallpaperAction.inspectPreview()
        onReceived: result => {
          if (result.id === wallpaperAction.previewId && result.size)
            wallpaperAction.showSize(result.size[0], result.size[1])
        }
      }
      function showSize(width, height) {
        if (width > 0 && height > 0)
          dimensions = width + " × " + height + " px · " + (width / height).toFixed(2) + ":1"
      }
      property Process inspect: Process {
        id: imageInfo
        property string path: ""
        command: ["timeout", "4", "magick", "identify", "-ping", "-format", "%w %h", path + "[0]"]
        stdout: StdioCollector { id: sizeOutput }
        onExited: (code, status) => {
          if (path !== wallpaperAction.localPreview) {
            wallpaperAction.inspectPreview()
            return
          }
          const size = sizeOutput.text.trim().match(/^(\d+) (\d+)$/)
          if (!code && !status && size)
            wallpaperAction.showSize(Number(size[1]), Number(size[2]))
        }
      }
      readonly property string localPreview: preview.startsWith("file:///") ? decodeURIComponent(preview.slice(7)) : ""
      onLocalPreviewChanged: inspectPreview()
      function inspectPreview() {
        dimensions = ""
        if (metadata.enabled) {
          previewId++
          if (localPreview) metadata.request({ id: previewId, path: localPreview })
          return
        }
        if (!localPreview || inspect.running) return
        imageInfo.path = localPreview
        inspect.running = true
      }
      readonly property string folder: window.controller.preferences.value("wallpaper.folder", "")
      readonly property string absolute: folder.replace(/^~(?=\/|$)/, Quickshell.env("HOME"))
      readonly property string folderUrl: absolute.startsWith("/") ? "file://" + absolute.split("/").map(encodeURIComponent).join("/") : ""
      readonly property bool busy: process.running
      property string pending: ""
      property string pendingTarget: ""
      property string pendingFolder: ""
      property bool stopSchedule: false
      property bool automatic: false
      signal applied()
      property Process process: Process {
        stderr: StdioCollector { id: wallpaperErrors }
        onExited: (code, status) => wallpaperAction.finish(code || status, wallpaperErrors.text)
      }
      function finish(code, message) {
        if (automatic && code === 3) {
          library.retry(pendingTarget)
          return
        }
        if (code) {
          if (automatic && library.mode === "daylight") library.retry(pendingTarget)
          error = message.trim() || "Could not apply the wallpaper."
          return
        }
        if (!automatic) preview = ""
        changed = pending === "choose" || pending === "random"
        library.restartRotation(pendingTarget)
        if (stopSchedule && folder === pendingFolder && !library.busy) library.run("mode", "still")
        else {
          if (stopSchedule) error = "Photo applied. The schedule may still be active. Check Photo schedule."
          library.refresh()
        }
        applied()
      }
      function run(action, path = "", target = output, scheduled = false, nativeFrames = "") {
        if (busy) return
        error = ""
        pending = action
        pendingTarget = target
        pendingFolder = folder
        stopSchedule = !scheduled && action === "choose" && !target && replacesSchedule
        automatic = scheduled
        if (action === "random" && !path && offline) path = library.state.url
        if ((action === "choose" && !scheduled && !target && !window.targetScreen)
            || (["choose", "random"].includes(action) && target && !screens.some(screen => screen.name === target))) {
          error = "Display disconnected. Select a connected display."
          return
        }
        const args = [action].concat(path ? [path] : [])
        if (action === "choose" && scheduled) {
          args.push("--scheduled")
          if (library.mode === "daylight") {
            if (nativeFrames) args.push("--native-frames", nativeFrames)
            if (library.reduceMotion || library.onBattery) args.push("--no-transition")
            else if (library.ambient) args.push("--ambient")
          }
        }
        else if (action === "choose") {
          args.push("--position", positions[placement])
          if (framing) args.push("--frame", JSON.stringify(frame))
          if (span) args.push("--span", JSON.stringify(geometry))
        }
        if (action === "random") args.push("--collection", folder)
        if (scheduled && library.state.pauseFullscreen) args.push("--skip-fullscreen")
        if (action === "choose" || action === "random") {
          args.push("--remember")
          if (target) args.push("--output", target)
        }
        process.command = ["timeout", "-k", "2", "60", library.studio, ...args]
        process.running = true
      }
    }
    FileDialog {
      id: soundFileDialog
      title: "Choose notification sound"
      fileMode: FileDialog.OpenFile
      currentFolder: "file://" + Quickshell.env("HOME")
      nameFilters: ["Audio files (*.wav *.mp3 *.ogg *.flac *.aiff *.aif *.opus)", "All files (*)"]
      onAccepted: window.service.setNotificationSoundFile(selectedFile)
    }
    anchors.centerIn: parent
    scale: window.zoom
    width: Math.min(1280, (parent.width - 32) / scale)
    height: (parent.height - 32) / scale
    spacing: 12
    Keys.onEscapePressed: {
      if (window.section === "wallpaper" && wallpaperAction.editing) wallpaperAction.cancel()
      else window.visible = false
    }
    Keys.onPressed: event => settingsSearch.startTyping(event)

    RowLayout {
      Layout.fillWidth: true
      SoundButton {
        visible: content.width >= 580
        iconName: "chevron-left"
        description: "Back (Alt+Left)"
        enabled: window.position > 0
        onClicked: window.go(-1)
      }
      SoundButton {
        visible: content.width >= 580
        iconName: "chevron-right"
        description: "Forward (Alt+Right)"
        enabled: window.position + 1 < window.navigation.length
        onClicked: window.go(1)
      }
      Label {
        text: "System Settings"
        visible: content.width >= 460
        font.pixelSize: 16
        Layout.fillWidth: true
      }
      SettingsSearch {
        id: settingsSearch
        controller: window.controller
        sections: window.sections
        section: window.section
        applications: searching ? window.service?.applications ?? [] : []
        fields: window.supportedFields
        Layout.preferredWidth: Math.min(300, content.width * 0.44)
        Layout.fillWidth: content.width < 460
        localCards: local && searching ? window.visibleCards(window.viewport?.contentItem) : []
        onChosen: result => {
          if (result.card) window.revealCard(result.card)
          else window.showSetting(result.section, result.key)
        }
      }
      SoundButton {
        visible: window.scrollablePage
        iconName: "arrow-up"
        description: "Top of page (Alt+Home)"
        enabled: (window.viewport?.contentY ?? 0) > (window.viewport?.originY ?? 0) + 1
        onClicked: window.jumpToEdge(false)
      }
      SoundButton {
        text: "?"
        description: "Keyboard shortcuts and zoom (Ctrl+/)"
        onClicked: shortcutHelp.open()
      }
      Controls.Button {
        id: closeButton
        implicitWidth: 32
        implicitHeight: 32
        Accessible.name: "Close settings"
        onClicked: window.visible = false
        contentItem: LucideIcon {
          source: window.controller.icon("x")
          color: window.controller.controlPrimaryText
          implicitWidth: 16
          implicitHeight: 16
        }
        padding: 8
        background: Rectangle {
          radius: 10
          color: closeButton.hovered ? window.controller.controlHover : window.controller.controlSurface
          border.width: closeButton.activeFocus ? Design.stroke.focus : 0
          border.color: window.controller.controlActiveIcon
        }
      }
    }

    RowLayout {
      visible: window.monitors?.pending ?? false
      Layout.fillWidth: true
      Label {
        Layout.fillWidth: true
        text: "Keep this display layout? Reverting in " + (window.monitors?.secondsLeft ?? 0) + " seconds."
      }
      SoundButton {
        text: "Revert"
        enabled: window.monitors !== null && !window.monitors.busy
        onClicked: window.monitors.run("revert", window.monitors.snapshot.pending.token)
      }
      SoundButton {
        text: "Keep changes"
        primary: true
        enabled: window.monitors !== null && !window.monitors.busy
        onClicked: window.monitors.run("keep", window.monitors.snapshot.pending.token)
      }
    }
    RowLayout {
      Layout.fillWidth: true
      Layout.fillHeight: true
      spacing: 16

      Rectangle {
        id: sidebar
        readonly property bool compact: content.width < 660
        Layout.preferredWidth: compact ? 48 : Math.max(216, content.width * 0.22)
        Layout.fillHeight: true
        radius: 12
        color: window.controller.controlSurface

        function revealSelection(index = window.sections.findIndex(entry => entry.key === window.sidebarSection)) {
          if (!window.visible) return
          const entry = sectionEntries.itemAt(index)
          const flick = sidebarScroll.contentItem as Flickable
          if (!entry || !flick || flick.moving) return
          const top = entry.y
          const bottom = top + entry.height
          if (top < flick.contentY)
            flick.contentY = top
          else if (bottom > flick.contentY + flick.height)
            flick.contentY = bottom - flick.height
          flick.returnToBounds()
        }
        onCompactChanged: Qt.callLater(revealSelection)
        onHeightChanged: Qt.callLater(revealSelection)
        Connections {
          target: window
          function onSidebarSectionChanged() { Qt.callLater(sidebar.revealSelection) }
          function onVisibleChanged() { if (window.visible) Qt.callLater(sidebar.revealSelection) }
        }
        Controls.ScrollView {
          id: sidebarScroll
          anchors.fill: parent
          anchors.margins: 6
          contentWidth: availableWidth
          clip: true
          Binding {
            target: sidebarScroll.contentItem
            property: "boundsBehavior"
            value: Flickable.StopAtBounds
          }
        Column {
          width: sidebar.width - 12
          spacing: sidebar.compact ? 2 : 1
          Controls.Button {
            id: profileLink
            readonly property var user: window.controller.accounts?.current
            visible: !!user
            width: parent.width
            padding: sidebar.compact ? 2 : 8
            Accessible.name: "Manage users: " + profileName.text
            Controls.ToolTip.visible: hovered && (sidebar.compact || profileName.truncated)
            Controls.ToolTip.text: profileName.text
            onClicked: window.navigate("users")
            background: Rectangle {
              radius: 8
              color: profileLink.hovered ? window.controller.controlHover : "transparent"
              border.width: profileLink.visualFocus ? 2 : 0
              border.color: window.controller.controlActiveIcon
            }
            contentItem: RowLayout {
              spacing: 10
              AccountAvatar {
                controller: window.controller
                user: profileLink.user
                implicitWidth: 32
              }
              Text {
                id: profileName
                visible: !sidebar.compact
                Layout.fillWidth: true
                elide: Text.ElideRight
                textFormat: Text.PlainText
                text: profileLink.user?.fullName || profileLink.user?.name || ""
                color: window.controller.controlPrimaryText
                font.family: window.controller.fontFamily
                font.bold: true
              }
            }
          }
          Repeater {
            id: sectionEntries
            model: window.sections
            delegate: Column {
              id: sectionEntry
              required property var modelData
              required property int index
              readonly property bool startsGroup: index === 0 || window.sections[index - 1].group !== modelData.group
              width: sidebar.width - 12
              spacing: 2
              Label {
                visible: sectionEntry.startsGroup && !sidebar.compact
                width: parent.width
                topPadding: sectionEntry.index === 0 ? 2 : 5
                bottomPadding: 2
                leftPadding: 10
                rightPadding: 10
                text: sectionEntry.modelData.group
                font.pixelSize: 11
                font.bold: true
                color: window.controller.controlSecondaryText
              }
              Item {
                visible: sectionEntry.startsGroup && sectionEntry.index > 0 && sidebar.compact
                width: parent.width
                height: 13
                Rectangle {
                  anchors.centerIn: parent
                  width: parent.width - 12
                  height: 1
                  color: window.controller.controlSurfaceBorder
                }
              }
              Controls.Button {
              id: sectionButton
              readonly property string summary: window.sidebarStatus(modelData.key)
              readonly property var modelData: sectionEntry.modelData
              width: sidebar.width - 12
              height: Math.max(sidebar.compact ? 34 : 32, contentItem.implicitHeight + 10)
              padding: 10
              verticalPadding: 6
              text: modelData.label
              Accessible.role: Accessible.PageTab
              Accessible.name: text
              Accessible.description: summary
              Accessible.selected: window.sidebarSection === modelData.key
              onClicked: window.navigate(modelData.key)
              onActiveFocusChanged: if (activeFocus) sidebar.revealSelection(sectionEntry.index)
              Keys.onUpPressed: if (sectionEntry.index > 0) nextItemInFocusChain(false).forceActiveFocus(Qt.BacktabFocusReason)
              Keys.onDownPressed: if (sectionEntry.index + 1 < sectionEntries.count) nextItemInFocusChain(true).forceActiveFocus(Qt.TabFocusReason)
              Hint {
                requested: (sidebar.compact || sectionLabel.truncated) && (sectionButton.hovered || sectionButton.activeFocus)
                text: [sectionButton.text, sectionButton.summary].filter(Boolean).join(" · ")
              }
              background: Rectangle {
                radius: 8
                color: Design.actionFill(window.controller, window.sidebarSection === sectionButton.modelData.key,
                  sectionButton.hovered, sectionButton.down, "transparent")
                Behavior on color {
                  enabled: window.service?.reduceMotion === false
                  ColorAnimation { duration: 100 }
                }
                border.width: sectionButton.visualFocus ? Design.stroke.focus : 0
                border.color: window.controller.controlActiveIcon
                Rectangle {
                  visible: sectionButton.Accessible.selected
                  anchors.left: parent.left
                  anchors.leftMargin: 3
                  anchors.verticalCenter: parent.verticalCenter
                  width: 3
                  height: 18
                  radius: 1.5
                  color: window.controller.controlActiveIcon
                }
              }
              contentItem: RowLayout {
                spacing: 8
                LucideIcon {
                  Layout.preferredWidth: 16
                  Layout.preferredHeight: 16
                  source: window.controller.icon(sectionButton.modelData.icon)
                  color: window.sidebarSection === sectionButton.modelData.key ? window.controller.controlActiveIcon : window.controller.controlSecondaryText
                }
                Label {
                  id: sectionLabel
                  visible: !sidebar.compact
                  Layout.fillWidth: true
                  elide: Text.ElideRight
                  text: sectionButton.text
                  font.pixelSize: Design.settings.label
                  font.bold: window.sidebarSection === sectionButton.modelData.key
                }
                Controls.Label {
                  visible: !sidebar.compact && sectionButton.modelData.key === "firmware" && !!text
                  text: sectionButton.summary
                  font.family: sectionLabel.font.family
                  padding: 2
                  leftPadding: 6
                  rightPadding: 6
                  font.pixelSize: 11
                  font.bold: true
                  color: window.controller.controlPrimaryText
                  background: Rectangle {
                    radius: height / 2
                    color: window.controller.controlSurfaceBorder
                  }
                }
              }
              }
            }
          }
        }
        }
      }

      ColumnLayout {
        id: pageContent
        Layout.fillWidth: true
        Layout.fillHeight: true
        spacing: 12
        NumberAnimation {
          id: pageFade
          target: pageContent
          property: "opacity"
          from: 0.84
          to: 1
          duration: 110
          easing.type: Easing.OutQuad
        }
        Label {
          visible: window.displayPage
          Layout.fillWidth: true
          text: "Displays"
          font.pixelSize: Design.settings.title
          font.bold: true
        }
        RowLayout {
          visible: window.displayPage
          Layout.fillWidth: true
          spacing: 8
          Repeater {
            model: [
              { key: "monitors", label: "Layout & resolution" },
              { key: "display", label: "Brightness & color" }
            ]
            delegate: SoundButton {
              id: displayTab
              required property var modelData
              Layout.fillWidth: true
              Layout.preferredWidth: 1
              text: modelData.label
              implicitHeight: Math.max(36, contentItem.implicitHeight + 16)
              Accessible.role: Accessible.PageTab
              Accessible.selected: window.section === modelData.key
              onClicked: window.navigate(modelData.key)
              contentItem: Label {
                text: displayTab.text
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
              }
              background: Rectangle {
                radius: 8
                color: Design.actionFill(window.controller, window.section === displayTab.modelData.key, displayTab.hovered, displayTab.down)
                border.width: displayTab.activeFocus ? 2 : 1
                border.color: displayTab.activeFocus ? window.controller.controlActiveIcon : window.controller.controlSurfaceBorder
                Rectangle {
                  visible: displayTab.Accessible.selected
                  anchors.horizontalCenter: parent.horizontalCenter
                  anchors.bottom: parent.bottom
                  anchors.bottomMargin: 2
                  width: 24
                  height: 2
                  color: window.controller.controlActiveIcon
                }
              }
            }
          }
        }
      Loader {
        id: notificationLoader
        active: window.visible && window.section === "notifications" && !!window.service
        sourceComponent: NotificationSettings {
          settingsWindow: window
          onChooseSound: soundFileDialog.open()
        }
        visible: window.section === "notifications"
        Layout.fillWidth: true
        Layout.fillHeight: true
      }
      Label {
        visible: window.section === "notifications" && !window.service
        text: "Notifications unavailable"
      }
      Loader {
        id: preferencesLoader
        readonly property bool selected: !["system", "storage", "notifications", "monitors"].includes(window.section)
        visible: selected
        active: selected || window.visited.includes("bluetooth")
        sourceComponent: Component { PreferencesPage {} }
        Layout.fillWidth: true
        Layout.fillHeight: true
      }
      OptionalModule {
        id: monitorLoader
        readonly property var page: item
        // Compile off the opening path without starting discovery before a visit.
        readonly property Component compiled: Qt.createComponent(module, Component.Asynchronous)
        active: window.visited.includes("monitors")
        module: "MonitorSettings.qml"
        initialProperties: () => ({ settingsWindow: window })
        visible: window.section === "monitors" && status === Loader.Ready
        Layout.fillWidth: true
        Layout.fillHeight: true
      }
      OptionalModule {
        id: informationLoader
        module: "SystemInformation.qml"
        active: (window.visible && window.section === "system") || window.visited.includes("storage")
        visible: ["system", "storage"].includes(window.section) && status === Loader.Ready
        Layout.fillWidth: true
        Layout.fillHeight: true
        initialProperties: () => ({
          controller: window.controller,
          openStorage: () => window.navigate("storage"),
          storage: Qt.binding(() => window.section === "storage"),
          active: Qt.binding(() => window.visible && ["system", "storage"].includes(window.section))
        })
      }
      }
    }
  }

  component PreferencesPage: ColumnLayout {
    id: preferencesPage
    readonly property var desktopPage: desktopLoader.item
    readonly property alias viewport: preferenceScroll.flickable
    spacing: window.compactSpacing ? 6 : 12
    RowLayout {
      Layout.fillWidth: true
      visible: !window.displayPage
      Label {
        text: window.sections.find(entry => entry.key === window.section)?.label || "Lock screen"
        font.pixelSize: Design.settings.title
        font.bold: true
        Accessible.role: Accessible.Heading
      }
      Label {
        Layout.fillWidth: true
        Layout.preferredWidth: 1
        maximumLineCount: 1
        elide: Text.ElideRight
        color: window.controller.controlSecondaryText
        text: {
          const top = preferencesPage.viewport?.contentY ?? 0
          if (top <= 0) return ""
          for (let i = 0; i < fieldGroups.count; i++) {
            const card = fieldGroups.itemAt(i) as SettingsSection
            if (card && top > card.y + 30 && top < card.y + card.height) return "› " + card.title
          }
          return ""
        }
      }
      SoundButton {
        visible: !!preferencesPage.desktopPage?.helper && !!preferencesPage.desktopPage?.showStatusRow
        enabled: !preferencesPage.desktopPage?.busy
        implicitWidth: Design.panel.headerHeight
        implicitHeight: Design.panel.headerHeight
        iconName: "refresh-cw"
        description: window.section === "updates" ? "Reload saved update results" : "Refresh " + (window.sections.find(entry => entry.key === window.section)?.label ?? "")
        onClicked: preferencesPage.desktopPage.run()
      }
      SoundButton {
        visible: window.section === "wallpaper"
        enabled: !wallpaperAction.busy && !library.busy
        objectName: "browsePhotos"
        text: "Photos"
        primary: !collectionSection.dynamicPage
        Accessible.selected: primary
        onClicked: collectionSection.browse(false)
      }
      SoundButton {
        visible: window.section === "wallpaper"
        enabled: !wallpaperAction.busy && !library.busy
        objectName: "browseDynamic"
        text: "Dynamic"
        primary: collectionSection.dynamicPage
        Accessible.selected: primary
        onClicked: collectionSection.browse(true)
      }
    }
    SettingsScrollView {
      id: preferenceScroll
      Layout.fillWidth: true
      Layout.fillHeight: true
      Rectangle {
        parent: preferenceScroll
        z: 3
        visible: wallpaperAction.dragging && window.section === "wallpaper"
        width: preferenceScroll.availableWidth
        height: dropTargets.implicitHeight + 24
        radius: Design.radius.card
        color: window.controller.controlSurface
        border.color: window.controller.controlSurfaceBorder
        WallpaperDisplays {
          id: dropTargets
          anchors.fill: parent
          anchors.margins: 12
          controller: window.controller
          collectionService: library
          action: wallpaperAction
        }
      }
      Rectangle {
        id: matchOutline
        parent: preferenceScroll
        property Item targetRow
        function followRow() {
          if (!targetRow?.visible || !window.visible) {
            matchTimeout.stop()
            return
          }
          const point = targetRow.mapToItem(preferenceScroll, 0, 0)
          x = Math.max(0, point.x - 4)
          y = point.y - 4
          width = Math.min(preferenceScroll.availableWidth - x, targetRow.width + 8)
          height = targetRow.height + 8
        }
        z: 2
        color: "transparent"
        border.width: Design.stroke.focus
        border.color: window.controller.controlActiveIcon
        radius: Design.radius.control
        visible: matchTimeout.running
        Connections {
          target: matchTimeout.running ? preferenceScroll.Window.window : null
          function onAfterAnimating() { matchOutline.followRow() }
        }
        Timer {
          id: matchTimeout
          interval: 1400
          onRunningChanged: if (!running) matchOutline.targetRow = null
        }
      }
      Connections {
        target: window
        function onSectionChanged() { matchTimeout.stop(); preferenceScroll.resetPosition() }
        function onRevealField(key) {
          if (!key) preferenceScroll.resetPosition()
          if (window.section === "wallpaper" && key === "wallpaper.folder") foldersCard.expanded = true
          if (window.section === "wallpaper" && key === "wallpaper.startupMode") startupCard.expanded = true
          if (key.startsWith("card:"))
            window.revealCard(window.visibleCards(window.viewport?.contentItem).find(card => card.searchKey === key.slice(5)))
          if (window.section === "bluetooth" && key.startsWith("device:")) {
            const row = bluetoothSettingsLoader.instance?.deviceRow(key.slice(7))
            if (row) window.revealRow(row)
          }
          if (key === "connectivity.wifiSuggestions") window.revealRow(connectivityPreferences)
          if (key === "wifiSetup" && wifiSettingsLoader.instance?.setupActions)
            window.revealRow(wifiSettingsLoader.instance.setupActions)
        }
        function onRevealRow(row) {
          const view = preferenceScroll.flickable
          if (!view || !row.visible || view.moving) return
          const top = row.mapToItem(view.contentItem, 0, 0).y
          view.contentY = Math.max(view.originY, Math.min(top - 12, view.originY + view.contentHeight - view.height))
          const editor = preferencesPage.firstEditor(row instanceof SettingsSection ? row.body : row)
          if (editor) editor.forceActiveFocus(Qt.ShortcutFocusReason)
          else if (row instanceof SettingsSection && row.collapsible) row.heading.forceActiveFocus(Qt.ShortcutFocusReason)
          matchTimeout.restart()
          matchOutline.targetRow = row
          matchOutline.followRow()
        }
        function onVisibleChanged() {
          if (!window.visible) return
          preferenceScroll.resetPosition()
          Qt.callLater(() => {
            if (!window.visible || window.section !== "connectivity" || window.connectivityAnchor !== "preferences") return
            const flick = preferenceScroll.flickable
            if (flick && !flick.moving) {
              flick.contentY = Math.min(connectivityPreferences.y,
                Math.max(flick.originY, flick.contentHeight - flick.height + flick.originY))
            }
          })
        }
      }
      ColumnLayout {
        width: preferenceScroll.availableWidth
        spacing: window.compactSpacing ? 8 : 16
        Loader {
          id: desktopLoader
          Layout.fillWidth: true
          readonly property string page: window.sections.find(entry => entry.key === window.section)?.page ?? ""
          active: window.visible && !!page
          visible: active
          onPageChanged: if (page) setSource(page + ".qml", { settingsWindow: window })
          onLoaded: if (item instanceof DesktopPage) item.headerRefresh = true
        }
        Loader {
          Layout.fillWidth: true
          active: window.visible && window.section === "modified"
          visible: active
          sourceComponent: SettingsProfiles {
            controller: window.controller
            fields: window.supportedFields
            history: edits
          }
        }
        Loader {
          Layout.fillWidth: true
          active: window.visible && window.section === "diagnostics"
          visible: active
          sourceComponent: SettingsDiagnostics { settingsWindow: window }
        }
        Loader {
          Layout.fillWidth: true
          active: window.visible && window.section === "modified"
          visible: active
          sourceComponent: ModifiedSettings {
            controller: window.controller
            sections: window.sections
            fields: window.supportedFields
            onOpenSetting: (section, key) => window.showSetting(section, key)
            onResetSection: (label, previous, changes) => edits.saveEdit(label + " reset", previous, changes)
          }
        }
        SettingsSubsection {
          id: preferenceStatus
          readonly property var preferences: window.controller.preferences
          readonly property bool failed: preferences.error !== "" && (window.section === "modified"
            || preferences.errorKeys.length === 0 || preferences.errorKeys.includes(window.section))
          Layout.fillWidth: true
          visible: failed
          title: "Preferences"
          iconName: "settings"
          Label {
            Layout.fillWidth: true
            text: preferenceStatus.preferences.error
            color: window.controller.controlWarningText
          }
          SoundButton {
            text: "Retry applying settings"
            visible: preferenceStatus.preferences.retryCommand.length > 0
              && (window.section === "modified" || preferenceStatus.preferences.errorKeys.includes(window.section))
            enabled: !preferenceStatus.preferences.busy
            onClicked: preferenceStatus.preferences.retryApply()
          }
        }
        Loader {
          Layout.fillWidth: true
          active: window.visible && window.section === "lockScreen" && window.hasLockAppearance
          visible: active
          sourceComponent: LockSettingsPreview {
            controller: window.controller
            daylightLibrary: library
            wallpaper: "file://" + Quickshell.env("HOME") + "/wallpaper.png"
          }
        }
        SettingsSubsection {
          Layout.fillWidth: true
          visible: window.section === "power" && window.controller.batteryAvailable
          title: "Battery"
          iconName: "battery"
          headerIcon: BatteryIcon {
            controller: window.controller
            percentage: controller.batteryPercentage
            charging: controller.batteryState === "charging" || controller.batteryState === "pending-charge"
            color: low ? controller.controlWarningText : controller.controlActiveIcon
          }
          RowLayout {
            Label {
              text: window.controller.batteryPercentage + "%"
              color: batterySection.low ? window.controller.controlWarningText : window.controller.controlPrimaryText
              font.pixelSize: Design.settings.title
              font.bold: true
            }
            Label {
              Layout.fillWidth: true
              text: ({
                charging: "Charging", discharging: "Discharging", "fully-charged": "Fully charged",
                "pending-charge": "Charging paused", "pending-discharge": "Power connected"
              })[window.controller.batteryState] || "Status unavailable"
              color: window.controller.controlSecondaryText
            }
            Label {
              visible: !!window.controller.batteryTime && ["charging", "discharging"].includes(window.controller.batteryState)
              text: "≈ " + window.controller.batteryTime + (window.controller.batteryState === "charging" ? " to full" : " left")
            }
          }
          Rectangle {
            Layout.fillWidth: true
            implicitHeight: 6
            radius: 3
            color: window.controller.controlSliderTrack
            Rectangle {
              width: parent.width * Math.max(0, Math.min(1, window.controller.batteryPercentage / 100))
              height: parent.height
              radius: 3
              color: batterySection.low ? window.controller.controlWarningText : window.controller.controlSliderFill
            }
          }
          BatteryFlow {
            Layout.fillWidth: true
            controller: window.controller
          }
          RowLayout {
            visible: window.controller.batteryCapacity > 0 && window.controller.batteryEnergy >= 0
            Label { Layout.fillWidth: true; text: "Stored energy / full capacity" }
            Label { text: parent.visible ? window.controller.batteryEnergy.toFixed(1) + " / " + window.controller.batteryCapacity.toFixed(1) + " Wh" : "" }
          }
          RowLayout {
            visible: window.controller.batteryHealthAvailable
            Label { Layout.fillWidth: true; text: "Battery health" }
            Label { text: Math.round(window.controller.batteryHealth) + "%" }
          }
          BatteryHistory {
            Layout.fillWidth: true
            controller: window.controller
          }
          ChargeLimitEditor {
            Layout.fillWidth: true
            controller: window.controller
          }
          Timer {
            running: window.visible && window.section === "power" && window.controller.batteryAvailable
            interval: 30000
            triggeredOnStart: true
            repeat: true
            onTriggered: window.controller.powerService?.refreshPanel()
          }
        }
        SettingsSubsection {
          Layout.fillWidth: true
          visible: window.section === "power" && window.controller.powerProfileAvailable
          title: "Power profile"
          iconName: "gauge"
          PowerProfilesEditor {
            Layout.fillWidth: true
            controller: window.controller
          }
        }
        SettingsSubsection {
          id: batterySection
          readonly property bool low: Design.batteryLow(window.controller.batteryPercentage,
            ["charging", "pending-charge"].includes(window.controller.batteryState))
          Layout.fillWidth: true
          visible: window.section === "power" && window.controller.batteryAvailable
          title: "Battery warnings"
          iconName: "battery-warning"
          Label {
            Layout.fillWidth: true
            text: "One alert per level while discharging."
            color: window.controller.controlSecondaryText
          }
          Repeater {
          model: window.section === "power" ? [
            { key: "low", title: "Low battery", icon: "battery-low" },
            { key: "critical", title: "Critical battery", icon: "battery-warning" },
            { key: "urgent", title: "Urgent battery", icon: "battery-warning" },
            { key: "final", title: "Final warning", icon: "battery" }
          ] : []
          delegate: ColumnLayout {
            id: batteryWarning
            required property var modelData
            required property int index
            readonly property string enabledKey: "power." + modelData.key + "WarningEnabled"
            readonly property string thresholdKey: "power." + modelData.key + "Threshold"
            readonly property var threshold: window.controller.preferences.value(thresholdKey, "")
            Connections {
              target: window
              function onRevealField(key) {
                if (key === batteryWarning.enabledKey || key === batteryWarning.thresholdKey)
                  window.revealRow(batteryWarning)
              }
            }
            Layout.fillWidth: true
            spacing: 12
            enabled: window.controller.preferences.ready && !window.controller.preferences.busy
            Rectangle {
              Layout.fillWidth: true
              implicitHeight: 1
              visible: batteryWarning.index > 0
              color: window.controller.controlSurfaceBorder
            }
            RowLayout {
              Layout.fillWidth: true
              spacing: Design.spacing.small
              Toggle {
                id: warningSwitch
                Layout.fillWidth: true
                Layout.minimumWidth: 100
                text: batteryWarning.modelData.title
                Accessible.name: batteryWarning.modelData.title + " warning enabled"
                checked: window.controller.preferences.value(batteryWarning.enabledKey, true)
                onClicked: window.controller.preferences.setValue(batteryWarning.enabledKey,
                  !window.controller.preferences.value(batteryWarning.enabledKey, true))
              }
              SettingsTextField {
                id: batteryThreshold
                unit: "%"
                invalid: !!problem
                property string problem: ""
                onTextEdited: problem = ""
                controller: window.controller
                enabled: warningSwitch.checked
                Layout.preferredWidth: 64
                text: String(batteryWarning.threshold)
                Accessible.name: batteryWarning.modelData.title + " threshold (%)"
                horizontalAlignment: Text.AlignHCenter
                color: window.controller.controlPrimaryText
                selectionColor: window.controller.controlActive
                selectedTextColor: window.controller.controlPrimaryText
                font.family: window.controller.fontFamily
                font.pixelSize: 12
                onEditingFinished: {
                  const field = window.supportedFields.find(item => item.key === batteryWarning.thresholdKey)
                  if (!field) return
                  problem = Input.validate(field, text, window.controller.preferences.data)
                  if (problem) return
                  const value = Number(text)
                  if (value !== batteryWarning.threshold)
                    window.controller.preferences.setValue(batteryWarning.thresholdKey, value)
                  text = Qt.binding(() => String(batteryWarning.threshold))
                }
              }
            }
            Label {
              Layout.fillWidth: true
              text: batteryThreshold.problem
              visible: !!text
              color: window.controller.controlWarningText
            }
            PreferenceStatus { controller: window.controller; preferences: window.controller.preferences; keys: [batteryWarning.enabledKey, batteryWarning.thresholdKey] }
          }
          }
        }
        OptionalModule {
          id: mixerControls
          module: "SoundMixerControls.qml"
          active: window.visible && window.section === "audio" && !!window.controller.audioService?.mixer
          visible: window.section === "audio" && status === Loader.Ready
          Layout.fillWidth: true
          initialProperties: () => ({
            controller: window.controller, mixer: Qt.binding(() => window.controller.audioService?.mixer),
            deviceTests: true,
            keyboardEnabled: true
          })
          Connections {
            target: mixerControls.item
            function onDisclosureToggled() { preferenceScroll.preservePosition() }
          }
          Connections {
            target: window
            function onRevealField(key) {
              if (!mixerControls.item || window.section !== "audio") return
              if (key === "microphone") window.revealRow(mixerControls.item.microphoneSection)
              if (key === "applications") window.revealRow(mixerControls.item.applicationsSection)
              if (key.startsWith("stream:")) {
                const row = mixerControls.instance.streamRow(key.slice(7))
                window.revealRow(row ?? mixerControls.item.applicationsSection)
              }
            }
          }
        }
        FieldSection {
          sectionKey: "audio"
          title: "Volume key behavior"
          iconName: "keyboard"
          prefix: "audio."
        }
        OptionalModule {
          id: wifiSettingsLoader
          module: "WifiSettings.qml"
          Layout.fillWidth: true
          active: window.visible && window.section === "connectivity" && !!window.connectivity
          visible: window.section === "connectivity" && status === Loader.Ready
          initialProperties: () => ({ controller: window.controller, service: Qt.binding(() => window.connectivity) })
          Connections {
            target: wifiSettingsLoader.item
            function onSetupOpened() { preferenceScroll.resetPosition() }
            function onDisclosureToggled() { preferenceScroll.preservePosition() }
          }
        }
        SettingsSubsection {
          id: connectivityPreferences
          Layout.fillWidth: true
          visible: window.section === "connectivity"
          title: "Wi-Fi suggestions"
          iconName: "bell"
          enabled: window.controller.preferences.ready && !window.controller.preferences.busy
          Toggle {
            Layout.fillWidth: true
            text: "Suggest stronger saved Wi-Fi"
            checked: window.controller.preferences.value("connectivity.wifiSuggestions", true)
            description: "Offers a stronger saved network when your signal is weak. Switching always requires your confirmation."
            onClicked: window.controller.preferences.setValue("connectivity.wifiSuggestions", !window.controller.preferences.value("connectivity.wifiSuggestions", true))
          }
          PreferenceStatus { controller: window.controller; preferences: window.controller.preferences; keys: ["connectivity.wifiSuggestions"] }
          Label {
            Layout.fillWidth: true
            text: "Switching requires confirmation."
            color: window.controller.controlSecondaryText
          }
        }
        SettingsSubsection {
          Layout.fillWidth: true
          visible: window.section === "connectivity"
          title: "Suggestion thresholds"
          iconName: "sliders"
          collapsible: true
          summary: window.controller.preferences.value("connectivity.weakThreshold", 25) + "% · "
            + window.controller.preferences.value("connectivity.suggestionDelaySeconds", 15) + " s"
          expanded: window.connectivityAdvanced
          onToggled: {
            preferenceScroll.preservePosition()
            window.connectivityAdvanced = !window.connectivityAdvanced
          }
          Repeater {
            model: window.controller.preferences.fields.filter(field => field.key.startsWith("connectivity.")
              && !field.key.startsWith("connectivity.bluetooth") && window.connectivityAdvanced && field.kind !== "boolean")
            delegate: ColumnLayout {
              id: connectivityField
              required property var modelData
              Layout.fillWidth: true
              spacing: 12
              Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: window.controller.controlSurfaceBorder }
              PreferenceField { modelData: connectivityField.modelData }
            }
          }
        }
        OptionalModule {
          id: bluetoothSettingsLoader
          module: "BluetoothSettings.qml"
          Layout.fillWidth: true
          active: window.visited.includes("bluetooth") && !!window.bluetooth
          visible: window.section === "bluetooth" && status === Loader.Ready
          initialProperties: () => ({ controller: window.controller, service: Qt.binding(() => window.bluetooth),
            active: Qt.binding(() => window.visible && window.section === "bluetooth") })
          Connections {
            target: bluetoothSettingsLoader.item
            function onDisclosureToggled() { preferenceScroll.preservePosition() }
            function onRevealRequested(item) {
              const flick = preferenceScroll.flickable
              if (!flick || flick.moving || !window.visible || window.section !== "bluetooth") return
              const top = item.mapToItem(flick.contentItem, 0, 0).y
              if (top < flick.contentY || top + item.height > flick.contentY + flick.height) {
                flick.contentY = top
                flick.returnToBounds()
              }
            }
          }
        }
        FieldSection {
          sectionKey: "bluetooth"
          title: "Battery alerts"
          iconName: "battery-low"
          prefix: "connectivity.bluetooth"
        }
        SettingsSubsection {
          Layout.fillWidth: true
          visible: window.section === "bluetooth"
          title: "Adapters & services"
          iconName: "settings"
          SoundButton { text: "Open Blueman…"; onClicked: Quickshell.execDetached(["blueman-manager"]) }
        }
        SettingsSubsection {
          Layout.fillWidth: true
          visible: window.section === "wallpaper"
          title: wallpaperAction.editing ? "Wallpaper preview · Not applied"
            : library.mode === "daylight" && !wallpaperAction.savedKey ? "Dynamic wallpaper"
            : wallpaperAction.individual && !wallpaperAction.output ? "Default wallpaper" : "Saved wallpaper"
          iconName: "gallery-horizontal-end"
          WallpaperDisplays {
            objectName: "wallpaperDisplays"
            Layout.fillWidth: true
            visible: wallpaperAction.screens.length > 1 && window.section === "wallpaper"
            enabled: !wallpaperAction.busy && wallpaperAction.sceneDraft === null
            action: wallpaperAction
            controller: window.controller
            collectionService: library
          }
          SettingsChoice {
            Layout.fillWidth: true
            controller: window.controller
            visible: wallpaperAction.screens.length > 1 || !!wallpaperAction.output || wallpaperAction.individual
            enabled: !wallpaperAction.busy && wallpaperAction.sceneDraft === null
            Accessible.name: "Wallpaper display"
            model: ["All displays"].concat(wallpaperAction.screens.map(screen => screen.name))
            currentIndex: wallpaperAction.output ? model.indexOf(wallpaperAction.output) : 0
            onActivated: index => wallpaperAction.selectOutput(index ? model[index] : "")
          }
          Component {
            id: landscapeImage
            Image { source: landscapes.previewFrame; fillMode: Image.PreserveAspectCrop; clip: true; cache: false }
          }
          Component {
            id: wallpaperImage
            WallpaperCanvas {
              action: wallpaperAction
              collectionService: library
              controller: window.controller
            }
          }
          GridLayout {
            id: summaryGrid
            objectName: "wallpaperSummary"
            Layout.fillWidth: true
            columns: width >= 540 && !wallpaperAction.preview ? 2 : 1
            columnSpacing: Design.spacing.row
            rowSpacing: Design.spacing.small
            Loader {
              id: wallpaperFrame
              Connections {
                target: wallpaperAction
                function onApplied() {
                  if (wallpaperFrame.active) {
                    wallpaperFrame.sourceComponent = null
                    wallpaperFrame.sourceComponent = Qt.binding(() => wallpaperAction.sceneDraft !== null ? landscapeImage : wallpaperImage)
                  }
                }
              }
              readonly property real ratio: wallpaperAction.canvas ? wallpaperAction.canvas.width / wallpaperAction.canvas.height : 16 / 9
              readonly property real maxHeight: Math.min(wallpaperAction.editing ? 240 : 180, window.height * 0.3)
              Layout.fillWidth: true
              Layout.alignment: Qt.AlignHCenter
              Layout.maximumWidth: Math.min(maxHeight * ratio, summaryGrid.columns === 2 ? summaryGrid.width * 0.44 : summaryGrid.width)
              Layout.preferredWidth: maxHeight * ratio
              active: window.visible && window.section === "wallpaper"
              enabled: !wallpaperAction.busy
              Layout.preferredHeight: Math.min(maxHeight, width / ratio)
              WallpaperBar {
                z: 1
                width: parent.width
                controller: window.controller
                desktopWidth: wallpaperAction.canvas?.width || 1440
                instant: wallpaperAction.sceneDraft !== null ? landscapes.previewTime : window.controller.currentDate
                visible: !wallpaperAction.span && (wallpaperAction.editing || !!wallpaperAction.saved)
              }
              sourceComponent: wallpaperAction.sceneDraft !== null ? landscapeImage : wallpaperImage
            }
            ColumnLayout {
              Layout.fillWidth: true
              Layout.minimumWidth: 0
              Layout.preferredWidth: 340
              spacing: Design.spacing.small
              Label {
                Layout.fillWidth: true
                font.bold: true
                text: wallpaperAction.sceneDraft !== null ? landscapes.selectedName + " · Dynamic preview"
                  : library.mode === "daylight" && !wallpaperAction.savedKey ? landscapes.selectedName + " · Dynamic"
                  : wallpaperAction.saved ? decodeURIComponent(wallpaperAction.saved.split("/").pop())
                  + " · " + (wallpaperAction.layout.outputs[wallpaperAction.output] ?? wallpaperAction.layout.position)
                  : "Drop an image on the preview or choose a file."
                textFormat: Text.PlainText
                visible: !wallpaperAction.preview
                color: window.controller.controlPrimaryText
              }
              Label {
                Layout.fillWidth: true
                visible: library.scheduled
                text: library.paused ? (library.state.pausedUntil === -1 ? "Rotation paused"
                  : "Paused until " + new Date(library.state.pausedUntil * 1000).toLocaleString(Qt.locale(), Locale.ShortFormat))
                  : library.suspended ? "Paused on battery"
                  : library.previewing ? "Paused while previewing"
                  : library.mode === "daylight" ? "Following local daylight"
                  : library.mode === "appearance" ? "Following desktop appearance · " + library.currentRule
                  : library.mode === "time" ? "Next scheduled image at " + library.nextTime
                  : "Next change" + (library.nextOutput ? " on " + library.nextOutput : "")
                    + " at " + new Date(library.nextChange).toLocaleTimeString(Qt.locale(), Locale.ShortFormat)
              }
              Label {
                Layout.fillWidth: true
                visible: Object.keys(wallpaperAction.layout.outputs).length > 0
                text: "Individual wallpapers: " + Object.keys(wallpaperAction.layout.outputs).join(", ")
                  + (wallpaperAction.preview && !wallpaperAction.output ? ". Applying to all displays replaces these." : "")
              }
              Label {
                Layout.fillWidth: true
                visible: !!wallpaperAction.localPreview
                text: [wallpaperAction.localPreview.split("/").pop(), wallpaperAction.dimensions].filter(Boolean).join(" · ")
                color: window.controller.controlSecondaryText
              }
              Flow {
                Layout.fillWidth: true
                spacing: 8
                enabled: !wallpaperAction.busy && !library.busy
                SoundButton {
                  visible: library.scheduled && !wallpaperAction.editing
                  iconName: library.paused ? "play" : "pause"
                  text: library.paused ? "Resume" : "Pause"
                  onClicked: library.run("pause", library.paused ? "resume" : "indefinite")
                }
                SoundButton {
                  visible: !wallpaperAction.editing && !!library.state.canUndo
                  text: wallpaperAction.changed ? "Undo" : "Previous"
                  description: "Restore the previous wallpaper layout on all displays"
                  onClicked: wallpaperAction.run("previous")
                }
                SoundButton {
                  visible: !wallpaperAction.editing && !!wallpaperAction.folderUrl && library.mode === "shuffle"
                  text: wallpaperAction.individual && !wallpaperAction.output ? "Shuffle default" : "Shuffle now"
                  onClicked: wallpaperAction.run("random")
                }
                SoundButton {
                  visible: !!wallpaperAction.image && wallpaperAction.sceneDraft === null && (library.mode !== "daylight" || !!wallpaperAction.preview || !!wallpaperAction.savedKey)
                  enabled: !library.busy
                  readonly property bool favorite: library.favorites.includes(wallpaperAction.image)
                  property string captured
                  onPressed: captured = wallpaperAction.image
                  Accessible.checkable: true
                  Accessible.checked: favorite
                  description: favorite ? "Remove favorite" : "Add favorite"
                  implicitWidth: Design.settings.control
                  contentItem: Label {
                    text: parent.favorite ? "♥" : "♡"
                    font.pixelSize: 19
                    color: parent.favorite ? window.controller.controlActiveIcon : window.controller.controlPrimaryText
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                  }
                  onClicked: if (captured === wallpaperAction.image) library.run("favorite", captured)
                }
                SoundButton {
                  visible: !wallpaperAction.editing && !!wallpaperAction.saved && (library.mode !== "daylight" || !!wallpaperAction.savedKey)
                  text: "Adjust…"
                  onClicked: wallpaperAction.preview = wallpaperAction.saved
                }
              }
            }
          }
          Toggle {
            objectName: "spanWallpaper"
            Layout.fillWidth: true
            visible: !!wallpaperAction.preview && !wallpaperAction.output && wallpaperAction.screens.length > 1
            text: "Span one image across displays"
            checked: wallpaperAction.span
            onClicked: {
              if (wallpaperAction.span) wallpaperAction.selectOutput("")
              else {
                wallpaperAction.span = true
                wallpaperAction.placement = 0
                wallpaperAction.framing = "crop"
                wallpaperAction.resetCrop()
              }
            }
          }
          SettingsChoice {
            objectName: "wallpaperPosition"
            Layout.fillWidth: true
            controller: window.controller
            visible: !!wallpaperAction.preview && !wallpaperAction.span
            Accessible.name: "Wallpaper position"
            model: ["Fill", "Fit", "Center", "Stretch", "Crop and zoom", "Fit · Automatic color", "Fit · Blurred background"]
            currentIndex: wallpaperAction.framing ? 4 + ["crop", "color", "blur"].indexOf(wallpaperAction.framing) : wallpaperAction.placement
            onActivated: index => {
              wallpaperAction.placement = index < 4 ? index : index === 4 ? 0 : 1
              wallpaperAction.framing = ["crop", "color", "blur"][index - 4] ?? ""
            }
          }
          Label {
            Layout.fillWidth: true
            visible: wallpaperAction.framing === "crop"
            text: "Drag or use arrow keys to reposition. Scroll to zoom. The original is unchanged."
            color: window.controller.controlSecondaryText
          }
          RowLayout {
            Layout.fillWidth: true
            visible: wallpaperAction.framing === "crop"
            Label { text: Math.round(wallpaperAction.zoom * 100) + "%" }
            LevelSlider {
              controller: window.controller
              Layout.fillWidth: true
              Accessible.name: "Wallpaper zoom"
              from: 1
              to: 4
              stepSize: 0.05
              value: wallpaperAction.zoom
              onMoved: wallpaperAction.zoom = value
            }
            SoundButton { text: "Reset"; onClicked: wallpaperAction.resetCrop() }
          }
          Label {
            Layout.fillWidth: true
            visible: text !== ""
            text: wallpaperAction.busy ? "Applying wallpaper…" : wallpaperAction.error || (wallpaperAction.changed ? "Wallpaper changed." : "")
            color: wallpaperAction.error ? window.controller.controlWarningText : window.controller.controlSecondaryText
          }
        }
        SettingsSubsection {
          id: collectionSection
          Layout.fillWidth: true
          visible: window.section === "wallpaper"
          title: "Choose wallpaper"
          iconName: "gallery-horizontal-end"
          readonly property var service: library
          property bool dynamicPage: library.mode === "daylight"
          onVisibleChanged: if (!visible) dynamicPage = Qt.binding(() => library.mode === "daylight")
          function browse(dynamic) {
            if (dynamicPage !== dynamic) {
              wallpaperAction.cancel()
              dynamicPage = dynamic
            }
            revealBrowser.restart()
          }
          Timer {
            id: revealBrowser
            // Wait for the previous preview and framing controls to collapse.
            interval: 16
            onTriggered: {
              const view = preferenceScroll.flickable
              if (!collectionSection.visible || view.moving) return
              const top = collectionSection.mapToItem(view.contentItem, 0, 0).y
              view.contentY = Math.max(view.originY, Math.min(top, view.originY + view.contentHeight - view.height))
            }
          }
          Flow {
            visible: !collectionSection.dynamicPage
            Layout.fillWidth: true
            spacing: Design.spacing.small
            SoundButton {
              text: "Choose image…"
              onClicked: wallpaperFileDialog.open()
            }
            SoundButton {
              visible: !collectionSection.dynamicPage && !wallpaperAction.folderUrl
              text: "Choose folder…"
              onClicked: wallpaperFolderDialog.open()
            }
          }
          DaylightGallery {
            id: landscapes
            objectName: "landscapeBrowser"
            Layout.fillWidth: true
            visible: collectionSection.dynamicPage
            controller: window.controller
            library: collectionSection.service
            selection: wallpaperAction.sceneDraft
            onPicked: source => {
              wallpaperAction.cancel()
              wallpaperAction.selectOutput("")
              wallpaperAction.sceneDraft = source
            }
          }
          Label {
            Layout.fillWidth: true
            visible: !!text
            color: window.controller.controlWarningText
            text: library.error || (collectionSection.dynamicPage ? "" : library.scanError)
          }
          Loader {
            Layout.fillWidth: true
            visible: !collectionSection.dynamicPage
            active: window.visible && collectionSection.visible && library.state.previews !== undefined
            sourceComponent: WallpaperGallery {
              controller: window.controller
              enabled: !wallpaperAction.busy
              folderUrl: wallpaperAction.offline ? library.state.url : wallpaperAction.folderUrl
              records: library.records
              sizes: library.sizes
              albums: library.albums
              density: library.state.density ?? 1
              onMeasure: urls => library.measure(urls)
              onSetDensity: index => library.run("density", index)
              onMembership: (name, url) => library.run("membership", JSON.stringify([name, url]))
              onDragging: active => wallpaperAction.dragging = active
              loading: library.scanning
              editing: library.busy
              outputs: library.outputs
              thumbnails: library.thumbnails
              excluded: library.excluded
              onDemand: urls => library.requestThumbnails(urls)
              onReload: library.scan()
              onFavorite: url => library.run("favorite", url)
              onExclude: url => library.run("exclude", url)
              onCopyPath: path => Quickshell.clipboardText = path
              onEnlarged: open => wallpaperAction.enlarged = open
              Component.onDestruction: { wallpaperAction.enlarged = false; wallpaperAction.dragging = false }
              onApply: (url, output) => {
                if (library.busy || wallpaperAction.busy) return
                if (output) wallpaperAction.selectOutput(output)
                wallpaperAction.preview = url
              }
              favorites: library.favorites
              selected: wallpaperAction.preview
              saved: wallpaperAction.saved
              recent: library.recent
              onPreview: url => {
                const view = preferenceScroll.flickable
                const offset = collectionSection.y - view.contentY
                wallpaperAction.preview = url
                wallpaperAction.error = ""
                Qt.callLater(() => {
                  if (!view.moving && collectionSection.visible)
                    view.contentY = Math.max(view.originY, Math.min(view.contentHeight - view.height, collectionSection.y - offset))
                })
              }
            }
          }
          SoundButton {
            visible: !!wallpaperAction.preview
            text: "Adjust framing…"
            onClicked: preferenceScroll.resetPosition()
          }
        }
        SettingsSubsection {
          id: rotationSettings
          Layout.fillWidth: true
          visible: window.section === "wallpaper"
          enabled: !wallpaperAction.busy && !wallpaperAction.preview
          title: collectionSection.dynamicPage ? "Dynamic wallpaper" : "Photo schedule"
          readonly property bool shuffle: !collectionSection.dynamicPage && rulesEditor.draft === "shuffle" && !!wallpaperAction.folderUrl
          iconName: "monitor"
          Label {
            visible: wallpaperAction.individual
            Layout.fillWidth: true
            text: "Individual displays keep their images."
          }
          WallpaperRules {
            id: rulesEditor
            objectName: "wallpaperRules"
            Layout.fillWidth: true
            dynamicPage: collectionSection.dynamicPage
            collectionService: library
            controller: window.controller
          }
          Label {
            Layout.fillWidth: true
            visible: rotationSettings.shuffle
            text: "Shuffle source"
          }
          SettingsChoice {
            Layout.fillWidth: true
            visible: rotationSettings.shuffle
            controller: window.controller
            enabled: !library.busy
            Accessible.name: "Shuffle source"
            readonly property var names: Object.keys(library.albums).sort()
            model: ["All folders", "Favorites only"].concat(names.map(name => "Collection · " + name))
            currentIndex: library.state.favoritesOnly ? 1 : library.state.album ? names.indexOf(library.state.album) + 2 : 0
            onActivated: index => {
              if (index === 1) library.run("favoritesOnly", 1)
              else library.run("shuffleAlbum", JSON.stringify([index ? names[index - 2] : "", ""]))
            }
          }
          Toggle {
            Layout.fillWidth: true
            visible: rotationSettings.shuffle
            enabled: !library.busy
            text: "Avoid repeats until every image has been shown"
            checked: library.state.avoidRepeats !== false
            onClicked: library.run("avoidRepeats", library.state.avoidRepeats === false ? 1 : 0)
          }
        }
        SettingsSubsection {
          Layout.fillWidth: true
          visible: window.section === "wallpaper" && (library.scheduled || (!!wallpaperAction.folderUrl && (library.outputs.length > 1 || wallpaperAction.individual)))
          title: "Playback & power"
          iconName: "battery"
          summary: library.paused ? "Paused" : library.scheduled ? "Scheduled" : "Manual"
          collapsible: true
          expanded: false
          onToggled: { preferenceScroll.preservePosition(); expanded = !expanded }
          Flow {
            Layout.fillWidth: true
            visible: library.scheduled
            enabled: !library.busy && !wallpaperAction.busy
            spacing: 8
            SoundButton { visible: library.paused; text: "Resume"; onClicked: library.run("pause", "resume") }
            SoundButton { visible: !library.paused; text: "Pause for an hour"; onClicked: library.run("pause", "hour") }
            SoundButton { visible: !library.paused; text: "Until tomorrow"; onClicked: library.run("pause", "tomorrow") }
            SoundButton { visible: !library.paused; text: "Pause indefinitely"; onClicked: library.run("pause", "indefinite") }
          }
          Repeater {
            model: wallpaperAction.folderUrl && (library.outputs.length > 1 || wallpaperAction.individual) ? library.outputs : []
            delegate: ColumnLayout {
              id: schedule
              required property string modelData
              Layout.fillWidth: true
              Label { Layout.fillWidth: true; text: "Independent rotation · " + schedule.modelData }
              SettingsChoice {
                Layout.fillWidth: true
                controller: window.controller
                enabled: !library.busy
                Accessible.name: "Shuffle on " + schedule.modelData
                model: rulesEditor.options
                currentIndex: rulesEditor.minutes.indexOf(library.state.intervals?.[schedule.modelData] ?? 0)
                onActivated: index => library.run("interval", JSON.stringify([schedule.modelData, rulesEditor.minutes[index]]))
              }
            }
          }
          Toggle {
            Layout.fillWidth: true
            visible: library.scheduled
            enabled: !library.busy
            text: "Pause during fullscreen applications"
            checked: !!library.state.pauseFullscreen
            onClicked: library.run("pauseFullscreen", library.state.pauseFullscreen ? 0 : 1)
          }
          Toggle {
            Layout.fillWidth: true
            visible: library.scheduled && window.controller.batteryAvailable
            enabled: !library.busy
            text: "Pause on battery"
            checked: !!library.state.pauseBattery
            onClicked: library.run("pauseBattery", library.state.pauseBattery ? 0 : 1)
          }
        }
        SettingsSubsection {
          id: foldersCard
          Layout.fillWidth: true
          visible: window.section === "wallpaper"
          title: "Folders & collections"
          iconName: "gallery-horizontal-end"
          collapsible: true
          expanded: false
          summary: expanded ? "" : wallpaperAction.offline ? "Offline copy" : wallpaperAction.folder || "No folder selected"
          onToggled: { preferenceScroll.preservePosition(); expanded = !expanded }
          Repeater {
            model: wallpaperAction.fields.filter(field => field.key === "wallpaper.folder")
            delegate: PreferenceField { Layout.fillWidth: true }
          }
          Flow {
            Layout.fillWidth: true
            enabled: !wallpaperAction.busy && window.controller.preferences.ready && !window.controller.preferences.busy
            spacing: 8
            SoundButton { text: "Choose folder…"; onClicked: wallpaperFolderDialog.open() }
            SoundButton {
              visible: library.cached
              text: wallpaperAction.offline ? "Browse original folder" : "Browse offline copy"
              onClicked: wallpaperAction.browseSource = !wallpaperAction.browseSource
            }
          }
          WallpaperSources {
            id: collectionEditor
            objectName: "wallpaperSources"
            Layout.fillWidth: true
            visible: !!wallpaperAction.folderUrl
            controller: window.controller
            collectionService: library
            onAddFolder: additionalWallpaperFolder.open()
          }
        }
        SettingsSubsection {
          id: startupCard
          Layout.fillWidth: true
          visible: window.section === "wallpaper"
          title: "Startup & recovery"
          iconName: "refresh-cw"
          summary: window.controller.preferences.value("wallpaper.startupMode", "") === "random" ? "Random at login" : "Restore at login"
          collapsible: true
          expanded: false
          onToggled: { preferenceScroll.preservePosition(); expanded = !expanded }
          SoundButton { visible: !wallpaperAction.preview; quiet: true; text: "Reapply saved layout"; onClicked: wallpaperAction.run("restore") }
          Repeater {
            model: wallpaperAction.fields.filter(field => field.key === "wallpaper.startupMode")
            delegate: PreferenceField { Layout.fillWidth: true }
          }
        }
        SettingsSubsection {
          id: offlineSection
          Layout.fillWidth: true
          visible: window.section === "wallpaper" && !!wallpaperAction.folderUrl
          title: "Offline availability"
          collapsible: true
          expanded: false
          summary: expanded ? "" : library.progress || library.state.error || (library.state.url
            ? (library.state.images?.length ?? library.state.count ?? 0) + " images · " + ((library.state.bytes ?? 0) / 1048576).toFixed(1) + " MiB"
            : library.state.enabled ? "Sync needed" : "Off")
          onToggled: { preferenceScroll.preservePosition(); expanded = !expanded }
          iconName: "monitor"
          property bool confirming: false
          onVisibleChanged: confirming = false
          Connections {
            target: wallpaperAction
            function onFolderChanged() { offlineSection.confirming = false }
          }
          Label {
            Layout.fillWidth: true
            text: "For this folder on this computer · " + wallpaperAction.folder
            color: window.controller.controlSecondaryText
          }
          Toggle {
            Layout.fillWidth: true
            text: "Keep wallpapers available offline"
            checked: !!library.state.enabled
            enabled: !library.busy
            onClicked: library.run("enabled", library.state.enabled ? 0 : 1)
          }
          Label {
            Layout.fillWidth: true
            visible: !!library.state.enabled || !!library.state.url
            text: library.state.url ? (library.state.images?.length ?? library.state.count ?? 0) + " images · "
              + ((library.state.bytes ?? 0) / 1048576).toFixed(1) + " MiB"
              + (library.state.updated ? " · Last sync " + new Date(library.state.updated * 1000).toLocaleString(Qt.locale(), Locale.ShortFormat) : "")
              : "Sync now to create an offline copy."
          }
          Label { visible: !!library.state.enabled; text: "Maximum collection size" }
          SettingsChoice {
            Layout.fillWidth: true
            controller: window.controller
            visible: !!library.state.enabled
            enabled: !library.busy
            Accessible.name: "Maximum offline collection size"
            model: ["Unlimited", "256 MiB", "1 GiB", "4 GiB", "16 GiB"]
            readonly property var limits: [0, 256, 1024, 4096, 16384]
            currentIndex: limits.indexOf(library.state.limit ?? 0)
            onActivated: index => library.run("limit", limits[index])
          }
          Flow {
            Layout.fillWidth: true
            spacing: 8
            enabled: !library.busy && !wallpaperAction.busy
            SoundButton { visible: !!library.state.enabled; text: "Sync now"; onClicked: library.run("sync") }
            SoundButton {
              visible: !!library.state.url
              text: offlineSection.confirming ? "Confirm clear" : "Clear cache"
              onClicked: {
                if (offlineSection.confirming) library.run("clear")
                offlineSection.confirming = !offlineSection.confirming
              }
            }
            SoundButton { visible: offlineSection.confirming; text: "Cancel"; onClicked: offlineSection.confirming = false }
          }
          Label {
            Layout.fillWidth: true
            visible: !!text
            text: library.progress || library.error || library.state.error || ""
            color: library.progress ? window.controller.controlSecondaryText : window.controller.controlWarningText
          }
        }
        Repeater {
          id: fieldGroups
          model: window.section === "wallpaper" ? [] : Registry.groupsFor(window.section, window.supportedFields)
          delegate: SettingsSubsection {
            id: preferenceGroup
            required property var modelData
            Layout.fillWidth: true
            title: modelData.title
            iconName: modelData.icon
            collapsible: window.section === "lockScreen" && !["lockScreen.promptOutput", "lockScreen.personalDetails"].includes(modelData.fields[0].key)
            expanded: !collapsible
            summary: collapsible ? Registry.lockSummary(modelData.fields, window.controller.preferences) : ""
            onToggled: { preferenceScroll.preservePosition(); expanded = !expanded }
            Connections {
              target: window
              function onRevealField(key) {
                if (!preferenceGroup.expanded && preferenceGroup.modelData.fields.some(field => field.key === key))
                  preferenceGroup.expanded = true
              }
            }
            RowLayout {
              Layout.fillWidth: true
              visible: preferenceGroup.modelData.title === "When inactive"
              spacing: Design.spacing.tight
              Repeater {
                id: idleSteps
                model: preferenceGroup.modelData.title === "When inactive" ? Registry.idleSteps(preferenceGroup.modelData.fields, window.controller.preferences) : []
                delegate: ColumnLayout {
                  id: idleStep
                  required property int index
                  required property var modelData
                  Layout.fillWidth: true
                  Layout.preferredWidth: 1
                  spacing: Design.spacing.tight
                  RowLayout {
                    Layout.fillWidth: true
                    Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: idleStep.index ? window.controller.controlSecondaryText : "transparent" }
                    LucideIcon {
                      Layout.preferredWidth: Design.icon.section
                      Layout.preferredHeight: Design.icon.section
                      source: window.controller.icon(idleStep.modelData.icon)
                      color: window.controller.controlActiveIcon
                    }
                    Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: idleStep.index + 1 < idleSteps.count ? window.controller.controlSecondaryText : "transparent" }
                  }
                  Label {
                    Layout.fillWidth: true
                    horizontalAlignment: Text.AlignHCenter
                    text: idleStep.modelData.name
                  }
                  Label {
                    Layout.fillWidth: true
                    horizontalAlignment: Text.AlignHCenter
                    color: window.controller.controlSecondaryText
                    readonly property int seconds: idleStep.modelData.seconds
                    text: [seconds >= 60 ? Math.floor(seconds / 60) + " min" : "", seconds % 60 ? seconds % 60 + " s" : ""].filter(Boolean).join(" ")
                  }
                }
              }
            }
            Loader {
              Layout.fillWidth: true
              active: preferenceGroup.modelData.title === "Pointer"
              visible: active
              sourceComponent: Rectangle {
                id: pad
                implicitHeight: 100
                radius: Design.radius.control
                color: window.controller.controlBackground
                clip: true
                property var trail: []
                HoverHandler {
                  id: pointer
                  onPointChanged: {
                    if (hovered) pad.trail = pad.trail.slice(-15).concat([point.position])
                  }
                  onHoveredChanged: if (!hovered) pad.trail = []
                }
                Label {
                  anchors.centerIn: parent
                  width: parent.width - 24
                  horizontalAlignment: Text.AlignHCenter
                  text: "Move here to test pointer speed"
                  visible: !pointer.hovered
                }
                Repeater {
                  model: 16
                  delegate: Rectangle {
                    required property int index
                    readonly property var sample: pad.trail[pad.trail.length - 1 - index]
                    visible: !!sample && (!index || !window.service?.reduceMotion)
                    x: (sample?.x ?? 0) - 4
                    y: (sample?.y ?? 0) - 4
                    width: 8
                    height: 8
                    radius: 4
                    opacity: 1 - index / 16
                    color: window.controller.controlActiveIcon
                  }
                }
              }
            }
            Rectangle {
              Layout.fillWidth: true
              visible: preferenceGroup.modelData.fields[0]?.key === "clock.hourFormat"
              implicitHeight: clockSample.implicitHeight + Design.spacing.row * 2
              radius: Design.radius.control
              color: window.controller.controlBackground
              ColumnLayout {
                id: clockSample
                anchors.centerIn: parent
                width: parent.width - Design.spacing.row * 2
                spacing: Design.spacing.small
                Label {
                  Layout.fillWidth: true
                  horizontalAlignment: Text.AlignHCenter
                  font.pixelSize: Design.typography.section
                  font.bold: true
                  text: visible ? Qt.formatTime(window.controller.currentDate,
                    window.controller.preferences.value("clock.hourFormat", "24") === "12" ? "h:mm AP" : "HH:mm")
                    + "  ·  " + Qt.formatDate(window.controller.currentDate,
                      window.controller.preferences.value("clock.dateFormat", "dd MMM - dddd")) : ""
                  Accessible.name: "Clock preview: " + text
                }
                RowLayout {
                  Layout.fillWidth: true
                  spacing: 0
                  Repeater {
                    model: clockSample.visible ? 7 : 0
                    delegate: Label {
                      required property int index
                      readonly property int weekday: (index + window.controller.preferences.value("clock.firstDay", 1)) % 7
                      Layout.fillWidth: true
                      Layout.preferredWidth: 1
                      horizontalAlignment: Text.AlignHCenter
                      text: Qt.formatDate(new Date(2024, 0, 7 + weekday), "ddd")
                      font.pixelSize: Design.typography.caption
                      font.bold: weekday === window.controller.currentDate.getDay()
                      color: font.bold ? window.controller.controlPrimaryText : window.controller.controlSecondaryText
                    }
                  }
                }
              }
            }
            Repeater {
              model: preferenceGroup.modelData.fields
              delegate: ColumnLayout {
                id: groupedField
                required property var modelData
                required property int index
                Layout.fillWidth: true
                visible: modelData.key !== "weather.city" || window.controller.preferences.value("weather.locationMode", "automatic") === "fixed"
                spacing: window.compactSpacing ? 6 : 12
                Rectangle {
                  Layout.fillWidth: true
                  implicitHeight: 1
                  visible: groupedField.index > 0
                  color: window.controller.controlSurfaceBorder
                }
                PreferenceField {
                  Layout.fillWidth: true
                  modelData: groupedField.modelData
                }
              }
            }
            Loader {
              Layout.fillWidth: true
              active: preferenceGroup.modelData.fields[0]?.key === "desktop.clipboardEnabled" && !!window.controller.clipboardService
              visible: active
              sourceComponent: SettingsGrid {
                id: clips
                readonly property var service: window.controller.clipboardService
                property bool confirming: false
                onVisibleChanged: if (!visible) confirming = false
                SoundButton {
                  text: "Sharing destinations…"
                  Accessible.name: "Edit sharing destinations and Quick Share default"
                  onClicked: Quickshell.execDetached([Quickshell.shellPath("backend/target/release/qs-share"), "configure"])
                }
                Label {
                  Layout.fillWidth: true
                  text: clips.confirming ? "Delete all entries, including pins?" : clips.service.problem
                    || (!clips.service.ready ? "Loading clipboard history…"
                    : clips.service.count + " saved · " + (clips.service.size / 1048576).toFixed(1) + " MiB")
                  color: clips.service.problem ? window.controller.controlWarningText : window.controller.controlSecondaryText
                }
                RowLayout {
                  visible: clips.service.count > 0
                  enabled: clips.service.ready && !clips.service.busy
                  SoundButton {
                    text: clips.confirming ? "Confirm clear" : "Clear history"
                    Accessible.name: clips.confirming ? "Confirm clearing clipboard history including pins" : "Clear clipboard history"
                    onClicked: {
                      if (clips.confirming) clips.service.change("clear")
                      clips.confirming = !clips.confirming
                    }
                  }
                  SoundButton { visible: clips.confirming; text: "Cancel"; onClicked: clips.confirming = false }
                }
              }
            }
            Loader {
              Layout.fillWidth: true
              active: ["Keyboard", "Pointer"].includes(preferenceGroup.modelData.title)
              visible: active
              sourceComponent: InputTest {
                controller: window.controller
                keyboard: preferenceGroup.modelData.title === "Keyboard"
              }
            }
          }
        }
        Loader {
          Layout.fillWidth: true
          active: window.visible && window.section === "desktop" && !!window.controller.applicationPicker?.questionHistory
          visible: active
          sourceComponent: SettingsSubsection {
            id: archive
            readonly property var store: window.controller.applicationPicker.questionHistory
            property bool confirming: false
            title: "AI question history"
            iconName: "sparkles"
            Toggle {
              Layout.fillWidth: true
              text: "Remember picker questions"
              description: "Save submitted questions on this computer. Turning this off pauses saving and recall."
              enabled: archive.store.available
              checked: archive.store.remember
              onClicked: archive.store.configure(!archive.store.remember, archive.store.limit)
            }
            SettingsGrid {
              Layout.fillWidth: true
              visible: archive.store.remember
              Label {
                Layout.fillWidth: true
                text: "Maximum questions · Lowering the limit removes older questions."
              }
              SettingsChoice {
                controller: window.controller
                Accessible.name: "Maximum saved AI questions"
                model: archive.store.limits
                currentIndex: archive.store.limits.indexOf(archive.store.limit)
                onActivated: index => archive.store.configure(true, archive.store.limits[index])
              }
            }
            SettingsGrid {
              Layout.fillWidth: true
              Label {
                Layout.fillWidth: true
                text: archive.store.error || ("Saved on this computer: " + archive.store.entries.length)
                color: archive.store.error ? window.controller.controlWarningText : window.controller.controlSecondaryText
              }
              RowLayout {
                visible: archive.store.entries.length > 0
                SoundButton {
                  text: archive.confirming ? "Confirm clear" : "Clear question history"
                  onClicked: {
                    if (archive.confirming) archive.store.clear()
                    archive.confirming = !archive.confirming
                  }
                }
                SoundButton { visible: archive.confirming; text: "Cancel"; onClicked: archive.confirming = false }
              }
            }
          }
        }
        SettingsSubsection {
          Layout.fillWidth: true
          visible: window.section === "input" && Quickshell.env("XDG_SESSION_TYPE") === "x11"
            && (window.controller.preferences.x11Input.error !== "" || window.controller.preferences.x11Input.keys.length === 0)
          title: "Mouse & trackpad"
          iconName: "mouse"
          Label {
            Layout.fillWidth: true
            text: window.controller.preferences.x11Input.error || "Connect a supported mouse or trackpad."
            color: window.controller.controlSecondaryText
          }
        }
        Loader {
          id: keyboardSettings
          property bool showDisconnected: false
          Layout.fillWidth: true
          active: keyboardManager.pageActive
          visible: active
          sourceComponent: KmonadSettings {
            controller: window.controller
            backend: keyboardManager
            showDisconnected: keyboardSettings.showDisconnected
            onDisconnectedToggled: keyboardSettings.showDisconnected = !keyboardSettings.showDisconnected
            onToggled: preferenceScroll.preservePosition()
          }
        }
        Flow {
          Layout.fillWidth: true
          visible: ["lockScreen", "idle", "weather"].includes(window.section)
          spacing: 8
          SoundButton {
            visible: window.section === "weather"
            text: "Date & time"
            iconName: "calendar"
            onClicked: window.navigate("dateTime")
          }
          SoundButton {
            visible: window.section === "lockScreen"
            text: "Idle & locking…"
            onClicked: window.navigate("idle")
          }
          SoundButton {
            visible: window.section === "lockScreen"
            text: "Notifications…"
            description: "Configure notification popups, privacy and history"
            onClicked: window.navigate("notifications")
          }
          SoundButton {
            visible: window.section === "idle" && window.hasLockAppearance
            text: "Lock screen…"
            onClicked: window.navigate("lockScreen")
          }
        }
        SettingsSubsection {
          Layout.fillWidth: true
          visible: window.section === "audio"
          title: "Speaker tests & hardware"
          iconName: "sliders"
          SoundButton {
            text: "Open pavucontrol…"
            onClicked: advancedAudioSettings.running = true
          }
        }
      }
    }
    RowLayout {
      Layout.fillWidth: true
      visible: !!edits.message || !!edits.last || !!edits.next
      Label {
        Layout.fillWidth: true
        text: edits.ready && !edits.canUndo && !edits.canRedo && (edits.last || edits.next)
          ? "Settings changed elsewhere." : edits.message || "Edit history"
        color: edits.message ? window.controller.controlPrimaryText : window.controller.controlSecondaryText
        Accessible.role: Accessible.StaticText
      }
      SoundButton {
        text: "Undo"
        visible: !!edits.last
        enabled: edits.canUndo
        description: "Undo: " + (edits.last?.label ?? "")
        onClicked: edits.undo()
      }
      SoundButton {
        text: "Redo"
        visible: !!edits.next
        enabled: edits.canRedo
        description: "Redo: " + (edits.next?.label ?? "")
        onClicked: edits.redo()
      }
    }
    RowLayout {
      Layout.fillWidth: true
      visible: window.section === "wallpaper" && wallpaperAction.editing
      enabled: !wallpaperAction.busy && !library.busy
      Image {
        Layout.preferredWidth: 64
        Layout.preferredHeight: 40
        visible: preferencesPage.width > 460
        source: wallpaperAction.sceneDraft !== null ? landscapes.previewFrame : wallpaperAction.preview
        sourceSize.width: 128
        asynchronous: true
        autoTransform: true
        fillMode: Image.PreserveAspectCrop
        clip: true
        cache: false
      }
      Label {
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        wrapMode: Text.Wrap
        textFormat: Text.PlainText
        text: wallpaperAction.error || library.error || (wallpaperAction.sceneDraft !== null
          ? landscapes.selectedName + " · Dynamic default" + (library.suspended ? " · Paused" : "")
          : !wallpaperAction.output && wallpaperAction.individual
            ? "Replaces individual wallpapers." + (wallpaperAction.replacesSchedule ? " Stops the default schedule." : "")
          : wallpaperAction.replacesSchedule ? "Applying this photo stops the default schedule."
          : wallpaperAction.output || "All displays")
      }
      SoundButton { text: "Cancel"; objectName: "cancelWallpaper"; onClicked: wallpaperAction.cancel() }
      SoundButton {
        text: wallpaperAction.busy || library.busy ? "Saving…" : "Apply"
        objectName: "applyWallpaper"
        primary: true
        enabled: wallpaperAction.sceneDraft === null || (!!landscapes.selectedFrame && landscapes.loaded === landscapes.request)
        onClicked: {
          if (wallpaperAction.sceneDraft !== null) library.run("applyDaylight", wallpaperAction.sceneDraft)
          else wallpaperAction.run("choose", wallpaperAction.preview)
        }
      }
    }
    function firstEditor(item) {
      if (!item.visible || !item.enabled) return null
      if (item.activeFocusOnTab) return item
      for (const child of item.children) {
        const editor = firstEditor(child)
        if (editor) return editor
      }
      return null
    }
  }

  component FieldSection: Loader {
    id: fieldSection
    required property string sectionKey
    required property string title
    required property string iconName
    required property string prefix
    Layout.fillWidth: true
    visible: window.section === sectionKey
    active: window.visited.includes(sectionKey)
    sourceComponent: SettingsSubsection {
      title: fieldSection.title
      iconName: fieldSection.iconName
      Repeater {
        model: window.controller.preferences.fields.filter(field => field.key.startsWith(fieldSection.prefix))
        delegate: ColumnLayout {
          id: entry
          required property var modelData
          required property int index
          Layout.fillWidth: true
          spacing: 12
          Rectangle {
            Layout.fillWidth: true
            implicitHeight: 1
            visible: entry.index > 0
            color: window.controller.controlSurfaceBorder
          }
          PreferenceField { modelData: entry.modelData }
        }
      }
    }
  }

  component PreferenceField: PreferenceEditor {
    settingsWindow: window
    history: edits
  }

  component SettingsSubsection: SettingsSection {
    controller: window.controller
  }

}
