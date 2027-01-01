pragma ComponentBehavior: Bound

import QtQuick
import "LevelIcons.js" as LevelIcons
import Quickshell.Networking

Column {
  id: controls
  required property var popup
  required property var closeButtonItem
  readonly property var alternatives: popup.service.savedNetworks.filter(network => network !== popup.service.activeNetwork)
  readonly property var nearby: popup.service.discoveredNetworks.filter(network => network.name && popup.service.wifiCanConnectDiscovered(network))
  readonly property var failedNetwork: popup.service.wifiErrorNetwork
  property var joining: null
  onNearbyChanged: if (joining && !nearby.includes(joining)) joining = null
  onJoiningChanged: {
    password.clear()
    if (joining && popup.pinVisible) password.forceActiveFocus()
  }
  Connections {
    target: controls.popup
    function onFocused() { if (controls.joining) password.forceActiveFocus() }
    function onDismissing() { controls.joining = null }
    function onEscapeRequested(event) {
      if (controls.joining) {
        controls.joining = null
        controls.closeButtonItem.forceActiveFocus()
        event.accepted = true
      }
    }
  }
  readonly property bool radioOn: popup.service.wifiEnabled && popup.service.wifiHardwareEnabled
  onRadioOnChanged: if (!radioOn) joining = null
  spacing: 10

  component Label: ConnectivityLabel { host: controls.popup }
  component Action: ConnectivityAction { host: controls.popup }
  component Hint: ConnectivityHint { host: controls.popup }

  Action {
    width: parent.width
    title: controls.popup.service.wifiConnected ? controls.popup.service.wifiSsid || "Hidden network" : "Wi-Fi"
    Accessible.name: controls.popup.service.wifiConnected ? "Wi-Fi · " + title : title

    showTraffic: controls.popup.service.wifiConnected
    iconName: LevelIcons.wifiStatus(controls.popup.service)
    radioSwitch: true
    active: controls.popup.service.wifiEnabled
    enabled: controls.popup.service.wifiAvailable && (controls.popup.service.wifiEnabled || controls.popup.service.wifiHardwareEnabled)
    subtitle: !controls.popup.service.wifiAvailable ? "No Wi-Fi adapter"
      : !controls.popup.service.wifiHardwareEnabled ? "Hardware blocked"
      : !controls.popup.service.wifiEnabled ? "Off"
      : controls.popup.service.wifiConnected ? "Wi-Fi · " + controls.popup.strengthText(controls.popup.service.wifiStrength)
      : "On · Not connected"
    qualityColor: controls.popup.service.wifiConnected && controls.popup.service.wifiEnabled && controls.popup.service.wifiHardwareEnabled
      ? controls.popup.strengthColor(controls.popup.service.wifiStrength) : controls.popup.controller.controlSecondaryText
    qualityText: controls.popup.service.wifiConnected && controls.popup.service.wifiAvailable && controls.popup.service.wifiEnabled && controls.popup.service.wifiHardwareEnabled
      ? controls.popup.strengthText(controls.popup.service.wifiStrength) : ""
    detail: title + "\n" + subtitle + (controls.popup.service.activeNetwork ? "\nDevice: " + controls.popup.service.activeNetwork.device.name : "")
    onActivated: {
      controls.popup.requestOpen()
      controls.popup.service.setWifiEnabled(!controls.popup.service.wifiEnabled)
    }
  }

  Repeater {
    model: controls.popup.service._wiredDevices
    delegate: Action {
      required property var modelData
      width: controls.width
      title: controls.popup.service._wiredDevices.length > 1 ? "Ethernet / " + modelData.name : "Ethernet"
      showTraffic: modelData !== null && modelData.connected
      wiredTraffic: true
      trafficDeviceName: modelData ? modelData.name : ""
      iconName: "ethernet-port"
      radioSwitch: true
      active: modelData !== null && modelData.connected
      enabled: modelData !== null && modelData.nmManaged && !controls.popup.service.ethernetBusy
        && modelData.state !== ConnectionState.Connecting
      subtitle: controls.popup.service.ethernetStatus(modelData)
      detail: title + "\n" + subtitle + (modelData ? "\nDevice: " + modelData.name : "")
      onActivated: {
        controls.popup.requestOpen()
        controls.popup.service.setEthernetEnabled(!modelData.connected, modelData)
      }
    }
  }

  Label {
    width: parent.width
    visible: text !== ""
    text: controls.popup.service.ethernetError
    color: controls.popup.controller.controlWarningText
    elide: Text.ElideNone
    wrapMode: Text.Wrap
  }

  Column {
    width: parent.width
    visible: !!controls.joining
    spacing: 6
    Label { width: parent.width; text: "Password for " + (controls.joining?.name ?? "") }
    SettingsTextField {
      id: password
      width: parent.width
      controller: controls.popup.controller
      Accessible.name: "Wi-Fi password"
      echoMode: TextInput.Password
      maximumLength: 63
      onAccepted: if (join.enabled) join.clicked()
    }
    Row {
      spacing: 8
      SettingsButton {
        id: join
        controller: controls.popup.controller
        text: "Connect"
        enabled: !!controls.joining && password.text.length >= 8 && !controls.popup.service.wifiConnecting
        onClicked: {
          if (controls.popup.service.connectDiscoveredNetwork(controls.joining, password.text))
            controls.joining = null
        }
      }
      SettingsButton {
        controller: controls.popup.controller
        text: "Cancel"
        onClicked: controls.joining = null
      }
    }
  }

  SectionHeading {
    width: parent.width
    visible: controls.alternatives.length > 0
    controller: controls.popup.controller
    iconName: "wifi"
    title: "Saved networks"
  }

  Label {
    width: parent.width
    visible: controls.popup.service.wifiConnecting
    text: controls.popup.service.connectingNetwork ? "Connecting to " + controls.popup.service.connectingNetwork.name + "…" : "Connecting…"
    elide: Text.ElideNone
    wrapMode: Text.Wrap
  }

  Label {
    width: parent.width
    visible: text !== "" && !controls.alternatives.includes(controls.failedNetwork)
      && !controls.nearby.includes(controls.failedNetwork)
    text: controls.popup.service.wifiError
    color: controls.popup.controller.controlWarningText
    elide: Text.ElideNone
    wrapMode: Text.Wrap
  }

  ConnectionDeviceList {
    id: wifiScroll

    width: parent.width
    entries: controls.alternatives
    visible: entries.length > 0
    rowSpacing: 2
    keyForEntry: network => JSON.stringify([network.device.name, network.name, network.security])
    panelVisible: controls.popup.visible
    keyboardEnabled: controls.popup.pinned
    focusFallback: controls.closeButtonItem
    delegate: Action {
      required property var entry
      readonly property var modelData: entry
      failure: entry && entry === controls.failedNetwork ? controls.popup.service.wifiError : ""
      readonly property bool connecting: modelData && (modelData.state === ConnectionState.Connecting
        || controls.popup.service.connectingNetwork === modelData)
      width: wifiScroll.rowWidth
      flat: true
      title: modelData ? modelData.name || "Hidden network" : "Network unavailable"
      detail: title + "\n" + subtitle + (modelData ? "\nDevice: " + modelData.device.name : "")
      subtitle: !modelData ? "Unavailable" : connecting ? "Connecting..."
        : (modelData.connected ? "Connected · " : "") + controls.popup.strengthText(modelData.signalStrength)
      qualityColor: modelData && !connecting
        ? controls.popup.strengthColor(modelData.signalStrength) : controls.popup.controller.controlSecondaryText
      qualityText: modelData && !connecting ? controls.popup.strengthText(modelData.signalStrength) : ""
      iconName: connecting ? "wifi-connecting" : LevelIcons.wifi(modelData?.signalStrength)
      active: modelData && (modelData.connected || connecting)
      enabled: modelData !== null && controls.popup.service.wifiEnabled && controls.popup.service.wifiHardwareEnabled
        && !controls.popup.service.wifiConnecting && !modelData.connected
      onActivated: {
        controls.joining = null
        controls.popup.requestOpen(true)
        controls.popup.service.connectNetwork(modelData)
      }
    }
  }

  Label {
    width: parent.width
    visible: controls.popup.service.wifiAvailable && controls.radioOn
      && !controls.popup.service.wifiConnected && controls.alternatives.length === 0
    text: "No saved networks in range"
    verticalAlignment: Text.AlignVCenter
  }

  SectionHeading {
    width: parent.width
    visible: nearbyList.visible
    controller: controls.popup.controller
    iconName: "wifi"
    title: "Nearby networks"
  }
  ConnectionDeviceList {
    id: nearbyList
    width: parent.width
    visible: entries.length > 0 && controls.popup.service.wifiEnabled
    entries: controls.nearby
    keyForEntry: network => JSON.stringify([network.device.name, network.name, network.security])
    panelVisible: controls.popup.visible
    keyboardEnabled: controls.popup.pinned
    focusFallback: controls.closeButtonItem
    delegate: Action {
      required property var entry
      width: nearbyList.rowWidth
      failure: entry && entry === controls.failedNetwork ? controls.popup.service.wifiError : ""
      flat: true
      title: entry?.name ?? ""
      iconName: LevelIcons.wifi(entry?.signalStrength)
      subtitle: entry && controls.popup.service.wifiNeedsPassphrase(entry) ? "Password required" : "Connect without password"
      enabled: !!entry && !controls.popup.service.wifiConnecting && controls.popup.service.wifiHardwareEnabled
      onActivated: {
        const network = entry
        controls.popup.requestOpen(true)
        controls.joining = null
        if (controls.popup.service.wifiNeedsPassphrase(network)) controls.joining = network
        else controls.popup.service.connectDiscoveredNetwork(network, "")
      }
    }
  }
  SettingsButton {
    objectName: "addHiddenNetwork"
    parent: controls.popup.headerActions
    controller: controls.popup.controller
    iconName: "plus"
    text: controls.width >= 360 ? "Hidden network…" : ""
    description: "Add hidden Wi-Fi network…"
    quiet: true
    focusPolicy: controls.popup.pinned ? Qt.StrongFocus : Qt.NoFocus
    visible: controls.popup.service.wifiAvailable
    onClicked: {
      const service = controls.popup.service
      controls.popup.requestClose(true)
      service.addHiddenRequested = true
      controls.popup.controller.openSystemSettings(controls.popup.panel.screen, "wifi")
    }
  }

}
