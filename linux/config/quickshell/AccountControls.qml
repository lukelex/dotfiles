pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import "plugins"

ColumnLayout {
  id: controls
  required property var popup
  required property var closeButtonItem
  readonly property var user: popup.service.current
  property var pending: null
  property var info: ({})
  property double now: Date.now()
  function refresh() {
    pending = null
    now = Date.now()
    probe.running = true
  }
  Component.onCompleted: if (popup.visible) refresh()
  Connections {
    target: controls.popup
    function onShown() { controls.refresh() }
  }
  Process {
    id: probe
    command: ["timeout", "5", Quickshell.shellPath("backend/target/release/qs-backend"), "session-info"]
    stdout: StdioCollector {
      onStreamFinished: controls.info = text.trim() ? JSON.parse(text) : ({})
    }
  }
  Timer {
    running: controls.popup.visible && !!controls.info.started
    repeat: true
    interval: 60000
    onTriggered: controls.now = Date.now()
  }
  SessionActions {
    id: session
    onRunRequested: action => {
      controls.popup.requestClose(true)
      Quickshell.execDetached(["u_exit", action])
    }
  }
  spacing: 12
  RowLayout {
    Layout.fillWidth: true
    spacing: 12
    AccountAvatar {
      controller: controls.popup.controller
      user: controls.user
      implicitWidth: 56
    }
    ColumnLayout {
      Layout.fillWidth: true
      PageText {
        controller: controls.popup.controller
        text: controls.user?.fullName || controls.user?.name || ""
        font.bold: true
      }
      PageText {
        controller: controls.popup.controller
        color: controller.controlSecondaryText
        text: "@" + (controls.user?.name ?? "") + (controls.user?.wheel == null ? ""
          : controls.user.wheel ? " · Administrator" : " · Standard")
      }
      PageText {
        controller: controls.popup.controller
        color: controller.controlSecondaryText
        visible: !!controls.info.started && controls.now >= controls.info.started
        text: {
          const minutes = Math.floor((controls.now - controls.info.started) / 60000)
          return "Session: " + (minutes >= 60 ? Math.floor(minutes / 60) + "h " : "") + minutes % 60 + "m"
        }
      }
    }
  }

  component Command: QuickAction {
    Layout.fillWidth: true
    Layout.preferredHeight: 36
    controller: controls.popup.controller
    checkableAction: false
    active: false
  }

  component SessionCommand: Command {
    required property var entry
    title: entry.name
    iconName: entry.symbol
    enabled: !controls.pending
    onActivated: {
      if (entry.confirm) {
        controls.pending = entry
        if (controls.popup.pinned) cancel.forceActiveFocus()
      } else {
        session.activate(entry)
      }
    }
  }
  component Commands: GridLayout {
    Layout.fillWidth: true
    columns: controls.width < 280 ? 1 : 2
    uniformCellWidths: true
  }
  Commands {
    SessionCommand { entry: session.actions.find(a => a.action === "lock") }
    SessionCommand {
      visible: !!controls.info.switchUser
      entry: ({name: "Switch user", action: "switch-user", symbol: "user"})
    }
  }
  Commands {
    SessionCommand { entry: session.actions.find(a => a.action === "suspend") }
    SessionCommand {
      visible: !!controls.info.hibernate
      entry: ({name: "Hibernate", action: "hibernate", symbol: "moon-star"})
    }
  }
  Rectangle {
    Layout.fillWidth: true
    implicitHeight: 1
    color: controls.popup.controller.controlSurfaceBorder
  }
  Commands {
    columns: controls.width < 340 ? 1 : 3
    SessionCommand { entry: session.actions.find(a => a.action === "logout") }
    SessionCommand { entry: Object.assign({}, session.actions.find(a => a.action === "reboot"), {name: "Restart"}) }
    SessionCommand { entry: session.actions.find(a => a.action === "shutdown") }
  }
  Commands {
    visible: !!controls.pending
    Command {
      id: cancel
      title: "Cancel"
      iconName: "x"
      onActivated: controls.pending = null
    }
    Command {
      title: "Confirm " + (controls.pending?.name ?? "").toLowerCase()
      iconName: controls.pending?.symbol ?? "power"
      onActivated: if (controls.pending) session.activate(controls.pending)
    }
  }
}
