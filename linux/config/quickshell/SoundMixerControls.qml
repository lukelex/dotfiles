pragma ComponentBehavior: Bound

import QtQuick
import "LevelIcons.js" as LevelIcons
import QtQuick.Layouts

Column {
  id: view
  required property var controller
  required property var mixer
  required property bool keyboardEnabled
  property bool deviceTests: false
  property bool applicationsOnly: false
  readonly property alias microphoneSection: inputCard
  readonly property alias applicationsSection: appCard
  signal interacted()
  signal streamSettings(string token)
  function streamRow(token) {
    appFilter.clear()
    for (let i = 0; i < appRows.count; ++i) {
      const group = appRows.itemAt(i) as AppGroup
      if (group?.entry.streams.some(stream => stream.token === token))
        return group.revealStream(token)
    }
    return null
  }
  signal disclosureToggled()
  spacing: 16
  property bool deviceDetails: false
  onDeviceDetailsChanged: if (deviceDetails) deviceSettings.visited = true
  readonly property var audio: controller.audioService
  readonly property var hardware: mixer.devices.filter(device => !device.monitor)
  function isCurrent(device) {
    return device.name === (device.kind === "output" ? audio.defaultSink : audio.defaultSource)
  }
  readonly property var otherDevices: hardware.filter(device => !isCurrent(device))
  onOtherDevicesChanged: if (deviceSettings.visited) mixer.syncModel(devices, otherDevices)

  component Label: Text {
    width: parent.width
    color: view.controller.controlSecondaryText
    font.family: view.controller.fontFamily
    font.pixelSize: 12
    textFormat: Text.PlainText
    wrapMode: Text.Wrap
  }

  component Button: SettingsButton {
    controller: view.controller
    width: parent.width
    focusPolicy: view.keyboardEnabled ? Qt.StrongFocus : Qt.NoFocus
    onPressed: view.interacted()
  }

  component Choice: SoundChoice {
    controller: view.controller
    keyboardEnabled: view.keyboardEnabled
    onInteracted: view.interacted()
  }

  component Level: Row {
    id: level
    required property string title
    required property real volume
    property real maximum: 100
    signal edited(real value)
    width: parent.width
    spacing: 8
    height: 32
    LevelSlider {
      controller: view.controller
      width: level.width - 54
      height: 32
      from: 0
      to: level.maximum
      stepSize: 1
      value: level.volume
      Accessible.name: level.title + " volume"
      Accessible.description: Math.round(value) + "% volume. Maximum " + level.maximum + "%."
      focusPolicy: view.keyboardEnabled ? Qt.StrongFocus : Qt.NoFocus
      onPressedChanged: { if (pressed) view.interacted() }
      onMoved: level.edited(value)
    }
    Label {
      width: 46
      height: parent.height
      verticalAlignment: Text.AlignVCenter
      horizontalAlignment: Text.AlignRight
      text: Math.round(level.volume) + "%"
    }
  }

  component TargetControls: Rectangle {
    id: targetRow
    required property var target
    property bool details: false
    property bool amplification: false
    readonly property bool stream: target.kind === "playback" || target.kind === "recording"
    readonly property bool pending: view.mixer.pendingTarget === target.token
    readonly property var currentDevice: stream ? view.mixer.devices.find(device =>
      device.kind === (target.kind === "playback" ? "output" : "input") && device.index === target.deviceIndex) : null
    implicitHeight: targetContent.height + 24
    color: "transparent"
    Rectangle { width: parent.width; height: 1; color: view.controller.controlSurfaceBorder }
    Column {
    id: targetContent
    x: 0
    y: 12
    width: parent.width
    spacing: 8
    Label {
      visible: targetRow.stream || !view.isCurrent(targetRow.target) || targetRow.pending
      text: (targetRow.stream ? (targetRow.target.kind === "playback" ? "Playback" : "Recording") + " · " : "")
        + targetRow.target.description + (targetRow.target.paused ? " · Paused" : "")
        + (targetRow.target.kind === "recording" && targetRow.currentDevice?.muted ? " · Input muted" : "")
         + (targetRow.pending ? " · Applying…" : "")
        + (!targetRow.stream && targetRow.target.name === (targetRow.target.kind === "output" ? view.audio.defaultSink : view.audio.defaultSource)
          ? " · Current " + (targetRow.target.kind === "output" ? "output" : "microphone") : "")
      color: view.controller.controlPrimaryText
    }
    RowLayout {
      width: parent.width
      spacing: 6
      LucideIcon {
        Layout.preferredWidth: 18
        Layout.preferredHeight: 18
        source: view.controller.icon(targetRow.target.kind === "recording" || targetRow.target.kind === "input"
          ? "mic" : LevelIcons.volume(targetRow.target.volume, targetRow.target.muted))
        color: view.controller.controlSecondaryText
      }
      Level {
        Layout.fillWidth: true
        title: targetRow.target.description
        enabled: targetRow.target.channels.length > 0
        volume: targetRow.target.volume
        maximum: targetRow.amplification ? 150 : 100
        onEdited: value => view.mixer.change(targetRow.target, "volume", value)
      }
      Button {
        Layout.preferredWidth: 76
        enabled: !targetRow.pending
        text: targetRow.target.muted ? "Unmute" : "Mute"
        description: text + " " + targetRow.target.description + (targetRow.target.kind === "recording" ? ". Muting this stream does not revoke microphone access." : "")
        onClicked: view.mixer.change(targetRow.target, "mute", !targetRow.target.muted)
      }
    }
    Button {
      quiet: true
      text: view.applicationsOnly ? "Channels & amplification…"
        : (targetRow.details ? "⌄  " : "›  ") + (targetRow.stream ? "Routing, channels & amplification" : "Connector, channels & amplification")
      onClicked: {
        if (view.applicationsOnly) view.streamSettings(targetRow.target.token)
        else targetRow.details = !targetRow.details
      }
    }
    Loader {
      width: parent.width
      active: targetRow.details || (view.applicationsOnly && targetRow.stream)
      visible: active
      sourceComponent: Column {
        spacing: 8
        Choice {
          visible: targetRow.stream || choices.length > 1
          enabled: !targetRow.pending
          choices: targetRow.stream ? view.mixer.devices.filter(device =>
            device.kind === (targetRow.target.kind === "playback" ? "output" : "input")) : targetRow.target.ports || []
          label: !targetRow.stream ? "Connector" : targetRow.target.kind === "playback" ? "Output" : "Input"
          selected: targetRow.stream ? targetRow.currentDevice?.name || "" : targetRow.target.activePort || ""
          onChosen: option => {
            if (targetRow.stream)
              view.mixer.change(targetRow.target, "route", null, { deviceToken: option.token })
            else
              view.mixer.change(targetRow.target, "port", option.name)
          }
        }
        Label {
          visible: targetRow.target.kind === "recording"
          text: "Muting this stream does not revoke microphone access."
          font.pixelSize: 10
        }
        Column {
          visible: !view.applicationsOnly
          width: parent.width
          spacing: 6
          Button {
            text: targetRow.amplification ? "Limit to 100%" : "Allow amplification to 150%"
            onClicked: targetRow.amplification = !targetRow.amplification
          }
          Label { visible: targetRow.amplification; text: "Amplification can distort audio and be unexpectedly loud." }
          ListModel { id: channelRecords }
          readonly property var channels: targetRow.target.channels
          onChannelsChanged: view.mixer.syncModel(channelRecords, channels.map(channel => ({
            key: channel.name, name: channel.name, value: channel.value
          })))
          Repeater {
            model: channelRecords
            delegate: Column {
              id: channel
              required property string payload
              readonly property var entry: JSON.parse(payload)
              width: targetContent.width
              Label { text: channel.entry.name }
              Level {
                title: targetRow.target.description + " " + channel.entry.name
                volume: channel.entry.value
                maximum: targetRow.amplification ? 150 : 100
                onEdited: value => view.mixer.change(targetRow.target, "channel", value, { channel: channel.entry.name })
              }
            }
          }
        }
      }
    }
    Label {
      visible: view.mixer.errorTarget === targetRow.target.token
      text: view.mixer.error
      color: view.controller.controlWarningText
    }
    }
  }

  component CurrentDevice: SettingsSection {
    id: current
    required property bool output
    width: view.width
    controller: view.controller
    title: output ? "Output" : "Microphone"
    iconName: output ? "headphones" : "mic"
    readonly property var matching: view.hardware.filter(device =>
      device.kind === (output ? "output" : "input") && view.isCurrent(device))
    // Replace the slider on a device switch, but retain it on volume updates.
    ListModel { id: selectedDevice }
    onMatchingChanged: view.mixer.syncModel(selectedDevice, matching)
    Column {
      Layout.fillWidth: true
      spacing: 12
      Choice {
        label: "Device"
        choices: current.output ? view.audio.outputs : view.audio.inputs
        selected: current.output ? view.audio.defaultSink : view.audio.defaultSource
        enabled: !view.audio.busy && view.audio.loaded && choices.length > 0
        onChosen: option => current.output ? view.audio.setDefaultSink(option.name) : view.audio.setDefaultSource(option.name)
      }
      Label {
        visible: view.deviceTests && (current.output ? view.audio.outputs : view.audio.inputs).length > 1
        text: "Switching also moves running apps."
        color: view.controller.controlSecondaryText
      }
      Repeater {
        model: selectedDevice
        delegate: TargetControls {
          required property string payload
          width: parent.width
          enabled: !view.audio.busy
          target: JSON.parse(payload)
        }
      }
      Loader {
        width: parent.width
        active: view.deviceTests && current.output && current.matching.length > 0
        visible: active
        sourceComponent: SpeakerTest {
          controller: view.controller
          device: current.matching[0]
        }
      }
      Loader {
        width: parent.width
        active: view.deviceTests && !current.output && current.matching.length > 0
        visible: active
        sourceComponent: MicrophoneTest {
          controller: view.controller
          device: current.matching[0]
        }
      }
    }
  }
  Label {
    visible: !view.applicationsOnly && !!text
    text: view.audio.error || (view.audio.busy ? "Switching device…" : "")
    color: view.audio.error ? view.controller.controlWarningText : view.controller.controlSecondaryText
  }
  CurrentDevice { output: true; visible: !view.applicationsOnly }
  CurrentDevice { id: inputCard; output: false; visible: !view.applicationsOnly }
  SettingsSection {
    id: appCard
    width: view.width
    controller: view.controller
    title: "Applications"
    iconName: "volume-2"
    Column {
      id: applicationContent
      Layout.fillWidth: true
      spacing: 12
      SettingsTextField {
        id: appFilter
        controller: view.controller
        width: parent.width
        visible: view.keyboardEnabled && (view.mixer.applications.count > 1 || !!text)
        placeholderText: "Filter audio applications"
        Accessible.name: placeholderText
        readonly property string query: text.trim().toLowerCase()
      }
      Label {
        visible: {
          const apps = view.mixer.applications
          if (!appFilter.query || !apps.count) return false
          for (let i = 0; i < apps.count; i++)
            if (JSON.parse(apps.get(i).payload).name.toLowerCase().includes(appFilter.query)) return false
          return true
        }
        text: "No matching applications."
      }
      Label { visible: view.mixer.applications.count === 0; text: view.mixer.loading ? "Reading application audio…" : "No active audio streams." }
      Label { visible: view.mixer.error !== "" && !view.mixer.targetTokens.includes(view.mixer.errorTarget); text: view.mixer.error; color: view.controller.controlWarningText }
      Repeater {
        id: appRows
        model: view.mixer.applications
        delegate: AppGroup {}
      }
    }
  }

  component AppGroup: Column {
    id: application
    required property string payload
    required property string identity
    readonly property var entry: JSON.parse(payload)
    visible: entry.name.toLowerCase().includes(appFilter.query)
    property bool expanded: false
    // Keep visited rows alive so collapsing a group preserves per-stream settings.
    property bool visited: false
    onExpandedChanged: if (expanded && !visited) syncStreams()
    width: applicationContent.width
    spacing: 8
    ListModel { id: streams }
    onEntryChanged: if (visited || entry.streams.length <= 2) syncStreams()
    function syncStreams() {
      view.mixer.syncModel(streams, entry.streams)
      visited = true
    }
    function revealStream(token) {
      expanded = true
      for (let i = 0; i < streamRows.count; ++i) {
        const row = streamRows.itemAt(i) as TargetControls
        if (row?.target.token === token) {
          row.details = true
          return row
        }
      }
      return null
    }
    Label { text: application.entry.name; font.bold: true; color: view.controller.controlPrimaryText }
    Button {
      visible: application.entry.streams.length > 2
      text: application.expanded ? "Collapse streams" : application.entry.streams.length + " streams · Show controls"
      onClicked: application.expanded = !application.expanded
    }
    Repeater {
      id: streamRows
      model: application.visited ? streams : null
      delegate: TargetControls {
        required property string payload
        width: application.width
        target: JSON.parse(payload)
        visible: streams.count <= 2 || application.expanded
      }
    }
  }
  SettingsSection {
    visible: !view.applicationsOnly
    width: view.width
    controller: view.controller
    title: "Other devices & hardware modes"
    iconName: "speaker"
    collapsible: true
    expanded: view.deviceDetails
    onToggled: {
      view.interacted()
      view.disclosureToggled()
      view.deviceDetails = !view.deviceDetails
    }
    Column {
      id: deviceSettings
      property bool visited: false
      Layout.fillWidth: true
      spacing: 12
      ListModel { id: devices }
      ListModel { id: cards }
      Connections {
        target: view.mixer
        enabled: deviceSettings.visited
        function onCardsChanged() { view.mixer.syncModel(cards, view.mixer.cards) }
      }
      onVisitedChanged: if (visited) {
        view.mixer.syncModel(devices, view.otherDevices)
        view.mixer.syncModel(cards, view.mixer.cards)
      }
      Repeater {
        model: deviceSettings.visited ? devices : null
        delegate: TargetControls { required property string payload; width: deviceSettings.width; target: JSON.parse(payload) }
      }
      Repeater {
        model: deviceSettings.visited ? cards : null
        delegate: Column {
          id: card
          required property string payload
          readonly property var entry: JSON.parse(payload)
          width: deviceSettings.width
          spacing: 6
          Rectangle { width: parent.width; height: 1; color: view.controller.controlSurfaceBorder }
          Label { text: card.entry.description; color: view.controller.controlPrimaryText }
          Choice {
            label: "Mode"
            choices: card.entry.profiles
            selected: card.entry.activeProfile
            enabled: view.mixer.pendingTarget !== card.entry.token
            onChosen: option => view.mixer.change(card.entry, "profile", option.name)
          }
          Label { text: "Changing mode may interrupt sound or change microphone availability. Headset modes can reduce playback quality."; font.pixelSize: 10 }
          Label { visible: view.mixer.errorTarget === card.entry.token; text: view.mixer.error; color: view.controller.controlWarningText }
        }
      }
    }
  }
}
