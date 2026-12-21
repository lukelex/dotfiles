pragma ComponentBehavior: Bound

StatusCenter {
  id: popup
  property bool bluetoothOnly: false
  title: bluetoothOnly ? "Bluetooth" : "Network"
  subtitle: bluetoothOnly ? "" : service?.internetStatus ?? "Internet status unknown"
  subtitleDescription: "NetworkManager internet status: " + subtitle
  settingsDescription: bluetoothOnly ? "Bluetooth settings" : "Wi-Fi settings"
  settingsPage: bluetoothOnly ? "bluetooth" : "wifi"
  controlsModule: bluetoothOnly ? "BluetoothControls.qml" : "NetworkControls.qml"

  onShown: {
    if (!popup.bluetoothOnly) {
      popup.controller.vpnService?.refresh()
      popup.controller.vpnService?.refreshLocations()
    }
  }

  function percentageText(strength) {
    return Math.round(Math.max(0, Math.min(1, strength)) * 100) + "%"
  }

  function strengthText(strength) {
    if (strength >= 0.75) return "Excellent"
    if (strength >= 0.5) return "Good"
    if (strength >= 0.25) return "Fair"
    return "Weak"
  }

  function strengthColor(strength) {
    if (strength >= 0.75) return popup.controller.controlDownloadIcon
    if (strength >= 0.5) return popup.controller.controlActiveIcon
    if (strength >= 0.25) return popup.controller.controlWarningText
    return popup.controller.urgent
  }
}
