pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell

DesktopPage {
  id: page
  helper: "updates"
  timeoutSeconds: 130
  component PackageList: ColumnLayout {
    id: list
    required property var result
    Layout.fillWidth: true
    visible: !!result?.packages.length
    SettingsButton {
      id: more
      controller: page.controller
      quiet: true
      checkable: true
      visible: (list.result?.packages.length ?? 0) > 4
      text: checked ? "Show fewer packages" : "Show all " + list.result?.packages.length + " packages"
      iconName: checked ? "chevrons-down-up" : "layout-list"
    }
    PageText {
      controller: page.controller
      text: list.result?.packages.slice(0, more.checked ? undefined : 4).join("\n") ?? ""
    }
  }
  component CheckResult: ColumnLayout {
    id: check
    required property var result
    readonly property int count: result?.packages.length ?? 0
    Layout.fillWidth: true
    visible: !!result
    PageText {
      controller: page.controller
      font.bold: true
      text: check.count === 1 ? "1 update available" : check.count ? check.count + " updates available" : "No updates found"
    }
    PageText {
      controller: page.controller
      color: page.controller.controlSecondaryText
      text: "Checked " + (check.result?.time ?? "")
    }
  }
  SettingsSection {
    id: repositories
    controller: page.controller
    Layout.fillWidth: true
    title: "Repository updates"
    iconName: "refresh-cw"
    CheckResult { result: page.snapshot?.updates }
    PageText {
      controller: page.controller
      visible: !!text
      text: !page.snapshot ? "Arch Linux packages" : !page.snapshot.canCheck ? "Install pacman-contrib to check for updates."
        : !page.snapshot.updates ? "Not checked yet. Checks exclude AUR packages."
        : ""
    }
    SettingsToggle {
      controller: page.controller
      Layout.fillWidth: true
      text: "Check daily and notify me"
      visible: page.snapshot?.scheduled != null && (page.snapshot.canCheck || page.snapshot.scheduled)
      checked: !!page.snapshot?.scheduled
      onClicked: page.run("schedule", { enabled: !page.snapshot.scheduled }, repositories)
    }
    SettingsButton {
      controller: page.controller
      enabled: !!page.snapshot?.canCheck
      primary: true
      text: page.busy && page.operation === "check" ? "Checking…" : "Check for updates"
      onClicked: page.run("check", {}, repositories)
    }
    SettingsButton {
      controller: page.controller
      visible: !!page.snapshot?.canUpgrade
      text: "Review full upgrade in terminal"
      onClicked: Quickshell.execDetached(["kitty", "--hold", "sudo", "pacman", "-Syu"])
    }
    PackageList { result: page.snapshot?.updates }
  }
  SettingsSection {
    id: aurCard
    controller: page.controller
    Layout.fillWidth: true
    visible: !!page.snapshot?.canAur
    title: "Arch User Repository"
    iconName: "box"
    CheckResult { result: page.snapshot?.aur }
    SettingsButton {
      controller: page.controller
      text: page.busy && page.operation === "aur" ? "Checking…" : "Check AUR"
      onClicked: page.run("aur", {}, aurCard)
    }
    SettingsButton {
      controller: page.controller
      visible: !!page.snapshot?.terminal
      text: "Review upgrade with yay"
      onClicked: Quickshell.execDetached(["kitty", "--hold", "yay", "-Syu"])
    }
    PackageList { result: page.snapshot?.aur }
  }
  SettingsSection {
    controller: page.controller
    Layout.fillWidth: true
    title: "Recent package changes"
    summary: page.snapshot?.history?.length ? String(page.snapshot.history.length) + " recent" : ""
    iconName: "clock"
    collapsible: true
    expanded: false
    onToggled: expanded = !expanded
    PageText {
      controller: page.controller
      text: page.snapshot?.history?.join("\n") || "No recent pacman transactions available."
    }
  }
  SettingsSection {
    controller: page.controller
    Layout.fillWidth: true
    title: "Installed packages"
    searchKey: "packages"
    iconName: "boxes"
    SettingsTextField {
      id: filter
      controller: page.controller
      Layout.fillWidth: true
      placeholderText: "Filter by package or version"
      Accessible.name: placeholderText
    }
    PageText {
      controller: page.controller
      readonly property var matches: (page.snapshot?.installed ?? []).filter(pkg => pkg.toLowerCase().includes(filter.text.trim().toLowerCase()))
      visible: !!page.snapshot
      text: matches.length + (matches.length > 40 ? " packages · first 40 shown" : matches.length === 1 ? " package" : " packages") + "\n" + matches.slice(0, 40).join("\n")
    }
  }
}
