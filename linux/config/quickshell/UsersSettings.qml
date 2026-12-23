pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell

DesktopPage {
  id: page
  helper: "users"
  standaloneRust: true
  timeoutSeconds: 70
  readonly property var users: snapshot?.users ?? []
  property string selected: ""
  property string confirmation: ""
  property string creating: ""
  readonly property var account: users.find(u => u.name === selected) ?? null

  onSnapshotChanged: {
    confirmation = ""
    const list = snapshot.users
    selected = list.find(u => u.name === (creating || selected))?.name
      ?? list.find(u => u.current)?.name ?? list[0]?.name ?? ""
    if (creating) username.clear()
    creating = ""
  }
  onErrorChanged: if (error) creating = ""

  SettingsSection {
    controller: page.controller
    Layout.fillWidth: true
    title: "Local accounts"
    iconName: "user"
    visible: !!page.snapshot
    PageText {
      controller: page.controller
      visible: !page.users.length
      text: "No local login accounts found."
    }
    SettingsChoice {
      controller: page.controller
      Layout.fillWidth: true
      visible: page.users.length > 0
      Accessible.name: "Local account"
      model: page.users.map(u => u.name + (u.current ? " (you)" : ""))
      currentIndex: page.users.indexOf(page.account)
      onActivated: index => {
        page.confirmation = ""
        page.selected = page.users[index].name
      }
    }
    PageText {
      controller: page.controller
      visible: !!page.account
      text: page.account ? [page.account.fullName, page.account.home, "UID " + page.account.uid,
        page.account.wheel ? "Member of wheel" : ""].filter(Boolean).join(" · ") : ""
    }
    PageText {
      controller: page.controller
      visible: !!page.account && (!page.account.supported || !page.snapshot?.password
        || (!page.account.current && !page.snapshot?.sudo))
      text: "Password changes are unavailable for this account."
    }
    SettingsButton {
      controller: page.controller
      visible: !!page.account?.supported && !!page.snapshot?.password
        && (page.account.current || !!page.snapshot?.sudo)
      text: page.account?.current ? "Change password…" : "Set password…"
      onClicked: Quickshell.execDetached(["/usr/bin/kitty", "--hold",
        ...(page.account.current ? ["/usr/bin/passwd"] : ["/usr/bin/sudo", "/usr/bin/passwd", page.account.name])])
    }
    SettingsButton {
      controller: page.controller
      visible: !!page.snapshot?.manage && !!page.account?.supported && !page.account.current
        && page.account.wheel !== null && !page.account.primary && !page.confirmation
      text: page.account?.wheel ? "Remove from wheel…" : "Add to wheel…"
      onClicked: page.confirmation = page.account.wheel ? "revoke" : "grant"
    }
    SettingsButton {
      controller: page.controller
      visible: !!page.snapshot?.manage && !!page.account?.supported && !page.account.current && !page.confirmation
      text: "Remove account…"
      onClicked: page.confirmation = "remove"
    }
    PageText {
      controller: page.controller
      visible: !!page.confirmation
      text: page.confirmation === "remove"
        ? "Remove " + page.selected + "? Their files will remain and could become accessible if the UID is reused."
        : (page.confirmation === "grant" ? "Add " + page.selected + " to wheel?" : "Remove " + page.selected + " from wheel?")
          + " Wheel membership can grant administrator access."
    }
    SettingsButton {
      controller: page.controller
      visible: !!page.confirmation
      text: "Cancel"
      onClicked: page.confirmation = ""
    }
    SettingsButton {
      controller: page.controller
      visible: !!page.confirmation
      text: page.confirmation === "remove" ? "Confirm removal" : "Confirm group change"
      onClicked: page.run(page.confirmation, { name: page.selected, uid: page.account.uid })
    }
    PageText {
      controller: page.controller
      visible: !page.snapshot?.manage
      text: "Install pkexec to manage local accounts."
    }
  }
  SettingsSection {
    controller: page.controller
    Layout.fillWidth: true
    visible: !!page.snapshot?.manage
    title: "Add user"
    iconName: "user"
    SettingsTextField {
      id: username
      controller: page.controller
      Layout.fillWidth: true
      placeholderText: "Username"
      Accessible.name: placeholderText
      maximumLength: 32
      invalid: !!text && !acceptableInput
      validator: RegularExpressionValidator { regularExpression: /[a-z_][a-z0-9_-]{0,31}/ }
    }
    PageText {
      controller: page.controller
      text: "Start with a lowercase letter or underscore. Digits and hyphens are also allowed after the first character. Set a password after creating the account."
    }
    SettingsButton {
      controller: page.controller
      text: "Create account"
      enabled: username.acceptableInput && !page.confirmation
      onClicked: {
        page.creating = username.text
        page.run("create", { name: username.text })
      }
    }
  }
}
