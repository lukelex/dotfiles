pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io

ColumnLayout {
  id: form
  required property var controller
  required property bool editing
  required property string networkName
  required property bool canJoin
  signal dismissed(string notice)
  readonly property bool discovered: networkName !== ""
  readonly property var modes: discovered ? ["peap", "ttls", "tls"]
    : ["wpa-psk", "sae", "open", "owe", "peap", "ttls", "tls"]
  readonly property string mode: modes[security.currentIndex] ?? ""
  readonly property bool enterprise: ["peap", "ttls", "tls"].includes(mode)
  readonly property var previous: profiles.model[profiles.currentIndex] ?? null
  property string problem: ""
  property string payload: ""
  spacing: 8

  function send(action, data) {
    if (worker.running) return
    problem = ""
    payload = JSON.stringify(data)
    worker.command = ["timeout", "50", Quickshell.shellPath("backend/target/release/qs-desktop"), "wifi_profiles", action]
    worker.running = true
  }
  Component.onCompleted: {
    if (editing) send("read", {})
    else if (discovered) identity.forceActiveFocus()
    else ssid.forceActiveFocus()
  }
  Process {
    id: worker
    stdinEnabled: true
    onStarted: {
      write(form.payload + "\n")
      form.payload = ""
    }
    stdout: StdioCollector { id: output }
    stderr: StdioCollector { id: errors }
    onExited: (code, status) => {
      form.payload = ""
      if (code || status) {
        form.problem = code === 124 ? "Request timed out. Check saved networks before retrying."
          : errors.text.trim() || "Wi-Fi request failed."
        return
      }
      try {
        const result = JSON.parse(output.text)
        if (result.saved) {
          form.dismissed(result.notice)
          return
        }
        profiles.model = result.profiles
        profiles.currentIndex = result.profiles.length ? 0 : -1
        if (!result.profiles.length) form.problem = "No saved Wi-Fi profiles."
      } catch (_) { form.problem = "Could not read Wi-Fi profiles." }
    }
  }
  component Field: SettingsTextField {
    controller: form.controller
    Layout.fillWidth: true
    Accessible.name: placeholderText
  }
  ColumnLayout {
    Layout.fillWidth: true
    visible: !form.editing
    enabled: !worker.running
    Field {
      id: ssid
      text: form.networkName
      readOnly: form.discovered
      placeholderText: "Hidden network name (SSID)"
    }
    SettingsChoice {
      id: security
      controller: form.controller
      Layout.fillWidth: true
      Accessible.name: "Wi-Fi security"
      model: form.discovered ? ["PEAP · MSCHAPv2", "TTLS · MSCHAPv2", "EAP-TLS"]
        : ["WPA/WPA2 Personal", "WPA3 Personal", "Open", "Enhanced Open", "PEAP · MSCHAPv2", "TTLS · MSCHAPv2", "EAP-TLS"]
      currentIndex: 0
      onActivated: password.clear()
    }
    Field { id: identity; visible: form.enterprise; placeholderText: "Identity" }
    Field { id: domain; visible: form.enterprise; placeholderText: "Authentication server domain" }
    Field { id: ca; visible: form.enterprise; placeholderText: "CA certificate path (blank for system trust)" }
    Field { id: cert; visible: form.mode === "tls"; placeholderText: "Client certificate path" }
    Field { id: key; visible: form.mode === "tls"; placeholderText: "Private key path" }
    Field {
      id: password
      visible: !["open", "owe"].includes(form.mode)
      placeholderText: form.mode === "tls" ? "Private key password (if encrypted)" : "Wi-Fi password"
      echoMode: TextInput.Password
      onAccepted: { if (save.enabled) save.clicked() }
    }
  }
  SettingsChoice {
    id: profiles
    controller: form.controller
    Layout.fillWidth: true
    visible: form.editing && count > 0
    enabled: !worker.running
    Accessible.name: "Saved Wi-Fi profile"
    model: []
    textRole: "label"
    onActivated: {
      ip.currentIndex = 0
      address.clear()
      gateway.clear()
      form.problem = ""
    }
  }
  ColumnLayout {
    Layout.fillWidth: true
    visible: form.editing && !!form.previous
    enabled: !worker.running
    SettingsToggle {
      id: automatic
      Layout.fillWidth: true
      controller: form.controller
      text: "Connect automatically"
      checked: !!form.previous?.auto
    }
    SettingsToggle {
      id: hidden
      Layout.fillWidth: true
      controller: form.controller
      text: "Hidden network"
      checked: !!form.previous?.hidden
    }
    SettingsChoice {
      id: ip
      controller: form.controller
      Layout.fillWidth: true
      Accessible.name: "IPv4 configuration"
      model: ["Keep IPv4 settings", "Automatic IPv4 (DHCP)", "Manual IPv4"]
      currentIndex: 0
    }
    PageText {
      visible: ip.currentIndex > 0
      controller: form.controller
      text: "This replaces all existing IPv4 addresses and the gateway."
    }
    Field { id: address; visible: ip.currentIndex === 2; placeholderText: "IPv4 address/prefix" }
    Field { id: gateway; visible: ip.currentIndex === 2; placeholderText: "Gateway (optional)" }
  }
  PageText {
    controller: form.controller
    visible: !!text
    text: worker.running ? "Working…" : form.problem || (!form.editing && !form.canJoin ? "Wi-Fi must be on and idle to connect." : "")
  }
  RowLayout {
    SettingsButton {
      id: save
      controller: form.controller
      text: form.editing ? "Save" : "Save and connect"
      enabled: !worker.running && (form.editing ? !!form.previous : form.canJoin && !!ssid.text)
      onClicked: {
        if (form.editing)
          form.send("edit", {previous: form.previous, auto: automatic.checked, hidden: hidden.checked,
            ip: ["keep", "auto", "manual"][ip.currentIndex], address: address.text, gateway: gateway.text})
        else {
          form.send("join", {ssid: ssid.text, hidden: !form.discovered, mode: form.mode,
            identity: identity.text, "domain-suffix-match": domain.text, "ca-cert": ca.text,
            "client-cert": cert.text, "private-key": key.text, password: password.text})
          password.clear()
        }
      }
    }
    SettingsButton {
      controller: form.controller
      text: "Cancel"
      enabled: !worker.running
      onClicked: form.dismissed("")
    }
  }
}
