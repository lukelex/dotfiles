pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import "DesignTokens.js" as Design

SettingsSection {
  id: card
  title: "Fingerprints"
  iconName: "fingerprint"
  Layout.fillWidth: true
  property var snapshot: null
  property string action: ""
  property string target: ""
  property string confirmation: ""
  property string message: ""
  property bool failed: false
  property bool cancelled: false
  property int accepted: 0
  property int total: 0
  property bool completed: false
  readonly property bool enrolling: action === "enroll" || completed
  readonly property real progress: completed ? 1 : total > 0 ? Math.min(0.98, accepted / total) : 0
  readonly property bool busy: action !== ""
  readonly property var fingers: snapshot?.fingers ?? []
  readonly property var names: ["thumb", "index-finger", "middle-finger", "ring-finger", "little-finger"]
  readonly property var options: names.map(n => "right-" + n).concat(names.map(n => "left-" + n))
  readonly property var available: options.filter(n => !fingers.includes(n))

  signal start(string operation, string payload)
  signal stop()
  function receive(line) {
    if (card.cancelled) return
    try {
      const data = JSON.parse(line)
      if (data.progress) {
        if (data.total > 0) total = data.total
        if (data.stages > accepted) accepted = data.stages
        card.message = data.progress
      } else if (data.reader && Array.isArray(data.fingers)) {
        card.snapshot = data
        card.message = ({read: "", enroll: "Fingerprint added.", verify: "Fingerprint matched.",
          remove: "Fingerprint removed."})[card.action]
      }
    } catch (_) { card.failed = true }
  }
  function finish(code, error) {
    const retry = card.cancelled
    completed = action === "enroll" && !retry && !code && !failed && fingers.includes(target)
    card.action = ""
    if (retry) {
      if (card.visible) card.run("read")
    } else if (code || card.failed) {
      card.failed = true
      card.message = code === 124 ? "Request timed out." : error.trim() || "Fingerprint request failed."
      if (!card.target) card.snapshot = null
    }
  }

  function label(name) {
    return name.charAt(0).toUpperCase() + name.slice(1).replace(/-/g, " ")
  }

  function run(operation, finger = "") {
    if (busy || !visible) return
    confirmation = ""
    failed = false
    cancelled = false
    completed = false
    accepted = 0
    total = 0
    target = finger
    action = operation
    if (operation === "enroll") enrollmentButton.forceActiveFocus(Qt.TabFocusReason)
    message = operation === "read" ? "Checking reader…" : operation === "remove" ? "Removing…" : "Preparing reader…"
    start(operation, JSON.stringify({reader: snapshot?.reader, finger: target}))
  }

  function cancel() {
    confirmation = ""
    completed = false
    if (busy) {
      cancelled = true
      stop()
    }
  }

  onVisibleChanged: {
    if (visible) run("read")
    else cancel()
  }
  Component.onCompleted: if (visible) run("read")
  Keys.onEscapePressed: event => {
    if (confirmation || enrolling || action === "verify") cancel()
    else event.accepted = false
  }
  RowLayout {
    visible: !card.enrolling
    Layout.fillWidth: true
    PageText {
      controller: card.controller
      text: card.snapshot ? (card.fingers.length ? "Enrolled: " + card.fingers.length : "No fingerprints enrolled.") : "Fingerprint reader"
    }
    SettingsButton {
      controller: card.controller
      description: "Refresh fingerprints"
      iconName: "refresh-cw"
      enabled: !card.busy
      onClicked: card.run("read")
    }
  }
  GridLayout {
    Layout.fillWidth: true
    visible: !!card.snapshot && card.available.length > 0 && !card.busy && !card.confirmation && !card.completed
    columns: width >= choice.implicitWidth + add.implicitWidth + columnSpacing ? 2 : 1
    SettingsChoice {
      id: choice
      controller: card.controller
      Accessible.name: "Finger to enroll"
      model: card.available.map(name => card.label(name))
    }
    SettingsButton {
      id: add
      controller: card.controller
      primary: true
      text: "Add fingerprint"
      enabled: choice.currentIndex >= 0
      onClicked: card.run("enroll", card.available[choice.currentIndex])
    }
  }
  ColumnLayout {
    Layout.fillWidth: true
    visible: card.enrolling
    spacing: Design.spacing.related
    PageText {
      controller: card.controller
      horizontalAlignment: Text.AlignHCenter
      font.bold: true
      font.pixelSize: Design.typography.heading
      text: card.label(card.target)
    }
    FingerprintProgress {
      objectName: "enrollmentProgress"
      Layout.alignment: Qt.AlignHCenter
      controller: card.controller
      progress: card.progress
    }
    PageText {
      controller: card.controller
      horizontalAlignment: Text.AlignHCenter
      font.bold: true
      text: card.message
    }
    PageText {
      controller: card.controller
      color: card.controller.controlSecondaryText
      horizontalAlignment: Text.AlignHCenter
      text: card.completed ? "100% complete" : card.total > 0
        ? Math.floor(card.progress * 100) + "% complete" : "Scans accepted: " + card.accepted
    }
    SettingsButton {
      id: enrollmentButton
      Layout.alignment: Qt.AlignHCenter
      controller: card.controller
      primary: card.completed
      text: card.completed ? "Done" : "Cancel"
      onClicked: card.cancel()
    }
  }
  PageText {
    controller: card.controller
    visible: !!text && !card.enrolling
    color: card.failed ? card.controller.controlWarningText : card.controller.controlPrimaryText
    text: card.confirmation ? "Remove " + card.label(card.confirmation) + "? You’ll need to enroll it again to use it."
      : (card.target && card.message ? card.label(card.target) + ": " : "") + card.message
  }
  RowLayout {
    visible: !!card.confirmation || card.action === "verify"
    SettingsButton {
      id: cancelButton
      controller: card.controller
      text: "Cancel"
      onClicked: card.cancel()
    }
    SettingsButton {
      controller: card.controller
      visible: !!card.confirmation
      destructive: true
      text: "Remove"
      onClicked: card.run("remove", card.confirmation)
    }
  }
  Repeater {
    model: card.options
    delegate: ColumnLayout {
      id: row
      required property string modelData
      Layout.fillWidth: true
      visible: !card.enrolling && card.fingers.includes(modelData)
      enabled: !card.busy && !card.confirmation
      Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: card.controller.controlSurfaceBorder }
      GridLayout {
        Layout.fillWidth: true
        columns: width >= finger.implicitWidth + buttons.implicitWidth + columnSpacing ? 2 : 1
        PageText { id: finger; controller: card.controller; text: card.label(row.modelData) }
        RowLayout {
          id: buttons
          SettingsButton {
            controller: card.controller
            text: "Verify"
            description: "Verify " + finger.text
            onClicked: card.run("verify", row.modelData)
          }
          SettingsButton {
            controller: card.controller
            iconName: "trash"
            description: "Remove " + finger.text
            onClicked: {
              card.confirmation = row.modelData
              cancelButton.forceActiveFocus(Qt.TabFocusReason)
            }
          }
        }
      }
    }
  }
}
