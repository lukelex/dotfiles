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
  spacing: Design.spacing.small

  Process {
    id: network
    command: details.nativeDetails
      ? [Quickshell.shellPath("backend/target/release/qs-backend"), "helper", "wifi", details.adapter]
      : ["timeout", "4", "nmcli", "-t", "-e", "no", "-f",
      "IP4.ADDRESS,IP4.GATEWAY,IP4.DNS,IP6.ADDRESS,IP6.GATEWAY,IP6.DNS", "device", "show", details.adapter]
    running: true
    stdout: StdioCollector { id: ipOutput }
    onExited: (code, status) => {
      if (code || status) return
      if (details.nativeDetails) {
        try { details.addresses = JSON.parse(ipOutput.text) } catch (error) { details.addresses = [] }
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
    command: ["timeout", "4", "iw", "dev", details.adapter, "link"]
    running: !details.nativeDetails
    stdout: StdioCollector { id: linkOutput }
    onExited: (code, status) => {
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
      || (network.running || link.running ? "Reading connection details…" : "Connection details unavailable.")
    font.family: details.controller.fontFamily
    font.pixelSize: Design.typography.body
    color: details.controller.controlPrimaryText
  }
}
