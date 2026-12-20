import Quickshell.Io
import Quickshell.Bluetooth
import Quickshell.Services.UPower
import QtQml

QtObject {
  id: service
  property var backend: null
  readonly property BackendProbe probe: BackendProbe {
    backend: service.backend
    module: "headset"
    active: true
    onSampled: (text, code) => service.usbDevices = code === 0 ? service.parseDevices(text) : []
  }

  property var usbDevices: []
  // Bind each source separately. The filters only read battery properties
  // after confirming the device is a connected/present headset.
  readonly property var bluetoothDevices: bluetoothHeadphones(Bluetooth.devices.values)
  readonly property var powerDevices: powerHeadphones(UPower.devices.values)
  readonly property var devices: mergeDevices(usbDevices, powerDevices, bluetoothDevices)

  // BlueZ identifies the device type; don't mistake other battery-powered
  // Bluetooth devices (mice, keyboards, speakers) for headphones.
  function bluetoothHeadphones(devices) {
    return devices.filter(device => device && device.connected
      && ["audio-headset", "audio-headphones"].includes(device.icon)
      && device.batteryAvailable && Number.isFinite(device.battery)
      && device.battery >= 0 && device.battery <= 1)
      .map(device => ({
        name: device.name || "Bluetooth headphones",
        percentage: Math.round(device.battery * 100),
        charging: false
      }))
  }

  function powerHeadphones(devices) {
    return devices.filter(device => device && device.ready && device.isPresent
      && (device.type === UPowerDeviceType.Headset || device.type === UPowerDeviceType.Headphones)
      && Number.isFinite(device.percentage) && device.percentage >= 0 && device.percentage <= 1)
      .map(device => ({
        name: device.model || "Wireless headphones",
        percentage: Math.round(device.percentage * 100),
        charging: device.state === UPowerDeviceState.Charging || device.state === UPowerDeviceState.PendingCharge
      }))
  }

  function mergeDevices(usb, power, bluetooth) {
    // Prefer dongle and UPower readings when a device is reported by multiple
    // backends; both can report charging, unlike BlueZ's battery percentage.
    const result = usb.slice()
    for (const source of [power, bluetooth]) {
      const existing = result.length
      const matched = new Set()
      for (const device of source) {
        const duplicate = result.findIndex((other, index) => index < existing
          && !matched.has(index) && other.name === device.name)
        if (duplicate === -1)
          result.push(device)
        else
          matched.add(duplicate)
      }
    }
    return result
  }

  // HeadsetControl's USB battery protocol is separate from Bluetooth/UPower.
  // Levels are percentages; charging can be reported without a known level.
  function parseDevices(text) {
    try {
      const payload = JSON.parse(text)
      if (!payload || !Array.isArray(payload.devices))
        return []
      return payload.devices.filter(device => {
        const battery = device && device.battery
        return typeof device?.device === "string" && device.device.length > 0
          && battery && (battery.status === "BATTERY_AVAILABLE" || battery.status === "BATTERY_CHARGING")
          && Number.isInteger(battery.level)
          && ((battery.level >= 0 && battery.level <= 100)
            || (battery.status === "BATTERY_CHARGING" && battery.level === -1))
      }).map(device => ({
        name: device.device,
        percentage: device.battery.level === -1 ? null : device.battery.level,
        charging: device.battery.status === "BATTERY_CHARGING"
      }))
    } catch (_) {
      return []
    }
  }

  function refresh() {
    if (probe.enabled) {
      probe.refresh()
      return
    }
    if (!query.running)
      query.running = true
  }

  Component.onCompleted: if (!probe.enabled) refresh()

  // One bounded query per minute, shared by every screen. Never retain a
  // previous percentage after a failed query or disconnected receiver.
  property Timer polling: Timer {
    interval: 60000
    running: !service.probe.enabled
    repeat: true
    onTriggered: service.refresh()
  }

  property Process query: Process {
    command: ["timeout", "--kill-after=1s", "5s", "headsetcontrol", "-b", "-o", "json"]
    stdout: StdioCollector { id: output }
    stderr: StdioCollector {}
    onExited: (exitCode) => {
      service.usbDevices = exitCode === 0 ? service.parseDevices(output.text) : []
    }
  }
}
