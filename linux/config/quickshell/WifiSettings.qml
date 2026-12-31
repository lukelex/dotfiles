pragma ComponentBehavior: Bound

import Quickshell.Networking
import QtQuick
import "LevelIcons.js" as LevelIcons
import QtQuick.Layouts
import QtQuick.Controls.Basic as Controls

ColumnLayout {
  id: page
  readonly property alias setupActions: setupActions
  required property var controller
  required property var service
  spacing: 16
  property var pendingPassphraseNetwork: null
  property string actionKey: ""
  property string actionName: ""
  property bool unavailableExpanded: false
  property string setup: ""
  property string setupName: ""
  property string setupNotice: ""
  signal setupOpened()
  function configure(kind, name = "") {
    if (setup) return
    pendingPassphraseNetwork = null
    setupNotice = ""
    setupName = name
    setup = kind
    setupOpened()
  }
  function consumeRequest() {
    if (service.addHiddenRequested) {
      service.addHiddenRequested = false
      configure("hidden")
    }
  }
  Component.onCompleted: consumeRequest()
  Connections {
    target: page.service
    function onAddHiddenRequestedChanged() { page.consumeRequest() }
  }
  signal disclosureToggled()
  readonly property bool radioReady: service.wifiAvailable && service.wifiEnabled && service.wifiHardwareEnabled
  readonly property bool multipleAdapters: service._wifiDevices.length > 1
  readonly property var currentNetworks: service.knownNetworks.filter(network => network && network.connected)
  readonly property var availableSaved: service.knownNetworks.filter(network => network && !network.connected
    && (network.signalStrength > 0 || network.stateChanging || network === page.service.connectingNetwork))
  readonly property var unavailableSaved: service.knownNetworks.filter(network => network && !network.connected
    && network.signalStrength <= 0 && !network.stateChanging && network !== page.service.connectingNetwork)
  readonly property var allNetworks: service.knownNetworks.concat(service.discoveredNetworks).filter(network => network !== null)
  readonly property bool errorHasRow: actionKey !== "" && allNetworks.some(network => page.networkKey(network) === actionKey)

  function networkKey(network) {
    if (!network || !network.device) return ""
    return JSON.stringify([network.device.name, network.name, network.security])
  }

  // Retain delegates and order through signal changes. New entries append; only
  // disappeared entries are removed, so typing and focus survive scan updates.
  function syncRows(model, networks) {
    const available = new Map()
    for (const network of networks) {
      const identity = page.networkKey(network)
      if (identity) available.set(identity, network)
    }
    for (let index = model.count - 1; index >= 0; index--) {
      const record = model.get(index)
      const identity = record.identity
      const network = available.get(identity)
      if (!network) {
        model.remove(index)
        continue
      }
      if (record.network !== network)
        model.setProperty(index, "network", network)
      available.delete(identity)
    }
    for (const [identity, network] of available)
      model.append({ identity, network })
  }

  function beginAction(network) {
    page.actionKey = page.networkKey(network)
    page.actionName = network.name || "Hidden network"
    page.service.clearErrors()
  }

  function signalColor(network) {
    if (!network) return page.controller.controlSecondaryText
    if (network.signalStrength <= 0) return page.controller.controlSecondaryText
    if (network.signalStrength < 0.25) return page.controller.urgent
    if (network.signalStrength < 0.5) return page.controller.controlWarningText
    if (network.signalStrength < 0.75) return page.controller.controlActiveIcon
    return page.controller.controlDownloadIcon
  }

  function securityLabel(network) {
    if (!network) return "Unavailable"
    return network.security === WifiSecurityType.Open ? "Open"
      : network.security === WifiSecurityType.Owe ? "Encrypted · no password" : "Secured"
  }

  onVisibleChanged: {
    if (!visible) {
      page.pendingPassphraseNetwork = null
      page.unavailableExpanded = false
    }
  }
  onAllNetworksChanged: {
    if (page.pendingPassphraseNetwork && !page.allNetworks.includes(page.pendingPassphraseNetwork))
      page.pendingPassphraseNetwork = null
  }
  Connections {
    target: page.service
    function onWifiEnabledChanged() { if (!page.service.wifiEnabled) page.pendingPassphraseNetwork = null }
    function onConnectingNetworkChanged() {
      if (page.service.connectingNetwork) {
        page.actionKey = page.networkKey(page.service.connectingNetwork)
        page.actionName = page.service.connectingNetwork.name
      }
    }
  }

  component Label: Text {
    color: page.controller.controlSecondaryText
    font.family: page.controller.fontFamily
    font.pixelSize: 12
    textFormat: Text.PlainText
    wrapMode: Text.Wrap
  }

  component Button: SettingsButton {
    controller: page.controller
  }

  component NetworkRow: ColumnLayout {
    id: row
    required property var network
    // Copy display fields: native objects can be destroyed before model removal.
    readonly property var details: ({ name: network?.name || "Network unavailable",
      security: network?.security ?? WifiSecurityType.Unknown,
      signalStrength: network?.signalStrength || 0, known: network?.known || false,
      connected: network?.connected || false, stateChanging: network?.stateChanging || false,
      device: { name: network?.device?.name || "" } })
    property bool current: false
    property bool offline: false
    property bool confirmForget: false
    property bool expanded: false
    readonly property bool busy: details.stateChanging || (network !== null && page.service.connectingNetwork === network)
    readonly property bool narrow: width < 370
    readonly property bool enterprise: [WifiSecurityType.WpaEap, WifiSecurityType.Wpa2Eap].includes(details.security)
    readonly property string identity: page.networkKey(network)
    spacing: 8
    enabled: network !== null
    onNetworkChanged: { confirmForget = false; expanded = false }
    onIdentityChanged: expanded = false
    onVisibleChanged: { if (!visible) confirmForget = false }

    ConnectivityEntry {
      Layout.fillWidth: true
      controller: page.controller
      title: row.details.name || "Hidden network"
      showCurrentCheck: false
      iconName: row.network && page.service.connectingNetwork === row.network
        ? "wifi-connecting" : LevelIcons.wifi(row.details.signalStrength)
      iconColor: page.signalColor(row.network)
      current: row.current
      narrow: width < (row.current ? 520 : 370)
      locked: row.details.security !== WifiSecurityType.Open
      ColumnLayout {
        Layout.fillWidth: true
        Flow {
          Layout.fillWidth: true
          spacing: 5
          Label { visible: row.current || row.busy; text: row.current ? "Connected ·" : "Connecting… ·" }
          Label {
            text: row.offline ? "Out of range" : row.details.signalStrength > 0 && row.details.signalStrength <= 1
              ? page.service.wifiStrengthText(row.details.signalStrength) + " signal"
                + (row.current ? " (" + Math.round(row.details.signalStrength * 100) + "%)" : "")
              : "Signal unavailable"
            color: page.signalColor(row.network)
          }
          Label { text: "· " + page.securityLabel(row.network) }
          Label {
            visible: page.multipleAdapters || row.current
            text: "· " + (row.details.device?.name || "Adapter unavailable")
          }
        }
      }
      actionDelegate: Component {
        RowLayout {
          spacing: 4
          Button {
            visible: row.current && row.details.connected && !!row.details.device.name
            quiet: true
            iconName: row.expanded ? "chevrons-down-up" : "info"
            text: row.expanded ? "Hide connection details" : "Connection details"
            description: text + " for " + row.details.name
            Accessible.checkable: true
            Accessible.checked: row.expanded
            onClicked: {
              page.disclosureToggled()
              row.expanded = !row.expanded
            }
          }
          Button {
            visible: !row.current && !row.offline
            text: row.busy ? "Connecting…" : row.details.known || page.service.wifiCanConnectDiscovered(row.details) ? "Connect" : row.enterprise ? "Configure…" : "Unsupported"
            description: text + " " + (row.details.name || "hidden Wi-Fi")
            enabled: !page.setup && page.radioReady && !page.service.wifiConnecting
              && (row.details.known || row.enterprise || page.service.wifiCanConnectDiscovered(row.details))
            onClicked: {
              page.beginAction(row.network)
              if (row.network.known)
                page.service.connectNetwork(row.network)
              else if (row.enterprise)
                page.configure("enterprise", row.network.name)
              else if (page.service.wifiNeedsPassphrase(row.network)) {
                page.pendingPassphraseNetwork = row.network
                Qt.callLater(credentials.focusPassword)
              } else
                page.service.connectDiscoveredNetwork(row.network, "")
            }
          }
          Loader {
            active: row.details.known && !row.current
            visible: active
            sourceComponent: manageActions
          }
        }
      }
      Component {
        id: manageActions
        Button {
          id: overflow
          iconName: "ellipsis"
          implicitWidth: 36
          quiet: true
          description: "Manage " + row.details.name
          enabled: !page.setup && !row.busy && !page.service.wifiConnecting
          onClicked: manageMenu.popup()
          Controls.Menu {
            id: manageMenu
            x: overflow.width - width
            y: overflow.height
            width: 180
            background: Rectangle { radius: 10; color: page.controller.controlSurface; border.color: page.controller.controlSurfaceBorder }
            Controls.MenuItem {
              id: activateItem
              text: "Activate saved profile"
              visible: row.offline
              height: visible ? implicitHeight : 0
              enabled: row.offline && page.radioReady && !page.service.wifiConnecting
              onTriggered: {
                page.beginAction(row.network)
                page.service.connectNetwork(row.network)
              }
              contentItem: Label { text: activateItem.text; color: page.controller.controlPrimaryText }
              background: Rectangle { color: activateItem.highlighted ? page.controller.controlHover : "transparent"; radius: 8 }
            }
            Controls.MenuItem {
              id: passwordItem
              text: "Change password…"
              visible: !row.details.connected && row.network?.nmSettings?.length === 1
                && page.service.wifiCanConnectDiscovered(row.details) && page.service.wifiNeedsPassphrase(row.details)
              height: visible ? implicitHeight : 0
              enabled: visible && page.radioReady
              onTriggered: {
                page.pendingPassphraseNetwork = row.network
                Qt.callLater(credentials.focusPassword)
              }
              contentItem: Label { text: passwordItem.text; color: page.controller.controlPrimaryText }
              background: Rectangle { color: passwordItem.highlighted ? page.controller.controlHover : "transparent"; radius: 8 }
            }
            Controls.MenuItem {
              id: forgetItem
              text: "Forget network…"
              enabled: !row.details.connected && !row.busy
              onTriggered: row.confirmForget = true
              contentItem: Label { text: forgetItem.text; color: page.controller.controlPrimaryText }
              background: Rectangle { color: forgetItem.highlighted ? page.controller.controlHover : "transparent"; radius: 8 }
            }
          }
        }
      }
    }

    Loader {
      Layout.fillWidth: true
      active: row.current && row.expanded && row.details.connected
      visible: active
      sourceComponent: WifiConnectionDetails {
        controller: page.controller
        adapter: row.details.device.name
      }
    }
    Loader {
      id: credentials
      signal focusPassword()
      Layout.fillWidth: true
      active: row.network !== null && page.pendingPassphraseNetwork === row.network
      visible: active
      sourceComponent: ColumnLayout {
        Connections {
          target: credentials
          function onFocusPassword() { if (credentials.active) passphrase.forceActiveFocus() }
        }
        onVisibleChanged: { if (!visible) passphrase.clear() }
        spacing: 8
        SettingsTextField {
          id: passphrase
          controller: page.controller
          Layout.fillWidth: true
          placeholderText: "Wi-Fi password"
          echoMode: TextInput.Password
          Accessible.name: "Password for " + row.details.name
          onAccepted: { if (connectButton.enabled) connectButton.clicked() }
        }
        RowLayout {
          Layout.fillWidth: true
          Layout.alignment: Qt.AlignRight
          Button {
            text: "Cancel"
            quiet: true
            onClicked: { passphrase.clear(); page.pendingPassphraseNetwork = null }
          }
          Button {
            id: connectButton
            text: row.details.known ? "Save and connect" : "Connect"
            description: "Connect to " + row.details.name
            enabled: page.radioReady && !page.service.wifiConnecting && passphrase.text.length >= 8 && passphrase.text.length <= 63
            onClicked: {
              const secret = passphrase.text
              passphrase.clear()
              page.pendingPassphraseNetwork = null
              page.beginAction(row.network)
              if (row.details.known) page.service.connectNetwork(row.network, secret)
              else page.service.connectDiscoveredNetwork(row.network, secret)
            }
          }
        }
      }
    }
    Label {
      Layout.fillWidth: true
      visible: page.actionKey === row.identity && page.service.wifiError !== ""
      text: page.service.wifiError
      color: page.controller.controlWarningText
    }
    Loader {
      Layout.fillWidth: true
      visible: row.confirmForget
      active: row.confirmForget
      sourceComponent: ColumnLayout {
        Label { Layout.fillWidth: true; text: "Forget “" + row.details.name + "” and its saved credentials?" }
        RowLayout {
          Layout.alignment: Qt.AlignRight
          Button { text: "Cancel"; quiet: true; onClicked: row.confirmForget = false }
          Button {
            text: "Forget"
            destructive: true
            enabled: !row.details.connected && !row.busy && !page.service.wifiConnecting
            onClicked: {
              page.beginAction(row.network)
              page.service.forgetWifiNetwork(row.network)
              row.confirmForget = false
            }
          }
        }
      }
    }
  }

  component NetworkGroup: Item {
    id: group
    required property var entries
    property bool current: false
    property bool offline: false
    property alias count: records.count
    implicitHeight: rows.implicitHeight
    visible: count > 0
    ListModel { id: records; dynamicRoles: true }
    onEntriesChanged: page.syncRows(records, entries)
    ColumnLayout {
      id: rows
      width: group.width
      spacing: 0
      Repeater {
        model: !group.offline || page.unavailableExpanded ? records : null
        delegate: ColumnLayout {
          id: entryRow
          required property var network
          required property int index
          Layout.fillWidth: true
          spacing: 0
          Rectangle {
            Layout.fillWidth: true
            implicitHeight: 1
            visible: entryRow.index > 0
            color: page.controller.controlSurfaceBorder
          }
          NetworkRow {
            Layout.fillWidth: true
            Layout.topMargin: group.current && !entryRow.index ? 0 : 12
            Layout.bottomMargin: group.current && entryRow.index === group.count - 1 ? 0 : 12
            network: entryRow.network
            current: group.current
            offline: group.offline
          }
        }
      }
    }
  }

  SettingsSection {
    Layout.fillWidth: true
    controller: page.controller
    visible: !!page.setup || !!page.setupNotice
    title: page.setup === "edit" ? "Saved Wi-Fi profiles" : page.setup === "enterprise" ? "Enterprise Wi-Fi" : page.setup ? "Hidden network" : "Wi-Fi"
    iconName: "wifi"
    Loader {
      Layout.fillWidth: true
      active: !!page.setup
      visible: active
      sourceComponent: WifiProfileEditor {
        controller: page.controller
        editing: page.setup === "edit"
        networkName: page.setupName
        canJoin: page.radioReady && !page.service.wifiConnecting
        onDismissed: notice => {
          page.setupNotice = notice
          page.setup = ""
        }
      }
    }
    PageText { controller: page.controller; visible: !!text; text: page.setupNotice }
  }
  SettingsSection {
    Layout.fillWidth: true
    controller: page.controller
    id: connectionCard
    title: "Connection"
    enabled: !page.setup
    iconName: "wifi"
    headerActions: RowLayout {
      spacing: 8
      Button {
        visible: page.radioReady
        description: page.service.wifiRescanSuspended ? "Requesting scan…" : "Scan again"
        text: connectionCard.width >= 460 ? description : ""
        iconName: "refresh-cw"
        quiet: true
        enabled: page.radioReady && !page.service.wifiRescanSuspended
        onClicked: page.service.rescanWifi()
      }
      SettingsToggle {
        Layout.preferredWidth: indicator.implicitWidth
        controller: page.controller
        description: page.service.wifiEnabled ? "Wi-Fi is on" : "Wi-Fi is off"
        checked: page.service.wifiEnabled
        enabled: page.service.wifiAvailable && (page.service.wifiEnabled || page.service.wifiHardwareEnabled)
        Accessible.name: "Wi-Fi"
        onClicked: {
          page.actionKey = ""
          page.service.clearErrors()
          page.service.setWifiEnabled(!page.service.wifiEnabled)
        }
      }
      Button {
        iconName: "info"
        quiet: true
        description: "Passwords go directly to NetworkManager. Saved networks and credentials are managed by NetworkManager, not stored in dotfiles."
      }
    }

  NetworkGroup { Layout.fillWidth: true; entries: page.currentNetworks; current: true }
  RowLayout {
    Layout.fillWidth: true
    visible: page.currentNetworks.length === 0
    LucideIcon {
      Layout.preferredWidth: 22
      Layout.preferredHeight: 22
      source: page.controller.icon(!page.service.wifiAvailable ? "unplug" : page.radioReady ? "wifi-zero" : "wifi-off")
      color: page.controller.controlSecondaryText
    }
    Label {
      Layout.fillWidth: true
      text: !page.service.wifiAvailable ? "No Wi-Fi adapter available"
        : !page.service.wifiHardwareEnabled ? "Wi-Fi is hardware blocked"
        : !page.service.wifiEnabled ? "Wi-Fi is off" : "Not connected"
    }
  }
  Label {
    Layout.fillWidth: true
    visible: page.service.wifiError !== "" && !page.errorHasRow
    text: (page.actionKey ? page.actionName + ": " : "") + page.service.wifiError
    color: page.controller.controlWarningText
  }
  Flow {
    id: setupActions
    Layout.fillWidth: true
    spacing: 8
    Button {
      quiet: true
      iconName: "wifi"
      text: "Add hidden network…"
      enabled: !page.setup && page.radioReady
      onClicked: page.configure("hidden")
    }
    Button {
      quiet: true
      iconName: "sliders"
      text: "Edit saved Wi-Fi profiles…"
      enabled: !page.setup
      onClicked: page.configure("edit")
    }
  }
  }

  SettingsSection {
    Layout.fillWidth: true
    controller: page.controller
    title: "Saved networks"
    enabled: !page.setup
    visible: page.radioReady && page.availableSaved.length > 0
    iconName: "wifi"
    NetworkGroup { Layout.fillWidth: true; entries: page.availableSaved }
  }
  SettingsSection {
    Layout.fillWidth: true
    controller: page.controller
    title: "Other nearby networks"
    enabled: !page.setup
    visible: page.radioReady
    iconName: "search"
    NetworkGroup { Layout.fillWidth: true; entries: page.service.discoveredNetworks }
    Label {
      Layout.fillWidth: true
      visible: page.service.discoveredNetworks.length === 0
      text: page.service.wifiRescanSuspended ? "Requesting scan…" : "No new networks found."
    }
  }
  SettingsSection {
    Layout.fillWidth: true
    visible: page.unavailableSaved.length > 0
    controller: page.controller
    title: "Unavailable saved networks"
    summary: String(page.unavailableSaved.length)
    enabled: !page.setup
    iconName: "wifi-zero"
    collapsible: true
    expanded: page.unavailableExpanded
    onToggled: {
      page.disclosureToggled()
      page.unavailableExpanded = !page.unavailableExpanded
    }
    NetworkGroup {
      Layout.fillWidth: true
      entries: page.unavailableSaved
      offline: true
      visible: page.unavailableExpanded && count > 0
    }
  }
}
