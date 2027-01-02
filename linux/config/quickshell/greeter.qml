pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Greetd
import Quickshell.Services.UPower
import Quickshell.Services.Pipewire
import Quickshell.Networking
import "greeter"
import "lock" as Lock
import "greeter/Sessions.js" as Sessions

ShellRoot {
  Window {
    id: window
    visible: true
    visibility: Window.FullScreen
    color: "#111820"
    property bool exitAfterFrame: false
    onFrameSwapped: if (exitAfterFrame) Qt.quit()
    readonly property string helper: Quickshell.shellPath("qs-greeter")
    FileView {
      id: history
      path: "/var/lib/dotfiles-greeter/desktop"
      printErrors: false
      blockLoading: true
      atomicWrites: true
      blockWrites: true
    }
    property string requestedDesktop: ""
    readonly property string installer: Quickshell.env("GREETER_USER") || ""
    FileView {
      id: lastAccount
      path: window.installer ? "/var/lib/dotfiles-greeter/account" : ""
      printErrors: false
      blockLoading: true
      atomicWrites: true
      blockWrites: true
    }
    StatusProbe {
      probeCommand: [window.helper, "accounts"]
      running: !!window.installer
      onSampled: text => login.loadAccounts(text.split("\n").filter(Boolean),
        lastAccount.text().trim(), window.installer)
    }
    FileView {
      id: config
      path: Quickshell.shellPath("greeter/widgets.json")
      blockLoading: true
    }
    readonly property var show: {
      try { return JSON.parse(config.text()) ?? ({}) }
      catch (_) { return {} }
    }
    readonly property var device: show.battery !== false ? UPower.displayDevice : null
    FileView {
      id: hostFile
      path: window.show.hostname === true ? "/proc/sys/kernel/hostname" : ""
      printErrors: false
    }
    // Only the greeter account's own PipeWire server is eligible.
    readonly property var sink: show.audio !== false ? Pipewire.defaultAudioSink : null
    PwObjectTracker { objects: window.sink ? [window.sink] : [] }
    readonly property var output: sink?.ready ? sink.audio : null
    readonly property int volume: output ? Math.round(output.volume * 100) : 0
    readonly property string network: {
      if (show.network === false || Networking.backend !== NetworkBackendType.NetworkManager) return ""
      const devices = Networking.devices.values
      if (devices.some(d => d.type === DeviceType.Wired && d.connected)) return qsTr("Ethernet")
      if (devices.some(d => d.type === DeviceType.Wifi && d.connected)) return qsTr("Wi-Fi")
      if (devices.some(d => d.type === DeviceType.Wired || d.type === DeviceType.Wifi)) return qsTr("Offline")
      return ""
    }
    Connections {
      target: window.output
      function onVolumeChanged() { volumeFeedback.restart() }
      function onMutedChanged() { volumeFeedback.restart() }
    }
    Timer {
      id: volumeFeedback
      interval: 50
      onTriggered: if (window.output) login.volumeLevel(window.volume, window.output.muted)
    }
    // Pick once for the whole greeter, including secondary displays.
    property string scene: ""
    readonly property string fallback: ["fuji", "alpine-lake", "bora-bora"][Math.floor(Math.random() * 3)]
    StatusProbe {
      probeCommand: [Quickshell.shellPath("dayridge"), "scenes", "--json"]
      running: true
      onSampled: text => {
        let ids = []
        try {
          ids = JSON.parse(text).scenes.map(row => row.id)
            .filter(id => typeof id === "string" && /^[a-z][a-z0-9-]*$/.test(id))
        } catch (_) {}
        window.scene = ids[Math.floor(Math.random() * ids.length)] || window.fallback
        landscapeProbe.render()
      }
    }
    property var landscape: null
    // Reuse the scene clock. Five-minute slots keep the renderer asleep
    // between updates and provide a retry after a failed render.
    readonly property int slot: Math.floor(login.now.getTime() / 300000)
    onSlotChanged: if (scene && landscapeProbe) landscapeProbe.render()
    StatusProbe {
      id: landscapeProbe
      property double stamp: 0
      function render(): void {
        if (running) return
        stamp = window.slot * 300000 - login.now.getTimezoneOffset() * 60000
        running = true
      }
      probeCommand: [window.helper, "daylight", String(stamp), window.scene]
      onSampled: text => {
        if (!text) return
        const data = JSON.parse(text)
        if (data.sharp && data.blur)
          window.landscape = Object.assign({}, data, { options: { hideInstructions: false } })
      }
    }
    // Keep one input owner across Cage output changes. A failed optional
    // keyboard adapter must never prevent authentication.
    Loader { id: keyboard; source: "file://" + Quickshell.shellPath("greeter/Keyboard.qml") }
    readonly property var modifiers: keyboard.item
    FileView {
      id: sayings
      path: Quickshell.shellPath("quotes.txt")
    }
    StatusProbe {
      probeCommand: [window.helper, "actions"]
      running: window.show.power !== false
      onSampled: text => login.actions = text.trim().split(" ").filter(Boolean)
    }
    // Destroy the probe on dismissal so a late reply cannot clear a new warning.
    Loader {
      active: login.checkSessions && !login.cancelling
      sourceComponent: StatusProbe {
        running: true
        probeCommand: [window.helper, "sessions"]
        onSampled: text => login.sessionStatus = text.trim() || "unknown"
      }
    }
    StatusProbe {
      id: powerRequest
      property string action: ""
      probeCommand: [window.helper, action]
      onSampled: text => {
        login.reset(text.trim() === "ok" ? "" : qsTr("Power action unavailable"))
        login.selected = login.defaultUser
      }
    }
    StatusProbe {
      id: backlight
      property int queued: 0
      property int steps: 0
      function adjust(delta: int): void {
        queued = Math.max(-20, Math.min(20, queued + delta))
        if (running || !queued) return
        steps = queued
        queued = 0
        running = true
      }
      probeCommand: [window.helper, "brightness", String(steps)]
      onSampled: text => {
        if (/^\d{1,3}$/.test(text.trim())) login.level(Number(text))
        else login.notice = qsTr("Brightness unavailable")
        if (queued) Qt.callLater(() => adjust(0))
      }
    }

    // Cage spans one window across the output layout. Keep a single
    // persistent login controller when displays are added or removed.
    readonly property var outputs: Quickshell.screens
    // Cage's window begins at the bounding box origin, which may be left
    // of or above the primary output in compositor coordinates.
    readonly property int originX: outputs.length ? Math.min(...outputs.map(s => s.x)) : 0
    readonly property int originY: outputs.length ? Math.min(...outputs.map(s => s.y)) : 0
    property string loginOutput: ""
    readonly property var primary: outputs.find(s => s.name === loginOutput) ?? outputs[0] ?? null
    onOutputsChanged: {
      if (outputs.length && !outputs.some(s => s.name === loginOutput))
        loginOutput = outputs[0].name
    }
    Repeater {
      model: window.outputs.filter(s => s !== window.primary)
      delegate: Lock.LockScreen {
        required property var modelData
        loginSurface: true
        x: modelData.x - window.originX
        y: modelData.y - window.originY
        width: modelData.width
        height: modelData.height
        clip: true
        wallpaper: login.wallpaper
        liveClock: false
        now: login.now
        unlocking: login.launching
        secondary: true
        widgets: ({ showClock: window.show.clock !== false, motion: window.show.motion ?? "normal" })
      }
    }
    Login {
      id: login
      lastDesktop: history.text().trim()
      iconDirectory: Qt.resolvedUrl("icons/")
      x: (window.primary?.x ?? 0) - window.originX
      y: (window.primary?.y ?? 0) - window.originY
      width: Math.min(window.width, window.primary?.width ?? window.width)
      height: Math.min(window.height, window.primary?.height ?? window.height)
      clip: true
      available: Greetd.available && !loadingAccounts
      loadingAccounts: !!window.installer
      show: window.show
      hostname: window.show.hostname === true ? hostFile.text().trim() : ""
      keyboardLayout: window.show.layout !== false || window.show.switchLayout === true
        ? window.modifiers?.layout ?? "" : ""
      capsLock: window.show.capsLock !== false && !!window.modifiers?.capsLock
      network: window.network
      audio: !window.output ? "" : window.output.muted ? qsTr("Muted") : qsTr("Volume %1%").arg(window.volume)
      onVolume: steps => {
        const output = window.output
        if (!output) return
        if (!steps) output.muted = !output.muted
        else output.volume = Math.max(0, Math.min(1, output.volume + steps * 0.05))
      }
      quotes: sayings.text().split("\n").filter(Boolean)
      battery: !window.device?.ready || !window.device.isPresent ? ""
        : Math.round(window.device.percentage * 100) + "%  ·  "
          + (window.device.state === UPowerDeviceState.Charging ? qsTr("Charging")
            : window.device.state === UPowerDeviceState.FullyCharged ? qsTr("Fully charged")
            : UPower.onBattery ? qsTr("On battery") : qsTr("Plugged in"))
      wallpaper: window.landscape ?? ({
        sharp: "file://" + Quickshell.shellPath(window.fallback + ".jpg"),
        blur: "file://" + Quickshell.shellPath(window.fallback + "-blur.jpg"),
        options: { hideInstructions: false }
      })
      onIdentify: user => Greetd.createSession(user)
      onAnswer: response => Greetd.respond(response)
      onCancel: Greetd.cancelSession()
      onPower: action => {
        powerRequest.action = action
        powerRequest.running = true
      }
      onBrightness: steps => backlight.adjust(steps)
      onFaded: window.exitAfterFrame = true
    }

    // Exit even if an output disappears while the fade is playing.
    Timer { running: login.launching; interval: 600; onTriggered: Qt.quit() }
    Connections {
      target: Greetd
      function onAuthMessage(message, error, responseRequired, echoResponse) {
        login.prompt(message, responseRequired, echoResponse)
      }
      function onAuthFailure(message) {
        login.failed(qsTr("Login failed. Try again."))
      }
      function onError(message) {
        login.failed(qsTr("Login service error"), false)
      }
      function onStateChanged() {
        if (Greetd.state === GreetdState.Inactive && login.cancelling)
          login.cancelled()
      }
      function onReadyToLaunch() {
        if (login.launchRequested) return
        if (!login.cancelling && login.inSession) {
          login.launchRequested = true
          const target = Sessions.launch(login.session)
          if (target) {
            window.requestedDesktop = Sessions.desktop(login.session)
            Greetd.launch(target.command, target.environment, false)
          }
          else Greetd.cancelSession()
        } else
          Greetd.cancelSession()
      }
      function onLaunched() {
        if (login.users.includes(login.account))
          lastAccount.setText(login.account)
        if (window.requestedDesktop && window.requestedDesktop !== login.lastDesktop)
          history.setText(window.requestedDesktop)
        login.launching = true
      }
    }
  }
}
