pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell

DesktopPage {
  id: page
  helper: "network_settings"
  readonly property var network: controller.connectivity
  readonly property var vpn: controller.vpnService
  SettingsSection {
    Layout.fillWidth: true
    controller: page.controller
    title: "Ethernet"
    iconName: "ethernet-port"
    PageText {
      controller: page.controller
      text: !page.network?.ethernetAvailable ? "No wired interface available"
        : page.network.ethernetError || page.network.ethernetName || page.network.ethernetStatus(page.network.ethernetDevice)
    }
    SettingsButton {
      controller: page.controller
      visible: !!page.network?.ethernetAvailable
      enabled: !page.network?.ethernetBusy
      text: page.network?.ethernetConnected ? "Disconnect Ethernet" : "Connect Ethernet"
      onClicked: page.network.setEthernetEnabled(!page.network.ethernetConnected)
    }
    SettingsButton {
      controller: page.controller
      text: "Wi-Fi settings"
      onClicked: page.settingsWindow.navigate("connectivity")
    }
  }
  SettingsSection {
    Layout.fillWidth: true
    controller: page.controller
    visible: !!page.vpn?.installed
    title: "NordVPN"
    iconName: "lock"
    PageText { controller: page.controller; text: page.vpn?.error || page.vpn?.statusError || page.vpn?.statusText || "" }
    SettingsButton {
      controller: page.controller
      text: page.vpn?.connected ? "Disconnect VPN" : "Connect VPN"
      enabled: !!page.vpn?.statusKnown && !page.vpn.busy
      onClicked: page.vpn.toggle()
    }
  }
  SettingsSection {
    Layout.fillWidth: true
    controller: page.controller
    title: "DNS for active connections"
    iconName: "network"
    PageText {
      controller: page.controller
      text: connections.count ? "Saved changes take effect on reconnect. Clear the list and allow automatic DNS to reset."
        : "No editable active profiles."
    }
    Repeater {
      id: connections
      model: page.snapshot?.profiles.filter(row => row.active && row.families.length) ?? []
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
                servers: servers.text, ignore: !automatic.checked })
            }
          }
        }
      }
    }
    SettingsButton {
      controller: page.controller
      visible: !!page.snapshot?.editor
      text: "Edit DNS and VPN profiles"
      onClicked: Quickshell.execDetached(["nm-connection-editor"])
    }
  }
  SettingsSection {
    Layout.fillWidth: true
    controller: page.controller
    visible: !!page.snapshot?.proxy
    enabled: !!page.snapshot?.proxy?.writable
    title: "Application proxy"
    iconName: "globe"
    PageText {
      controller: page.controller
      text: "GNOME proxy mode: " + (page.snapshot?.proxy?.mode ?? "") + ". Applies to apps using GNOME settings."
    }
    SettingsTextField {
      id: url
      Layout.fillWidth: true
      controller: page.controller
      placeholderText: "Proxy configuration URL (PAC)"
      Accessible.name: placeholderText
    }
    SettingsButton {
      controller: page.controller
      text: "Use automatic proxy"
      enabled: !!url.text.trim()
      onClicked: page.run("proxy", { mode: "auto", url: url.text.trim() })
    }
    SettingsButton {
      controller: page.controller
      text: "Disable proxy"
      enabled: page.snapshot?.proxy?.mode !== "none"
      onClicked: page.run("proxy", { mode: "none" })
    }
  }
}
