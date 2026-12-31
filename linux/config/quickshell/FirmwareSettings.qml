pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import "DesignTokens.js" as Design

ColumnLayout {
  id: page
  required property var settingsWindow
  readonly property var controller: settingsWindow.controller
  readonly property var service: controller.firmware
  readonly property var firmware: service?.state
  readonly property var snapshot: service?.snapshot
  ListModel { id: devices }
  onFirmwareChanged: syncDevices()
  Component.onCompleted: syncDevices()
  function syncDevices() {
    const ids = new Set((firmware?.updates ?? []).map(item => item.id))
    for (let i = devices.count - 1; i >= 0; --i) {
      if (!ids.delete(devices.get(i).identity)) devices.remove(i)
    }
    for (const identity of ids) devices.append({ identity })
  }
  spacing: Design.spacing.card
  function timestamp(seconds) {
    return new Date(seconds * 1000).toLocaleString(Qt.locale(), Locale.ShortFormat)
  }
  function notes(release) {
    return (release.description || release.summary || "No release notes provided.")
      .replace(/<li>/gi, "• ").replace(/<\/(?:li|p)>|<br\s*\/?>/gi, "\n")
      .replace(/<[^>]*>/g, "").replace(/&lt;/g, "<").replace(/&gt;/g, ">")
      .replace(/&quot;/g, "\"").replace(/&apos;/g, "'").replace(/&amp;/g, "&").trim()
  }
  SettingsSection {
    controller: page.controller
    Layout.fillWidth: true
    title: "Firmware updates"
    iconName: "refresh-cw"
    GridLayout {
      Layout.fillWidth: true
      columns: width < 320 ? 1 : 2
      PageText {
        controller: page.controller
        text: page.firmware?.checked ? "Checked " + page.timestamp(page.firmware.checked)
          : page.firmware ? "Never checked" : page.service?.error ? "" : "Loading firmware information…"
      }
      SettingsButton {
        controller: page.controller
        enabled: !!page.snapshot?.supported && !page.service.busy
        text: page.service?.operation === "check" ? "Checking…" : "Check Now"
        onClicked: page.service.run("check")
      }
    }
    PageText {
      controller: page.controller
      visible: !!text
      color: page.controller.controlWarningText
      text: (!page.service?.target && page.service?.error) || (page.snapshot && !page.snapshot.supported ? "Install fwupd to check for firmware updates."
        : page.firmware?.error ? "Last check failed: " + page.firmware.error : "")
    }
    PageText {
      controller: page.controller
      visible: !!page.firmware?.checked
      text: page.service?.count ? (page.service.count === 1 ? "1 device has an update."
        : page.service.count + " devices have updates.") : "No pending firmware updates."
    }
  }
  component UpdateHeading: PageText {
    controller: page.controller
    Layout.topMargin: Design.spacing.small
    font.pixelSize: Design.typography.body
    font.capitalization: Font.AllUppercase
    font.letterSpacing: 1
    font.bold: true
    color: page.controller.controlActiveIcon
    Accessible.role: Accessible.Heading
    Accessible.name: text
  }
  Repeater {
    model: devices
    delegate: SettingsSection {
      id: card
      required property string identity
      readonly property var release: page.firmware?.updates.find(item => item.id === identity) ?? ({})
      readonly property var flags: release.flags ?? []
      readonly property bool installing: page.service?.operation === "install" && page.service.target === identity
      property string confirming: ""
      onReleaseChanged: if (confirming !== release.version) confirming = ""
      controller: page.controller
      Layout.fillWidth: true
      title: release.name ?? ""
      titleSize: Design.typography.heading
      iconName: "microchip"
      ColumnLayout {
        Layout.fillWidth: true
        spacing: Design.spacing.small
        PageText {
          controller: page.controller
          visible: !!text
          text: card.release.summary || card.release.vendor || ""
        }
        PageText {
          controller: page.controller
          text: (card.release.current || "Unknown") + " → " + card.release.version
          Accessible.name: "Installed: " + (card.release.current || "Unknown") + ". Available: " + card.release.version
        }
        PageText {
          controller: page.controller
          color: page.controller.controlSecondaryText
          visible: !!text
          text: [card.release.urgency ? "Priority: " + card.release.urgency : "",
            card.release.size ? "Download: " + (card.release.size / 1048576).toFixed(2) + " MiB" : ""].filter(Boolean).join(" · ")
        }
      }
      ColumnLayout {
        Layout.fillWidth: true
        spacing: Design.spacing.small
        SettingsButton {
          id: notesToggle
          controller: page.controller
          checkable: true
          quiet: true
          visible: !!card.release.description
          text: checked ? "Hide release notes" : "Release notes"
          iconName: checked ? "chevrons-down-up" : "layout-list"
          description: text + " for " + card.release.name
        }
        PageText {
          controller: page.controller
          visible: notesToggle.checked || !card.release.description
          lineHeight: 1.25
          text: card.release.description ? page.notes(card.release) : "The vendor hasn’t provided release notes."
        }
      }
      ColumnLayout {
        Layout.fillWidth: true
        spacing: Design.spacing.small
        UpdateHeading { text: "Before you install" }
        Repeater {
          model: [
            (card.flags.includes("require-ac") || card.release.problems?.includes("require-ac-power"))
              && ["battery-charging", "Plug in the charger and keep it connected."],
            card.flags.includes("needs-reboot") && ["refresh-cw", "Save your work. Restart the computer to finish the update."],
            card.flags.includes("needs-shutdown") && ["power", "Shut down the computer after installation."],
            card.flags.includes("needs-replug") && ["unplug", "Reconnect the device when prompted."],
            !card.flags.includes("usable-during-update") && ["clock", "The device may be unavailable during installation."],
            ...(card.release.problems ?? []).filter(p => p !== "require-ac-power").map(p => ["info", p.replace(/-/g, " ")]),
            ["info", "Do not interrupt the update."]
          ].filter(Boolean)
          delegate: RowLayout {
            id: requirement
            required property var modelData
            Layout.fillWidth: true
            spacing: Design.spacing.small
            LucideIcon {
              Layout.alignment: Qt.AlignTop
              Layout.preferredWidth: Design.icon.header
              Layout.preferredHeight: Design.icon.header
              source: page.controller.icon(requirement.modelData[0])
              color: page.controller.controlSecondaryText
            }
            PageText {
              controller: page.controller
              text: requirement.modelData[1]
            }
          }
        }
      }
      PageText {
        controller: page.controller
        color: page.controller.controlSecondaryText
        text: page.snapshot.installer ? (card.confirming
          ? "Install version " + card.confirming + " on " + card.title + "? Follow the terminal prompts, then close the terminal to refresh this list."
          : "Installation opens in a terminal.")
          : "Installation requires kitty and fwupd."
      }
      PageText {
        controller: page.controller
        visible: !!text
        text: page.service.target === card.identity ? page.service.error : ""
        color: page.controller.controlWarningText
      }
      SettingsButton {
        controller: page.controller
        enabled: page.snapshot.installer && !page.service.busy
        text: card.installing ? "Installer open…" : card.confirming ? "Confirm installation" : "Install update"
        Accessible.name: text + " for " + card.title
        onClicked: {
          if (!card.confirming) {
            card.confirming = card.release.version
            return
          }
          page.service.run("install", { id: card.identity, version: card.confirming })
          card.confirming = ""
        }
      }
      SettingsButton {
        controller: page.controller
        visible: !!card.confirming
        text: "Cancel"
        onClicked: card.confirming = ""
      }
    }
  }
  SettingsSection {
    controller: page.controller
    Layout.fillWidth: true
    visible: !!page.snapshot?.supported
    enabled: !page.service?.busy
    title: "Checks and reminders"
    iconName: "bell"
    SettingsToggle {
      controller: page.controller
      Layout.fillWidth: true
      text: "Check weekly"
      checked: !page.firmware?.manual
      onClicked: page.service.run("weekly", { enabled: checked })
    }
    SettingsToggle {
      controller: page.controller
      Layout.fillWidth: true
      text: "Remind me daily about pending updates"
      checked: !page.firmware?.muted
      onClicked: page.service.run("daily", { enabled: checked })
    }
    PageText {
      controller: page.controller
      visible: !!page.snapshot?.paused
      text: visible ? "Snoozed until " + page.timestamp(page.firmware.snoozed) : ""
    }
    SettingsButton {
      controller: page.controller
      visible: !!page.snapshot?.paused
      text: "Resume reminders"
      onClicked: page.service.run("resume")
    }
  }
}
