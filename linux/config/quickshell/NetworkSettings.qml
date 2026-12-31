pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts

DesktopPage {
  id: page
  helper: "network_settings"
  timeoutSeconds: 50
  property bool profilesOnly: false
  headerRefresh: profilesOnly
  readonly property var network: controller.connectivity
  readonly property var vpn: controller.vpnService
  Connections {
    target: page.profilesOnly ? null : page.settingsWindow
    function onRevealField(key) {
      if (key === "vpn" && page.settingsWindow.section === "network")
        page.settingsWindow.revealRow(nordSection.visible ? nordSection : profileSection)
    }
  }
  SettingsSection {
    visible: !page.profilesOnly
    Layout.fillWidth: true
    controller: page.controller
    title: "Ethernet"
    searchKey: "ethernet"
    iconName: "ethernet-port"
    RowLayout {
      Layout.fillWidth: true
      PageText {
        controller: page.controller
        color: page.network?.ethernetError ? page.controller.controlWarningText : page.controller.controlPrimaryText
        text: !page.network?.ethernetAvailable ? "No wired interface available"
          : page.network.ethernetError || [page.network.ethernetName === "Ethernet" ? "" : page.network.ethernetName,
            page.network.ethernetConnected && !page.network.ethernetBusy ? "Connected"
              : page.network.ethernetStatus(page.network.ethernetDevice)].filter(Boolean).join(" · ")
      }
      SettingsButton {
        controller: page.controller
        visible: !!page.network?.ethernetAvailable
        enabled: !page.network?.ethernetBusy
        text: page.network?.ethernetBusy ? "Updating…" : page.network?.ethernetConnected ? "Disconnect" : "Connect"
        description: text + " Ethernet"
        onClicked: page.network.setEthernetEnabled(!page.network.ethernetConnected)
      }
    }
  }
  SettingsSection {
    id: nordSection
    Layout.fillWidth: true
    controller: page.controller
    visible: !page.profilesOnly && !!page.vpn?.installed
    title: "NordVPN"
    iconName: "shield"
    PageText { controller: page.controller; text: page.vpn?.error || page.vpn?.statusError || page.vpn?.statusText || "" }
    SettingsChoice {
      controller: page.controller
      Layout.fillWidth: true
      Accessible.name: "NordVPN location"
      enabled: !page.vpn?.busy
      model: page.vpn?.locationOptions ?? []
      textRole: "label"
      currentIndex: model.findIndex(option => option.value === page.vpn?.selectedLocation)
      onActivated: index => page.vpn.selectLocation(model[index].value)
    }
    SettingsButton {
      controller: page.controller
      visible: !!page.vpn?.connected && !!page.vpn?.destinationEdited
      enabled: !page.vpn?.busy
      text: "Switch location"
      onClicked: page.vpn.connectLocation(page.vpn.selectedLocation)
    }
    PageText {
      controller: page.controller
      visible: !!text
      text: page.vpn?.locationsError || ""
    }
    SettingsButton {
      controller: page.controller
      visible: !page.vpn?.statusKnown || !!page.vpn?.locationsError
      text: "Retry NordVPN"
      onClicked: { page.vpn.refresh(); page.vpn.refreshLocations() }
    }
    SettingsButton {
      controller: page.controller
      text: page.vpn?.connected ? "Disconnect VPN" : "Connect VPN"
      enabled: !!page.vpn?.statusKnown && !page.vpn.busy
      onClicked: page.vpn.toggle()
    }
  }
  SettingsSection {
    id: profileSection
    Layout.fillWidth: true
    controller: page.controller
    title: page.profilesOnly ? "Saved profiles" : "VPN and WireGuard profiles"
    iconName: "key-round"
    headerActions: page.profilesOnly ? refreshProfiles : null
    Component {
      id: refreshProfiles
      SettingsButton {
        controller: page.controller
        iconName: "refresh-cw"
        quiet: true
        enabled: !page.busy
        description: "Refresh VPN and WireGuard profiles"
        focusPolicy: page.settingsWindow.pinned ? Qt.StrongFocus : Qt.NoFocus
        onClicked: page.run()
      }
    }
    PageText {
      visible: !tunnels.count && !page.busy && !page.error
      controller: page.controller
      text: "No saved VPN profiles."
    }
    Repeater {
      id: tunnels
      model: page.snapshot?.profiles.filter(row => row.vpn) ?? []
      delegate: RowLayout {
        id: tunnel
        required property var modelData
        Layout.fillWidth: true
        PageText {
          controller: page.controller
          text: tunnel.modelData.name + " · " + (tunnel.modelData.pending ? "Changing…"
            : tunnel.modelData.active ? "Connected" : "Disconnected")
        }
        SettingsButton {
          controller: page.controller
          text: tunnel.modelData.active ? "Disconnect" : "Connect"
          Accessible.name: text + " " + tunnel.modelData.name
          enabled: !page.busy && !tunnel.modelData.pending
          onClicked: {
            if (page.profilesOnly) page.settingsWindow.requestOpen(true)
            page.run("vpn", { uuid: tunnel.modelData.uuid, activation: tunnel.modelData.activation }, profileSection)
          }
        }
      }
    }
  }
  SettingsSection {
    visible: !page.profilesOnly
    Layout.fillWidth: true
    controller: page.controller
    title: "DNS for active connections"
    id: dnsCard
    searchKey: "dns"
    iconName: "network"
    PageText {
      controller: page.controller
      text: connections.count ? "Applies on reconnect. To reset, clear servers and allow automatic DNS."
        : "No editable active profiles."
    }
    Repeater {
      id: connections
      model: page.profilesOnly ? [] : page.snapshot?.profiles.filter(row => row.active && row.families.length) ?? []
      delegate: ColumnLayout {
        id: profile
        required property var modelData
        Layout.fillWidth: true
        PageText { controller: page.controller; text: profile.modelData.name; font.bold: true }
        PageText {
          controller: page.controller
          text: "In use: " + (profile.modelData.dns.join(", ") || "No DNS servers reported")
        }
        Repeater {
          model: profile.modelData.families
          delegate: ColumnLayout {
            id: family
            required property var modelData
            readonly property string label: "IPv" + modelData.version
            Layout.fillWidth: true
            SettingsTextField {
              id: servers
              Layout.fillWidth: true
              controller: page.controller
              text: family.modelData.servers
              placeholderText: family.label + " DNS servers, comma separated"
              Accessible.name: profile.modelData.name + " " + placeholderText
            }
            SettingsToggle {
              id: automatic
              Layout.fillWidth: true
              controller: page.controller
              text: "Allow automatic " + family.label + " DNS"
              checked: !family.modelData.ignore
            }
            SettingsButton {
              controller: page.controller
              text: "Save " + family.label + " DNS"
              enabled: (automatic.checked || !!servers.text.trim())
                && (servers.text !== family.modelData.servers || automatic.checked === family.modelData.ignore)
              onClicked: page.run("dns", { uuid: profile.modelData.uuid, previous: family.modelData,
                servers: servers.text, ignore: !automatic.checked }, dnsCard)
            }
          }
        }
      }
    }
  }
  SettingsSection {
    id: proxyCard
    Layout.fillWidth: true
    controller: page.controller
    visible: !page.profilesOnly && !!page.snapshot?.proxy
    enabled: !!page.snapshot?.proxy?.writable
    title: "Application proxy"
    iconName: "globe"
    PageText {
      controller: page.controller
      text: "Current: " + (page.snapshot?.proxy?.mode ?? "") + " · Apps using GNOME settings"
    }
    SettingsChoice {
      id: mode
      Layout.fillWidth: true
      controller: page.controller
      Accessible.name: "Proxy mode"
      model: ["Disabled", "Automatic (PAC)", "Manual"]
      readonly property string selected: ["none", "auto", "manual"][currentIndex] ?? ""
      currentIndex: ["none", "auto", "manual"].indexOf(page.snapshot?.proxy?.mode)
    }
    SettingsTextField {
      id: url
      visible: mode.selected === "auto"
      Layout.fillWidth: true
      controller: page.controller
      placeholderText: "Proxy configuration URL (PAC)"
      Accessible.name: placeholderText
    }
    PageText {
      controller: page.controller
      visible: mode.selected === "manual"
      text: page.snapshot?.proxy?.authenticated ? "Manage authenticated HTTP proxies in native settings."
        : "Leave unused hosts blank. Enter hostnames or IP addresses without credentials."
    }
    component ProxyEndpoint: ColumnLayout {
      id: endpoint
      required property var modelData
      readonly property string label: modelData.protocol.toUpperCase()
      readonly property var draft: ({ host: hostField.text, port: portField.text })
      visible: mode.selected === "manual" && !page.snapshot?.proxy?.authenticated
      Layout.fillWidth: true
      PageText { controller: page.controller; text: endpoint.label }
      RowLayout {
        Layout.fillWidth: true
        SettingsTextField {
          id: hostField
          controller: page.controller
          Layout.fillWidth: true
          Layout.minimumWidth: 0
          text: endpoint.modelData.host
          placeholderText: "Host"
          Accessible.name: endpoint.label + " proxy host"
        }
        SettingsTextField {
          id: portField
          controller: page.controller
          Layout.preferredWidth: 88
          placeholderText: "Port"
          text: endpoint.modelData.port || ""
          Accessible.name: endpoint.label + " proxy port"
          validator: IntValidator { bottom: 1; top: 65535 }
        }
      }
    }
    Repeater {
      id: endpoints
      model: page.snapshot?.proxy?.endpoints ?? []
      delegate: ProxyEndpoint {}
    }
    SettingsTextField {
      id: bypass
      Layout.fillWidth: true
      controller: page.controller
      visible: mode.selected === "manual" && !page.snapshot?.proxy?.authenticated
      text: page.snapshot?.proxy?.bypass ?? ""
      placeholderText: "Bypass hosts, comma separated"
      Accessible.name: placeholderText
    }
    SettingsButton {
      controller: page.controller
      text: "Apply proxy"
      enabled: mode.selected === "manual" ? !page.snapshot?.proxy?.authenticated
        : mode.selected === "auto" ? !!url.text.trim() : page.snapshot?.proxy?.mode !== "none"
      onClicked: {
        const values = {}
        for (let i = 0; i < endpoints.count; i++) {
          const row = endpoints.itemAt(i) as ProxyEndpoint
          values[row.modelData.protocol] = row.draft
        }
        page.run("proxy", { mode: mode.selected, previous: page.snapshot.proxy,
          endpoints: values, bypass: bypass.text, url: url.text.trim() }, proxyCard)
      }
    }
  }
  SettingsButton {
    visible: !page.profilesOnly
    controller: page.controller
    iconName: "wifi"
    text: "Wi-Fi settings"
    onClicked: page.settingsWindow.navigate("connectivity")
  }
}
