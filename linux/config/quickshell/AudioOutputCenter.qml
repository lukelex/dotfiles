pragma ComponentBehavior: Bound

import Quickshell
import Quickshell.Services.Pipewire
import QtQuick
import "DesignTokens.js" as Design
import QtQuick.Controls as Controls

PinnableCenter {
  id: popup

  surface.bodyLeft: Math.max(12, Math.min(popup.panel.width - popup.width - 12,
    Math.round(surface.capsule.x + (surface.capsule.width - popup.width) / 2)))
  onPreparing: fresh => { if (fresh) popup.service.refresh(true) }

  required property var service
  property bool microphoneFirst: false
  onFocused: Qt.callLater(() => {
    if (popup.pinned) deviceScroll.contentY = popup.microphoneFirst
      ? Math.max(0, Math.min(micCard.y, deviceScroll.contentHeight - deviceScroll.height)) : 0
  })
  function applicationIcon(name) {
    const icon = DesktopEntries.heuristicLookup(name)?.icon
    return icon ? (icon.startsWith("/") ? "file://" + icon : Quickshell.iconPath(icon, true)) : ""
  }
  property string expandedDevice: ""
  property bool _audioPanelActive: false
  readonly property real width: Math.max(1, Math.min(432, (panel.screen ? panel.screen.width : panel.width) - 24))
  readonly property real availableHeight: Math.max(1, (panel.screen ? panel.screen.height : 768) - panel.height - 24)
  readonly property real height: Math.min(availableHeight, sections.implicitHeight + 32)

  PwNodePeakMonitor {
    id: microphonePeak
    node: popup.visible && popup.controller.microphoneAvailable ? popup.controller.defaultMicrophone : null
    enabled: popup.visible && popup.controller.microphoneAvailable && !popup.controller.microphoneMuted
  }

  onVisibleChanged: {
    if (visible && !popup._audioPanelActive) {
      popup._audioPanelActive = true
      popup.service.panelOpened()
    } else if (!visible && popup._audioPanelActive) {
      popup._audioPanelActive = false
      popup.service.panelClosed()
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

  component AdjustmentError: Label {
    width: parent.width
    visible: !!text
    color: popup.controller.controlWarningText
    wrapMode: Text.Wrap
    elide: Text.ElideNone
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

    DeviceRow {
      id: summary
      Keys.onDownPressed: event => {
        event.accepted = picker.expanded && !popup.service.busy
        if (event.accepted) options.itemAt(0)?.forceActiveFocus()
      }
      owner: picker
      heading: true
      option: picker.device
      onClicked: {
        picker.interacted()
        popup.expandedDevice = picker.expanded ? "" : picker.label
      }
    }
    Repeater {
      id: options
      model: picker.expanded ? picker.choices : []
      delegate: DeviceRow {
        required property var modelData
        required property int index
        Keys.onUpPressed: (index ? options.itemAt(index - 1) : summary)?.forceActiveFocus()
        Keys.onDownPressed: options.itemAt(index + 1)?.forceActiveFocus()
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
    function collapse() {
      summary.forceActiveFocus()
      popup.expandedDevice = ""
    }
  }

  component DeviceRow: Controls.AbstractButton {
    id: row
    required property var owner
    required property var option
    property bool heading: false
    readonly property bool current: !!option && option.name === owner.selected
    objectName: heading ? "audioPicker:" + owner.label : "audioDevice:" + option.name
    Accessible.role: !heading ? Accessible.RadioButton : owner.selectable ? Accessible.Button : Accessible.StaticText
    Accessible.expandable: heading && owner.selectable
    Accessible.expanded: heading && owner.expanded
    Accessible.checkable: !heading
    Accessible.checked: !heading && current
    width: parent.width
    height: Math.max(40, identity.implicitHeight + 12)
    enabled: heading ? owner.selectable : !popup.service.busy
    hoverEnabled: true
    focusPolicy: popup.pinned ? Qt.StrongFocus : Qt.NoFocus
    Accessible.name: owner.label + ": " + deviceName.text + (current ? ", default" : "")
      + (heading && owner.muted ? ", muted" : "")
    Accessible.description: deviceInfo.bus && !deviceName.text.toLowerCase().includes(deviceInfo.bus.toLowerCase())
      ? deviceInfo.bus : ""
    Accessible.onPressAction: click()
    Keys.onReturnPressed: event => { if (!event.isAutoRepeat) click() }
    background: Rectangle {
      radius: 10
      color: Design.actionFill(popup.controller, !row.heading && row.current, row.hovered && row.enabled, row.down, "transparent")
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
        id: deviceInfo
        width: parent.width
        readonly property string bus: row.option?.bus === "usb" ? "USB" : row.option?.bus === "bluetooth" ? "Bluetooth" : ""
        text: [row.heading ? row.owner.label : "", deviceName.text.toLowerCase().includes(bus.toLowerCase()) ? "" : bus,
          row.heading && row.owner.muted ? "Muted" : ""].filter(Boolean).join(" · ")
        visible: !!text
        wrapMode: Text.Wrap
        elide: Text.ElideNone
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
    required property var node
    required property string title
    required property string iconName
    required property bool muted
    required property real volume
    signal volumeEdited(real value)
    signal muteRequested()
    width: parent.width
    spacing: 2
    visible: enabled && Number.isFinite(volume)

    Item {
      width: parent.width
      height: 36

      SoundAction {
        objectName: "mute:" + volumeControl.title
        targetNode: volumeControl.node
        width: 36
        text: ""
        accessibleName: (volumeControl.muted ? "Unmute " : "Mute ") + volumeControl.title.toLowerCase()
        iconName: volumeControl.iconName
        active: volumeControl.muted
        onActivated: volumeControl.muteRequested()
      }

      LevelSlider {
        id: volumeSlider
        objectName: "volume:" + volumeControl.title
        property bool interrupted: false
        onPressedChanged: {
          if (!pressed && interrupted) {
            value = Qt.binding(() => volumeControl.volume)
            interrupted = false
          }
        }
        Connections {
          target: volumeControl
          function onNodeChanged() {
            if (volumeSlider.pressed) volumeSlider.interrupted = true
          }
        }
        controller: popup.controller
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
        onMoved: if (!interrupted) volumeControl.volumeEdited(value)

      }

      Label {
        id: percentage
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        width: 44
        horizontalAlignment: Text.AlignRight
        text: Math.round(volumeControl.volume) + "%"
      }
    }
  }

  component SoundAction: Item {
    id: action
    required property string text
    required property string iconName
    property string accessibleName: text
    property bool active: false
    property var targetNode: null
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
    Keys.onEnterPressed: event => { if (!event.isAutoRepeat) action.activate() }
    Keys.onSpacePressed: event => { if (!event.isAutoRepeat) action.activate() }
    function activate(node = targetNode, state = active) {
      if (!action.enabled || node !== targetNode || state !== active)
        return
      popup.requestOpen(true)
      if (action.enabled && node === targetNode && state === active) action.activated()
    }
    Rectangle {
      anchors.fill: parent
      radius: 14
      color: Design.actionFill(popup.controller, action.active, actionArea.containsMouse, actionArea.pressed)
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
      property var pressedNode: null
      property bool pressedState: false
      anchors.fill: parent
      cursorShape: Qt.PointingHandCursor
      hoverEnabled: true
      onPressed: {
        pressedNode = action.targetNode
        pressedState = action.active
      }
      onCanceled: pressedNode = null
      onClicked: {
        action.activate(pressedNode, pressedState)
        pressedNode = null
      }
    }
  }

  FocusScope {
    parent: popup.surface.contentItem
    width: popup.width
    height: popup.height
    focus: popup.pinned
    Keys.onEscapePressed: function(event) {
      if (outputPicker.expanded) outputPicker.collapse()
      else if (inputPicker.expanded) inputPicker.collapse()
      else popup.requestClose()
      event.accepted = true
    }

    Column {
      id: sections
      x: 16
      y: 16
      width: parent.width - 32
      spacing: 10

      PanelHeader {
        id: headerRow
        host: popup
        title: "Sound"
        width: parent.width

        HeaderSettingsButton {
          id: settingsButton
          controller: popup.controller
          description: "Sound settings"
          keyboardEnabled: popup.pinned
          onActivated: {
            if (apps.visible && deviceScroll.contentY > 0 && apps.y < deviceScroll.contentY + deviceScroll.height / 2)
              popup.controller.openSystemSettings(popup.panel.screen, "audio", "applications")
            else if (popup.microphoneFirst) popup.controller.openSystemSettings(popup.panel.screen, "audio", "microphone")
            else popup.controller.openSystemSettings(popup.panel.screen, "audio")
          }
        }

      }

      Flickable {
        id: deviceScroll
        FocusReveal { view: deviceScroll; enabled: popup.pinned }

        width: parent.width
        height: Math.max(1, Math.min(deviceSections.implicitHeight,
          popup.availableHeight - 32 - sections.spacing - headerRow.height))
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
            text: popup.service.errorTarget ? "" : popup.service.error
            color: popup.controller.controlWarningText
            elide: Text.ElideNone
            wrapMode: Text.Wrap
          }

          PanelSection {
            width: parent.width
            controller: popup.controller

            Column {
              width: parent.width
              spacing: 8

              DevicePicker {
                id: outputPicker
                choices: popup.service.outputs
                selected: popup.service.defaultSink
                pending: popup.service.pendingSink
                muted: popup.controller.audioAvailable && popup.controller.audioMuted
                label: "Output"
                onInteracted: popup.requestOpen(true)
                onChosen: option => popup.service.setDefaultSink(option.name)
              }
              AdjustmentError { text: popup.service.errorTarget === "sink" ? popup.service.error : "" }

              VolumeControl {
                title: "Output"
                node: popup.controller.defaultAudioSink
                enabled: popup.controller.audioAvailable
                iconName: popup.controller.audioIcon()
                muted: popup.controller.audioMuted
                volume: popup.controller.audioVolume
                onVolumeEdited: value => popup.controller.setAudioVolume(value)
                onMuteRequested: popup.controller.toggleAudio()
              }
              AdjustmentError { text: popup.controller.audioControlError }

              AudioRoutes {
                visible: (!popup.pinned || !popup.service.mixer) && applications.length > 0
                width: parent.width
                controller: popup.controller
                recording: false
                applications: popup.service.playbackApplications
                defaultDevice: popup.service.defaultSink
                applicationIcon: popup.applicationIcon
              }
            }
          }

          PanelSection {
            id: micCard
            width: parent.width
            controller: popup.controller

            Column {
              width: parent.width
              spacing: 8

              DevicePicker {
                id: inputPicker
                choices: popup.service.inputs
                selected: popup.service.defaultSource
                pending: popup.service.pendingSource
                muted: popup.controller.microphoneAvailable && popup.controller.microphoneMuted
                label: "Microphone"
                onInteracted: popup.requestOpen(true)
                onChosen: option => popup.service.setDefaultSource(option.name)
              }
              AdjustmentError { text: popup.service.errorTarget === "source" ? popup.service.error : "" }

              VolumeControl {
                title: "Microphone"
                node: popup.controller.defaultMicrophone
                enabled: popup.controller.microphoneAvailable
                iconName: popup.controller.microphoneMuted ? "mic-off" : "mic"
                muted: popup.controller.microphoneMuted
                volume: popup.controller.microphoneVolume
                onVolumeEdited: value => popup.controller.setMicrophoneVolume(value)
                onMuteRequested: popup.controller.toggleMicrophone()
              }
              AdjustmentError { text: popup.controller.microphoneControlError }

              Row {
                width: parent.width
                spacing: 10
                visible: popup.controller.microphoneAvailable && !popup.controller.microphoneMuted
                Label { id: levelLabel; text: "Input level" }
                UsageMeter {
                  anchors.verticalCenter: parent.verticalCenter
                  width: parent.width - levelLabel.width - 10
                  controller: popup.controller
                  fraction: microphonePeak.peak
                  fill: fraction >= 0.95 ? controller.urgent : controller.controlSecondaryText
                  Accessible.role: Accessible.ProgressBar
                  Accessible.name: "Microphone input level"
                }
              }

              AudioRoutes {
                visible: (!popup.pinned || !popup.service.mixer) && applications.length > 0
                width: parent.width
                controller: popup.controller
                recording: true
                applications: popup.service.recordingApplications
                defaultDevice: popup.service.defaultSource
                applicationIcon: popup.applicationIcon
              }

              Rectangle {
                width: parent.width
                height: 1
                color: popup.controller.controlSurfaceBorder
                visible: popup.service.microphoneNodes.length > 0
              }

              SoundAction {
                objectName: "muteAllInputs"
                visible: popup.service.microphoneNodes.length > 0
                text: popup.service.allMicrophonesMuted ? "All microphones muted"
                  : !popup.service.allMicrophonesMuteRequested ? "Mute all microphones"
                  : popup.service.microphoneMuteError ? "Retry muting all" : "Muting all microphones…"
                accessibleName: enabled && popup.service.allMicrophonesMuteRequested ? "Retry muting all microphones" : text
                iconName: "mic-off"
                active: popup.service.allMicrophonesMuted
                enabled: !active && (!popup.service.allMicrophonesMuteRequested || !!popup.service.microphoneMuteError)
                onActivated: popup.service.muteAllMicrophones()
              }

              Label {
                width: parent.width
                text: popup.service.microphoneMuteError || "Unmute the selected microphone above. Other inputs stay muted."
                visible: !!popup.service.microphoneMuteError || popup.service.allMicrophonesMuted
                color: popup.service.microphoneMuteError ? popup.controller.controlWarningText : popup.controller.controlSecondaryText
                wrapMode: Text.Wrap
                elide: Text.ElideNone
              }
            }
          }

          OptionalModule {
            id: apps
            width: parent.width
            active: popup.pinned && !!popup.service.mixer
            module: "SoundMixerControls.qml"
            initialProperties: () => ({
              controller: popup.controller, mixer: Qt.binding(() => popup.service.mixer),
              keyboardEnabled: true, applicationsOnly: true
            })
            Connections {
              target: apps.item
              function onStreamSettings(token) {
                popup.controller.openSystemSettings(popup.panel.screen, "audio", "stream:" + token)
              }
            }
          }

        }
      }

    }
  }
}
