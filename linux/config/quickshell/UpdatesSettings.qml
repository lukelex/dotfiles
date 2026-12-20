pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell

DesktopPage {
  id: page
  helper: "updates"
  timeoutSeconds: 130
  SettingsSection {
    controller: page.controller
    Layout.fillWidth: true
    title: "Repository updates"
    iconName: "refresh-cw"
    PageText {
      controller: page.controller
      text: !page.snapshot ? "Arch Linux packages" : !page.snapshot.canCheck ? "Install pacman-contrib to check for updates."
        : !page.snapshot.updates ? "Not checked yet. Checks exclude AUR packages."
        : page.snapshot.updates.time + " · " + page.snapshot.updates.packages.length + " updates found"
    }
    SettingsToggle {
      controller: page.controller
      Layout.fillWidth: true
      text: "Check daily and notify me"
      visible: page.snapshot?.scheduled != null && (page.snapshot.canCheck || page.snapshot.scheduled)
      checked: !!page.snapshot?.scheduled
      onClicked: page.run("schedule", { enabled: !page.snapshot.scheduled })
    }
    SettingsButton {
      controller: page.controller
      enabled: !!page.snapshot?.canCheck
      text: "Check for updates"
      onClicked: page.run("check")
    }
    SettingsButton {
      controller: page.controller
      visible: !!page.snapshot?.canUpgrade
      text: "Review full upgrade in terminal"
      onClicked: Quickshell.execDetached(["kitty", "--hold", "sudo", "pacman", "-Syu"])
    }
    PageText {
      controller: page.controller
      visible: !!page.snapshot?.updates?.packages.length
      text: page.snapshot?.updates?.packages.join("\n") ?? ""
    }
  }
  SettingsSection {
    controller: page.controller
    Layout.fillWidth: true
    visible: !!page.snapshot?.canAur
    title: "Arch User Repository"
    iconName: "box"
    PageText {
      controller: page.controller
      text: !page.snapshot?.aur ? "Check manually with yay."
        : page.snapshot.aur.time + " · " + page.snapshot.aur.packages.length + " updates found"
    }
    SettingsButton {
      controller: page.controller
      text: "Check AUR"
      onClicked: page.run("aur")
    }
    SettingsButton {
      controller: page.controller
      visible: !!page.snapshot?.terminal
      text: "Review upgrade with yay"
      onClicked: Quickshell.execDetached(["kitty", "--hold", "yay", "-Syu"])
    }
    PageText {
      controller: page.controller
      visible: !!page.snapshot?.aur?.packages.length
      text: page.snapshot?.aur?.packages.join("\n") ?? ""
    }
  }
  SettingsSection {
    controller: page.controller
    Layout.fillWidth: true
    title: "Recent package changes"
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
      text: matches.length + (matches.length > 40 ? " packages · first 40 shown" : " packages") + "\n" + matches.slice(0, 40).join("\n")
    }
  }
}
