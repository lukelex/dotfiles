pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import "BluetoothDevice.js" as Device

ColumnLayout {
  id: page
  required property var controller
  required property var service
  required property bool active
  property bool adding: false
  property bool pairingOnly: false
  property bool startRequested: false
  function startDiscovery() {
    if (!active || !pairingOnly || !startRequested || !manager.ready || manager.pendingPath) return
    startRequested = false
    manager.scan()
  }
  Connections {
    target: page.pairingOnly ? page.manager : null
    function onReadyChanged() { page.startDiscovery() }
  }
  function stopDiscovery() {
    startRequested = false
    if (!adding) return
    if (manager.scanning) manager.stopScan()
    if (manager.pendingAction === "pair") manager.cancelPair()
    adding = false
  }
  signal disclosureToggled()
  signal revealRequested(var item)
  spacing: 16
  readonly property var audio: service.watchedAudio
  property string audioTarget: ""
  readonly property bool multipleAdapters: service.multipleAdapters
  readonly property bool someAdaptersOff: service.someAdaptersOff
  // Use one native list so a connect/disconnect cannot temporarily remove a
  // paired device while the two popup lists update independently.
  readonly property var known: service.devices.filter(device => device.connected || device.paired || device.bonded)
  readonly property var discovered: {
    if (!page.adding || !manager.seen.length) return []
    const seen = new Set(manager.seen)
    return service.devices.filter(device => !device.connected && !device.paired
      && !device.bonded && seen.has(device.dbusPath))
  }
  readonly property bool resultHasRow: known.concat(discovered).some(device => device.dbusPath === manager.resultPath)

  readonly property var manager: service.manager
  Binding {
    when: !page.pairingOnly
    target: page.service
    property: "settingsActive"
    value: page.active
  }
  ListModel { id: knownRows }
  ListModel { id: discoveredRows }
  function deviceRow(path) {
    for (let i = 0; i < knownDevices.count; ++i) {
      const row = knownDevices.itemAt(i) as DeviceRow
      if (row?.identity === path) {
        if (row.paired) row.showDetails = true
        return row
      }
    }
    return null
  }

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
  function orderDevices() {
    if (!page.active) return
    const connected = Device.ordered(service.connectedBluetoothDevices, device => service.routes(device), [])
    const saved = Device.ordered(service.savedDevices, () => ({}), service.recentDevices)
    const order = connected.concat(saved)
    for (let i = 0; i < order.length; ++i) {
      let at = i
      while (at < knownRows.count && knownRows.get(at).identity !== order[i].dbusPath) ++at
      if (at > i && at < knownRows.count) knownRows.move(at, i, 1)
    }
  }
  onKnownChanged: syncRows(knownRows, known)
  Component.onCompleted: {
    syncRows(knownRows, known)
    orderDevices()
    if (pairingOnly) {
      adding = true
      startRequested = true
      startDiscovery()
    }
  }
  onDiscoveredChanged: syncRows(discoveredRows, discovered)
  onActiveChanged: {
    if (active) Qt.callLater(page.orderDevices)
    else audioTarget = ""
    if (!active) stopDiscovery()
  }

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
    visible: !page.pairingOnly
    Layout.fillWidth: true
    title: page.multipleAdapters ? "Adapters" : "Adapter"
    iconName: "bluetooth"
    SettingsToggle {
      controller: page.controller
      Layout.fillWidth: true
      text: (page.multipleAdapters ? "Bluetooth on all adapters" : "Bluetooth")
        + (page.service.bluetoothEnabled ? " · " + (page.service.connectedBluetoothDevices.length
          ? page.service.connectedBluetoothDevices.length + " connected" : "No devices connected") : "")
      checked: page.service.bluetoothEnabled
      enabled: page.service.bluetoothAvailable && !page.service.bluetoothChanging && !page.manager.pendingPath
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
        : !page.service.bluetoothEnabled ? "Turn on Bluetooth to connect devices."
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
      visible: page.manager.error !== "" && !page.resultHasRow
      text: page.manager.error
      color: page.controller.controlWarningText
    }
    Label {
      Layout.fillWidth: true
      visible: page.manager.message !== "" && !page.resultHasRow
      text: page.manager.message
      color: page.controller.controlSecondaryText
    }
    Label {
      Layout.fillWidth: true
      visible: page.service.bluetoothAvailable && !page.manager.ready && page.manager.error === ""
      text: "Starting Bluetooth management…"
      color: page.controller.controlSecondaryText
    }
    Button {
      text: "Add device…"
      visible: page.service.bluetoothAvailable
      enabled: page.manager.ready && page.service.bluetoothEnabled && !page.manager.pendingPath && !page.adding
      onClicked: { page.manager.scan(); page.adding = true; page.disclosureToggled() }
    }
  }

  Section {
    Layout.fillWidth: true
    visible: page.adding
    title: "Add device"
    iconName: "search"
    Label {
      Layout.fillWidth: true
      visible: page.pairingOnly && text !== ""
      text: page.manager.error || page.manager.message || (!page.manager.ready ? "Starting Bluetooth management…" : "")
    }
    Label {
      Layout.fillWidth: true
      text: page.manager.scanning ? "Searching for 60 seconds… Put your device in pairing mode."
        : "Discovery stopped. Results are from this scan and may no longer be nearby."
      color: page.controller.controlSecondaryText
    }
    Label {
      Layout.fillWidth: true
      visible: page.manager.scanError !== ""
      text: page.manager.scanError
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
        text: page.manager.scanning ? "Stop discovery" : "Scan again"
        enabled: page.manager.ready && page.service.bluetoothEnabled && !page.manager.pendingPath
        onClicked: page.manager.scanning ? page.manager.stopScan() : page.manager.scan()
      }
      Button {
        text: "Done"
        onClicked: {
          page.stopDiscovery()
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
    visible: !page.pairingOnly && ((page.service.bluetoothAvailable && page.manager.ready) || knownRows.count > 0)
    iconName: "bluetooth"
    Label {
      Layout.fillWidth: true
      visible: page.manager.ready && knownRows.count === 0
      text: "No connected or paired devices."
      color: page.controller.controlSecondaryText
    }
    Repeater {
      id: knownDevices
      model: page.pairingOnly ? null : knownRows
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
    property bool showDetails: false
    property bool renaming: false
    readonly property var routes: page.service.routes(target)
    readonly property var readings: page.service.batteries(target)
    readonly property var single: readings[0]?.key === "aggregate" ? readings[0] : null
    readonly property string identity: target?.dbusPath || ""
    readonly property string deviceName: target?.name || target?.address || "Bluetooth device"
    readonly property bool duplicateName: page.known.some(other =>
      other.dbusPath !== row.identity && other.name === row.deviceName)
    readonly property bool paired: target?.paired || target?.bonded || false
    readonly property bool connected: target?.connected || false
    readonly property bool busy: !!identity && page.manager.pendingPath === identity
    readonly property bool retry: !connected && paired && page.manager.resultPath === identity
      && page.manager.resultAction === "connect" && !!page.manager.error
    readonly property bool canAct: !!target?.adapter?.enabled && !page.service.bluetoothChanging
      && !page.manager.pendingPath && !page.audio?.busy && !transition
    readonly property bool offerOutput: !!routes.output && routes.output !== page.audio?.defaultSink
    readonly property bool offerInput: !!routes.input && routes.input !== page.audio?.defaultSource
    readonly property string transition: page.service.transition(target)
    readonly property bool prompting: page.manager.prompt !== null && page.manager.prompt.path === identity
    spacing: 8
    onTargetChanged: { confirmForget = false; showDetails = false; renaming = false }
    onVisibleChanged: { if (!visible) { confirmForget = false; renaming = false } }
    Rectangle { Layout.fillWidth: true; implicitHeight: 1; visible: row.divider; color: page.controller.controlSurfaceBorder }
    ConnectivityEntry {
      Layout.fillWidth: true
      controller: page.controller
      title: row.deviceName
      iconName: Device.icon(row.target)
      iconColor: row.connected ? page.controller.controlActiveIcon : page.controller.controlSecondaryText
      current: row.connected
      showCurrentCheck: false
      narrow: width < 440
      Flow {
        Layout.fillWidth: true
        spacing: 5
        Label {
          text: row.busy ? (page.manager.pendingAction === "pair" ? "Pairing…"
            : page.manager.pendingAction === "connect" ? "Connecting…" : page.manager.pendingAction === "disconnect" ? "Disconnecting…" : "Forgetting…")
            : row.transition === "connect" ? "Connecting…"
            : row.transition === "disconnect" ? "Disconnecting…"
            : row.connected ? row.routes.label || "Connected" : row.paired ? "Paired · not connected" : "Discovered in this scan"
          color: row.routes.label ? page.controller.controlActiveIcon : page.controller.controlSecondaryText
        }
        Label {
          visible: !!row.single
          color: row.single?.low && !row.single.stale ? page.controller.controlWarningText : page.controller.controlSecondaryText
          text: row.single ? "· " + Math.round(row.single.level * 100) + "% battery" + (row.single.stale ? " (old)" : "") : ""
        }
        Label { visible: !!row.single?.charging && !row.single.stale; text: "· Charging" }
        Label { visible: page.multipleAdapters; text: "· " + (row.target?.adapter?.name || "Adapter unavailable") }
      }
      BluetoothBatteries {
        Layout.fillWidth: true
        controller: page.controller
        readings: row.single ? [] : row.readings
      }
      Label {
        Layout.fillWidth: true
        text: row.routes.quality || ""
        color: page.controller.controlSecondaryText
        visible: text !== ""
      }
      Label {
        Layout.fillWidth: true
        text: row.routes.playback || ""
        visible: text !== ""
      }
      Label {
        Layout.fillWidth: true
        text: row.routes.recording || ""
        visible: text !== ""
      }
      Label {
        Layout.fillWidth: true
        visible: !row.paired || row.duplicateName
        text: row.target?.address || ""
        color: page.controller.controlSecondaryText
      }
      actionDelegate: Component {
        RowLayout {
          spacing: 4
          Button {
            text: row.busy ? (page.manager.pendingAction === "pair" ? "Pairing…"
              : page.manager.pendingAction === "connect" ? "Connecting…"
              : page.manager.pendingAction === "disconnect" ? "Disconnecting…" : "Forgetting…")
              : row.retry ? "Retry" : row.connected ? "Disconnect" : row.paired ? "Connect" : "Pair"
            description: text + " " + row.deviceName
            enabled: page.manager.ready && row.canAct
            onClicked: page.manager.run(row.connected ? "disconnect" : row.paired ? "connect" : "pair", row.identity)
          }
          Loader {
            active: row.busy && page.manager.pendingAction === "pair" && !row.prompting
            visible: active
            sourceComponent: Button {
              text: "Cancel pairing"
              onClicked: page.manager.cancelPair()
            }
          }
          Button {
            visible: row.paired
            text: row.showDetails ? "Hide details" : "Details"
            description: text + " · " + row.deviceName
            Accessible.expanded: row.showDetails
            onClicked: {
              row.showDetails = !row.showDetails
              row.confirmForget = false
              row.renaming = false
              page.disclosureToggled()
            }
          }
        }
      }
    }
    Flow {
      Layout.fillWidth: true
      visible: row.connected && (row.offerOutput || row.offerInput || !!row.routes.internalMic)
      spacing: 6
      Button {
        visible: row.offerOutput
        text: row.routes.output === page.audio?.pendingSink ? "Switching…" : "Use for audio"
        description: text + " · " + row.deviceName + ". Moves running apps to this output."
        enabled: row.canAct
        onClicked: {
          page.audioTarget = row.identity
          page.audio.setDefaultSink(row.routes.output)
        }
      }
      Button {
        visible: row.offerInput
        text: row.routes.input === page.audio?.pendingSource ? "Switching…" : "Use as microphone"
        description: text + " · " + row.deviceName + ". Moves running apps to this microphone."
        enabled: row.canAct
        onClicked: {
          page.audioTarget = row.identity
          page.audio.setDefaultSource(row.routes.input)
        }
      }
      Button {
        visible: !!row.routes.internalMic
        text: row.routes.internalMic === page.audio?.pendingSource ? "Switching…" : "Use built-in microphone"
        description: "Switch the microphone for running apps. This may restore stereo playback."
        enabled: row.canAct
        onClicked: {
          page.audioTarget = row.identity
          page.audio.setDefaultSource(row.routes.internalMic)
        }
      }
    }
    Repeater {
      model: row.connected && (row.routes.sink || row.routes.source) ? 2 : 0
      delegate: BluetoothLevel {
        required property int index
        Layout.fillWidth: true
        Layout.preferredHeight: 34
        controller: page.controller
        service: page.audio
        deviceName: row.deviceName
        showLabel: true
        microphone: index === 1
        node: (microphone ? row.routes.source : row.routes.sink) || null
      }
    }
    Label {
      Layout.fillWidth: true
      visible: text !== ""
      text: page.audioTarget === row.identity ? page.audio?.error || "" : ""
      color: page.controller.controlWarningText
    }
    Label {
      Layout.fillWidth: true
      visible: row.showDetails && text !== ""
      color: page.controller.controlSecondaryText
      text: {
        if (!row.showDetails || !row.target) return ""
        const device = row.target
        const since = page.service.connectionTimes[row.identity]
        const lines = []
        if (device.address && !row.duplicateName) lines.push("Address: " + device.address)
        if (device.deviceName && device.deviceName !== device.name) lines.push("Original name: " + device.deviceName)
        if (!page.multipleAdapters && device.adapter?.name) lines.push("Adapter: " + device.adapter.name)
        if (since && row.connected)
          lines.push("Connected for " + Math.max(0, Math.floor((page.service.now - since) / 60000)) + " min")
        if (since) lines.push("Last connected: " + new Date(since).toLocaleString())
        return lines.concat(Device.batteryHistory(row.readings)).filter(Boolean).join("\n")
      }
    }
    Flow {
      Layout.fillWidth: true
      visible: row.showDetails && row.paired && !row.renaming && !row.confirmForget
      spacing: 8
      Button {
        text: "Rename…"
        description: "Rename " + row.deviceName
        enabled: !page.manager.pendingPath
        onClicked: { row.renaming = true; page.disclosureToggled() }
      }
      Button {
        text: "Forget device…"
        description: "Forget " + row.deviceName
        enabled: page.manager.ready && !page.manager.pendingPath
        onClicked: { row.confirmForget = true; page.disclosureToggled() }
      }
    }
    Loader {
      Layout.fillWidth: true
      active: row.showDetails && row.paired && !!row.target?.address && !!page.service.fallback
        && (!!row.routes.output || row.target?.icon?.startsWith("audio-") || !!page.service.fallback.policies[row.target.address])
      visible: active
      sourceComponent: ColumnLayout {
        id: policy
        readonly property var fallback: page.service.fallback
        readonly property string address: row.target?.address || ""
        readonly property var entries: fallback.options(address)
        readonly property var selected: fallback.policies[address] || { action: "system" }
        Label { Layout.fillWidth: true; text: "When this device disconnects as the default output" }
        SettingsChoice {
          controller: page.controller
          Layout.fillWidth: true
          Accessible.name: "When " + row.deviceName + " disconnects"
          model: policy.entries.map(entry => entry.label)
          currentIndex: policy.entries.findIndex(entry => entry.action === policy.selected.action && entry.name === policy.selected.name)
          onActivated: index => policy.fallback.save(policy.address, policy.entries[index])
        }
        Label {
          Layout.fillWidth: true
          color: page.controller.controlSecondaryText
          text: "Saved on this computer. " + (policy.selected.action === "pause"
            ? "Pauses all playing media apps that support pause. Other audio can continue."
            : policy.selected.action === "mute" ? "Mutes the next output when it becomes available. Audio may play briefly first."
            : policy.selected.action === "system" ? "Your system chooses the next output."
            : "If the output is unavailable, the system chooses instead.")
        }
      }
    }
    Loader {
      Layout.fillWidth: true
      active: row.renaming
      visible: active
      sourceComponent: BluetoothAlias {
        controller: page.controller
        device: row.target
        onDone: { row.renaming = false; page.disclosureToggled() }
      }
      onLoaded: page.revealRequested(item)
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
            enabled: page.manager.ready && !page.manager.pendingPath && row.target !== null
            onClicked: { const path = row.identity; row.confirmForget = false; page.manager.run("forget", path) }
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
        readonly property var request: row.prompting ? page.manager.prompt : null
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
              page.manager.answer(token, true, value)
            }
          }
          Button { text: "Cancel pairing"; onClicked: { secret.clear(); page.manager.cancelPair() } }
        }
      }
    }
    Label {
      Layout.fillWidth: true
      visible: page.manager.resultPath === row.identity && (page.manager.error !== "" || page.manager.message !== "")
      text: page.manager.resultAction === "connect" && page.manager.error
        ? Device.connectionFailure(page.manager.error).message : page.manager.error || page.manager.message
      color: page.manager.error ? page.controller.controlWarningText : page.controller.controlSecondaryText
    }
  }
}
