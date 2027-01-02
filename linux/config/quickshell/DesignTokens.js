.pragma library

var warningYellow = "#F0C674"

function batteryLow(percentage, charging) {
  return !charging && Number.isFinite(percentage) && percentage >= 0 && Math.round(percentage) < 20
}

function bluetoothBatteryLow(part) {
  return !part.stale && !part.charging && (part.low || batteryLow(part.level * 100, false))
}

// Alert tags carry the configured policy. An unplug event is just a reading:
// the battery-low glyph alone also represents ordinary levels up to 39%.
function lowBatteryNotice(record) {
  return record?.tag === "battery-low"
    || (record?.tag === "battery" && batteryLow(record.value, false))
    || (record?.appName === "Bluetooth" && record.summary === "Bluetooth battery low")
}

// Bluetooth low alerts use critical delivery to stay visible.
function criticalNotice(record) {
  return record?.tag === "battery-critical" || (record?.urgency === "critical" && !lowBatteryNotice(record))
}

function notificationColors(theme, record) {
  if (lowBatteryNotice(record))
    return { background: warningYellow, ink: "#20242A", meter: theme.controlWarningText }
  if (criticalNotice(record))
    return { background: theme.urgent, ink: theme.controlPrimaryText,
      meter: record.tag === "battery-critical" ? theme.urgent : theme.controlSliderFill }
  return { background: theme.controlActive, ink: theme.controlPrimaryText, meter: theme.controlSliderFill }
}

function batteryIndicator(percentage, charging, deviceLow) {
  const warning = !charging && (deviceLow ?? batteryLow(percentage, charging))
  return { warning, symbol: charging ? "battery-charging" : warning ? "battery-warning" : "battery" }
}

// The current shell's visual contract. QML consumers import this as Design.
// Keep component-specific geometry local unless it is shared or a named recipe.
var typography = Object.freeze({
  family: "Hack Nerd Font Mono",
  metadata: 10,
  caption: 11,
  body: 12,
  section: 14,
  heading: 16
})

var radius = Object.freeze({ tooltip: 7, control: 8, menu: 10, card: 18, panel: 26 })
var spacing = Object.freeze({ tight: 4, small: 8, related: 10, row: 12, card: 14, section: 16 })
var stroke = Object.freeze({ outline: 1, focus: 2 })
var workspacePillSize = 16
var icon = Object.freeze({ header: 16, section: 20 })
var panel = Object.freeze({ gap: 12, padding: 16, headerHeight: 32, width: 432 })
var settings = Object.freeze({ title: 18, label: 13, control: 36, disabled: 0.62 })
var notification = Object.freeze({ width: 396, radius: 18 })
var osd = Object.freeze({ width: 216, height: 172, offset: 64, padding: 22, iconWell: 66, icon: 34, track: 8 })
var motion = Object.freeze({ press: 60, hover: 100, enter: 160, exit: 120, morphEnter: 100, morphExit: 80, entryOpacity: 0.3, tooltipDelay: 500 })

// Selection survives pointer feedback. Keyboard focus is a separate outline.
function actionFill(theme, selected, hovered, pressed, resting = theme.controlSurface) {
  if (selected)
    return pressed ? theme.controlActivePressed : hovered ? theme.controlActiveHover : theme.controlActive
  return pressed ? theme.controlPressed : hovered ? theme.controlHover : resting
}

function clockBounds(barWidth, leftEdge, rightEdge, timeWidth) {
  // Leave room for the four-pixel hit areas on both adjacent controls.
  const left = Math.ceil(leftEdge + 8)
  const right = Math.floor(rightEdge - 8)
  const centered = Math.min(barWidth - 2 * left, 2 * right - barWidth)
  // Only move off center to keep the time visible.
  const width = Math.max(0, Math.min(right - left, Math.max(centered, Math.ceil(timeWidth))))
  return { x: Math.max(left, Math.min(right - width, Math.round((barWidth - width) / 2))), width }
}

function barMetrics(compact) {
  // Each PanelTrigger extends four pixels on either side of its glyph.
  return { height: compact ? 34 : 40, fontSize: compact ? 16 : 18, statusGap: compact ? 8 : 12 }
}

// Alpha is Qt's #AARRGGBB. Background deliberately retains its current translucency.
function palette(dark, accent) {
  // Keep custom accents within the contrast budget of the original role.
  function tint(base, amount, limit) {
    if (!/^[0-9a-f]{6}$/i.test(accent)) return base
    for (; amount > 0.01; amount /= 2) {
      const color = "#" + [0, 2, 4].map(i => {
        const from = parseInt(base.slice(i + 1, i + 3), 16)
        const to = parseInt(accent.slice(i, i + 2), 16)
        return Math.round(from + (to - from) * amount).toString(16).padStart(2, "0")
      }).join("")
      if (limit(color)) return color
    }
    return base
  }
  function luminance(color) {
    const values = color.slice(1).match(/../g).map(hex => {
      const c = parseInt(hex, 16) / 255
      return c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4
    })
    return 0.2126 * values[0] + 0.7152 * values[1] + 0.0722 * values[2]
  }
  const active = tint(dark ? "#384F6B" : "#C9E1F7", 0.28,
    color => dark ? luminance(color) <= 0.083 : luminance(color) >= 0.69)
  const iconColor = tint(dark ? "#99BDE4" : "#356993", dark ? 0.4 : 0.8,
    color => dark ? luminance(color) >= 0.35 : luminance(color) <= 0.17)
  return {
    foreground: "#F3F4F5",
    workspaceUrgent: dark ? "#FF8278" : "#B52D24",
    workspaceEmptyOpacity: 0.8,
    workspaceEdge: dark ? "#59202430" : "#73F4F7FC",
    urgent: "#DA4939",
    muted: "#A9ADB4",
    controlActive: active,
    controlActiveHover: tint(dark ? "#314668" : "#D7EAFD", 0.22,
      color => dark ? luminance(color) <= 0.065 : luminance(color) >= 0.78),
    controlActivePressed: tint(dark ? "#23344F" : "#E9F4FF", 0.18,
      color => dark ? luminance(color) <= 0.04 : luminance(color) >= 0.88),
    controlPressed: dark ? "#202632" : "#D0D8E2",
    controlActiveIcon: iconColor,
    forecastLow: dark ? "#83BFFF" : "#1767B5",
    forecastHigh: dark ? "#FF8278" : "#B52D24",
    controlDownloadIcon: dark ? "#83E6B2" : "#167044",
    controlUploadIcon: dark ? "#D6B4FF" : "#7442AD",
    controlWarningText: dark ? warningYellow : "#805500",
    controlBackground: dark ? "#D9171A20" : "#D9F8F9FB",
    controlPrimaryText: dark ? "#F8F9FB" : "#20242A",
    controlSecondaryText: dark ? "#C0C7D2" : "#555E69",
    controlSliderFill: dark ? "#DDE1E7" : "#477AA8",
    controlSliderTrack: dark ? "#20242C" : "#D4D9E0",
    controlSurface: dark ? "#2B303A" : "#E8EBEF",
    controlBorder: dark ? "#3A424E" : "#D8DDE4",
    controlSurfaceBorder: dark ? "#33404D" : "#D7DCE3",
    controlHover: dark ? "#38404C" : "#DCE1E8"
  }
}
