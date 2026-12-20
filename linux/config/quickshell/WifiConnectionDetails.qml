pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import "DesignTokens.js" as Design

ColumnLayout {
  id: details
  required property var controller
  required property string adapter
  property var addresses: []
  property var radio: []
  readonly property bool nativeDetails: Quickshell.env("QS_BACKEND") === "rust"
  property int requestId: 0
  spacing: Design.spacing.small

  function validRows(rows) {
    return Array.isArray(rows) && rows.every(row => typeof row === "string")
  }

  function fallback() {
    deadline.stop()
    channel.active = false
    if (!network.running) {
      network.targetAdapter = adapter
      network.running = true
    }
  }

  function load() {
    addresses = []
    radio = []
    ++requestId
    if (!nativeDetails && !link.running) link.readLink()
    if (!network.running && nativeDetails && channel.backend?.ready) {
      channel.active = true
      channel.start()
      if (channel.request({ id: requestId, adapter: details.adapter })) {
        deadline.restart()
        return
      }
    }
    fallback()
  }

  Component.onCompleted: load()
  onAdapterChanged: if (requestId) load()

  BackendChannel {
    id: channel
    backend: details.controller.preferences?.backend ?? null
    module: "wifi"
    active: false
    onReceived: result => {
      if (!deadline.running || result?.id !== details.requestId || result.adapter !== details.adapter) return
      if (!details.validRows(result.rows)) {
        details.fallback()
        return
      }
      deadline.stop()
      channel.active = false
      details.addresses = result.rows
    }
    onInterrupted: if (deadline.running) details.fallback()
  }
  Timer {
    id: deadline
    interval: 6000
    onTriggered: details.fallback()
  }
  Process {
    id: network
    property string targetAdapter
    command: details.nativeDetails
      ? ["timeout", "8", Quickshell.shellPath("backend/target/release/qs-backend"), "helper", "wifi", targetAdapter]
      : ["timeout", "4", "nmcli", "-t", "-e", "no", "-f",
      "IP4.ADDRESS,IP4.GATEWAY,IP4.DNS,IP6.ADDRESS,IP6.GATEWAY,IP6.DNS", "device", "show", targetAdapter]
    stdout: StdioCollector { id: ipOutput }
    onExited: (code, status) => {
      if (network.targetAdapter !== details.adapter) {
        if (!deadline.running) details.fallback()
        return
      }
      if (code || status) return
      if (details.nativeDetails) {
        try {
          const rows = JSON.parse(ipOutput.text)
          if (details.validRows(rows)) details.addresses = rows
        } catch (_) {}
        return
      }
      const rows = []
      for (const line of ipOutput.text.split("\n")) {
        const match = /^IP([46])\.(ADDRESS|GATEWAY|DNS)(?:\[\d+\])?:(.+)$/.exec(line)
        if (!match || match[3] === "--") continue
        const label = ({ ADDRESS: "address", GATEWAY: "gateway", DNS: "DNS" })[match[2]]
        rows.push("IPv" + match[1] + " " + label + ": " + match[3])
      }
      details.addresses = rows
    }
  }
  Process {
    id: link
    property string targetAdapter
    function readLink() {
      targetAdapter = details.adapter
      running = true
    }
    command: ["timeout", "4", "iw", "dev", targetAdapter, "link"]
    stdout: StdioCollector { id: linkOutput }
    onExited: (code, status) => {
      if (link.targetAdapter !== details.adapter) {
        link.readLink()
        return
      }
      if (code || status) return
      const rows = []
      const frequency = linkOutput.text.match(/\bfreq:\s*([\d.]+)/)
      if (frequency) rows.push("Frequency: " + frequency[1] + " MHz")
      for (const line of linkOutput.text.split("\n")) {
        const rate = line.match(/\b([rt]x) bitrate:\s*([\d.]+ \S+)/)
        if (rate) rows.push((rate[1] === "rx" ? "Receive" : "Transmit") + " link rate: " + rate[2])
      }
      details.radio = rows
    }
  }
  TextEdit {
    Layout.fillWidth: true
    readOnly: true
    selectByMouse: true
    wrapMode: TextEdit.Wrap
    textFormat: TextEdit.PlainText
    text: details.addresses.concat(details.radio).join("\n")
      || (deadline.running || network.running || link.running ? "Reading connection details…" : "Connection details unavailable.")
    font.family: details.controller.fontFamily
    font.pixelSize: Design.typography.body
    color: details.controller.controlPrimaryText
  }
}
