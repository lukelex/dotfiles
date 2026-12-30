import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Greetd
import Quickshell.Services.UPower
import "greeter"

ShellRoot {
  Window {
    id: window
    visible: true
    visibility: Window.FullScreen
    color: "#25384c"
    readonly property string helper: Quickshell.shellPath("qs-greeter")
    readonly property string mode: Quickshell.env("GREETER_WALLPAPER") || ""
    readonly property var device: UPower.displayDevice
    readonly property int hour: login.now.getHours()
    readonly property string frame: mode === "daylight"
      ? (hour < 5 || hour >= 20 ? "night-" : hour < 8 ? "dawn-" : hour < 17 ? "day-" : "dusk-")
      : ""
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
      running: true
      onSampled: text => login.actions = text.trim().split(" ").filter(Boolean)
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

    Login {
      id: login
      anchors.fill: parent
      available: Greetd.available
      defaultUser: Quickshell.env("GREETER_USER") || ""
      Component.onCompleted: Qt.callLater(() => login.begin(login.defaultUser))
      keyboardLayout: window.modifiers?.layout ?? ""
      capsLock: window.modifiers?.capsLock ?? false
      quotes: sayings.text().split("\n").filter(Boolean)
      battery: !window.device?.ready || !window.device.isPresent ? ""
        : Math.round(window.device.percentage * 100) + "%  ·  "
          + (window.device.state === UPowerDeviceState.Charging ? qsTr("Charging")
            : window.device.state === UPowerDeviceState.FullyCharged ? qsTr("Fully charged")
            : UPower.onBattery ? qsTr("On battery") : qsTr("Plugged in"))
      wallpaper: window.mode === "1" || window.mode === "daylight" ? {
        sharp: "file://" + Quickshell.shellPath(window.frame + "sharp.jpg"),
        blur: "file://" + Quickshell.shellPath(window.frame + "blur.jpg"),
        options: { hideInstructions: false }
      } : { options: { hideInstructions: false } }
      onIdentify: user => Greetd.createSession(user)
      onAnswer: response => Greetd.respond(response)
      onCancel: Greetd.cancelSession()
      onPower: action => {
        powerRequest.action = action
        powerRequest.running = true
      }
      onBrightness: steps => backlight.adjust(steps)
      onFaded: Qt.quit()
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
          const command = ["/usr/bin/startx", "/usr/share/dotfiles/greeter/i3-session"]
          if (login.debugSession) command.push("debug")
          Greetd.launch(command,
                         ["XDG_SESSION_TYPE=x11", "XDG_CURRENT_DESKTOP=i3", "XDG_SESSION_DESKTOP=i3"], false)
        } else
          Greetd.cancelSession()
      }
      function onLaunched() { login.launching = true }
    }
  }
}
