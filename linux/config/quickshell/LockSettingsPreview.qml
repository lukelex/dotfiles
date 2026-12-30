pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Effects
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import "lock" as Lock
import "DesignTokens.js" as Design

SettingsSection {
  id: preview
  required property url wallpaper
  required property var daylightLibrary
  readonly property bool x11: Quickshell.env("XDG_SESSION_TYPE") === "x11"
  readonly property bool daylight: x11 && daylightLibrary.mode === "daylight"
  readonly property date sampleTime: {
    const d = new Date()
    d.setHours(Math.floor(hour.value / 60), hour.value % 60, 0, 0)
    return d
  }
  readonly property string request: daylight ? JSON.stringify(daylightLibrary.daylightCommand(sampleTime.getTime(), true)) : ""
  onRequestChanged: debounce.restart()
  Timer {
    id: debounce
    interval: 180
    onTriggered: {
      if (!preview.request || render.running) return
      render.key = preview.request
      render.command = JSON.parse(render.key)
      render.running = true
    }
  }
  Process {
    id: render
    property string key
    property url result
    stdout: StdioCollector { id: output }
    onExited: (code, status) => {
      if (key !== preview.request) { debounce.restart(); return }
      result = ""
      if (!code && !status) result = output.text.trim()
    }
  }
  title: "Lock screen sample"
  property int sampleStep: 0
  Timer {
    interval: 850
    running: preview.sampleStep > 0
    repeat: true
    onTriggered: preview.sampleStep = (preview.sampleStep + 1) % 4
  }
  onVisibleChanged: if (!visible) sampleStep = 0
  iconName: "lock"
  function setting(name, fallback = true) {
    return controller.preferences.value("lockScreen." + name, fallback)
  }
  component Caption: Text {
    Layout.fillWidth: true
    horizontalAlignment: Text.AlignHCenter
    wrapMode: Text.Wrap
    font.family: preview.controller.fontFamily
    font.pixelSize: Design.typography.body
    color: "white"
    textFormat: Text.PlainText
  }
  RowLayout {
    Layout.fillWidth: true
    Repeater {
      model: [16 / 9, 4 / 3, 9 / 16]
      delegate: SettingsButton {
        required property int index
        required property real modelData
        controller: preview.controller
        text: ["16:9", "4:3", "9:16"][index]
        description: "Preview at " + text
        primary: frame.aspect === modelData
        onClicked: frame.aspect = modelData
      }
    }
  }
  Rectangle {
    id: frame
    property real aspect: 16 / 9
    Layout.alignment: Qt.AlignHCenter
    Layout.fillWidth: true
    Layout.maximumWidth: 420 * aspect
    implicitHeight: width / aspect
    clip: true
    color: "black"
    Lock.LockScreen {
      visible: preview.x11 || preview.sampleStep > 0
      width: 1100
      height: width / frame.aspect
      anchors.centerIn: parent
      scale: frame.width / width
      promptHost: true
      liveClock: false
      message: rejected ? qsTr("Authentication failed") : ""
      rejected: preview.sampleStep === 1
      fingerprint: preview.sampleStep === 2 ? "retry" : preview.sampleStep === 3 ? "matched" : "ready"
      fingerprintIcon: "file://" + Quickshell.shellPath("../lucide/svg/fingerprint.svg")
      capsLock: preview.setting("showCapsLock")
      microphoneActive: preview.setting("showMicrophone")
      cameraActive: preview.setting("showCamera")
      widgets: ({
        showClock: preview.setting("showClock"),
        showDate: preview.setting("showDate"),
        showInstructions: preview.setting("showInstructions"),
        showFingerprintHint: preview.setting("showFingerprintHint"),
        notifications: preview.setting("showNotificationCount")
          && preview.controller.preferences.value("notifications.lockScreenPrivacy", "hide") !== "hide" ? "2 notifications" : "",
        greeting: preview.setting("showGreeting") ? "Good morning, Alex" : "",
        weather: preview.setting("showWeather") ? "☀  21°C · Clear sky" : "",
        battery: preview.setting("showBattery") ? "82% · Charging" : "",
        network: preview.setting("showNetwork") ? "Wi-Fi" : "",
        media: preview.setting("showMedia") ? "♫  Morning light" : "",
        mediaKeys: preview.setting("allowMediaKeys", false),
        art: preview.setting("showMediaArtwork") ? preview.wallpaper : "",
        vpn: preview.setting("showVpn") ? "VPN connected" : "",
        audio: preview.setting("showAudio") ? "Volume 42%" : "",
        security: preview.setting("showSecurity") ? "1 failed login · 08:30" : "",
        previews: preview.setting("showNotificationPreviews", false)
          ? ({"show": ["Calendar · Morning meeting"], "redact": ["Calendar · Content hidden"]})
            [preview.controller.preferences.value("notifications.lockScreenPrivacy", "hide")] ?? [] : [],
        dnd: preview.setting("showDnd") ? "Do Not Disturb" : "",
        quote: preview.setting("showQuote") ? "Every day is a new beginning." : ""
      })
      now: preview.daylight ? preview.sampleTime : preview.controller.currentDate
      wallpaper: ({
        sharp: preview.daylight && render.result.toString() ? render.result : preview.wallpaper,
        options: { wallpaperBrightness: preview.setting("wallpaperBrightness", 78),
          adaptiveContrast: preview.setting("adaptiveContrast"), smoothWallpaper: false, hideInstructions: false }
      })
    }
    Image {
      visible: !preview.x11 && !preview.sampleStep
      anchors.fill: parent
      source: preview.wallpaper
      sourceSize.width: 768
      asynchronous: true
      fillMode: Image.PreserveAspectCrop
      opacity: 0.65 * preview.setting("wallpaperBrightness", 78) / 100
      layer.enabled: true
      layer.effect: MultiEffect {
        blurEnabled: true
        blur: Math.min(1, preview.setting("wallpaperBlur", 7) * Math.sqrt(preview.setting("wallpaperBlurPasses", 3)) / 48)
      }
    }
    ColumnLayout {
      id: contents
      visible: !preview.x11 && !preview.sampleStep
      anchors.centerIn: parent
      scale: Math.min(1, parent.height / (implicitHeight + 24))
      width: parent.width - 24
      spacing: Design.spacing.small
      Caption {
        text: Qt.formatTime(preview.controller.currentDate, "HH:mm")
        font.pixelSize: 26
        font.bold: true
      }
      Caption { text: Qt.formatDate(preview.controller.currentDate, "dddd, d MMMM") }
      Caption { visible: preview.setting("showGreeting"); text: "Welcome back" }
      Caption { visible: preview.setting("showQuote"); text: "“Every day is a new beginning.”" }
      Caption {
        text: ["Battery", "Network", "Vpn", "Audio", "Dnd", "Privacy", "Security", "Weather"]
          .filter(name => preview.setting("show" + name))
          .map(name => name === "Vpn" ? "VPN" : name === "Dnd" ? "Do Not Disturb" : name).join(" · ")
        visible: text !== ""
      }
      Caption {
        visible: preview.setting("showMedia")
        text: (preview.setting("showMediaArtwork") ? "▣  " : "") + "Track title — Artist"
      }
    }
  }
  SettingsButton {
    controller: preview.controller
    Layout.alignment: Qt.AlignHCenter
    text: preview.sampleStep ? "Stop preview" : "Preview authentication feedback"
    description: "Simulate a failed password, fingerprint retry and accepted scan"
    onClicked: preview.sampleStep = preview.sampleStep ? 0 : 1
  }
  Caption {
    visible: preview.daylight
    text: render.running ? "Rendering daylight…" : render.result.toString()
      ? "Daylight preview at " + Qt.formatTime(preview.sampleTime, "HH:mm")
      : "Daylight preview unavailable. Showing the desktop wallpaper."
  }
  LevelSlider {
    id: hour
    visible: preview.daylight
    Layout.fillWidth: true
    controller: preview.controller
    Accessible.name: "Lock screen preview time in minutes after midnight"
    from: 0
    to: 1435
    stepSize: 5
    snapMode: LevelSlider.SnapAlways
    value: 720
  }
}
