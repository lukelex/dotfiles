pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.UPower

Scope {
  id: root
  property var backend: null
  readonly property var batteryCommand: [Quickshell.shellPath("backend/target/release/qs-backend"), "battery"]
  BackendProbe {
    id: firmware
    backend: root.backend
    module: "power-profile"
    active: !root.nativePowerProfilesAvailable
    onSampled: (text, code) => root.acceptProfile(code === 0 ? text : "")
  }

  function acceptProfile(text) {
    if (nativePowerProfilesAvailable) return
    const output = text.trim().split("\n")
    powerProfileAvailable = output[0] === "true"
    powerProfile = output[1] || ""
  }
  required property string quickshellScripts
  required property var notificationService
  property string batteryState: ""
  property int batteryPercentage: 0
  property string batteryTime: ""
  property bool batteryAvailable: false
  property var panelData: ({})
  readonly property bool onBattery: UPower.onBattery
  property var limitRequest: null
  property string limitError: ""
  readonly property bool panelBusy: panelProbe.running || limitRequest !== null

  function refreshPanel() {
    if (batteryAvailable && !panelBusy) panelProbe.running = true
  }

  function setChargeLimit(limited) {
    if (!batteryAvailable || panelBusy || !panelData.device || limited === panelData.limited) return
    limitError = ""
    limitRequest = { device: panelData.device, limited }
    panelProbe.running = true
  }

  StatusProbe {
    id: panelProbe
    probeCommand: [...root.batteryCommand, "panel",
      ...(root.limitRequest ? [JSON.stringify(root.limitRequest)] : [])]
    onSampled: text => {
      let data = {}
      try { data = JSON.parse(text) } catch (_) {}
      const request = root.limitRequest
      if (request) {
        if (data.limited !== request.limited || JSON.stringify(data.device) !== JSON.stringify(request.device))
          root.limitError = "Could not confirm the charging limit. Check permissions and try again."
        root.limitRequest = null
      }
      root.panelData = root.batteryAvailable ? data : {}
      if (request && !data.device) Qt.callLater(root.refreshPanel)
    }
  }
  readonly property real batteryCapacity: batteryAvailable ? UPower.displayDevice.energyCapacity : 0
  readonly property real batteryEnergy: batteryAvailable ? UPower.displayDevice.energy : 0
  property real batteryHealth: 0
  property bool batteryHealthAvailable: false
  property real batteryWatts: 0
  property bool batteryRateAvailable: false
  property bool batteryWarningPending: false
  property var previousOnBattery: null
  property bool powerProfileAvailable: false
  property bool nativePowerProfilesAvailable: false
  property string powerProfile: ""
  property string powerProfileDegradation: ""
  function batteryStateName(state) {
    switch (state) {
    case UPowerDeviceState.Charging: return "charging"
    case UPowerDeviceState.Discharging: return "discharging"
    case UPowerDeviceState.PendingCharge: return "pending-charge"
    case UPowerDeviceState.PendingDischarge: return "pending-discharge"
    case UPowerDeviceState.FullyCharged: return "fully-charged"
    default: return "unknown"
    }
  }

  // A display name can be shared by unrelated peripherals. Only trust the
  // BlueZ object path or a battery underneath that exact device.
  function bluetoothBatteries(path) {
    if (!path) return []
    return UPower.devices.values.filter(device => device.ready && device.isPresent
      && (device.nativePath === path || device.nativePath.startsWith(path + "/")))
      .map(device => ({
        path: device.nativePath,
        name: device.model,
        state: root.batteryStateName(device.state),
        percentage: device.percentage
      }))
  }

  function formatBatteryTime(seconds) {
    if (!(seconds > 0))
      return ""

    const minutes = Math.ceil(seconds / 60)
    const hours = Math.floor(minutes / 60)
    const remainingMinutes = minutes % 60
    return hours ? hours + " hr" + (remainingMinutes ? " " + remainingMinutes + " min" : "") : minutes + " min"
  }

  function updateBatteryStatus() {
    const device = UPower.displayDevice
    if (!device.ready || !device.isPresent) {
      root.batteryAvailable = false
      root.batteryHealthAvailable = false
      root.batteryRateAvailable = false
      return
    }

    root.batteryPercentage = Math.round(device.percentage * 100)
    root.batteryState = root.batteryStateName(device.state)
    // changeRate is in watts; direction is labelled from the device state.
    root.batteryWatts = Math.abs(device.changeRate)
    root.batteryRateAvailable = Number.isFinite(root.batteryWatts) && root.batteryWatts > 0
    root.batteryHealthAvailable = device.healthSupported
    root.batteryHealth = device.healthPercentage
    root.batteryTime = root.formatBatteryTime(root.batteryState === "discharging"
      ? device.timeToEmpty : root.batteryState === "charging" ? device.timeToFull : 0)
    root.batteryAvailable = true
  }

  function checkBatteryWarnings() {
    if (!root.batteryAvailable || (root.batteryState !== "discharging" && !root.backend?.enabled)) {
      root.batteryWarningPending = false
      return
    }

    if (batteryWarnings.running || warningAction.running) {
      root.batteryWarningPending = true
      return
    }
    const args = ["battery", "warn", root.batteryState, (UPower.displayDevice.percentage * 100).toFixed(5)]
    if (!warningAction.run(args, 18)) batteryWarnings.running = true
  }

  function finishWarnings() {
    if (!root.batteryWarningPending) return
    root.batteryWarningPending = false
    root.checkBatteryWarnings()
  }

  function powerProfileName(profile) {
    switch (profile) {
    case PowerProfile.PowerSaver: return "power-saver"
    case PowerProfile.Balanced: return "balanced"
    case PowerProfile.Performance: return "performance"
    default: return "balanced"
    }
  }

  function syncPowerProfile() {
    if (!root.nativePowerProfilesAvailable)
      return

    root.powerProfile = root.powerProfileName(PowerProfiles.profile)
    root.powerProfileDegradation = PowerProfiles.degradationReason === PerformanceDegradationReason.HighTemperature
      ? "Performance reduced due to high temperature"
      : PowerProfiles.degradationReason === PerformanceDegradationReason.LapDetected
        ? "Performance reduced by lap detection" : ""
  }

  readonly property var profileChoices: !nativePowerProfilesAvailable ? []
    : PowerProfiles.hasPerformanceProfile
      ? [PowerProfile.PowerSaver, PowerProfile.Balanced, PowerProfile.Performance]
      : [PowerProfile.PowerSaver, PowerProfile.Balanced]

  function selectProfile(name) {
    if (!powerProfileAvailable || name === powerProfile) return
    if (!nativePowerProfilesAvailable) {
      if (requestedProfile || !firmwareChoices.includes(name)) return
      profileError = ""
      requestedProfile = name
      firmwareSet.running = true
      return
    }
    for (const profile of profileChoices) {
      if (powerProfileName(profile) === name) {
        PowerProfiles.profile = profile
        return
      }
    }
  }

  property var firmwareChoices: []
  property string requestedProfile: ""
  property string profileError: ""
  StatusProbe {
    id: firmwareList
    probeCommand: ["u_performance-profile", "list"]
    running: root.powerProfileAvailable && !root.nativePowerProfilesAvailable
    onSampled: text => root.firmwareChoices = text.trim().split(/\s+/).filter(name => /^[a-z][a-z0-9-]*$/.test(name))
  }

  StatusProbe {
    id: firmwareSet
    probeCommand: ["u_performance-profile", "set", root.requestedProfile]
    onSampled: text => {
      if (!root.nativePowerProfilesAvailable) {
        if (text.trim() === root.requestedProfile) root.powerProfile = root.requestedProfile
        else root.profileError = "Could not switch power profile. Check firmware permissions."
        if (firmware.enabled) firmware.refresh()
        else fallbackProfileStatus.running = true
      }
      root.requestedProfile = ""
    }
  }

  StatusProbe {
    id: fallbackProfileStatus
    probeCommand: ["u_performance-profile", "status"]
    running: !root.nativePowerProfilesAvailable && !firmware.enabled
    onSampled: text => root.acceptProfile(text)
  }

  BackendAction {
    id: warningAction
    backend: root.backend
    onFinished: root.finishWarnings()
  }

  Process {
    id: batteryWarnings
    command: root.backend?.enabled
      ? [...root.batteryCommand, "warn", root.batteryState, (UPower.displayDevice.percentage * 100).toFixed(5)]
      : [root.quickshellScripts + "/battery", "warn"]
    onExited: root.finishWarnings()
  }

  StatusProbe {
    id: nativePowerProfilesCheck
    probeCommand: root.backend?.enabled ? [...root.batteryCommand, "profiles"]
      : ["sh", "-c", "busctl --system --no-pager list 2>/dev/null | grep -q '^org\\.freedesktop\\.UPower\\.PowerProfiles[[:space:]]' && printf true || printf false"]
    running: true
    onSampled: text => {
      root.nativePowerProfilesAvailable = text.trim() === "true"
      root.powerProfileAvailable = root.powerProfileAvailable || root.nativePowerProfilesAvailable
      root.syncPowerProfile()
    }
  }

  Connections {
    target: PowerProfiles
    function onProfileChanged() { root.syncPowerProfile() }
    function onDegradationReasonChanged() { root.syncPowerProfile() }
  }

  BackendAction {
    id: powerAction
    backend: root.backend
  }

  Process {
    id: powerNotification
  }

  function updatePowerSource() {
    root.updateBatteryStatus()
    if (!root.batteryAvailable)
      return

    const onBattery = UPower.onBattery
    if (root.previousOnBattery !== null && root.previousOnBattery !== onBattery) {
      root.refreshPanel()
      if (!onBattery)
        root.notificationService?.dismissTag("battery")
      const args = ["power", onBattery ? "unplugged" : "plugged", String(root.batteryPercentage), root.batteryState]
      if (root.backend?.enabled && powerAction.running) powerAction.cancel()
      if (!root.backend?.enabled || !powerAction.run(["battery", ...args], 6)) {
        const command = root.backend?.enabled ? root.batteryCommand : [root.quickshellScripts + "/battery"]
        powerNotification.command = [...command, ...args]
        powerNotification.running = true
      }
      if (root.backend?.enabled) root.checkBatteryWarnings()
      else batteryWarnings.running = true
    }
    root.previousOnBattery = onBattery
  }

  Component.onCompleted: {
    root.updatePowerSource()
    root.checkBatteryWarnings()
  }

  Connections {
    target: UPower
    function onOnBatteryChanged() { root.updatePowerSource() }
  }

  Connections {
    target: UPower.displayDevice
    function onReadyChanged() { root.updatePowerSource(); root.checkBatteryWarnings() }
    function onPercentageChanged() { root.updateBatteryStatus(); root.checkBatteryWarnings() }
    function onStateChanged() { root.updateBatteryStatus(); root.checkBatteryWarnings() }
    function onTimeToEmptyChanged() { root.updateBatteryStatus() }
    function onTimeToFullChanged() { root.updateBatteryStatus() }
    function onChangeRateChanged() { root.updateBatteryStatus() }
    function onIsPresentChanged() { root.updateBatteryStatus() }
    function onHealthPercentageChanged() { root.updateBatteryStatus() }
    function onHealthSupportedChanged() { root.updateBatteryStatus() }
  }

  Timer {
    interval: 5000
    running: !root.nativePowerProfilesAvailable && !firmware.enabled
    repeat: true
    onTriggered: fallbackProfileStatus.running = true
  }
}
