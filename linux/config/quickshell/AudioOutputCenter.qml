pragma ComponentBehavior: Bound

import Quickshell
import Quickshell.Services.Pipewire
import QtQuick
import "DesignTokens.js" as Design
import QtQuick.Controls as Controls

Scope {
  id: popup

  required property var controller
  required property var panel
  required property var service
  required property var trigger
  property bool pinned: false
  property string expandedDevice: ""
  readonly property bool reducedMotion: controller.notificationService?.reduceMotion ?? true
  property bool closing: false
  property bool promotionPending: false
  property var promotionSnapshot: null
  property var promotionWindow: null
  property int pinRequest: 0
  property bool _audioPanelActive: false
  readonly property bool visible: preview.visible || pinnedPopup.visible
  readonly property real width: Math.max(1, Math.min(432, (panel.screen ? panel.screen.width : panel.width) - 24))
  readonly property real availableHeight: Math.max(1, (panel.screen ? panel.screen.height : 768) - panel.height - 24)
  readonly property real height: Math.min(availableHeight, sections.implicitHeight + 32)

  PwNodePeakMonitor {
    id: microphonePeak
    node: popup.visible && popup.controller.microphoneAvailable ? popup.controller.defaultMicrophone : null
    enabled: popup.visible && popup.controller.microphoneAvailable && !popup.controller.microphoneMuted
  }

  function openPinned(request) {
    if (request !== popup.pinRequest)
      return
    if (popup.pinned && !popup.closing)
      pinnedPopup.open()
    popup.promotionPending = false
  }

  function requestOpen(pin = false) {
    if (!pin && popup.closing && popup.pinned)
      return
    const fresh = !popup.visible && !popup.pinned
    popup.cancelClose()
    popup.closing = false
    if (fresh)
      popup.service.refresh(true)

    if (pin || popup.pinned) {
      popup.pinned = true
      if (pinnedPopup.visible || popup.promotionPending)
        return
      popup.promotionPending = true
      const request = ++popup.pinRequest
      if (preview.visible) {
        content.animate(true)
        const captured = content.grabToImage(result => {
          if (request !== popup.pinRequest || !popup.pinned || popup.closing)
            return
          popup.promotionSnapshot = result
        })
        if (!captured) {
          popup.promotionPending = false
          popup.pinned = false
        }
      } else {
        Qt.callLater(popup.openPinned, request)
      }
    } else {
      preview.visible = true
      content.animate(true)
    }
  }

  function requestClose(immediate = false) {
    popup.pinRequest++
    popup.promotionPending = false
    popup.promotionSnapshot = null
    popup.promotionWindow = null
    popup.closing = true
    popup.cancelClose()
    if (pinnedPopup.visible)
      pinnedPopup.close(immediate)
    else
      popup.pinned = false
    if (immediate) {
      preview.visible = false
    } else if (preview.visible) {
      content.animate(false)
    }
  }

  function scheduleClose() {
    if (!popup.pinned)
      closeTimer.restart()
  }

  function cancelClose() {
    closeTimer.stop()
  }

  onVisibleChanged: {
    if (visible && !popup._audioPanelActive) {
      popup._audioPanelActive = true
      popup.service.panelOpened()
    } else if (!visible && popup._audioPanelActive) {
      popup._audioPanelActive = false
      popup.service.panelClosed()
      closeTimer.stop()
      popup.pinRequest++
      popup.promotionPending = false
      popup.promotionSnapshot = null
      popup.promotionWindow = null
      content.reset()
      popup.expandedDevice = ""
      deviceScroll.contentY = 0
    }
  }

  Component.onDestruction: {
    if (popup._audioPanelActive)
      popup.service.panelClosed()
  }

  component Label: Text {
    color: popup.controller.controlSecondaryText
    font.family: popup.controller.fontFamily
    font.pixelSize: 11
    textFormat: Text.PlainText
    elide: Text.ElideRight
  }

  component DevicePicker: Column {
    id: picker
    required property string label
    required property var choices
    required property string selected
    required property string pending
    required property bool muted
    readonly property var device: choices.find(option => option.name === selected)
    readonly property bool selectable: choices.length > (device ? 1 : 0)
    readonly property bool expanded: selectable && popup.expandedDevice === label
    property string requestedDevice: ""
    signal interacted()
    signal chosen(var option)
    width: parent.width
    spacing: 4
    onSelectableChanged: if (!selectable && popup.expandedDevice === label) popup.expandedDevice = ""
    onPendingChanged: {
      if (!pending && requestedDevice) {
        if (requestedDevice === selected) {
          popup.expandedDevice = ""
          if (popup.pinned) summary.forceActiveFocus()
        }
        requestedDevice = ""
      }
    }

    Label {
      width: parent.width
      text: picker.label.toUpperCase() + (picker.muted ? "  ·  Muted" : "")
      font.weight: Font.DemiBold
    }

    DeviceRow {
      id: summary
      owner: picker
      heading: true
      option: picker.device
      onClicked: {
        picker.interacted()
        popup.expandedDevice = picker.expanded ? "" : picker.label
      }
    }
    Repeater {
      model: picker.expanded ? picker.choices : []
      delegate: DeviceRow {
        required property var modelData
        owner: picker
        option: modelData
        onClicked: {
          if (current) {
            summary.forceActiveFocus()
            popup.expandedDevice = ""
          } else {
            picker.requestedDevice = option.name
            picker.chosen(option)
          }
        }
      }
    }
    Label {
      width: parent.width
      visible: !!picker.pending
      text: "Switching to " + (picker.choices.find(item => item.name === picker.pending)?.description || picker.label) + "…"
      wrapMode: Text.Wrap
      elide: Text.ElideNone
    }
  }

  component DeviceRow: Controls.AbstractButton {
    id: row
    required property var owner
    required property var option
    property bool heading: false
    readonly property bool current: !!option && option.name === owner.selected
    width: parent.width
    height: Math.max(40, identity.implicitHeight + 12)
    enabled: heading ? owner.selectable : !popup.service.busy
    hoverEnabled: true
    focusPolicy: popup.pinned ? Qt.StrongFocus : Qt.NoFocus
    Accessible.name: owner.label + ": " + deviceName.text + (current ? ", default" : "")
    Accessible.onPressAction: click()
    Keys.onReturnPressed: event => { if (!event.isAutoRepeat) click() }
    onActiveFocusChanged: {
      if (!activeFocus) return
      const top = mapToItem(deviceSections, 0, 0).y
      if (top < deviceScroll.contentY) deviceScroll.contentY = top
      else if (top + height > deviceScroll.contentY + deviceScroll.height)
        deviceScroll.contentY = top + height - deviceScroll.height
    }
    background: Rectangle {
      radius: 10
      color: !row.heading && row.current ? popup.controller.controlActive
        : row.hovered && row.enabled ? popup.controller.controlHover : "transparent"
      border.width: row.visualFocus ? 2 : 0
      border.color: popup.controller.controlActiveIcon
    }
    LucideIcon {
      x: 8
      anchors.verticalCenter: parent.verticalCenter
      width: 20
      height: 20
      color: popup.controller.controlSecondaryText
      source: popup.controller.icon(row.option?.iconName || (row.owner.label === "Output" ? "speaker" : "mic"))
    }
    Column {
      id: identity
      x: 38
      width: parent.width - 70
      anchors.verticalCenter: parent.verticalCenter
      Label {
        id: deviceName
        width: parent.width
        font.pixelSize: row.heading ? 14 : 12
        font.weight: row.heading ? Font.DemiBold : Font.Normal
        color: popup.controller.controlPrimaryText
        elide: Text.ElideNone
        wrapMode: Text.Wrap
        text: row.option?.description || (popup.service.loading ? "Loading…" : "No default device")
      }
      Label {
        width: parent.width
        text: row.option?.bus === "usb" ? "USB" : row.option?.bus === "bluetooth" ? "Bluetooth" : ""
        visible: !!text && !deviceName.text.toLowerCase().includes(text.toLowerCase())
      }
    }
    LucideIcon {
      anchors.right: parent.right
      anchors.rightMargin: 8
      anchors.verticalCenter: parent.verticalCenter
      width: 16
      height: 16
      visible: row.heading ? row.owner.selectable : row.current
      rotation: row.heading ? (row.owner.expanded ? -90 : 90) : 0
      source: popup.controller.icon(row.heading ? "chevron-right" : "circle-check")
      color: row.heading ? popup.controller.controlSecondaryText : popup.controller.controlActiveIcon
    }
  }

  component VolumeControl: Column {
    id: volumeControl
    required property string title
    required property string iconName
    required property bool muted
    required property real volume
    signal volumeEdited(real value)
    signal muteRequested()
    width: parent.width
    spacing: 2
    opacity: enabled ? 1 : 0.55

    Item {
      width: parent.width
      height: 36

      SoundAction {
        width: 36
        text: ""
        accessibleName: (volumeControl.muted ? "Unmute " : "Mute ") + volumeControl.title.toLowerCase()
        iconName: volumeControl.iconName
        active: volumeControl.muted
        onActivated: volumeControl.muteRequested()
      }

      Controls.Slider {
        id: volumeSlider
        anchors.left: parent.left
        anchors.leftMargin: 44
        opacity: volumeControl.muted ? 0.55 : 1
        anchors.right: percentage.left
        anchors.rightMargin: 10
        height: parent.height
        from: 0
        to: 100
        value: volumeControl.volume
        stepSize: 1
        focusPolicy: popup.pinned ? Qt.StrongFocus : Qt.NoFocus
        Accessible.name: volumeControl.title + " volume"
        onMoved: volumeControl.volumeEdited(value)

        background: Rectangle {
          x: volumeSlider.leftPadding
          y: (volumeSlider.height - height) / 2
          width: volumeSlider.availableWidth
          height: 8
          radius: 4
          color: popup.controller.controlSliderTrack
          Rectangle {
            width: volumeSlider.visualPosition * parent.width
            height: parent.height
            radius: parent.radius
            color: popup.controller.controlSliderFill
          }
        }
        handle: Rectangle {
          x: volumeSlider.leftPadding + volumeSlider.visualPosition * (volumeSlider.availableWidth - width)
          y: (volumeSlider.height - height) / 2
          width: 14
          height: 14
          radius: 7
          color: popup.controller.controlSliderFill
          border.width: volumeSlider.activeFocus ? 2 : 0
          border.color: popup.controller.controlActiveIcon
        }
      }

      Label {
        id: percentage
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        width: 44
        horizontalAlignment: Text.AlignRight
        text: volumeControl.enabled ? Math.round(volumeControl.volume) + "%" : "—"
      }
    }
  }

  component SoundAction: Item {
    id: action
    required property string text
    required property string iconName
    property string accessibleName: text
    property bool active: false
    signal activated()
    width: parent.width
    height: 36
    activeFocusOnTab: popup.pinned && enabled
    Accessible.role: Accessible.Button
    Accessible.name: accessibleName
    SettingsHint {
      controller: popup.controller
      text: action.accessibleName
      requested: (!action.text || actionLabel.truncated) && (actionArea.containsMouse || action.activeFocus)
    }
    Accessible.onPressAction: action.activate()
    Keys.onReturnPressed: event => { if (!event.isAutoRepeat) action.activate() }
    Keys.onSpacePressed: event => { if (!event.isAutoRepeat) action.activate() }
    function activate() {
      if (!action.enabled)
        return
      popup.requestOpen(true)
      action.activated()
    }
    Rectangle {
      anchors.fill: parent
      radius: 14
      color: action.active ? popup.controller.controlActive
        : actionArea.containsMouse ? popup.controller.controlHover : popup.controller.controlSurface
      border.width: action.activeFocus ? 2 : 1
      border.color: action.activeFocus ? popup.controller.controlActiveIcon : popup.controller.controlSurfaceBorder
    }
    Row {
      anchors.fill: parent
      anchors.margins: 10
      spacing: 8
      LucideIcon {
        anchors.verticalCenter: parent.verticalCenter
        color: action.active ? popup.controller.controlPrimaryText : popup.controller.controlSecondaryText
        height: 17
        source: popup.controller.icon(action.iconName)
        width: 17
      }
      Label {
        id: actionLabel
        visible: !!action.text
        anchors.verticalCenter: parent.verticalCenter
        text: action.text
        color: action.enabled ? popup.controller.controlPrimaryText : popup.controller.controlSecondaryText
        font.pixelSize: 12
        width: parent.width - 25
      }
    }
    MouseArea {
      id: actionArea
      anchors.fill: parent
      cursorShape: Qt.PointingHandCursor
      hoverEnabled: true
      onClicked: action.activate()
    }
  }

  MorphPreview {
    id: preview
    surface: content
    window: popup.panel.previewWindow

    Image {
      anchors.fill: parent
      source: popup.promotionSnapshot ? popup.promotionSnapshot.url : ""
      visible: popup.promotionSnapshot !== null
      z: 1
      onStatusChanged: {
        if (status === Image.Ready)
          Qt.callLater(popup.openPinned, popup.pinRequest)
      }
    }
  }

  Connections {
    target: popup.promotionWindow
    function onFrameSwapped() {
      if (pinnedPopup.visible && popup.promotionSnapshot) {
        preview.visible = false
        popup.promotionSnapshot = null
        popup.promotionWindow = null
      }
    }
  }

  MorphPopup {
    id: pinnedPopup
    surface: content
    grabFocus: true

    function open() {
      pinnedPopup.visible = true
      if (popup.promotionSnapshot) {
        popup.promotionWindow = content.nativeWindow
        preview.contentItem.Window.window.raise()
      }
      content.forceActiveFocus()
      content.animate(true)
    }

    function close(immediate = true) {
      preview.visible = !immediate && !popup.reducedMotion
      popup.pinned = false
      pinnedPopup.visible = false
      popup.promotionSnapshot = null
      popup.promotionWindow = null
    }
    onVisibleChanged: if (!visible && popup.pinned) popup.requestClose(true)
  }

  Timer {
    id: closeTimer
    interval: popup.controller.preferences.value("desktop.hoverCloseDelayMs", 600)
    onTriggered: {
      if (!popup.pinned && !content.overTrigger)
        popup.requestClose()
    }
  }

  BarMorph {
    id: content
    host: popup
    previewWindow: preview
    pinnedWindow: pinnedPopup
    bodyLeft: Math.max(12, Math.min(host.panel.width - host.width - 12, Math.round(capsule.x + (capsule.width - host.width) / 2)))
    HoverHandler {
      onHoveredChanged: {
        if (hovered)
          popup.cancelClose()
        else
          popup.scheduleClose()
      }
    }
  }

  FocusScope {
    parent: content.contentItem
    width: popup.width
    height: popup.height
    focus: popup.pinned
    Keys.onEscapePressed: function(event) {
      popup.requestClose()
      event.accepted = true
    }

    Column {
      id: sections
      x: 16
      y: 16
      width: parent.width - 32
      spacing: 10

      Row {
        id: headerRow

        width: parent.width
        height: 32
        spacing: 8

        Label {
          anchors.verticalCenter: parent.verticalCenter
          color: popup.controller.controlPrimaryText
          font.pixelSize: Design.typography.heading
          text: "Sound"
          width: parent.width - closeButton.width - settingsButton.width - parent.spacing * 2
        }

        HeaderSettingsButton {
          id: settingsButton
          controller: popup.controller
          description: "Sound settings"
          keyboardEnabled: popup.pinned
          onActivated: popup.controller.openSystemSettings(popup.panel.screen, "audio")
        }

        Item {
          id: closeButton

          width: 32
          height: 32
          activeFocusOnTab: popup.pinned
          Accessible.role: Accessible.Button
          Accessible.name: "Close Sound"
          Accessible.onPressAction: popup.requestClose()
          Keys.onReturnPressed: popup.requestClose()
          Keys.onSpacePressed: popup.requestClose()

          Rectangle {
            anchors.fill: parent
            color: closeArea.containsMouse ? popup.controller.controlHover : popup.controller.controlSurface
            border.width: closeButton.activeFocus ? 2 : 0
            border.color: popup.controller.controlActiveIcon
            radius: 10
          }

          LucideIcon {
            anchors.centerIn: parent
            width: 16
            height: 16
            source: popup.controller.icon("x")
            color: popup.controller.controlSecondaryText
          }

          MouseArea {
            id: closeArea
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            hoverEnabled: true
            onClicked: popup.requestClose()
          }
        }
      }

      Flickable {
        id: deviceScroll

        width: parent.width
        height: Math.max(1, Math.min(deviceSections.implicitHeight,
          popup.availableHeight - 32 - sections.spacing - 32))
        contentWidth: width
        contentHeight: deviceSections.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        flickableDirection: Flickable.VerticalFlick
        Controls.ScrollBar.vertical: Controls.ScrollBar {
          policy: Controls.ScrollBar.AsNeeded
        }

        Column {
          id: deviceSections
          width: deviceScroll.contentHeight > deviceScroll.height ? deviceScroll.width - 12 : deviceScroll.width
          spacing: 12

          Label {
            width: parent.width
            visible: text !== ""
            text: popup.service.error
            color: popup.controller.urgent
            elide: Text.ElideNone
            wrapMode: Text.Wrap
          }

          Rectangle {
            width: parent.width
            height: volumeControls.implicitHeight + 28
            radius: 18
            color: popup.controller.controlSurface

            Column {
              id: volumeControls
              x: 14
              y: 14
              width: parent.width - 28
              spacing: 8

              DevicePicker {
                choices: popup.service.outputs
                selected: popup.service.defaultSink
                pending: popup.service.pendingSink
                muted: popup.controller.audioAvailable && popup.controller.audioMuted
                label: "Output"
                onInteracted: popup.requestOpen(true)
                onChosen: option => popup.service.setDefaultSink(option.name)
              }

              VolumeControl {
                title: "Output"
                enabled: popup.controller.audioAvailable
                iconName: popup.controller.audioIcon()
                muted: popup.controller.audioMuted
                volume: popup.controller.audioVolume
                onVolumeEdited: value => popup.controller.setAudioVolume(value)
                onMuteRequested: popup.controller.toggleAudio()
              }

              Label {
                width: parent.width
                visible: !!text
                font.pixelSize: 12
                wrapMode: Text.Wrap
                elide: Text.ElideNone
                text: popup.service.playbackApplications.map(app =>
                  app.name + " → " + app.outputDescription).join("\n")
              }
            }
          }

          Rectangle {
            width: parent.width
            height: inputControls.implicitHeight + 28
            radius: 18
            color: popup.controller.controlSurface

            Column {
              id: inputControls
              x: 14
              y: 14
              width: parent.width - 28
              spacing: 8

              DevicePicker {
                choices: popup.service.inputs
                selected: popup.service.defaultSource
                pending: popup.service.pendingSource
                muted: popup.controller.microphoneAvailable && popup.controller.microphoneMuted
                label: "Microphone"
                onInteracted: popup.requestOpen(true)
                onChosen: option => popup.service.setDefaultSource(option.name)
              }

              VolumeControl {
                title: "Microphone"
                enabled: popup.controller.microphoneAvailable
                iconName: popup.controller.microphoneMuted ? "mic-off" : "mic"
                muted: popup.controller.microphoneMuted
                volume: popup.controller.microphoneVolume
                onVolumeEdited: value => popup.controller.setMicrophoneVolume(value)
                onMuteRequested: popup.controller.toggleMicrophone()
              }

              Row {
                width: parent.width
                spacing: 10
                visible: popup.controller.microphoneAvailable && !popup.controller.microphoneMuted
                Label { id: levelLabel; text: "Input level" }
                Rectangle {
                  anchors.verticalCenter: parent.verticalCenter
                  width: parent.width - levelLabel.width - 10
                  height: 6
                  radius: 3
                  color: popup.controller.controlSliderTrack
                  Accessible.role: Accessible.ProgressBar
                  Accessible.name: "Microphone input level"
                  Rectangle {
                    width: parent.width * Math.max(0, Math.min(1, microphonePeak.peak))
                    height: parent.height
                    radius: parent.radius
                    color: microphonePeak.peak >= 0.95 ? popup.controller.urgent : popup.controller.controlSecondaryText
                  }
                }
              }

              Label {
                width: parent.width
                visible: !!text
                wrapMode: Text.Wrap
                elide: Text.ElideNone
                font.pixelSize: 12
                color: popup.controller.controlPrimaryText
                text: popup.service.recordingApplications.map(app =>
                  app.name + " is using " + app.inputDescription + (app.muted ? " (muted)" : "")).join("\n")
              }

              Rectangle {
                width: parent.width
                height: 1
                color: popup.controller.controlSurfaceBorder
                visible: popup.service.microphoneNodes.length > 0
              }

              SoundAction {
                visible: popup.service.microphoneNodes.length > 0
                text: popup.service.allMicrophonesMuted ? "All microphones muted"
                  : popup.service.allMicrophonesMuteRequested && !popup.service.microphoneMuteError
                    ? "Muting all microphones…" : "Mute all microphones"
                iconName: "mic-off"
                active: popup.service.allMicrophonesMuted
                enabled: !popup.service.allMicrophonesMuteRequested || !!popup.service.microphoneMuteError
                onActivated: popup.service.muteAllMicrophones()
              }

              Label {
                width: parent.width
                text: popup.service.microphoneMuteError || "Unmute the selected microphone above. Other inputs stay muted."
                visible: !!popup.service.microphoneMuteError || popup.service.allMicrophonesMuted
                color: popup.service.microphoneMuteError ? popup.controller.urgent : popup.controller.controlSecondaryText
                wrapMode: Text.Wrap
                elide: Text.ElideNone
              }
            }
          }

          Label {
            width: parent.width
            text: popup.controller.audioControlError
            visible: !!text
            color: popup.controller.urgent
            wrapMode: Text.Wrap
            elide: Text.ElideNone
          }

        }
      }

    }
  }
}
