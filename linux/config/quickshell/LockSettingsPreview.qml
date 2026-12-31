pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Effects
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import "lock" as Lock
import "greeter" as Greeter
import "DesignTokens.js" as Design

SettingsSection {
  id: preview
  required property url wallpaper
  required property var daylightLibrary
  readonly property bool daylight: !loginMode && daylightLibrary.mode === "daylight"
  readonly property date sampleTime: {
    const d = new Date()
    d.setHours(Math.floor(hour.value / 60), hour.value % 60, 0, 0)
    return d
  }
  readonly property string request: {
    if (daylight) return JSON.stringify(daylightLibrary.daylightCommand(sampleTime.getTime(), true))
    if (!loginMode || !["Match", "Fuji"].includes(background)) return ""
    const command = daylightLibrary.daylightCommand(sampleTime.getTime(), true)
    command[command.length - 1] = JSON.stringify({ preview: true, latitude: 35, longitude: 0,
      time: sampleTime.getTime() - sampleTime.getTimezoneOffset() * 60000,
      source: "scene:" + (background === "Match" ? landscape : "fuji") })
    return JSON.stringify(command)
  }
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
  title: loginMode ? "Login screen sample" : "Lock screen sample"
  property bool loginMode: false
  onLoginModeChanged: {
    sampleStep = 0
    if (loginMode && managed) deployment.running = true
  }
  readonly property string installer: Quickshell.env("HOME") + "/dotfiles/linux/install/greeter"
  StatusProbe {
    id: deployment
    property string state: ""
    probeCommand: [preview.installer, "--check-ui"]
    onSampled: text => state = text.trim()
  }
  readonly property string publicPath: "/usr/share/dotfiles/greeter/"
  FileView { id: config; path: "/etc/greetd/config.toml"; printErrors: false; watchChanges: true; onFileChanged: reload() }
  FileView { id: installed; path: preview.publicPath + "greeter/widgets.json"; printErrors: false; watchChanges: true; onFileChanged: reload() }
  readonly property bool managed: config.text().includes(publicPath + "greeter.qml")
  readonly property string user: Quickshell.env("USER") || ""
  readonly property string currentUser: /GREETER_USER=([^ ]+)/.exec(config.text())?.[1] ?? ""
  readonly property string landscape: /^scene:[a-z][a-z-]*$/.test(daylightLibrary.scene ?? "") ? daylightLibrary.scene.slice(6) : ""
  readonly property var saved: {
    try { return JSON.parse(installed.text()) ?? ({}) } catch (_) { return {} }
  }
  property var edits: ({})
  readonly property var draft: Object.assign({ motion: "normal", hostname: false, switchLayout: false }, saved, edits)
  property string account: "Keep"
  property string reader: "Keep"
  property string background: "Keep"
  readonly property bool dirty: Object.keys(edits).some(key => edits[key] !== (saved[key]
    ?? (key === "motion" ? "normal" : !["hostname", "switchLayout"].includes(key))))
    || account !== "Keep" || reader !== "Keep" || background !== "Keep"
  function discard() {
    edits = {}
    account = reader = background = "Keep"
  }
  function applyDraft() {
    if (!managed || !dirty || apply.running) return
    const args = ["--settings", JSON.stringify(draft)]
    if (account === "Manual" || (account === "Keep" && !currentUser)) args.push("--manual-user")
    if (account === "Keep" && currentUser && currentUser !== user) return
    if (reader !== "Keep") args.push(reader === "Scan first" ? "--fingerprint" : "--password-only")
    if (background === "Solid") args.push("--solid")
    if (background === "Fuji") args.push("--daylight")
    if (background === "Match") args.push("--scene", landscape)
    apply.command = [installer, "--terminal", ...args]
    apply.result = ""
    apply.running = true
  }
  Process {
    id: apply
    property string result: ""
    property bool failed: false
    onExited: (code, status) => {
      failed = code !== 0 || status !== 0
      config.reload()
      installed.reload()
      deployment.running = true
      if (code === 0 && status === 0) preview.discard()
      result = code === 0 && status === 0 ? "Applied for the next login." : "Apply failed or was cancelled."
    }
  }
  property int sampleStep: 0
  Timer {
    interval: 850
    running: preview.sampleStep > 0
    repeat: true
    onTriggered: preview.sampleStep = preview.loginMode ? 0 : (preview.sampleStep + 1) % 5
  }
  onVisibleChanged: if (!visible) {
    sampleStep = 0
    viewer.hide()
  }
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
  Flow {
    Layout.fillWidth: true
    spacing: Design.spacing.small
    SettingsButton {
      controller: preview.controller
      text: "Lock"
      primary: !preview.loginMode
      iconName: primary ? "circle-check" : ""
      Accessible.selected: primary
      onClicked: preview.loginMode = false
    }
    SettingsButton {
      controller: preview.controller
      text: "Login"
      primary: preview.loginMode
      iconName: primary ? "circle-check" : ""
      Accessible.selected: primary
      onClicked: preview.loginMode = true
    }
    Row {
      spacing: Design.spacing.tight
      Repeater {
        model: [16 / 9, 4 / 3, 9 / 16]
        delegate: SettingsButton {
          required property int index
          required property real modelData
          controller: preview.controller
          text: ["16:9", "4:3", "9:16"][index]
          description: "Preview at " + text
          primary: frame.aspect === modelData
          Accessible.selected: primary
          onClicked: frame.aspect = modelData
        }
      }
    }
  }
  PageText {
    Layout.fillWidth: true
    visible: !preview.loginMode
    controller: preview.controller
    color: preview.controller.controlSecondaryText
    text: "Applies on next lock · Blur is approximate"
    font.pixelSize: Design.typography.body
  }
  Rectangle {
    id: frame
    property real aspect: 16 / 9
    Layout.alignment: Qt.AlignHCenter
    Layout.fillWidth: true
    Layout.maximumWidth: 250 * aspect
    implicitHeight: width / aspect
    clip: true
    color: "black"
    Loader {
      active: preview.loginMode
      width: 1100
      height: width / frame.aspect
      anchors.centerIn: parent
      scale: frame.width / width
      enabled: false
      sourceComponent: Greeter.Login {
        iconDirectory: "file://" + Quickshell.shellPath("../lucide/svg") + "/"
        available: true
        focus: false
        show: preview.draft
        battery: "82% · Charging"
        network: "Wi-Fi"
        audio: "Volume 42%"
        quotes: ["Every day is a new beginning."]
        actions: show.power === false ? [] : ["Suspend", "Reboot", "PowerOff"]
        hostname: "workstation"
        keyboardLayout: show.switchLayout ? "US Mac · Super+Space" : show.layout === false ? "" : "US Mac"
        capsLock: show.capsLock !== false
        account: preview.account === "Manual" ? "" : preview.account === "Keep" ? preview.currentUser : preview.user
        question: account ? "Password:" : ""
        secret: !!account
        rejected: preview.sampleStep === 1
        notice: rejected ? "Login failed. Try again." : ""
        wallpaper: {
          const mode = preview.background
          const options = { hideInstructions: false }
          if (mode === "Match" || mode === "Fuji")
            return render.key === preview.request && render.result.toString() ? { options, sharp: render.result } : { options, solid: true }
          if (mode === "Solid") return { options, solid: true }
          const value = /GREETER_WALLPAPER=([^ ]+)/.exec(config.text())?.[1]
          if (!["1", "daylight"].includes(value)) return { options, solid: true }
          const h = now.getHours()
          const phase = h < 5 || h >= 20 ? "night-" : h < 8 ? "dawn-" : h < 17 ? "day-" : "dusk-"
          return { options, sharp: "file://" + preview.publicPath + (value === "1" ? "" : phase) + "sharp.jpg" }
        }
      }
    }
    Sample {
      visible: !preview.loginMode
      width: 1100
      height: width / frame.aspect
      anchors.centerIn: parent
      scale: frame.width / width
      phase: ["Idle", "Typing", "Rejected", "Retry", "Accepted"][preview.sampleStep]
    }
  }
  component Sample: Lock.LockScreen {
      id: sample
      property string phase: "Idle"
      property var preset: null
      property bool lowBattery: false
      property bool external: false
      function enabledSample(key: string): bool {
        return preset ? preset.items.includes(key) : preview.setting("show" + key)
      }
      outputName: external ? "HDMI-A-1" : "eDP-1"
      personalDetails: preview.setting("personalDetails", "built-in only")
      oledProtection: preview.setting("oledProtection", false)
      highContrast: preview.setting("highContrast", false)
      largePrompt: preview.setting("largePrompt", false)
      quiet: phase === "Quiet" || phase === "Dim"
      automaticDimming: false
      idle: phase === "Dim"
      previewEffect: MultiEffect {
        blurEnabled: true
        blur: Math.min(1, preview.setting("wallpaperBlur", 7) * Math.sqrt(preview.setting("wallpaperBlurPasses", 3)) / 48)
      }
      motion: preview.setting("motion", "normal")
      promptHost: true
      liveClock: false
      message: rejected ? qsTr("Authentication failed") : dotCount ? qsTr("Password") : ""
      dotCount: phase === "Typing" ? 6 : 0
      rejected: phase === "Rejected"
      fingerprint: phase === "Retry" ? "retry" : phase === "Accepted" ? "matched"
        : phase === "Unavailable" ? "unavailable" : "ready"
      fingerprintIcon: "file://" + Quickshell.shellPath("../lucide/svg/fingerprint.svg")
      iconDirectory: "file://" + Quickshell.shellPath("../lucide/svg") + "/"
      capsLock: preview.setting("showCapsLock")
      microphoneActive: preview.setting("showMicrophone")
      cameraActive: preview.setting("showCamera")
      widgets: ({
        showClock: !!sample.preset || preview.setting("showClock"),
        clockSize: sample.preset?.size ?? preview.setting("clockSize", "standard"),
        clockPosition: preview.setting("clockPosition", "auto"),
        statusPosition: preview.setting("statusPosition", "right"),
        showDate: !!sample.preset || preview.setting("showDate"),
        showInstructions: preview.setting("showInstructions"),
        showFingerprintHint: preview.setting("showFingerprintHint"),
        notifications: preview.setting("showNotificationCount")
          && preview.controller.preferences.value("notifications.lockScreenPrivacy", "hide") !== "hide" ? "2 notifications" : "",
        greeting: sample.enabledSample("Greeting") ? "Good morning, Alex" : "",
        weather: sample.enabledSample("Weather") ? "☀  21°C · Clear sky" : "",
        battery: sample.lowBattery ? "8% · On battery" : sample.enabledSample("Battery") ? "82% · Charging" : "",
        network: sample.enabledSample("Network") ? "Wi-Fi" : "",
        media: preview.setting("showMedia") ? "♫  Morning light" : "",
        mediaKeys: preview.setting("allowMediaKeys", false),
        art: preview.setting("showMediaArtwork") ? preview.wallpaper : "",
        vpn: sample.enabledSample("Vpn") ? "VPN connected" : "",
        audio: sample.enabledSample("Audio") ? "Volume 42%" : "",
        security: preview.setting("showSecurity") ? "1 failed login · 08:30" : "",
        previews: preview.setting("showNotificationPreviews", false)
          ? ({"show": ["Calendar · Morning meeting"], "redact": ["Calendar · Content hidden"]})
            [preview.controller.preferences.value("notifications.lockScreenPrivacy", "hide")] ?? [] : [],
        dnd: sample.enabledSample("Dnd") ? "Do Not Disturb" : "",
        quote: sample.enabledSample("Quote") ? "Every day is a new beginning." : ""
      })
      now: preview.daylight ? preview.sampleTime : preview.controller.currentDate
      wallpaper: ({
        sharp: preview.daylight && render.result.toString() ? render.result : preview.wallpaper,
        options: { wallpaperBrightness: preview.setting("wallpaperBrightness", 78), sharpIdle: preview.setting("sharpIdle"),
          adaptiveContrast: preview.setting("adaptiveContrast"), smoothWallpaper: false, hideInstructions: false }
      })
  }
  Window {
    id: viewer
    title: qsTr("Lock screen preview")
    color: preview.controller.controlBackground
    property string phase: "Idle"
    property string mode: "Single"
    property string resolution: "Fit"
    property bool low: false
    property bool external: false
    readonly property int count: mode === "Presets" ? 3 : mode === "Two displays" ? 2 : 1
    Shortcut { sequence: "Escape"; enabled: viewer.visible; onActivated: viewer.hide() }
    ColumnLayout {
      anchors.fill: parent
      anchors.margins: Design.spacing.section
      spacing: Design.spacing.related
      RowLayout {
        Layout.fillWidth: true
        Text {
          Layout.fillWidth: true
          text: qsTr("Preview only · Your session is unlocked")
          font.family: preview.controller.fontFamily
          font.bold: true
          color: preview.controller.controlPrimaryText
          wrapMode: Text.Wrap
        }
        SettingsButton {
          controller: preview.controller
          text: qsTr("Close · Esc")
          onClicked: viewer.hide()
        }
      }
      GridLayout {
        Layout.fillWidth: true
        Layout.fillHeight: true
        columns: viewer.width < viewer.height ? 1 : viewer.count
        Repeater {
          model: viewer.visible ? viewer.count : 0
          delegate: ColumnLayout {
            id: pane
            required property int index
            readonly property var choice: viewer.mode === "Presets" ? preview.presets[index] : null
            readonly property bool other: viewer.mode === "Two displays" && index === 1
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.preferredWidth: 1
            Layout.preferredHeight: 1
            Text {
              Layout.alignment: Qt.AlignHCenter
              text: pane.choice?.name ?? (pane.other ? qsTr("Secondary · Clock only")
                : viewer.external ? qsTr("External display") : qsTr("Built-in display"))
              color: preview.controller.controlSecondaryText
              font.family: preview.controller.fontFamily
            }
            Item {
              id: viewport
              Layout.fillWidth: true
              Layout.fillHeight: true
              clip: true
              Sample {
                anchors.centerIn: parent
                width: viewer.resolution === "Portrait" ? 1080 : viewer.resolution === "Wide" ? 3440
                  : viewer.resolution === "HD" ? 1920 : Math.max(1, viewport.width)
                height: viewer.resolution === "Portrait" ? 1920 : viewer.resolution === "Wide" ? 1440
                  : viewer.resolution === "HD" ? 1080 : Math.max(1, viewport.height)
                scale: Math.min(viewport.width / width, viewport.height / height)
                phase: viewer.phase
                preset: pane.choice
                secondary: pane.other
                external: pane.other || viewer.external
                lowBattery: viewer.low
              }
            }
          }
        }
      }
      Flow {
        Layout.fillWidth: true
        spacing: Design.spacing.tight
        Repeater {
          model: ["Idle", "Typing", "Rejected", "Retry", "Unavailable", "Accepted", "Quiet", "Dim"]
          delegate: SettingsButton {
            required property string modelData
            controller: preview.controller
            text: modelData
            primary: viewer.phase === text
            onClicked: viewer.phase = text
          }
        }
        SettingsButton {
          controller: preview.controller
          text: qsTr("Low battery")
          primary: viewer.low
          onClicked: viewer.low = !viewer.low
        }
        SettingsButton {
          controller: preview.controller
          text: qsTr("External display")
          primary: viewer.external
          onClicked: viewer.external = !viewer.external
        }
      }
      Flow {
        Layout.fillWidth: true
        spacing: Design.spacing.tight
        Repeater {
          model: ["Single", "Two displays", "Presets", "Fit", "HD", "Portrait", "Wide"]
          delegate: SettingsButton {
            required property string modelData
            required property int index
            controller: preview.controller
            text: modelData
            primary: viewer.mode === text || viewer.resolution === text
            onClicked: {
              if (index < 3) viewer.mode = text
              else viewer.resolution = text
            }
          }
        }
      }
    }
  }
  Flow {
    Layout.fillWidth: true
    spacing: Design.spacing.small
    SettingsButton {
      visible: !preview.loginMode
      controller: preview.controller
      text: qsTr("Fullscreen preview")
      iconName: "expand"
      onClicked: {
        preview.sampleStep = 0
        viewer.phase = "Idle"
        viewer.showFullScreen()
        viewer.requestActivate()
      }
    }
    SettingsButton {
      controller: preview.controller
      text: preview.sampleStep ? "Stop preview" : preview.loginMode ? "Preview failed login" : "Test unlock feedback"
      description: preview.loginMode ? text : "Simulate typing, a failed password, fingerprint retry and accepted scan"
      onClicked: preview.sampleStep = preview.sampleStep ? 0 : 1
    }
  }
  // Apply only presentation choices. In particular, never enable private
  // previews, media, microphone access or lock-screen shortcuts via a preset.
  readonly property var presets: [
    { name: "Minimal", size: "compact", items: [] },
    { name: "Balanced", size: "standard", items: ["Battery", "Network", "Weather", "Vpn"] },
    { name: "Informative", size: "large", items: ["Battery", "Network", "Weather", "Vpn", "Audio", "Dnd", "Greeting", "Quote"] }
  ]
  function presetValues(preset) {
    const values = { "lockScreen.clockSize": preset.size, "lockScreen.showClock": true, "lockScreen.showDate": true }
    for (const key of preview.presets[2].items)
      values["lockScreen.show" + key] = preset.items.includes(key)
    return values
  }
  Text {
    visible: !preview.loginMode
    Layout.fillWidth: true
    font.family: preview.controller.fontFamily
    font.pixelSize: Design.typography.body
    color: preview.controller.controlSecondaryText
    wrapMode: Text.Wrap
    text: qsTr("Clock & widget presets · Privacy, media and notifications stay unchanged.")
  }
  Flow {
    visible: !preview.loginMode
    Layout.fillWidth: true
    spacing: Design.spacing.tight
    Repeater {
      model: preview.presets
      delegate: SettingsButton {
        required property var modelData
        readonly property var changes: preview.presetValues(modelData)
        controller: preview.controller
        text: modelData.name
        description: qsTr("Apply %1 lock screen preset").arg(text)
        primary: Object.keys(changes).every(key => preview.controller.preferences.value(key, null) === changes[key])
        onClicked: preview.controller.preferences.setMany(changes)
      }
    }
  }
  SettingsButton {
    visible: !preview.loginMode
    controller: preview.controller
    text: qsTr("Hide personal details everywhere")
    primary: preview.setting("personalDetails", "built-in only") === "never"
    enabled: !primary
    onClicked: preview.controller.preferences.setValue("lockScreen.personalDetails", "never")
  }
  component Choice: ColumnLayout {
    id: choice
    required property string label
    required property string key
    required property var options
    Layout.fillWidth: true
    Text {
      Layout.fillWidth: true
      wrapMode: Text.Wrap
      font.family: preview.controller.fontFamily
      font.pixelSize: Design.typography.body
      text: choice.label
      color: preview.controller.controlPrimaryText
      horizontalAlignment: Text.AlignLeft
    }
    Flow {
      Layout.fillWidth: true
      spacing: Design.spacing.tight
      Repeater {
        model: choice.options
        delegate: SettingsButton {
          required property string modelData
          controller: preview.controller
          text: modelData
          description: choice.label + ": " + text
          primary: (choice.key === "motion" ? preview.draft.motion : preview[choice.key]) === text
          onClicked: {
            if (choice.key === "motion") preview.edits = Object.assign({}, preview.edits, {motion: text})
            else preview[choice.key] = text
          }
        }
      }
    }
  }
  ColumnLayout {
    visible: preview.loginMode
    enabled: !apply.running
    Layout.fillWidth: true
    spacing: Design.spacing.related
    Choice {
      label: "Public account · " + (preview.currentUser || "Manual")
      key: "account"
      options: ["Keep", "Manual", preview.user]
    }
    Choice {
      label: "Fingerprint · one five-second scan before password entry"
      key: "reader"
      options: ["Keep", "Scan first", "Password only"]
    }
    Choice {
      label: "Background" + (preview.landscape ? " · Match uses " + preview.landscape + " at local time" : "")
      key: "background"
      options: preview.landscape ? ["Keep", "Solid", "Fuji", "Match"] : ["Keep", "Solid", "Fuji"]
    }
    Choice { label: "Login motion"; key: "motion"; options: ["normal", "reduced", "off"] }
    GridLayout {
      Layout.fillWidth: true
      columns: width < 340 ? 1 : 2
      Repeater {
        model: ["clock", "date", "greeting", "quote", "battery", "network", "audio", "layout", "capsLock", "power", "hostname", "switchLayout"]
        delegate: SettingsToggle {
          required property string modelData
          required property int index
          Layout.fillWidth: true
          controller: preview.controller
          text: ["Clock", "Date", "Greeting", "Daily quote", "Battery", "Network", "Audio", "Layout", "Caps Lock", "Power actions", "Hostname", "Switch layouts"][index]
          enabled: modelData !== "layout" || !preview.draft.switchLayout
          checked: (modelData === "layout" && preview.draft.switchLayout) || preview.draft[modelData] !== false
          onToggled: preview.edits = Object.assign({}, preview.edits, { [modelData]: checked })
        }
      }
    }
    Caption {
      visible: preview.draft.switchLayout
      text: "Super+Space switches between US Mac and US. The active layout stays visible."
    }
    Caption {
      visible: preview.managed && !deployment.running && deployment.state !== "current"
      text: deployment.state === "pending" ? "Login interface files need updating."
        : "Couldn’t check the installed login interface."
    }
    SettingsButton {
      visible: preview.managed && !preview.dirty && deployment.state === "pending"
      controller: preview.controller
      text: "Update login interface"
      onClicked: {
        apply.command = [preview.installer, "--terminal", "--refresh"]
        apply.result = ""
        apply.running = true
      }
    }
    Caption {
      color: preview.controller.controlSecondaryText
      text: !preview.managed ? "Install the Quickshell greeter first to apply login settings."
        : preview.account === "Keep" && preview.currentUser && preview.currentUser !== preview.user
          ? "Choose Manual or your account before applying."
        : apply.running ? "Complete authorization in the terminal."
        : (!preview.dirty || apply.failed) && apply.result ? apply.result
        : preview.dirty ? "Unapplied changes. Apply updates public login files in a terminal. Changing fingerprint login also updates greetd PAM."
        : "No unapplied login settings."
    }
    RowLayout {
      SettingsButton {
        controller: preview.controller
        text: "Discard"
        enabled: preview.dirty
        onClicked: preview.discard()
      }
      SettingsButton {
        controller: preview.controller
        text: "Apply login settings"
        primary: true
        enabled: preview.managed && preview.dirty && (preview.background !== "Match" || !!preview.landscape)
          && !(preview.account === "Keep" && preview.currentUser && preview.currentUser !== preview.user)
        onClicked: preview.applyDraft()
      }
    }
  }
  Caption {
    visible: !!preview.request
    text: render.running ? "Rendering daylight…" : render.result.toString()
      ? "Daylight preview at " + Qt.formatTime(preview.sampleTime, "HH:mm")
      : "Daylight preview unavailable."
  }
  LevelSlider {
    id: hour
    visible: !!preview.request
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
