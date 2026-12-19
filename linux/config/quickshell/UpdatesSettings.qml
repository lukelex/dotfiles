pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell

DesktopPage {
  id: page
  helper: "updates"
  timeoutSeconds: 110
  SettingsSection {
    controller: page.controller
    Layout.fillWidth: true
    title: "Repository updates"
    iconName: "refresh-cw"
    PageText {
      controller: page.controller
      text: !page.snapshot ? "Arch Linux packages" : !page.snapshot.canCheck ? "Install pacman-contrib to check for updates."
        : !page.snapshot.updates ? "Not checked yet. Checks exclude AUR packages."
        : page.snapshot.updates.length ? page.snapshot.updates.length + " updates available" : "No repository updates available."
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
      visible: !!page.snapshot?.updates?.length
      text: page.snapshot?.updates?.join("\n") ?? ""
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
