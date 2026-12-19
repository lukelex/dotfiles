pragma ComponentBehavior: Bound

import Quickshell
import Quickshell.Io
import QtQuick
import QtQuick.Layouts
import QtQuick.Dialogs
import QtQuick.Controls.Basic as Controls
import "DesignTokens.js" as Design
import "SettingsInput.js" as Input

FloatingWindow {
  id: window

  required property var controller
  required property var service
  required property var connectivity
  required property var bluetooth
  readonly property var monitors: monitorLoader.page?.monitorService ?? null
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
    pageActive: window.visible && window.section === "input"
  }
  onSectionChanged: {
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
  readonly property var sections: [
    { key: "system", label: "Overview", icon: "cpu", group: "System" },
    { key: "modified", label: "Modified settings", icon: "sliders", group: "System" },
    { key: "power", label: "Power & battery", icon: "battery", group: "System" },
    { key: "storage", label: "Storage", icon: "hard-drive", group: "System" },
    { key: "diagnostics", label: "Diagnostics", icon: "info", group: "System" },
    { key: "connectivity", label: "Wi-Fi", icon: "wifi", group: "Connectivity" },
    { key: "bluetooth", label: "Bluetooth", icon: "bluetooth", group: "Connectivity" },
    { key: "monitors", label: "Displays", icon: "monitor", group: "Hardware" },
    { key: "audio", label: "Sound", icon: "volume-2", group: "Hardware" },
    { key: "input", label: "Keyboard & pointer", icon: "keyboard", group: "Hardware" },
    { key: "appearance", label: "Appearance", icon: "sparkles", group: "Personalization", page: "AppearanceSettings" },
    { key: "desktop", label: "Desktop & bar", icon: "settings", group: "Personalization" },
    { key: "wallpaper", label: "Wallpaper", icon: "gallery-horizontal-end", group: "Personalization" },
    { key: "weather", label: "Clock & weather", icon: "calendar", group: "Personalization" },
    { key: "defaults", label: "Default applications", icon: "boxes", group: "Preferences", page: "DefaultApplications" },
    { key: "startup", label: "Startup applications", icon: "play", group: "Preferences", page: "StartupApplications" },
    { key: "notifications", label: "Notifications", icon: "bell", group: "Preferences" },
    { key: "lockScreen", label: "Lock screen", icon: "lock", group: "Preferences" },
    { key: "idle", label: "Idle & locking", icon: "clock", group: "Preferences" }
  ].filter(entry => entry.key !== "lockScreen" || hasLockAppearance)
  readonly property bool hasLockAppearance: Quickshell.env("XDG_SESSION_TYPE") === "wayland"
  function sidebarStatus(key) {
    switch (key) {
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
    interval: 32
    onTriggered: {
      if (window.visible && window.section === destination) window.revealField(key)
    }
  }

  title: "Quickshell System Settings"
  visible: false
  readonly property var targetScreen: screen
  implicitWidth: Math.max(420, Math.min(960, (targetScreen?.width ?? 1024) - 64))
  implicitHeight: Math.max(480, Math.min(760, (targetScreen?.height ?? 856) - 96))
  property int zoomPercent: 100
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
  color: Qt.rgba(controller.controlBackground.r, controller.controlBackground.g, controller.controlBackground.b, 1)
  onVisibleChanged: {
    if (!visible) {
      shortcutHelp.close()
      soundFileDialog.close()
      wallpaperFileDialog.close()
      wallpaperFolderDialog.close()
      service?.stopSoundPreview()
    }
  }

  Binding {
    when: !!window.controller.audioService
    target: window.controller.audioService
    property: "mixerSettingsActive"
    value: window.visible && window.section === "audio"
  }
  Process {
    id: advancedAudioSettings
    command: ["pavucontrol"]
  }

  function open(targetScreen) {
    visible = false
    navigation = [{ section }]
    position = 0
    if (targetScreen)
      screen = targetScreen
    minimized = false
    visible = true
    content.forceActiveFocus()
  }

  function showSetting(destination, key) {
    content.forceActiveFocus()
    navigate(destination)
    if (destination === "connectivity" && key && key !== "connectivity.wifiSuggestions")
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

  component Choice: SettingsChoice {
    id: choice
    controller: window.controller
    property var selectedValue
    signal chosen(var value)
    textRole: "label"
    valueRole: "value"
    currentIndex: model.findIndex(entry => entry.value === selectedValue)
    onActivated: chosen(currentValue)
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
      Repeater {
        model: [["Find settings", "Ctrl+F"], ["Back / forward", "Alt+← / →"],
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
      title: "Choose random wallpaper folder"
      onAccepted: {
        const path = decodeURIComponent(selectedFolder.toString().replace(/^file:\/\//, ""))
        window.controller.preferences.setValue("wallpaper.folder", path.startsWith(Quickshell.env("HOME") + "/")
          ? "~" + path.slice(Quickshell.env("HOME").length) : path)
      }
    }
    QtObject {
      id: wallpaperAction
      property string error: ""
      property string preview: ""
      property string dimensions: ""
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
          if (!code && !status && size && Number(size[2]) > 0)
            wallpaperAction.dimensions = size[1] + " × " + size[2] + " px · " + (Number(size[1]) / Number(size[2])).toFixed(2) + ":1"
        }
      }
      readonly property string localPreview: preview.startsWith("file:///") ? decodeURIComponent(preview.slice(7)) : ""
      onLocalPreviewChanged: inspectPreview()
      function inspectPreview() {
        dimensions = ""
        if (!localPreview || inspect.running) return
        imageInfo.path = localPreview
        inspect.running = true
      }
      property var recent: []
      readonly property string folder: window.controller.preferences.value("wallpaper.folder", "")
      readonly property string absolute: folder.replace(/^~(?=\/|$)/, Quickshell.env("HOME"))
      readonly property string folderUrl: absolute.startsWith("/") ? "file://" + absolute.split("/").map(encodeURIComponent).join("/") : ""
      property Process process: Process {
        stderr: StdioCollector { onStreamFinished: { if (text.trim()) wallpaperAction.error = text.trim() } }
        onExited: (code, status) => {
          if (code || status) {
            if (!wallpaperAction.error) wallpaperAction.error = "Could not apply the wallpaper."
            return
          }
          if (command[2] === "choose") {
            const url = command[3]
            wallpaperAction.recent = [url].concat(wallpaperAction.recent.filter(item => item !== url)).slice(0, 5)
          }
          wallpaperAction.preview = ""
        }
      }
      function run(action, path = "") {
        if (process.running) return
        error = ""
        process.command = ["python3", Quickshell.env("HOME") + "/dotfiles/linux/config/system-settings/wallpaper.py", action]
          .concat(path ? [path] : [])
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
    width: Math.min(1000, (parent.width - 32) / scale)
    height: (parent.height - 32) / scale
    spacing: 12
    Keys.onEscapePressed: window.visible = false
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
        applications: searching ? window.service?.applications ?? [] : []
        fields: window.supportedFields
        Layout.preferredWidth: Math.min(300, content.width * 0.44)
        Layout.fillWidth: content.width < 460
        onChosen: result => window.showSetting(result.section, result.key)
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
          border.width: closeButton.activeFocus ? 1 : 0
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
        Layout.preferredWidth: compact ? 48 : 216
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
                requested: (sidebar.compact || !!sectionButton.summary) && (sectionButton.hovered || sectionButton.activeFocus)
                text: [sectionButton.text, sectionButton.summary].filter(Boolean).join(" · ")
              }
              background: Rectangle {
                radius: 8
                color: window.sidebarSection === sectionButton.modelData.key ? window.controller.controlActive
                  : sectionButton.hovered ? window.controller.controlHover : "transparent"
                Behavior on color {
                  enabled: window.service?.reduceMotion === false
                  ColorAnimation { duration: 100 }
                }
                border.width: sectionButton.activeFocus ? 1 : 0
                border.color: window.controller.controlActiveIcon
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
                  visible: !sidebar.compact
                  Layout.fillWidth: !statusLabel.visible
                  text: sectionButton.text
                  font.pixelSize: Design.settings.label
                  font.bold: window.sidebarSection === sectionButton.modelData.key
                }
                Label {
                  id: statusLabel
                  visible: !sidebar.compact && !!text
                  Layout.fillWidth: true
                  Layout.preferredWidth: 1
                  text: sectionButton.summary
                  elide: Text.ElideRight
                  maximumLineCount: 1
                  wrapMode: Text.NoWrap
                  horizontalAlignment: Text.AlignRight
                  color: window.controller.controlSecondaryText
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
              { key: "monitors", label: "Arrangement & resolution" },
              { key: "display", label: "Brightness & night color" }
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
                color: window.section === displayTab.modelData.key ? window.controller.controlActive
                  : displayTab.hovered ? window.controller.controlHover : window.controller.controlSurface
                border.width: displayTab.activeFocus ? 2 : 1
                border.color: displayTab.activeFocus ? window.controller.controlActiveIcon : window.controller.controlSurfaceBorder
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
    spacing: 12
    Label {
      Layout.fillWidth: true
      visible: !window.displayPage
      text: window.sections.find(entry => entry.key === window.section)?.label || "Lock screen"
      font.pixelSize: Design.settings.title
      font.bold: true
    }
    SettingsScrollView {
      id: preferenceScroll
      Layout.fillWidth: true
      Layout.fillHeight: true
      Rectangle {
        id: matchOutline
        parent: preferenceScroll
        property real rowTop: 0
        y: rowTop - (preferenceScroll.flickable?.contentY ?? 0)
        z: 2
        color: "transparent"
        border.width: Design.stroke.focus
        border.color: window.controller.controlActiveIcon
        radius: Design.radius.control
        visible: matchTimeout.running
        Timer { id: matchTimeout; interval: 1400 }
      }
      Connections {
        target: window
        function onSectionChanged() { matchTimeout.stop(); preferenceScroll.resetPosition() }
        function onRevealField(key) {
          if (!key) preferenceScroll.resetPosition()
          if (key === "connectivity.wifiSuggestions") window.revealRow(connectivityPreferences)
        }
        function onRevealRow(row) {
          const view = preferenceScroll.flickable
          if (!view || !row.visible || view.moving) return
          const top = row.mapToItem(view.contentItem, 0, 0).y
          view.contentY = Math.max(view.originY, Math.min(top - 12, view.originY + view.contentHeight - view.height))
          const editor = preferencesPage.firstEditor(row)
          if (editor) editor.forceActiveFocus(Qt.ShortcutFocusReason)
          const point = row.mapToItem(view.contentItem, 0, 0)
          matchOutline.x = Math.max(0, point.x - 4)
          matchOutline.rowTop = point.y - 4
          matchOutline.width = Math.min(view.width, row.width + 8)
          matchOutline.height = row.height + 8
          matchTimeout.restart()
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
        spacing: 16
        Loader {
          id: desktopLoader
          Layout.fillWidth: true
          readonly property string page: window.sections.find(entry => entry.key === window.section)?.page ?? ""
          active: window.visible && !!page
          visible: active
          onPageChanged: if (page) setSource(page + ".qml", { settingsWindow: window })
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
        Label {
          Layout.fillWidth: true
          visible: window.section === "lockScreen"
          text: Quickshell.env("XDG_SESSION_TYPE") === "wayland"
            ? "Changes apply the next time you lock. The sample uses example content and approximate blur."
            : "These appearance controls apply to Hyprlock on Wayland. Your X11 locker remains unchanged."
          color: window.controller.controlSecondaryText
        }
        Loader {
          Layout.fillWidth: true
          active: window.visible && window.section === "lockScreen" && window.hasLockAppearance
          visible: active
          sourceComponent: LockSettingsPreview {
            controller: window.controller
            wallpaper: "file://" + Quickshell.env("HOME") + "/wallpaper.png"
          }
        }
        SettingsSubsection {
          Layout.fillWidth: true
          visible: window.section === "power" && window.controller.batteryAvailable
          title: "Battery"
          iconName: window.controller.batteryIcon()
          RowLayout {
            Label {
              text: window.controller.batteryPercentage + "%"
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
              color: window.controller.controlSecondaryText
            }
          }
          RowLayout {
            visible: !!window.controller.batteryTime && ["charging", "discharging"].includes(window.controller.batteryState)
            Label { Layout.fillWidth: true; text: window.controller.batteryState === "charging" ? "Estimated time to full" : "Estimated time remaining" }
            Label { text: window.controller.batteryTime }
          }
          RowLayout {
            visible: window.controller.batteryRateAvailable && ["charging", "discharging"].includes(window.controller.batteryState)
            Label { Layout.fillWidth: true; text: window.controller.batteryState === "charging" ? "Charging rate" : "Discharge rate" }
            Label { text: window.controller.batteryWatts.toFixed(1) + " W" }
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
        }
        SettingsSubsection {
          Layout.fillWidth: true
          visible: window.section === "power"
          title: "Power profile"
          iconName: "settings"
          Label {
            Layout.fillWidth: true
            text: window.controller.powerProfileAvailable && window.controller.powerProfile
              ? window.controller.powerProfile.replace(/-/g, " ") + " · Change in Control Center"
              : "Power profiles are unavailable."
          }
          Label {
            Layout.fillWidth: true
            text: window.controller.powerProfileDegradation
            visible: window.controller.powerProfileAvailable && text !== ""
            color: window.controller.controlWarningText
          }
          Label {
            Layout.fillWidth: true
            visible: !window.controller.batteryAvailable
            text: "No battery detected."
            color: window.controller.controlSecondaryText
          }
        }
        SettingsSubsection {
          Layout.fillWidth: true
          visible: window.section === "power" && window.controller.batteryAvailable
          title: "Battery warnings"
          iconName: "battery-warning"
          Label {
            Layout.fillWidth: true
            text: "Notify once at each level while discharging. Set percentages from highest to lowest."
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
        }
        SettingsSubsection {
          Layout.fillWidth: true
          visible: window.section === "connectivity"
          title: "Advanced Wi-Fi suggestions"
          iconName: "sliders"
          collapsible: true
          expanded: window.connectivityAdvanced
          onToggled: {
            preferenceScroll.preservePosition()
            window.connectivityAdvanced = !window.connectivityAdvanced
          }
          Label {
            Layout.fillWidth: true
            text: "Choose when to suggest a stronger network. Switching always requires confirmation."
            color: window.controller.controlSecondaryText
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
          title: "Advanced Bluetooth"
          iconName: "settings"
          Label { Layout.fillWidth: true; text: "Open Blueman for additional adapter and service controls." }
          SoundButton { text: "Advanced Bluetooth settings…"; onClicked: Quickshell.execDetached(["blueman-manager"]) }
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
        SettingsSubsection {
          Layout.fillWidth: true
          visible: window.section === "input" && Quickshell.env("XDG_SESSION_TYPE") === "x11"
            && (window.controller.preferences.x11Input.error !== "" || window.controller.preferences.x11Input.keys.length === 0)
          title: "Mouse & trackpad"
          iconName: "mouse"
          Label {
            Layout.fillWidth: true
            text: window.controller.preferences.x11Input.error || "No supported libinput pointing devices detected. Connect a mouse or trackpad to configure it."
            color: window.controller.controlSecondaryText
          }
        }
        Label {
          Layout.fillWidth: true
          visible: window.section === "input"
          text: "Pointer sensitivity and acceleration apply to both mouse and trackpad. Scrolling and tap settings are configured separately."
          color: window.controller.controlSecondaryText
        }
        SettingsSubsection {
          Layout.fillWidth: true
          visible: window.section === "wallpaper"
          title: wallpaperAction.preview ? "Wallpaper preview · Not applied" : "Saved wallpaper"
          iconName: "gallery-horizontal-end"
          Loader {
            Layout.fillWidth: true
            active: window.visible && window.section === "wallpaper" && !wallpaperAction.process.running
            Layout.preferredHeight: Math.min(240, width * 9 / 16)
            sourceComponent: Image {
              asynchronous: true
              cache: false
              sourceSize.width: 1024
              source: wallpaperAction.preview || "file://" + Quickshell.env("HOME") + "/wallpaper.png"
              fillMode: Image.PreserveAspectFit
              Accessible.name: wallpaperAction.preview ? "Selected wallpaper preview" : "Saved wallpaper preview"
              Label {
                anchors.centerIn: parent
                visible: parent.status === Image.Error
                text: "No preview available"
                color: window.controller.controlSecondaryText
              }
            }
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
            enabled: !wallpaperAction.process.running
            SoundButton { text: "Choose image…"; primary: !wallpaperAction.preview; onClicked: wallpaperFileDialog.open() }
            SoundButton {
              visible: !!wallpaperAction.preview
              text: "Apply wallpaper"
              primary: true
              onClicked: wallpaperAction.run("choose", wallpaperAction.preview)
            }
            SoundButton {
              visible: !!wallpaperAction.preview
              text: "Cancel"
              onClicked: { wallpaperAction.preview = ""; wallpaperAction.error = "" }
            }
            SoundButton { visible: !wallpaperAction.preview; text: "Restore saved wallpaper"; onClicked: wallpaperAction.run("restore") }
          }
          Label {
            Layout.fillWidth: true
            visible: text !== ""
            text: wallpaperAction.process.running ? "Applying wallpaper…" : wallpaperAction.error
            color: wallpaperAction.error ? window.controller.controlWarningText : window.controller.controlSecondaryText
          }
        }
        SettingsSubsection {
          Layout.fillWidth: true
          visible: window.section === "wallpaper" && !!wallpaperAction.folderUrl
          title: "Browse wallpaper folder"
          iconName: "gallery-horizontal-end"
          collapsible: true
          expanded: false
          onToggled: { preferenceScroll.preservePosition(); expanded = !expanded }
          Loader {
            Layout.fillWidth: true
            active: window.visible && parent.visible && window.section === "wallpaper" && !!wallpaperAction.folderUrl
            sourceComponent: WallpaperGallery {
              controller: window.controller
              enabled: !wallpaperAction.process.running
              folderUrl: wallpaperAction.folderUrl
              selected: wallpaperAction.preview
              recent: wallpaperAction.recent
              onPreview: url => {
                wallpaperAction.preview = url
                wallpaperAction.error = ""
                preferenceScroll.resetPosition()
              }
            }
          }
        }
        Repeater {
          model: {
            const groups = {
              display: [
                { title: "Brightness controls", icon: "sun", keys: ["display.linkBrightness", "display.brightnessStep", "display.lockBrightness"] },
                { title: "Night color", icon: "moon", keys: ["display.dayTemperature", "display.nightTemperature"] },
                { title: "Sunrise & sunset", icon: "globe", keys: ["display.latitude", "display.longitude"] },
                { title: "On-screen indicators", icon: "monitor", keys: ["display.osdDurationMs"] }
              ],
              wallpaper: [
                { title: "At login", icon: "monitor", keys: ["wallpaper.startupMode"] },
                { title: "Shuffle", icon: "gallery-horizontal-end", keys: ["wallpaper.folder"] }
              ],
              idle: [
                { title: "When inactive", icon: "clock", keys: ["idle.dimSeconds", "idle.lockSeconds", "idle.screenOffSeconds", "idle.x11LockSeconds", "idle.x11ScreenOffSeconds"] },
                { title: "Postpone locking", icon: "lock", keys: ["idle.deferFullscreen", "idle.deferMicrophone", "idle.deferCamera"] }
              ],
              lockScreen: [
                { title: "Wallpaper & backdrop", icon: "monitor", keys: ["lockScreen.wallpaperBlur", "lockScreen.wallpaperBlurPasses", "lockScreen.wallpaperBrightness"] },
                { title: "Greeting & daily content", icon: "user", keys: ["lockScreen.showGreeting", "lockScreen.showQuote", "lockScreen.showWeather"] },
                { title: "System status", icon: "gauge", keys: ["lockScreen.showBattery", "lockScreen.showNetwork", "lockScreen.showVpn", "lockScreen.showAudio", "lockScreen.showDnd"] },
                { title: "Privacy & security", icon: "lock", keys: ["lockScreen.showPrivacy", "lockScreen.showSecurity"] },
                { title: "Media", icon: "play", keys: ["lockScreen.showMedia", "lockScreen.showMediaArtwork"] }
              ],
              input: [
                { title: "Keyboard", icon: "keyboard", keys: ["input.repeatDelay", "input.repeatRate"] },
                { title: "Pointer", icon: "mouse", keys: ["input.sensitivity", "input.acceleration"] },
                { title: "Mouse", icon: "mouse", keys: ["input.naturalScroll"] },
                { title: "Trackpad", icon: "laptop", keys: ["input.touchpadNaturalScroll", "input.tapToClick", "input.disableWhileTyping"] }
              ],
              weather: [
                { title: "Clock & calendar", icon: "calendar", keys: ["clock.hourFormat", "clock.dateFormat", "clock.firstDay"] },
                { title: "Weather", icon: "cloud-sun", keys: ["weather.locationMode", "weather.city", "weather.units"] }
              ],
              desktop: [
                { title: "Bar appearance", icon: "layout-panel-top", keys: ["desktop.density"] },
                { title: "Panel interactions", icon: "mouse", keys: ["desktop.hoverPreviews", "desktop.hoverCloseDelayMs"] }
              ]
            }
            return (groups[window.section] || []).map(group => ({
              title: group.title, icon: group.icon,
              fields: group.keys.map(key => window.supportedFields.find(field => field.key === key)).filter(Boolean)
            })).filter(group => group.fields.length > 0)
          }
          delegate: SettingsSubsection {
            id: preferenceGroup
            required property var modelData
            Layout.fillWidth: true
            title: modelData.title
            iconName: modelData.icon
            Label {
              Layout.fillWidth: true
              visible: preferenceGroup.modelData.title === "When inactive"
              color: window.controller.controlSecondaryText
              text: {
                if (!visible) return ""
                const steps = preferenceGroup.modelData.fields.map(field => ({
                  seconds: window.controller.preferences.value(field.key, 0),
                  name: field.label.split(" after")[0]
                })).filter(step => step.seconds > 0).sort((a, b) => a.seconds - b.seconds)
                return ["Active"].concat(steps.map(step => {
                  const mins = Math.floor(step.seconds / 60)
                  const secs = step.seconds % 60
                  return [mins ? mins + " min" : "", secs ? secs + " sec" : "", step.name].filter(Boolean).join(" ")
                })).join("  →  ")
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
            Loader {
              Layout.fillWidth: true
              active: preferenceGroup.modelData.fields[0]?.key === "desktop.density"
              visible: active
              sourceComponent: GridLayout {
                id: samples
                columns: width >= 480 ? 2 : 1
                Repeater {
                  model: ["Comfortable", "Compact"]
                  delegate: ColumnLayout {
                    required property string modelData
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.alignment: Qt.AlignTop
                    Label { text: parent.modelData }
                    BarSettingsPreview {
                      Layout.fillWidth: true
                      controller: window.controller
                      compact: parent.modelData === "Compact"
                    }
                  }
                }
              }
            }
            Label {
              Layout.fillWidth: true
              visible: preferenceGroup.modelData.fields[0]?.key === "clock.hourFormat"
              horizontalAlignment: Text.AlignHCenter
              font.pixelSize: Design.typography.section
              text: visible ? Qt.formatTime(window.controller.currentDate,
                window.controller.preferences.value("clock.hourFormat", "24") === "12" ? "h:mm AP" : "HH:mm")
                + "  ·  " + Qt.formatDate(window.controller.currentDate,
                  window.controller.preferences.value("clock.dateFormat", "dd MMM - dddd")) : ""
            }
            Repeater {
              model: preferenceGroup.modelData.fields
              delegate: ColumnLayout {
                id: groupedField
                required property var modelData
                required property int index
                Layout.fillWidth: true
                visible: modelData.key !== "weather.city" || window.controller.preferences.value("weather.locationMode", "automatic") === "fixed"
                spacing: 12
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
              active: ["Keyboard", "Pointer"].includes(preferenceGroup.modelData.title)
              visible: active
              sourceComponent: InputTest {
                controller: window.controller
                keyboard: preferenceGroup.modelData.title === "Keyboard"
              }
            }
            Flow {
              Layout.fillWidth: true
              visible: preferenceGroup.modelData.fields[0]?.key === "wallpaper.folder"
              enabled: !wallpaperAction.process.running && window.controller.preferences.ready && !window.controller.preferences.busy
              spacing: 8
              SoundButton { text: "Choose folder…"; onClicked: wallpaperFolderDialog.open() }
              SoundButton { text: "Shuffle now"; onClicked: wallpaperAction.run("random") }
            }
          }
        }
        Flow {
          Layout.fillWidth: true
          visible: ["lockScreen", "idle"].includes(window.section)
          spacing: 8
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
          title: "Advanced audio"
          iconName: "sliders"
          Label {
            Layout.fillWidth: true
            text: "Open pavucontrol for speaker testing and additional hardware controls."
            color: window.controller.controlSecondaryText
          }
          SoundButton {
            text: "Advanced audio settings…"
            onClicked: advancedAudioSettings.running = true
          }
        }
      }
    }
    RowLayout {
      Layout.fillWidth: true
      visible: !!edits.message
      Label {
        Layout.fillWidth: true
        text: edits.ready && !edits.canUndo && !edits.canRedo && (edits.last || edits.next)
          ? "Settings changed elsewhere." : edits.message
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

  component PreferenceField: ColumnLayout {
    id: preferenceRow
    Connections {
      target: window
      function onRevealField(key) {
        if (key === preferenceRow.modelData.key) window.revealRow(preferenceRow)
      }
    }
    required property var modelData
    readonly property var currentValue: window.controller.preferences.value(modelData.key, "")
    readonly property bool duration: modelData.key.startsWith("idle.") && modelData.kind === "number"
    readonly property string unit: modelData.kind === "number" ? (modelData.label.match(/\((%|ms|K|seconds)\)$/)?.[1] ?? "") : ""
    readonly property string help: ({
      "input.naturalScroll": "Move content in the direction you turn the mouse wheel.",
      "input.touchpadNaturalScroll": "Move content in the same direction as your fingers.",
      "input.disableWhileTyping": "Ignore accidental touchpad input while you type.",
      "display.linkBrightness": "Brightness keys also adjust the keyboard and supported external displays.",
      "idle.deferMicrophone": "Postpone automatic locking while an app uses the microphone.",
      "idle.deferCamera": "Postpone automatic locking while an app uses the camera."
    })[modelData.key] ?? ""
    readonly property bool modified: modelData.resetValue !== undefined && currentValue !== modelData.resetValue
    Keys.onPressed: event => {
      if (event.key === Qt.Key_R && event.modifiers === (Qt.ControlModifier | Qt.ShiftModifier) && modified && enabled) {
        event.accepted = true
        edits.edit(modelData, modelData.resetValue)
      }
    }
    property string problem: ""
    readonly property string dependency: modelData.key === "lockScreen.showMediaArtwork"
      && !window.controller.preferences.value("lockScreen.showMedia", true) ? "Enable media title and artist to show artwork."
      : modelData.key === "connectivity.bluetoothBatteryThreshold"
        && !window.controller.preferences.value("connectivity.bluetoothBatteryAlerts", true) ? "Enable Bluetooth battery alerts to change this level." : ""
    function submit(text, unit = 1) {
      problem = Input.validate(modelData, text, window.controller.preferences.data, unit)
      if (problem) return false
      const value = modelData.kind === "number" ? Number(text) * unit : text.trim()
      if (value !== currentValue) edits.edit(modelData, value)
      return true
    }
    onCurrentValueChanged: problem = ""
    readonly property var rangeLabels: ({
      "input.sensitivity": ["Slow", "Fast", 0.01],
      "input.repeatDelay": ["Short", "Long", 10],
      "input.repeatRate": ["Slow", "Fast", 1],
      "display.dayTemperature": ["Warm", "Cool", 100],
      "display.nightTemperature": ["Warm", "Cool", 100]
    })[modelData.key]
    Layout.fillWidth: true
    spacing: 6
    enabled: window.controller.preferences.ready && !window.controller.preferences.busy && !dependency
    Loader {
      Layout.fillWidth: true
      active: preferenceRow.modelData.kind === "boolean"
      visible: active
      focus: true
      sourceComponent: Toggle {
        text: preferenceRow.modelData.label
        checked: preferenceRow.currentValue === true
        description: preferenceRow.help || (preferenceRow.modelData.key === "desktop.hoverPreviews"
          ? "Calendar, connectivity, audio, reviews and Control Center. Notification history and privacy indicators remain available on hover."
          : preferenceRow.modelData.key === "display.linkBrightness" ? "When setting laptop brightness, also set keyboard and DDC-capable external displays to the same percentage. Enabling this does not immediately change any device."
          : preferenceRow.modelData.key === "connectivity.bluetoothBatteryAlerts" ? "Warn once per device below the selected threshold. Disconnecting or recovering above the threshold rearms alerts; existing notification policies still apply."
          : window.section === "lockScreen" ? "Changes apply on the next lock. Hiding a widget removes its label or image and stops its helper from running. Authentication, date/time and explicit locking are unchanged."
          : window.section === "connectivity" ? "Only offers a stronger saved network on the same adapter. Clicking Switch rechecks your current preferences and network availability." : "")
        showHint: !preferenceRow.help
        onClicked: edits.edit(preferenceRow.modelData, !preferenceRow.currentValue)
      }
    }
    Loader {
      Layout.fillWidth: true
      active: preferenceRow.duration
      visible: active
      focus: true
      sourceComponent: ColumnLayout {
        id: durationEditor
        readonly property var field: preferenceRow.modelData
        readonly property string label: field.label.split(" (")[0]
        readonly property int unit: field.key === "idle.x11LockSeconds" ? 60 : 1
        readonly property var presets: [0, 30, 60, 120, 300, 600, 900, 1200, 1800, 3600, 7200]
          .filter(seconds => seconds >= field.values[0] && seconds <= field.values[1])
        property bool editingCustom: false
        readonly property bool custom: editingCustom || !presets.includes(preferenceRow.currentValue)
        SettingsGrid {
          id: durationGrid
          Layout.fillWidth: true
          Label { text: durationEditor.label; Layout.fillWidth: true }
          Choice {
            Layout.alignment: Qt.AlignRight
            Layout.fillWidth: !durationGrid.inlineEditors
            Accessible.name: durationEditor.label
            model: durationEditor.presets.map(seconds => ({
              value: seconds,
              label: seconds === 0 ? "Never" : seconds < 60 ? seconds + " seconds"
                : seconds === 60 ? "1 minute" : seconds < 3600 ? seconds / 60 + " minutes"
                : seconds === 3600 ? "1 hour" : seconds / 3600 + " hours"
            })).concat([{ value: -1, label: "Custom…" }])
            selectedValue: durationEditor.custom ? -1 : preferenceRow.currentValue
            onChosen: value => {
              preferenceRow.problem = ""
              durationEditor.editingCustom = value === -1
              if (value === -1) customDelay.forceActiveFocus()
              else if (value !== preferenceRow.currentValue)
                edits.edit(durationEditor.field, value)
            }
          }
        }
        RowLayout {
          visible: durationEditor.custom
          Layout.alignment: Qt.AlignRight
          SettingsTextField {
            id: customDelay
            invalid: !!preferenceRow.problem
            controller: window.controller
            Layout.preferredWidth: 96
            Accessible.name: durationEditor.label + " in " + delayUnit.text
            text: String(preferenceRow.currentValue / durationEditor.unit)
            onTextEdited: preferenceRow.problem = ""
            onEditingFinished: {
              if (preferenceRow.submit(text, durationEditor.unit))
                text = Qt.binding(() => String(preferenceRow.currentValue / durationEditor.unit))
            }
          }
          Label { id: delayUnit; text: durationEditor.unit === 60 ? "minutes" : "seconds" }
        }
      }
    }
    Loader {
      Layout.fillWidth: true
      active: preferenceRow.modelData.kind !== "boolean" && !preferenceRow.duration
      visible: active
      focus: true
      sourceComponent: GridLayout {
        id: fieldLayout
        readonly property bool density: preferenceRow.modelData.key === "desktop.density"
        readonly property real editorWidth: density ? 244 : preferenceRow.modelData.kind === "choice"
          ? Math.max(140, ...preferenceRow.modelData.values.map(value => fieldMetrics.advanceWidth(labelFor(value)) + 56))
          : preferenceRow.modelData.kind === "number"
          ? Math.max(112, ...preferenceRow.modelData.values.map(value => fieldMetrics.advanceWidth(String(value) + preferenceRow.unit) + 36))
          : Math.max(180, fieldMetrics.advanceWidth(String(preferenceRow.currentValue)) + 28)
        readonly property bool inlineEditor: width >= labelMetrics.advanceWidth(preferenceRow.modelData.label) + editorWidth + 16
        FontMetrics { id: labelMetrics; font.family: window.controller.fontFamily; font.pixelSize: Design.settings.label }
        columns: inlineEditor ? 2 : 1
        columnSpacing: 16
        rowSpacing: 6
        FontMetrics {
          id: fieldMetrics
          font.family: window.controller.fontFamily
          font.pixelSize: 12
        }
        Label {
          Layout.fillWidth: true
          text: preferenceRow.unit ? preferenceRow.modelData.label.split(" (")[0] : preferenceRow.modelData.label
          font.pixelSize: Design.settings.label
        }
        function labelFor(value) { return preferenceRow.choiceLabel(value) }
        Loader {
          Layout.fillWidth: !fieldLayout.inlineEditor
          Layout.preferredWidth: fieldLayout.inlineEditor ? fieldLayout.editorWidth : -1
          Layout.alignment: Qt.AlignRight
          focus: true
          sourceComponent: fieldLayout.density ? densityEditor : preferenceRow.modelData.kind === "choice" ? choiceEditor : textEditor
        }
        Component {
          id: densityEditor
          RowLayout {
            spacing: Design.spacing.tight
            Repeater {
              model: preferenceRow.modelData.values
              delegate: SoundButton {
                required property string modelData
                Layout.fillWidth: true
                Layout.preferredWidth: 1
                text: fieldLayout.labelFor(modelData)
                primary: modelData === preferenceRow.currentValue
                Accessible.role: Accessible.RadioButton
                Accessible.checked: primary
                onClicked: if (!primary) edits.edit(preferenceRow.modelData, modelData)
              }
            }
          }
        }
        Component {
          id: choiceEditor
          Choice {
            model: preferenceRow.modelData.values.map(value => ({ label: fieldLayout.labelFor(value), value }))
            selectedValue: preferenceRow.currentValue
            Accessible.name: preferenceRow.modelData.label
            onChosen: value => edits.edit(preferenceRow.modelData, value)
          }
        }
        Component {
          id: textEditor
          SettingsTextField {
            unit: preferenceRow.unit
            invalid: !!preferenceRow.problem
            Accessible.description: preferenceRow.problem
            controller: window.controller
            text: String(preferenceRow.currentValue)
            color: window.controller.controlPrimaryText
            selectionColor: window.controller.controlActive
            selectedTextColor: window.controller.controlPrimaryText
            font.family: window.controller.fontFamily
            font.pixelSize: 12
            Accessible.name: preferenceRow.modelData.label
            onTextEdited: preferenceRow.problem = ""
            onEditingFinished: {
              if (preferenceRow.submit(text))
                text = Qt.binding(() => String(preferenceRow.currentValue))
            }
          }
        }
      }
    }
    Loader {
      Layout.fillWidth: true
      active: !!preferenceRow.rangeLabels
      visible: active
      focus: true
      sourceComponent: ColumnLayout {
        spacing: Design.spacing.tight
        RowLayout {
          Label { text: preferenceRow.rangeLabels[0]; color: window.controller.controlSecondaryText }
          Label {
            Layout.fillWidth: true
            horizontalAlignment: Text.AlignHCenter
            text: adjustment.pressed ? String(adjustment.rounded) : ""
          }
          Label { text: preferenceRow.rangeLabels[1]; color: window.controller.controlSecondaryText }
        }
        Controls.Slider {
        id: adjustment
        Layout.fillWidth: true
        from: preferenceRow.modelData.values[0]
        to: preferenceRow.modelData.values[1]
        stepSize: preferenceRow.rangeLabels[2]
        snapMode: Controls.Slider.SnapAlways
        value: Number(preferenceRow.currentValue)
        readonly property real rounded: Number(value.toFixed(2))
        Accessible.name: preferenceRow.modelData.label
        Accessible.description: rounded + " " + preferenceRow.unit + ". Range: " + from + " to " + to
        property bool edited: false
        function commit() {
          if (edited && visible && enabled && rounded !== preferenceRow.currentValue)
            edits.edit(preferenceRow.modelData, rounded)
          edited = false
        }
        onPressedChanged: {
          if (!pressed) commit()
        }
        onMoved: {
          edited = true
          if (!pressed) commit()
        }
        background: Rectangle {
          x: adjustment.leftPadding
          y: adjustment.topPadding + adjustment.availableHeight / 2 - height / 2
          width: adjustment.availableWidth
          height: 6
          radius: 3
          color: window.controller.controlSliderTrack
          Rectangle {
            width: adjustment.visualPosition * parent.width
            height: parent.height
            radius: 3
            color: window.controller.controlActiveIcon
          }
        }
        handle: Rectangle {
          x: adjustment.leftPadding + adjustment.visualPosition * (adjustment.availableWidth - width)
          y: adjustment.topPadding + adjustment.availableHeight / 2 - height / 2
          implicitWidth: 18
          implicitHeight: 18
          radius: 9
          color: window.controller.controlPrimaryText
          border.width: adjustment.activeFocus ? 2 : 0
          border.color: window.controller.controlActiveIcon
        }
        }
      }
    }
    Label {
      Layout.fillWidth: true
      text: preferenceRow.problem || preferenceRow.dependency || preferenceRow.help
      visible: !!text
      color: preferenceRow.problem ? window.controller.controlWarningText : window.controller.controlSecondaryText
    }
    function choiceLabel(value) {
      const labels = {
        automatic: "Automatic (IP location)", fixed: "Fixed city",
        metric: "Celsius · metres/second", imperial: "Fahrenheit · miles/hour",
        flat: "Off (flat)", adaptive: "Adaptive", comfortable: "Comfortable", compact: "Compact",
        random: "Random from folder", restore: "Restore saved image",
        "24": "24-hour", "12": "12-hour", "0": "Sunday", "1": "Monday"
      }
      return modelData.key === "clock.dateFormat"
        ? Qt.formatDate(new Date(), String(value)) : labels[String(value)] || String(value)
    }
    Loader {
      Layout.alignment: Qt.AlignRight
      active: preferenceRow.modified
      visible: active
      sourceComponent: SoundButton {
        readonly property var value: preferenceRow.modelData.resetValue
        readonly property string target: preferenceRow.duration ? value / 60 + " minutes"
          : preferenceRow.modelData.kind === "choice" ? preferenceRow.choiceLabel(value)
          : typeof value === "boolean" ? (value ? "On" : "Off") : String(value) + (preferenceRow.unit ? " " + preferenceRow.unit : "")
        implicitHeight: 28
        verticalPadding: 4
        iconName: "refresh-cw"
        text: "Reset to " + target
        description: "Reset " + preferenceRow.modelData.label + " to " + target + " (Ctrl+Shift+R)"
        quiet: true
        onClicked: edits.edit(preferenceRow.modelData, value)
      }
    }
    PreferenceStatus { controller: window.controller; preferences: window.controller.preferences; keys: [preferenceRow.modelData.key] }
  }

  component SettingsSubsection: SettingsSection {
    controller: window.controller
  }

}
