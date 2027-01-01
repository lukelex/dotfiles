pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts

ColumnLayout {
  id: controls
  required property var popup
  required property var closeButtonItem
  readonly property var user: popup.service.current
  property var pending: null
  readonly property var service: popup.service
  readonly property var info: service.sessionInfo ?? ({})
  readonly property bool busy: !!service.sessionBusy
  property var previous: null
  property double now: Date.now()
  function refresh() {
    pending = null
    now = Date.now()
    service.refreshSession()
  }
  Component.onCompleted: if (popup.visible) refresh()
  Connections {
    target: controls.popup
    function onShown() { controls.refresh() }
    function onFocused() { if (controls.pending) cancel.forceActiveFocus() }
    function onEscapeRequested(event) { event.accepted = controls.cancelConfirmation() }
  }
  Connections {
    target: controls.service
    function onSessionCompleted() {
      if (controls.popup.visible) controls.popup.requestClose(true)
    }
  }
  Timer {
    running: controls.popup.visible && !!controls.info.started
    repeat: true
    interval: 60000
    onTriggered: controls.now = Date.now()
  }
  function cancelConfirmation() {
    if (!pending) return false
    pending = null
    if (popup.pinned && previous) previous.forceActiveFocus()
    return true
  }
  function submit(entry) {
    if (!entry || busy) return
    pending = null
    service.runSession(entry)
  }
  Keys.onEscapePressed: event => { event.accepted = cancelConfirmation() }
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
          return "Session: " + (minutes >= 1440 ? Math.floor(minutes / 1440) + "d " : "")
            + (minutes >= 60 ? Math.floor(minutes / 60) % 24 + "h " : "") + minutes % 60 + "m"
        }
        HoverHandler { id: uptimeHover }
        SettingsHint {
          controller: controls.popup.controller
          requested: uptimeHover.hovered
          text: "Signed in " + Qt.formatDateTime(new Date(controls.info.started || 0), "ddd, d MMM yyyy hh:mm:ss")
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
    enabled: !controls.busy
    Keys.onPressed: event => {
      if (controls.width >= 280 || (event.key !== Qt.Key_Up && event.key !== Qt.Key_Down)) return
      const next = nextItemInFocusChain(event.key === Qt.Key_Down)
      if (next) {
        next.forceActiveFocus()
        event.accepted = true
      }
    }
  }

  component SessionCommand: Command {
    required property var entry
    objectName: entry.action
    title: entry.name
    iconName: entry.symbol
    onActivated: {
      if (controls.busy || controls.pending) return
      if (entry.confirm) {
        controls.previous = this
        controls.pending = entry
        if (!controls.popup.pinned) controls.popup.requestOpen(true)
        if (controls.popup.pinned) cancel.forceActiveFocus()
      } else {
        controls.submit(entry)
      }
    }
  }
  component Commands: GridLayout {
    Layout.fillWidth: true
    columns: controls.width < 280 ? 1 : 2
    uniformCellWidths: true
  }
  Commands {
    visible: !controls.pending && !!controls.service.sessionInfo
    columns: controls.info.switchUser && controls.width >= 280 ? 2 : 1
    SessionCommand {
      id: lock
      entry: ({action: "lock", name: "Lock", symbol: "lock"})
      KeyNavigation.right: switchUser.visible ? switchUser : null
      KeyNavigation.down: suspend.visible ? suspend : hibernate.visible ? hibernate : logout
    }
    SessionCommand {
      id: switchUser
      visible: !!controls.info.switchUser
      KeyNavigation.down: hibernate.visible ? hibernate : suspend.visible ? suspend : exitCommands.columns === 1 ? logout : restart
      entry: ({name: "Switch user", action: "switch-user", symbol: "user"})
    }
  }
  Commands {
    visible: !controls.pending && (!!controls.info.suspend || !!controls.info.hibernate)
    columns: controls.info.suspend && controls.info.hibernate && controls.width >= 280 ? 2 : 1
    SessionCommand {
      id: suspend
      visible: !!controls.info.suspend
      entry: ({action: "suspend", name: "Suspend", symbol: "moon"})
      KeyNavigation.right: hibernate.visible ? hibernate : null
      KeyNavigation.up: lock
      KeyNavigation.down: logout
    }
    SessionCommand {
      id: hibernate
      visible: !!controls.info.hibernate
      KeyNavigation.up: switchUser.visible ? switchUser : lock
      KeyNavigation.down: exitCommands.columns === 1 ? logout : restart
      entry: ({name: "Hibernate", action: "hibernate", symbol: "moon-star"})
    }
  }
  Rectangle {
    visible: !controls.pending && !!controls.service.sessionInfo
    Layout.fillWidth: true
    implicitHeight: 1
    color: controls.popup.controller.controlSurfaceBorder
  }
  Commands {
    id: exitCommands
    visible: !controls.pending && !!controls.service.sessionInfo
    columns: controls.width < 340 ? 1 : 3
    SessionCommand {
      id: logout
      entry: ({action: "logout", name: "Log out", symbol: "log-out", confirm: true})
      KeyNavigation.right: exitCommands.columns === 3 ? restart : null
      KeyNavigation.down: exitCommands.columns === 1 ? restart : null
      KeyNavigation.up: suspend.visible ? suspend : hibernate.visible ? hibernate : lock
    }
    SessionCommand {
      id: restart
      entry: ({action: "reboot", name: "Restart", symbol: "refresh-cw", confirm: true})
      KeyNavigation.right: exitCommands.columns === 3 ? shutdown : null
      KeyNavigation.left: exitCommands.columns === 3 ? logout : null
      KeyNavigation.down: exitCommands.columns === 1 ? shutdown : null
      KeyNavigation.up: exitCommands.columns === 1 ? logout : hibernate.visible ? hibernate : suspend.visible ? suspend : lock
    }
    SessionCommand {
      id: shutdown
      entry: ({action: "shutdown", name: "Shut down", symbol: "power", confirm: true})
      KeyNavigation.left: exitCommands.columns === 3 ? restart : null
      KeyNavigation.up: exitCommands.columns === 1 ? restart : restart.KeyNavigation.up
    }
  }
  PageText {
    controller: controls.popup.controller
    visible: !!controls.pending
    font.bold: true
    text: controls.pending?.action === "logout" ? "Log out of this session?"
      : (controls.pending?.name ?? "") + " the computer?"
  }
  PageText {
    controller: controls.popup.controller
    color: controller.controlSecondaryText
    visible: !!controls.pending
    text: "Unsaved work may be lost."
  }
  Commands {
    visible: !!controls.pending
    Command {
      id: cancel
      objectName: "cancel"
      title: "Cancel"
      iconName: "x"
      KeyNavigation.right: confirm
      onActivated: controls.cancelConfirmation()
    }
    Command {
      id: confirm
      warning: true
      title: controls.pending?.name ?? ""
      iconName: controls.pending?.symbol ?? "power"
      onActivated: controls.submit(controls.pending)
    }
  }
  PageText {
    objectName: "feedback"
    controller: controls.popup.controller
    color: !controls.busy && controls.service.sessionError
      ? controller.controlWarningText : controller.controlSecondaryText
    visible: !controls.pending && !!text
    text: controls.busy ? controls.service.sessionBusy + "…"
      : !controls.service.sessionInfo ? "Checking session options…" : controls.service.sessionError
  }
}
