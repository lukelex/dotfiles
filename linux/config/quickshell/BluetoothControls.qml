pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls.Basic as Controls
import "BluetoothDevice.js" as Device
import "DesignTokens.js" as Design

Column {
  id: controls
  required property var popup
  required property var closeButtonItem
  readonly property var theme: popup.controller
  readonly property var service: popup.service
  readonly property var manager: service.manager
  readonly property var audio: service.watchedAudio
  readonly property int count: service.connectedBluetoothDevices.length
  readonly property bool powered: service.bluetoothAvailable && service.bluetoothEnabled
  property var expanded: null
  property var queued: null
  property string audioTarget: ""
  property bool orderLocked: false
  property bool pairing: false
  function finishPairing() {
    const page = pairingPage.item as BluetoothSettings
    page?.stopDiscovery()
    pairing = false
  }
  spacing: 10
  onPoweredChanged: {
    if (!powered) {
      controls.finishPairing()
      queued = null
      expanded = null
    }
  }

  Connections {
    target: controls.popup
    ignoreUnknownSignals: true
    function onDismissing() { controls.finishPairing() }
    function onEscapeRequested(event) {
      if (!controls.pairing) return
      controls.finishPairing()
      addDevice.forceActiveFocus()
      event.accepted = true
    }
    function onVisibleChanged() {
      if (!controls.popup.visible) {
        controls.orderLocked = false
        controls.expanded = null
        controls.audioTarget = ""
        controls.queued = null
      }
    }
  }
  Connections {
    target: controls.manager
    function onReadyChanged() {
      const device = controls.queued
      controls.queued = null
      if (device && controls.popup.pinned && controls.manager.ready && controls.powered
          && !controls.service.bluetoothChanging && !controls.service.transition(device)
          && controls.service.savedDevices.includes(device) && device.adapter?.enabled)
        controls.manager.run("connect", device.dbusPath)
    }
    function onErrorChanged() { if (controls.manager.error) controls.queued = null }
  }

  component Label: ConnectivityLabel { host: controls.popup }
  component Action: ConnectivityAction { host: controls.popup }
  component Button: SettingsButton {
    controller: controls.theme
    focusPolicy: controls.popup.pinned ? Qt.StrongFocus : Qt.NoFocus
  }

  Action {
    width: parent.width
    title: !controls.service.bluetoothAvailable ? "No adapter"
      : controls.service.bluetoothChanging ? "Updating…"
      : controls.powered ? (controls.count ? controls.count + " connected" : "None connected")
      : controls.service.bluetoothBlocked ? "Hardware blocked" : "Bluetooth off"
    detail: "Bluetooth power · " + title
    iconName: controls.powered ? "bluetooth" : "bluetooth-off"
    radioSwitch: true
    active: controls.powered
    enabled: controls.service.bluetoothAvailable && !controls.service.bluetoothChanging
      && !controls.manager.pendingPath && !controls.queued && (active || !controls.service.bluetoothBlocked)
    onActivated: {
      controls.popup.requestOpen()
      controls.service.setBluetoothEnabled(!active)
    }
  }

  component Notice: Label {
    width: controls.width
    visible: text !== ""
    elide: Text.ElideNone
    wrapMode: Text.Wrap
  }
  Notice {
    text: controls.service.bluetoothError || (controls.service.bluetoothBlocked
      ? "Check the hardware switch or airplane mode." : "")
      || (controls.service.bluetoothAvailable && !controls.powered && !controls.service.bluetoothChanging
        ? "Turn on Bluetooth to connect your devices." : "")
      || (controls.powered && !controls.count && !controls.service.savedDevices.length ? "No saved devices yet." : "")
  }
  Notice {
    color: controls.theme.controlWarningText
    text: controls.popup.pinned && !controls.service.connectedBluetoothDevices.concat(controls.service.savedDevices)
      .some(device => device.dbusPath === controls.manager.resultPath) ? controls.manager.error : ""
  }

  component Devices: ConnectionDeviceList {
    id: list
    width: controls.width
    visible: controls.powered && entries.length > 0
    property bool showExpanded: false
    maximumHeight: showExpanded ? Math.max(150, controls.popup.availableHeight - y
      - Design.panel.headerHeight - 3 * Design.panel.padding - Design.spacing.small)
      : Math.max(150, Math.min(320, controls.popup.availableHeight * 0.38))
    FocusReveal { id: focusReveal; view: list; enabled: list.keyboardEnabled }
    keyForEntry: device => device.dbusPath
    panelVisible: controls.popup.visible
    keyboardEnabled: controls.popup.pinned
    focusFallback: controls.closeButtonItem
    rowSpacing: 4
    keepOrder: controls.orderLocked
    onInteractingChanged: if (panelVisible && interacting) controls.orderLocked = true
    delegate: FocusScope {
      id: deviceRow
      required property int index
      required property var entry
      readonly property string name: entry?.name || entry?.address || "Bluetooth device"
      readonly property bool connected: !!entry?.connected
      readonly property bool open: connected && controls.expanded === entry
      readonly property bool pending: !!entry && (controls.queued === entry || (controls.manager.pendingPath === entry.dbusPath
        && ["connect", "disconnect"].includes(controls.manager.pendingAction)))
      readonly property string transition: controls.service.transition(entry)
      readonly property bool busy: pending || transition !== "" || controls.manager.pendingPath === entry?.dbusPath
      readonly property string failure: controls.popup.pinned && controls.manager.resultPath === entry?.dbusPath
        ? controls.manager.error : ""
      readonly property var recovery: Device.connectionFailure(controls.manager.resultAction === "connect" ? failure : "")
      readonly property bool canAct: !!entry?.adapter?.enabled && !controls.service.bluetoothChanging
        && (!controls.popup.pinned || controls.manager.ready || !controls.manager.error)
        && !controls.manager.pendingPath && !controls.queued && !transition
      readonly property var routes: controls.service.routes(entry)
      readonly property var readings: controls.service.batteries(entry)
      readonly property var single: readings[0]?.key === "aggregate" ? readings[0] : null
      readonly property bool low: readings.some(Design.bluetoothBatteryLow)
      readonly property string status: transition === "disconnect" || (pending && controls.manager.pendingAction === "disconnect")
        ? "Disconnecting…" : transition === "connect" || pending ? "Connecting…"
        : !entry?.adapter?.enabled ? "Adapter off"
        : connected ? [routes.label || (routes.playback || routes.recording ? "" : "Connected"),
            single?.stale ? "Battery may be outdated" : single?.charging ? "Charging" : "",
            low ? "Low battery" : ""].filter(Boolean).join(" · ")
        : controls.manager.pendingPath === entry?.dbusPath ? "Updating…" : ""
      width: list.rowWidth
      height: content.implicitHeight + 8
      onConnectedChanged: if (!connected && controls.expanded === entry) controls.expanded = null
      function reveal() {
        if (!activeFocus || list.moving) return
        if (height > list.height) {
          focusReveal.showFocusedItem()
          return
        }
        if (y < list.contentY) list.contentY = y
        else if (y + height > list.contentY + list.height)
          list.contentY = Math.max(0, Math.min(y, y + height - list.height))
      }
      onActiveFocusChanged: if (activeFocus) Qt.callLater(reveal)
      onHeightChanged: if (open) Qt.callLater(reveal)

      Rectangle {
        visible: deviceRow.connected
        anchors.fill: parent
        radius: Design.radius.card
        color: controls.theme.controlSurface
      }
      Column {
        id: content
        x: 4
        y: 4
        width: parent.width - 8
        spacing: 4
        Flow {
          id: actions
          width: parent.width
          spacing: 4
          readonly property bool inlineSwitch: outputButton.visible && width >= outputButton.implicitWidth
            + (deviceRow.readings.length > 1 ? 318 : 238)
          Controls.Control {
            id: header
            width: actions.width - (actions.inlineSwitch ? outputButton.width + actions.spacing : 0)
            height: Math.max(46, labels.implicitHeight + 12)
            background: Rectangle {
              radius: 10
              color: Design.actionFill(controls.theme, false, pointer.containsMouse, pointer.pressed, "transparent")
              border.width: header.visualFocus ? 2 : 0
              border.color: controls.theme.controlActiveIcon
            }
            focus: true
            focusPolicy: controls.popup.pinned ? Qt.TabFocus : Qt.NoFocus
            Accessible.role: Accessible.Button
            Accessible.name: (deviceRow.connected ? "Device actions for " : "Connect ") + deviceRow.name
            Accessible.expanded: deviceRow.open
            Accessible.description: detail
            readonly property string detail: [deviceRow.name, deviceRow.status, deviceRow.routes.playback,
              deviceRow.routes.recording, percent.text].filter(Boolean).join("\n")
            function activate() {
              controls.popup.requestOpen(true)
              if (deviceRow.connected) {
                header.forceActiveFocus()
                controls.expanded = deviceRow.open ? null : deviceRow.entry
              } else if (deviceRow.canAct) {
                if (controls.manager.ready) controls.manager.run("connect", deviceRow.entry.dbusPath)
                else if (!controls.manager.error) controls.queued = deviceRow.entry
              }
            }
            Accessible.onPressAction: activate()
            Keys.onReturnPressed: event => { if (!event.isAutoRepeat) activate() }
            Keys.onSpacePressed: event => { if (!event.isAutoRepeat) activate() }
            ConnectivityHint {
              host: controls.popup
              visible: controls.popup.visible && (pointer.containsMouse || header.visualFocus)
                && (nameLabel.truncated || playback.truncated || recording.truncated)
                && !deviceRow.busy && !controls.queued && !controls.manager.pendingPath
              text: header.detail
            }
            LucideIcon {
              x: 8
              anchors.verticalCenter: parent.verticalCenter
              width: 18
              height: 18
              source: controls.theme.icon(Device.icon(deviceRow.entry))
              color: deviceRow.connected ? controls.theme.controlActiveIcon : controls.theme.controlSecondaryText
            }
            Column {
              id: labels
              x: 36
              width: Math.max(0, trailing.x - x - 6)
              anchors.verticalCenter: parent.verticalCenter
              spacing: 2
              Label {
                id: nameLabel
                width: parent.width
                text: deviceRow.name
                font.pixelSize: deviceRow.connected ? Design.typography.section : Design.typography.body
                font.bold: deviceRow.connected
                color: controls.theme.controlPrimaryText
              }
              Label {
                width: parent.width
                visible: text !== ""
                text: deviceRow.status
                wrapMode: Text.Wrap
                elide: Text.ElideNone
                color: deviceRow.low ? controls.theme.controlWarningText : controls.theme.controlSecondaryText
              }
              Label {
                id: playback
                width: parent.width
                text: deviceRow.routes.playback || ""
                visible: text !== ""
                color: controls.theme.controlPrimaryText
              }
              Label {
                id: recording
                width: parent.width
                text: deviceRow.routes.recording || ""
                visible: text !== ""
                color: controls.theme.controlPrimaryText
              }
              BluetoothBatteries {
                width: parent.width
                controller: controls.theme
                readings: deviceRow.single ? [] : deviceRow.readings
              }
            }
            Row {
              id: trailing
              anchors.right: parent.right
              anchors.rightMargin: 8
              anchors.verticalCenter: parent.verticalCenter
              spacing: 5
              BatteryIcon {
                visible: !!deviceRow.single
                anchors.verticalCenter: parent.verticalCenter
                height: 16
                controller: controls.theme
                percentage: deviceRow.single && !deviceRow.single.stale ? deviceRow.single.level * 100 : NaN
                charging: !!deviceRow.single?.charging && !deviceRow.single.stale
                deviceLow: deviceRow.low
                color: percent.color
              }
              Label {
                id: percent
                visible: !!deviceRow.single
                text: deviceRow.single ? controls.popup.percentageText(deviceRow.single.level) : ""
                color: deviceRow.low ? controls.theme.controlWarningText : controls.theme.controlSecondaryText
                font.bold: !deviceRow.single?.stale
                anchors.verticalCenter: parent.verticalCenter
              }
              LucideIcon {
                visible: deviceRow.connected
                width: 16
                height: 16
                rotation: deviceRow.open ? 90 : 0
                source: controls.theme.icon("chevron-right")
                color: controls.theme.controlSecondaryText
              }
              Label {
                visible: !deviceRow.connected && !deviceRow.busy
                text: deviceRow.failure ? "Retry" : "Connect"
                color: deviceRow.canAct ? controls.theme.controlActiveIcon : controls.theme.controlSecondaryText
                opacity: deviceRow.canAct ? 1 : 0.65
                font.pixelSize: 12
              }
            }
            MouseArea {
              id: pointer
              anchors.fill: parent
              enabled: deviceRow.connected || deviceRow.canAct
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: header.activate()
            }
          }
          Button {
            id: outputButton
            readonly property string route: deviceRow.routes.output || ""
            visible: !!route && route !== controls.audio?.defaultSink
            width: actions.inlineSwitch ? implicitWidth : actions.width
            height: actions.inlineSwitch ? header.height : implicitHeight
            enabled: deviceRow.canAct && !controls.audio?.busy
            text: route === controls.audio?.pendingSink ? "Switching…" : "Use for audio"
            description: text + " · " + deviceRow.name
            onClicked: {
              const target = route
              controls.popup.requestOpen(true)
              controls.audioTarget = deviceRow.entry.dbusPath
              controls.audio.setDefaultSink(target)
            }
          }
        }
        Notice {
          width: parent.width - 16
          x: 8
          text: deviceRow.open ? Device.batteryHistory(deviceRow.readings) : ""
        }
        Notice {
          width: parent.width - 16
          x: 8
          text: deviceRow.open ? deviceRow.routes.quality || "" : ""
        }
        Repeater {
          model: deviceRow.open ? 2 : 0
          delegate: BluetoothLevel {
            required property int index
            controller: controls.theme
            service: controls.audio
            width: content.width
            deviceName: deviceRow.name
            microphone: index === 1
            node: (microphone ? deviceRow.routes.source : deviceRow.routes.sink) || null
          }
        }
        Flow {
          visible: deviceRow.open
          width: parent.width
          spacing: Design.spacing.small
          Button {
            visible: !!deviceRow.routes.internalMic
            enabled: deviceRow.canAct && !controls.audio?.busy
            text: "Use built-in microphone"
            description: "Switch the microphone for running apps. This may restore stereo playback."
            onClicked: {
              controls.audioTarget = deviceRow.entry.dbusPath
              controls.audio.setDefaultSource(deviceRow.routes.internalMic)
            }
          }
          Button {
            readonly property string route: deviceRow.routes.input || ""
            visible: !!route && route !== controls.audio?.defaultSource
            enabled: deviceRow.canAct && !controls.audio?.busy
            text: route === controls.audio?.pendingSource ? "Switching…" : "Use as microphone"
            description: text + " · " + deviceRow.name
            onClicked: {
              controls.audioTarget = deviceRow.entry.dbusPath
              controls.audio.setDefaultSource(route)
            }
          }
          Button {
            enabled: deviceRow.canAct && controls.manager.ready && !controls.audio?.busy
            text: "Disconnect"
            quiet: true
            description: "Disconnect " + deviceRow.name
            onClicked: controls.manager.run("disconnect", deviceRow.entry.dbusPath)
          }
        }
        Notice {
          width: parent.width - 16
          x: 8
          color: controls.theme.controlWarningText
          text: !controls.popup.pinned ? "" : deviceRow.recovery.message || deviceRow.failure
            || (controls.audioTarget === deviceRow.entry?.dbusPath ? controls.audio?.error || "" : "")
        }
        Button {
          visible: deviceRow.recovery.repair
          width: parent.width
          text: "Open pairing settings…"
          onClicked: controls.theme.openSystemSettings(controls.popup.panel.screen, "bluetooth", "device:" + deviceRow.entry.dbusPath)
        }
      }
    }
  }

  Button {
    id: addDevice
    objectName: "addBluetoothDevice"
    parent: controls.popup.headerActions
    iconName: "plus"
    text: controls.width >= 360 ? "Add device" : ""
    visible: controls.powered && !controls.pairing
    enabled: !controls.manager.pendingPath && !controls.manager.scanning && !controls.queued
    description: "Add Bluetooth device…"
    quiet: true
    onClicked: {
      controls.popup.requestOpen(true)
      controls.pairing = true
    }
  }
  Loader {
    id: pairingPage
    width: parent.width
    active: controls.pairing && controls.popup.pinned
    visible: active
    sourceComponent: BluetoothSettings {
      controller: controls.theme
      service: controls.service
      active: controls.pairing && controls.popup.pinned
      pairingOnly: true
      onRevealRequested: item => controls.popup.reveal(item)
      onDisclosureToggled: if (!adding) {
        controls.finishPairing()
        addDevice.forceActiveFocus()
      }
    }
  }
  Devices {
    objectName: "connectedDevices"
    showExpanded: !!controls.expanded
    entries: Device.ordered(controls.service.connectedBluetoothDevices,
      device => controls.service.routes(device), [])
  }
  SectionHeading {
    width: parent.width
    visible: controls.powered && controls.service.savedDevices.length > 0
    controller: controls.theme
    title: "Saved devices"
    iconName: "bluetooth"
  }
  Devices {
    entries: Device.ordered(controls.service.savedDevices, () => ({}), controls.service.recentDevices || [])
  }
}
