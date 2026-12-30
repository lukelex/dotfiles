import QtQuick
import Quickshell
import Quickshell.Services.Greetd
import "greeter"

ShellRoot {
  Window {
    visible: true
    visibility: Window.FullScreen
    color: "#25384c"

    Login {
      id: login
      anchors.fill: parent
      available: Greetd.available
      wallpaper: Quickshell.env("GREETER_WALLPAPER") === "1" ? {
        sharp: "file://" + Quickshell.shellPath("sharp.jpg"),
        blur: "file://" + Quickshell.shellPath("blur.jpg"),
        options: { hideInstructions: false }
      } : { options: { hideInstructions: false } }
      onIdentify: user => Greetd.createSession(user)
      onAnswer: response => Greetd.respond(response)
      onCancel: Greetd.cancelSession()
    }

    Connections {
      target: Greetd
      function onAuthMessage(message, error, responseRequired, echoResponse) {
        login.prompt(message, responseRequired, echoResponse)
      }
      function onAuthFailure(message) {
        login.reset(qsTr("Login failed. Try again."))
      }
      function onError(message) {
        login.reset(qsTr("Login service error"))
      }
      function onStateChanged() {
        if (Greetd.state === GreetdState.Inactive && login.cancelling)
          login.reset("")
      }
      function onReadyToLaunch() {
        if (!login.cancelling && login.inSession) {
          const command = ["/usr/bin/startx", "/usr/share/dotfiles/greeter/i3-session"]
          if (login.debugSession) command.push("debug")
          Greetd.launch(command,
                        ["XDG_SESSION_TYPE=x11", "XDG_CURRENT_DESKTOP=i3", "XDG_SESSION_DESKTOP=i3"])
        } else
          Greetd.cancelSession()
      }
    }
  }
}
