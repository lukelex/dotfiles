pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls.Basic as Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import "DesignTokens.js" as Design

DesktopPage {
  id: page
  helper: "users"
  standaloneRust: true
  showStatusRow: false
  timeoutSeconds: action === "profile" ? 140 : 70
  property string editing: ""
  property bool refreshing: false
  property Connections updates: Connections {
    target: page.controller.accounts ?? null
    function onUsersChanged() {
      if (page.busy || !page.snapshot) return
      page.refreshing = true
      page.snapshot = Object.assign({}, page.snapshot, { users: page.controller.accounts.users })
      page.refreshing = false
    }
  }
  readonly property var users: snapshot?.users ?? []
  readonly property var current: users.find(u => u.current)
  property ListModel others: ListModel {}
  property string expandedKey: ""
  property string confirmation: ""
  property bool adding: false
  property string action: "read"
  onErrorChanged: if (error && action === "profile") controller.accounts?.refresh()
  signal focusCreated(string key)

  function identity(user) { return user.uid + ":" + user.name }

  function resetEditor(key = "") {
    editing = ""
    confirmation = ""
    adding = false
    expandedKey = key
    error = ""
    notice = ""
  }

  function submit(operation, args = {}) {
    if (busy) return
    action = operation
    run(operation, args)
  }

  onSnapshotChanged: {
    const completed = refreshing ? "read" : action
    if (completed !== "read") controller.accounts?.refresh()
    if (completed === "profile" || !snapshot.users.some(u => identity(u) === editing)) editing = ""
    // Keep surviving rows (and their focus and details) across refreshes.
    const keys = snapshot.users.filter(u => !u.current).map(identity)
    for (let i = others.count - 1; i >= 0; --i) {
      if (!keys.includes(others.get(i).accountKey)) others.remove(i)
    }
    const existing = new Set(Array.from({ length: others.count }, (_, i) => others.get(i).accountKey))
    for (const key of keys) {
      if (!existing.has(key)) others.append({ accountKey: key })
    }
    if (!refreshing) confirmation = ""
    if (!keys.includes(expandedKey)) expandedKey = ""
    if (completed === "create") {
      const created = snapshot.users.find(u => u.name === username.text)
      adding = false
      expandedKey = created ? identity(created) : ""
      username.clear()
      if (created) Qt.callLater(page.focusCreated, identity(created))
    } else if (completed === "remove") {
      addButton.forceActiveFocus()
    }
  }

  Keys.onEscapePressed: event => {
    if (page.busy) event.accepted = false
    else if (page.editing) page.editing = ""
    else if (page.confirmation) {
      page.resetEditor(page.expandedKey)
      page.focusHeader(page.expandedKey)
    }
    else if (page.adding) page.cancelAdd()
    else if (page.expandedKey) {
      page.focusHeader(page.expandedKey)
      page.resetEditor()
    }
    else event.accepted = false
  }

  signal focusHeader(string key)

  function cancelAdd() {
    resetEditor()
    username.clear()
    addButton.forceActiveFocus()
  }

  component Divider: Rectangle {
    Layout.fillWidth: true
    implicitHeight: 1
    color: page.controller.controlSurfaceBorder
  }

  component Account: ColumnLayout {
    id: row
    required property var user
    readonly property bool own: !!user?.current
    readonly property bool open: own || (!!user && page.expandedKey === page.identity(user))
    readonly property bool editable: !own && !!user?.supported && !!page.snapshot?.manage
    readonly property string login: user?.name ?? ""
    readonly property string displayName: user?.fullName || login
    readonly property string pending: open && !own ? page.confirmation : ""
    Layout.fillWidth: true
    spacing: Design.spacing.row

    function focusPassword() {
      if (open) (password.visible ? password : header).forceActiveFocus(Qt.TabFocusReason)
    }

    Connections {
      target: page
      function onFocusHeader(key: string) {
        if (row.user && page.identity(row.user) === key) header.forceActiveFocus(Qt.TabFocusReason)
      }
      function onFocusCreated(key: string) {
        if (row.user && page.identity(row.user) === key) row.focusPassword()
      }
    }

    function confirm(operation) {
      page.resetEditor(page.expandedKey)
      page.confirmation = operation
      cancel.forceActiveFocus(Qt.TabFocusReason)
    }

    Controls.Button {
      id: header
      objectName: "account:" + row.login
      Layout.fillWidth: true
      enabled: !row.own
      padding: Design.spacing.small
      Accessible.name: title.text + ". " + subtitle.text
      Accessible.role: row.own ? Accessible.StaticText : Accessible.Button
      Accessible.checkable: !row.own
      Accessible.checked: row.open
      onClicked: page.resetEditor(row.open ? "" : page.identity(row.user))
      background: Rectangle {
        radius: Design.radius.control
        color: header.hovered && header.enabled ? page.controller.controlHover : "transparent"
        border.width: header.visualFocus ? Design.stroke.focus : 0
        border.color: page.controller.controlActiveIcon
      }
      contentItem: RowLayout {
        spacing: Design.spacing.related
        AccountAvatar {
          controller: page.controller
          user: row.user
          implicitWidth: Design.settings.control
        }
        ColumnLayout {
          Layout.fillWidth: true
          spacing: Design.spacing.tight
          PageText {
            id: title
            controller: page.controller
            text: row.displayName
            font.bold: true
          }
          PageText {
            id: subtitle
            controller: page.controller
            color: page.controller.controlSecondaryText
            text: [row.user?.fullName ? row.login : "", row.user?.wheel ? "Wheel member" : "Local account"]
              .filter(Boolean).join(" · ")
          }
        }
        LucideIcon {
          visible: !row.own
          Layout.preferredWidth: Design.icon.header
          Layout.preferredHeight: Design.icon.header
          source: page.controller.icon("chevron-right")
          rotation: row.open ? 90 : 0
          color: page.controller.controlSecondaryText
        }
      }
    }
    PageText {
      visible: row.open && !row.own && !!text
      controller: page.controller
      color: page.error ? page.controller.controlWarningText : page.controller.controlSecondaryText
      text: page.action === "read" || page.action === "remove" && !page.error || editor.active ? "" : page.error || page.notice
    }
    SettingsButton {
      visible: row.open && !row.pending && !!row.user?.supported && !editor.active
      controller: page.controller
      text: "Edit profile…"
      onClicked: {
        page.resetEditor(page.expandedKey)
        page.editing = page.identity(row.user)
      }
    }
    Loader {
      id: editor
      Layout.fillWidth: true
      active: row.open && !!row.user && page.editing === page.identity(row.user)
      visible: active
      sourceComponent: ProfileEditor {
        controller: page.controller
        user: row.user
        error: page.error
        busy: page.busy
        onCancel: page.resetEditor(page.expandedKey)
        onSave: args => page.submit("profile", args)
      }
    }
    GridLayout {
      Layout.fillWidth: true
      visible: row.open && !row.pending
      columns: width >= password.implicitWidth + 180 ? 2 : 1
      PageText {
        controller: page.controller
        text: password.visible ? "Password entry opens in a terminal." : "Password changes are unavailable for this account."
        color: page.controller.controlSecondaryText
      }
      SettingsButton {
        id: password
        controller: page.controller
        visible: !!row.user?.supported && !!page.snapshot?.password && (row.own || !!page.snapshot?.sudo)
        text: row.own ? "Change password…" : "Set password…"
        description: text + " for " + row.login
        onClicked: Quickshell.execDetached(["/usr/bin/kitty", "--hold", "--title", "Password for " + row.login,
          ...(row.own ? ["/usr/bin/passwd"] : ["/usr/bin/sudo", "/usr/bin/passwd", row.login])])
      }
    }
    SettingsButton {
      visible: row.open && row.editable && row.user?.wheel != null && !row.user.primary && !row.pending
      controller: page.controller
      text: row.user?.wheel ? "Remove from wheel…" : "Add to wheel…"
      onClicked: row.confirm(row.user.wheel ? "revoke" : "grant")
    }
    SettingsButton {
      id: details
      visible: row.open && !row.pending
      controller: page.controller
      quiet: true
      checkable: true
      text: checked ? "Hide account details" : "Show account details"
      description: text + " for " + row.login
    }
    PageText {
      controller: page.controller
      visible: details.visible && details.checked
      text: row.user ? "Username: " + row.login + "\nHome directory: " + row.user.home
        + "\nUser ID: " + row.user.uid + "\nWheel membership: "
        + (row.user.wheel == null ? "Unavailable" : row.user.wheel ? "Yes" : "No") : ""
    }
    Divider { visible: row.open && row.editable }
    SettingsButton {
      visible: row.open && row.editable && !row.pending
      controller: page.controller
      text: "Remove account…"
      iconName: "trash"
      destructive: true
      quiet: true
      onClicked: row.confirm("remove")
    }
    PageText {
      visible: !!row.pending
      controller: page.controller
      text: row.pending === "remove"
        ? "Remove " + row.login + "’s account? They’ll lose sign-in access. Files in " + row.user.home
          + " will be kept. A future account with user ID " + row.user.uid + " could gain access to those files."
        : (row.pending === "grant" ? "Add " + row.login + " to wheel?" : "Remove " + row.login + " from wheel?")
          + " Wheel membership can grant administrator access."
    }
    GridLayout {
      visible: !!row.pending
      Layout.fillWidth: true
      columns: width >= cancel.implicitWidth + apply.implicitWidth + columnSpacing ? 2 : 1
      SettingsButton {
        id: cancel
        controller: page.controller
        text: "Cancel"
        onClicked: {
          page.resetEditor(page.expandedKey)
          header.forceActiveFocus()
        }
      }
      SettingsButton {
        id: apply
        controller: page.controller
        destructive: row.pending === "remove"
        text: page.busy ? "Working…" : destructive ? "Remove account"
          : row.pending === "grant" ? "Add to wheel" : "Remove from wheel"
        onClicked: page.submit(row.pending, { name: row.login, uid: row.user.uid })
      }
    }
  }

  SettingsSection {
    controller: page.controller
    Layout.fillWidth: true
    title: "Your account"
    iconName: "user"
    visible: !!page.current
    Account { user: page.current }
  }
  FingerprintSettings {
    id: fingerprints
    property string fingerprintPayload
    property Process request: Process {
      stdinEnabled: true
      onStarted: write(fingerprints.fingerprintPayload + "\n")
      stderr: StdioCollector { id: fingerprintErrors }
      stdout: SplitParser { onRead: line => fingerprints.receive(line) }
      onExited: (code, status) => fingerprints.finish(code || status, fingerprintErrors.text)
    }
    onStart: (operation, payload) => {
      fingerprintPayload = payload
      request.command = ["timeout", "-k", "2", operation === "read" ? "15" : "160",
        Quickshell.shellPath("backend/target/release/qs-desktop"), "fingerprints", operation]
      request.running = true
    }
    onStop: if (request.running) request.signal(15)
    controller: page.controller
    visible: !!page.current
  }
  SettingsSection {
    controller: page.controller
    Layout.fillWidth: true
    title: page.current ? "Other users" : "Local accounts"
    iconName: "user"
    RowLayout {
      Layout.fillWidth: true
      SettingsButton {
        id: addButton
        controller: page.controller
        visible: !!page.snapshot?.manage && !page.adding
        text: "Add user…"
        primary: true
        onClicked: {
          page.resetEditor()
          page.adding = true
          username.forceActiveFocus()
        }
      }
      Item { Layout.fillWidth: true }
      SettingsButton {
        controller: page.controller
        quiet: true
        description: "Refresh local accounts"
        iconName: "refresh-cw"
        onClicked: page.submit("read")
      }
    }
    PageText {
      controller: page.controller
      visible: !!text
      color: page.error ? page.controller.controlWarningText : page.controller.controlSecondaryText
      text: page.action === "read" ? (page.busy ? "Loading accounts…" : page.error)
        : page.action === "remove" ? page.notice : ""
    }
    PageText {
      controller: page.controller
      visible: !!page.snapshot && !page.snapshot.manage
      text: "Account management is unavailable. Install pkexec to enable it."
    }
    ColumnLayout {
      Layout.fillWidth: true
      visible: page.adding
      spacing: Design.spacing.row
      PageText { controller: page.controller; text: "Username" }
      SettingsTextField {
        id: username
        objectName: "newUsername"
        controller: page.controller
        Layout.fillWidth: true
        Accessible.name: "New username"
        maximumLength: 32
        readonly property bool duplicate: page.users.some(u => u.name === text)
        readonly property bool valid: /^[a-z_][a-z0-9_-]{0,31}$/.test(text) && !duplicate
        invalid: !!text && !valid
        onTextChanged: if (page.action === "create") page.error = ""
        onAccepted: if (create.enabled) create.click()
      }
      PageText {
        controller: page.controller
        color: username.invalid || page.error ? page.controller.controlWarningText : page.controller.controlSecondaryText
        text: username.duplicate ? "That username is already taken."
          : username.invalid ? "Start with a lowercase letter or underscore. Use only lowercase letters, digits, underscores and hyphens."
          : (page.action === "create" && page.error) || "Set a password after creation to enable password login."
      }
      GridLayout {
        Layout.fillWidth: true
        columns: width >= cancelAdd.implicitWidth + create.implicitWidth + columnSpacing ? 2 : 1
        SettingsButton {
          id: cancelAdd
          controller: page.controller
          text: "Cancel"
          onClicked: page.cancelAdd()
        }
        SettingsButton {
          id: create
          controller: page.controller
          text: page.busy && page.action === "create" ? "Creating…" : "Create account"
          primary: true
          enabled: username.valid
          onClicked: page.submit("create", { name: username.text })
        }
      }
    }
    PageText {
      controller: page.controller
      visible: !!page.snapshot && !page.adding && !page.others.count
      text: page.current ? "No other local accounts." : "No local login accounts found."
      color: page.controller.controlSecondaryText
    }
    Repeater {
      model: page.others
      delegate: ColumnLayout {
        id: entry
        required property string accountKey
        Layout.fillWidth: true
        spacing: Design.spacing.row
        Divider {}
        Account {
          user: page.users.find(u => page.identity(u) === entry.accountKey)
        }
      }
    }
  }
}
