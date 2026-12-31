pragma ComponentBehavior: Bound

import Quickshell
import Quickshell.Bluetooth
import QtQml
import QtQml.Models
import "DesignTokens.js" as Design
import "BluetoothDevice.js" as Device

QtObject {
  id: service
  required property var preferences
  required property var audio
  required property var power
  required property bool panelVisible
  required property bool panelPinned
  property bool settingsActive: false
  readonly property OptionalModule fallbackLoader: OptionalModule {
    module: "BluetoothFallback.qml"
    active: !!service.audio
    initialProperties: () => ({ service })
  }
  readonly property var fallback: fallbackLoader.item
  property var recentDevices: []
  property var connectionTimes: ({})
  function rememberConnection(device) {
    if (!device?.connected) return
    const path = device.dbusPath
    connectionTimes = Object.assign({}, connectionTimes, { [path]: Date.now() })
    recentDevices = [path, ...recentDevices.filter(key => key !== path)].slice(0, 32)
  }
  readonly property BluetoothManager manager: BluetoothManager {
    backend: service.preferences.backend
    active: service.settingsActive || service.panelPinned
  }
  readonly property var savedDevices: Bluetooth.devices.values.filter(device =>
    !device.connected && (device.paired || device.bonded))
    .sort((a, b) => a.name.localeCompare(b.name) || a.dbusPath.localeCompare(b.dbusPath))
  readonly property var watchedAudio: (panelVisible || settingsActive) && connectedBluetoothDevices.length ? audio : null
  property var previousAudio: null
  onWatchedAudioChanged: {
    previousAudio?.panelClosed()
    previousAudio = watchedAudio
    watchedAudio?.panelOpened()
    watchedAudio?.refresh(true)
  }
  Component.onDestruction: previousAudio?.panelClosed()

  property var observations: ({})
  property double now: Date.now()
  readonly property Timer observationClock: Timer {
    running: service.connectedBluetoothDevices.length > 0 || service.settingsActive
    interval: 60000
    repeat: true
    onTriggered: service.now = Date.now()
  }
  function observe(device, readings) {
    if (!device) return
    const path = device.dbusPath
    const next = Object.assign({}, observations)
    if (device.connected)
      next[path] = Device.observeLevels(observations[path], readings, Date.now())
    else
      delete next[path]
    observations = next
    service.checkBluetoothBattery(device)
  }
  function batteries(device) {
    return Device.withAge(Device.batteries(device, power, bluetoothBatteryThreshold),
      observations[device?.dbusPath], now)
  }

  function lowBattery(device) {
    return batteries(device).some(Design.bluetoothBatteryLow)
  }

  function routes(device) {
    if (!watchedAudio?.loaded || watchedAudio.error === "Audio devices are unavailable.") return {}
    return Device.routes(device, watchedAudio, connectedBluetoothDevices)
  }

  function transition(device) {
    if (device?.state === BluetoothDeviceState.Connecting) return "connect"
    if (device?.state === BluetoothDeviceState.Disconnecting) return "disconnect"
    return ""
  }
  readonly property bool bluetoothAvailable: Bluetooth.adapters.values.length > 0
  readonly property bool multipleAdapters: Bluetooth.adapters.values.length > 1
  readonly property bool someAdaptersOff: Bluetooth.adapters.values.some(adapter => !adapter.enabled)
  readonly property var devices: Bluetooth.devices.values
  readonly property bool bluetoothEnabled: Bluetooth.adapters.values.some(adapter => adapter.enabled)
  readonly property bool bluetoothBlocked: Bluetooth.adapters.values.some(adapter => adapter.state === BluetoothAdapterState.Blocked)
  readonly property bool bluetoothChanging: Bluetooth.adapters.values.some(adapter =>
    adapter.state === BluetoothAdapterState.Enabling || adapter.state === BluetoothAdapterState.Disabling)
  readonly property bool bluetoothConnecting: Bluetooth.devices.values.some(device => device.state === BluetoothDeviceState.Connecting)
  property string bluetoothError: ""
  // Keep native objects so name, state, batteryAvailable and battery remain live bindings.
  readonly property var connectedBluetoothDevices: Bluetooth.devices.values.filter(device => device.connected)
    .sort((a, b) => a.name.localeCompare(b.name) || a.dbusPath.localeCompare(b.dbusPath))

  // Observe every native device, including connections made while the panel is closed.
  // Use the native model to avoid rebuilding watchers on device list changes.
  property var _bluetoothBatteryWarnings: ({})
  readonly property Instantiator _bluetoothBatteryWatchers: Instantiator {
    model: Bluetooth.devices
    delegate: QtObject {
      id: watcher
      required property var modelData
      // Observe membership, levels and charging changes even with the popup closed.
      readonly property var readings: Device.batteries(modelData, service.power, service.bluetoothBatteryThreshold)
      onReadingsChanged: service.observe(modelData, readings)
      readonly property Connections events: Connections {
        target: watcher.modelData
        function onConnectedChanged() { service.rememberConnection(watcher.modelData) }
      }
      Component.onCompleted: service.observe(modelData, readings)
    }
  }

  readonly property bool bluetoothBatteryAlertsEnabled: preferences ? preferences.value("connectivity.bluetoothBatteryAlerts", true) : true
  readonly property real bluetoothBatteryThreshold: preferences ? preferences.value("connectivity.bluetoothBatteryThreshold", 15) / 100 : 0.15
  readonly property string bluetoothBatteryPolicy: String(bluetoothBatteryAlertsEnabled) + ":" + bluetoothBatteryThreshold
  onBluetoothBatteryPolicyChanged: service._bluetoothPolicyTimer.restart()
  readonly property Timer _bluetoothPolicyTimer: Timer {
    interval: 0
    onTriggered: {
      for (const device of Bluetooth.devices.values)
        service.checkBluetoothBattery(device)
    }
  }

  function checkBluetoothBattery(device): void {
    if (!device)
      return
    const key = device.dbusPath
    if (!device.connected) {
      delete service._bluetoothBatteryWarnings[key]
      return
    }
    const readings = service.batteries(device)
    if (!readings.length) return
    let entry = service._bluetoothBatteryWarnings[key]
    if (entry?.device !== device) {
      entry = { device, warned: new Set() }
      service._bluetoothBatteryWarnings[key] = entry
    }
    for (const part of readings) {
      if (part.stale) continue
      if (!part.low) {
        entry.warned.delete(part.key)
        continue
      }
      if (!service.bluetoothBatteryAlertsEnabled || part.charging || entry.warned.has(part.key)) continue
      entry.warned.add(part.key)
      const component = part.side === "L" ? "Left" : part.side === "R" ? "Right" : part.label
      const name = ((device.name || "Bluetooth device") + (component ? " · " + component : ""))
        .replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;")
      const body = name + " has " + Math.round(part.level * 100) + "% battery remaining."
      if (service.preferences?.backend?.postNotice("bluetooth", "Bluetooth battery low", body)) continue
      Quickshell.execDetached(["notify-send", "-a", "Bluetooth", "-u", "critical",
        "-i", Quickshell.env("HOME") + "/dotfiles/linux/config/lucide/svg/battery-low.svg",
        "--", "Bluetooth battery low", body])
    }
  }

  function setBluetoothEnabled(enabled: bool): bool {
    service.bluetoothError = ""
    if (!service.bluetoothAvailable) {
      service.bluetoothError = "No Bluetooth adapter is available."
      return false
    }
    let accepted = true
    for (const adapter of Bluetooth.adapters.values) {
      if (enabled && adapter.state === BluetoothAdapterState.Blocked) {
        service.bluetoothError = "A Bluetooth adapter is blocked."
        accepted = false
      } else {
        adapter.enabled = enabled
      }
    }
    return accepted
  }
}
