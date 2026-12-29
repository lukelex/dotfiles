function wifiStatus(service) {
  if (!service.wifiEnabled || !service.wifiHardwareEnabled) return "wifi-off"
  if (service.wifiConnecting) return "wifi-connecting"
  return service.wifiConnected ? wifi(service.wifiStrength) : "wifi-zero"
}

// NetworkManager reports a fraction. Match the four signal quality labels.
function wifi(strength) {
  if (!Number.isFinite(strength) || strength <= 0 || strength > 1) return "wifi-zero"
  if (strength < 0.25) return "wifi-weak"
  if (strength < 0.5) return "wifi-fair"
  if (strength < 0.75) return "wifi-good"
  return "wifi"
}

function volume(percent, muted) {
  if (muted) return "volume-x"
  if (!Number.isFinite(percent) || percent < 0) return "volume"
  return "volume-level-" + Math.min(3, Math.ceil(Math.round(percent) * 3 / 100))
}
