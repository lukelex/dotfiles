pragma ComponentBehavior: Bound

import Quickshell as QS
import Quickshell.Bluetooth
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Basic as Controls

ColumnLayout {
  id: page
  required property var controller
  required property var service
  required property bool active
  property bool adding: false
  signal disclosureToggled()
  signal revealRequested(var item)
  spacing: 16
  readonly property QS.ObjectModel adapters: Bluetooth.adapters
  readonly property QS.ObjectModel devices: Bluetooth.devices
  readonly property bool multipleAdapters: adapters.values.length > 1
  readonly property bool someAdaptersOff: adapters.values.some(adapter => !adapter.enabled)
  readonly property var known: devices.values.filter(device => device.connected || device.paired || device.bonded)
  readonly property var discovered: {
    if (!page.adding || !manager.seen.length) return []
    const seen = new Set(manager.seen)
    return devices.values.filter(device => !device.connected && !device.paired
      && !device.bonded && seen.has(device.dbusPath))
  }
  readonly property bool resultHasRow: known.concat(discovered).some(device => device.dbusPath === manager.resultPath)

  BluetoothManager {
    id: manager
    backend: page.controller.preferences.backend
    active: page.active
  }
  ListModel { id: knownRows }
  ListModel { id: discoveredRows }

  // Preserve delegates and reading order across discovery/battery updates.
  function syncRows(model, devices) {
    const available = new Map(devices.map(device => [device.dbusPath, device]))
    for (let index = model.count - 1; index >= 0; index--) {
      const record = model.get(index)
      const identity = record.identity
      const device = available.get(identity)
      if (!device) {
        model.remove(index)
        continue
      }
      if (record.device !== device)
        model.setProperty(index, "device", device)
      available.delete(identity)
    }
    for (const [identity, device] of available) model.append({ identity, device })
  }
  onKnownChanged: syncRows(knownRows, known)
  onDiscoveredChanged: syncRows(discoveredRows, discovered)
  onActiveChanged: { if (!active) adding = false }

  component Label: Text {
    color: page.controller.controlPrimaryText
    font.family: page.controller.fontFamily
    font.pixelSize: 12
    textFormat: Text.PlainText
    wrapMode: Text.Wrap
  }
  component Button: SettingsButton { controller: page.controller }
  component Section: SettingsSection { controller: page.controller }

  Section {
    Layout.fillWidth: true
    title: "Bluetooth"
    iconName: "bluetooth"
    SettingsToggle {
      controller: page.controller
      Layout.fillWidth: true
      text: page.multipleAdapters ? "Bluetooth on all adapters" : "Bluetooth"
      checked: page.service.bluetoothEnabled
      enabled: page.service.bluetoothAvailable && !page.service.bluetoothChanging && !manager.pendingPath
      description: "Turns all available adapters on or off. Hardware-blocked adapters cannot be enabled here."
      onClicked: page.service.setBluetoothEnabled(!page.service.bluetoothEnabled)
    }
    Label {
      Layout.fillWidth: true
      visible: !page.service.bluetoothAvailable || page.service.bluetoothChanging || page.service.bluetoothBlocked
        || !page.service.bluetoothEnabled || page.someAdaptersOff
      text: !page.service.bluetoothAvailable ? "No Bluetooth adapter detected."
        : page.service.bluetoothChanging ? "Updating Bluetooth…"
        : page.service.bluetoothBlocked ? "One or more adapters are hardware blocked. Check the physical switch or airplane mode."
        : !page.service.bluetoothEnabled ? "Bluetooth is off."
        : "Some adapters are off. The switch turns all adapters off; turn it back on to enable all available adapters."
      color: page.controller.controlSecondaryText
    }
    Label {
      Layout.fillWidth: true
      visible: page.service.bluetoothError !== ""
      text: page.service.bluetoothError
      color: page.controller.controlWarningText
    }
    Label {
      Layout.fillWidth: true
      visible: manager.error !== "" && !page.resultHasRow
      text: manager.error
      color: page.controller.controlWarningText
    }
    Label {
      Layout.fillWidth: true
      visible: manager.message !== "" && !page.resultHasRow
      text: manager.message
      color: page.controller.controlSecondaryText
    }
    Label {
      Layout.fillWidth: true
      visible: page.service.bluetoothAvailable && !manager.ready && manager.error === ""
      text: "Starting Bluetooth management…"
      color: page.controller.controlSecondaryText
    }
    Button {
      text: "Add device…"
      visible: page.service.bluetoothAvailable
      enabled: manager.ready && page.service.bluetoothEnabled && !manager.pendingPath && !page.adding
      onClicked: { manager.scan(); page.adding = true; page.disclosureToggled() }
    }
  }

  Section {
    Layout.fillWidth: true
    visible: page.adding
    title: "Add device"
    iconName: "search"
    Label {
      Layout.fillWidth: true
      text: manager.scanning ? "Searching for 60 seconds… Put your device in pairing mode."
        : "Discovery stopped. Results are from this scan and may no longer be nearby."
      color: page.controller.controlSecondaryText
    }
    Label {
      Layout.fillWidth: true
      visible: manager.scanError !== ""
      text: manager.scanError
      color: page.controller.controlWarningText
    }
    Label {
      Layout.fillWidth: true
      visible: discoveredRows.count === 0
      text: "No new devices discovered."
      color: page.controller.controlSecondaryText
    }
    Flow {
      Layout.fillWidth: true
      spacing: 8
      Button {
        text: manager.scanning ? "Stop discovery" : "Scan again"
        enabled: manager.ready && page.service.bluetoothEnabled && !manager.pendingPath
        onClicked: manager.scanning ? manager.stopScan() : manager.scan()
      }
      Button {
        text: "Done"
        onClicked: {
          manager.stopScan()
          manager.cancelPair()
          page.adding = false
          page.disclosureToggled()
        }
      }
    }
    Repeater {
      model: discoveredRows
      delegate: DeviceRow {
        required property var device
        required property int index
        target: device
        divider: index > 0
        Layout.fillWidth: true
      }
    }
  }

  Section {
    Layout.fillWidth: true
    title: "Your devices"
    visible: (page.service.bluetoothAvailable && manager.ready) || knownRows.count > 0
    iconName: "bluetooth"
    Label {
      Layout.fillWidth: true
      visible: manager.ready && knownRows.count === 0
      text: "No connected or paired devices."
      color: page.controller.controlSecondaryText
    }
    Repeater {
      model: knownRows
      delegate: DeviceRow {
        required property var device
        required property int index
        target: device
        divider: index > 0
        Layout.fillWidth: true
      }
    }
  }

  component DeviceRow: ColumnLayout {
    id: row
    required property var target
    property bool divider: false
    property bool confirmForget: false
    readonly property string identity: target?.dbusPath || ""
    readonly property string deviceName: target?.name || target?.address || "Bluetooth device"
    readonly property bool paired: target?.paired || target?.bonded || false
    readonly property bool connected: target?.connected || false
    readonly property bool busy: manager.pendingPath === identity
    readonly property bool prompting: manager.prompt !== null && manager.prompt.path === identity
    spacing: 8
    onTargetChanged: confirmForget = false
    onVisibleChanged: { if (!visible) confirmForget = false }
    Rectangle { Layout.fillWidth: true; implicitHeight: 1; visible: row.divider; color: page.controller.controlSurfaceBorder }
    ConnectivityEntry {
      Layout.fillWidth: true
      controller: page.controller
      title: row.deviceName
      iconName: ({
        "audio-headset": "headphones", "audio-headphones": "headphones",
        "audio-card": "speaker", "audio-speakers": "speaker", "input-keyboard": "keyboard",
        "input-mouse": "mouse", phone: "smartphone", computer: "laptop", "input-tablet": "tablet"
      })[row.target?.icon] || "bluetooth"
      iconColor: row.connected ? page.controller.controlActiveIcon : page.controller.controlSecondaryText
      current: row.connected
      Flow {
        Layout.fillWidth: true
        spacing: 5
        Label {
          text: row.busy ? (manager.pendingAction === "pair" ? "Pairing…" : "Updating…")
            : row.connected ? "Connected" : row.paired ? "Paired · not connected" : "Discovered in this scan"
        }
        Label {
          visible: row.target?.batteryAvailable && Number.isFinite(row.target.battery) && row.target.battery >= 0 && row.target.battery <= 1
          text: "· " + Math.round((row.target?.battery || 0) * 100) + "% battery"
        }
        Label { visible: page.multipleAdapters; text: "· " + (row.target?.adapter?.name || "Adapter unavailable") }
      }
      Label { Layout.fillWidth: true; text: row.target?.address || ""; color: page.controller.controlSecondaryText }
      actionDelegate: Component {
        RowLayout {
          spacing: 4
          Button {
            text: row.busy ? (manager.pendingAction === "pair" ? "Pairing…"
              : manager.pendingAction === "connect" ? "Connecting…"
              : manager.pendingAction === "disconnect" ? "Disconnecting…" : "Forgetting…")
              : row.connected ? "Disconnect" : row.paired ? "Connect" : "Pair"
            description: text + " " + row.deviceName
            enabled: manager.ready && !manager.pendingPath && row.target !== null && (row.target?.adapter?.enabled || false)
            onClicked: manager.run(row.connected ? "disconnect" : row.paired ? "connect" : "pair", row.identity)
          }
          Loader {
            active: row.busy && manager.pendingAction === "pair" && !row.prompting
            visible: active
            sourceComponent: Button {
              text: "Cancel pairing"
              onClicked: manager.cancelPair()
            }
          }
          Loader {
            active: row.paired
            visible: active
            sourceComponent: Button {
              id: more
              iconName: "ellipsis"
              quiet: true
              description: "Manage " + row.deviceName
              enabled: manager.ready && !manager.pendingPath
              onClicked: manageMenu.popup()
              Controls.Menu {
                id: manageMenu
                y: more.height
                width: 180
                background: Rectangle { radius: 10; color: page.controller.controlSurface; border.color: page.controller.controlSurfaceBorder }
                Controls.MenuItem {
                  id: forgetItem
                  text: "Forget device…"
                  onTriggered: { row.confirmForget = true; page.disclosureToggled() }
                  contentItem: Label { text: forgetItem.text }
                  background: Rectangle { radius: 8; color: forgetItem.highlighted ? page.controller.controlHover : "transparent" }
                }
              }
            }
          }
        }
      }
    }
    Loader {
      Layout.fillWidth: true
      active: row.confirmForget
      visible: active
      sourceComponent: ColumnLayout {
        Label {
          Layout.fillWidth: true
          text: "Forget " + row.deviceName + "? This removes its pairing and disconnects it. You will need to pair again to reconnect."
        }
        Flow {
          Layout.fillWidth: true
          spacing: 8
          Button {
            text: "Forget device"
            destructive: true
            enabled: manager.ready && !manager.pendingPath && row.target !== null
            onClicked: { const path = row.identity; row.confirmForget = false; manager.run("forget", path) }
          }
          Button { text: "Cancel"; onClicked: row.confirmForget = false }
        }
      }
    }
    Loader {
      Layout.fillWidth: true
      active: row.prompting
      visible: active
      sourceComponent: ColumnLayout {
        id: pairingPrompt
        readonly property var request: row.prompting ? manager.prompt : null
        readonly property bool pin: request?.kind === "RequestPinCode"
        readonly property bool passkey: request?.kind === "RequestPasskey"
        readonly property bool displayOnly: request?.kind === "DisplayPinCode" || request?.kind === "DisplayPasskey"
        readonly property int token: request?.token || 0
        onTokenChanged: {
          secret.clear()
          if (request) Qt.callLater(pairingPrompt.reveal)
        }
        function reveal() {
          if (!row.prompting) return
          if (pin || passkey) secret.forceActiveFocus()
          page.revealRequested(pairingPrompt)
        }
        Label {
          Layout.fillWidth: true
          text: pairingPrompt.pin ? "Enter the device PIN (up to 16 bytes)."
            : pairingPrompt.passkey ? "Enter the six-digit passkey shown on the device."
            : pairingPrompt.request?.kind === "DisplayPinCode" ? "Type this PIN on the device: " + pairingPrompt.request.value
            : pairingPrompt.request?.kind === "DisplayPasskey" ? "Type this code on the device: " + String(pairingPrompt.request.value).padStart(6, "0") + " · " + pairingPrompt.request.entered + " digits entered"
            : pairingPrompt.request?.kind === "RequestConfirmation" ? "Does this code match the device? " + String(pairingPrompt.request.value).padStart(6, "0")
            : pairingPrompt.request?.kind === "AuthorizeService" ? "Allow the requested Bluetooth service? " + pairingPrompt.request.value
            : "Allow pairing with this device?"
        }
        SettingsTextField {
          id: secret
          controller: page.controller
          Layout.fillWidth: true
          visible: pairingPrompt.pin || pairingPrompt.passkey
          echoMode: TextInput.Password
          maximumLength: pairingPrompt.passkey ? 6 : 16
          Accessible.name: pairingPrompt.pin ? "Bluetooth pairing PIN" : "Bluetooth pairing passkey"
          onAccepted: { if (submit.enabled) submit.clicked() }
          onVisibleChanged: { if (!visible) clear() }
        }
        Flow {
          Layout.fillWidth: true
          spacing: 8
          Button {
            id: submit
            visible: !pairingPrompt.displayOnly
            text: pairingPrompt.pin || pairingPrompt.passkey ? "Submit" : "Confirm"
            enabled: row.prompting && (!pairingPrompt.pin || secret.text.length > 0 && encodeURIComponent(secret.text).replace(/%[A-F\d]{2}/gi, "x").length <= 16)
              && (!pairingPrompt.passkey || /^[0-9]{1,6}$/.test(secret.text))
            onClicked: {
              const token = pairingPrompt.token
              const value = secret.text
              secret.clear()
              manager.answer(token, true, value)
            }
          }
          Button { text: "Cancel pairing"; onClicked: { secret.clear(); manager.cancelPair() } }
        }
      }
    }
    Label {
      Layout.fillWidth: true
      visible: manager.resultPath === row.identity && (manager.error !== "" || manager.message !== "")
      text: manager.error || manager.message
      color: manager.error ? page.controller.controlWarningText : page.controller.controlSecondaryText
    }
  }
}
