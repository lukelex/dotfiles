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
    title: "DNS and connection profiles"
    iconName: "network"
    PageText {
      controller: page.controller
      text: page.snapshot?.dns.join("\n") || "No DNS servers reported."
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
