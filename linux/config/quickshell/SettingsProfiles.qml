pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import QtQuick.Dialogs
import Quickshell
import Quickshell.Io
import "DesignTokens.js" as Design

SettingsSection {
  id: profiles
  required property var fields
  required property var history
  readonly property var prefs: controller.preferences
  readonly property var portable: fields.filter(field => field.resetValue !== undefined)
  property string message: ""
  property bool failed: false
  property var preview: null
  property string filename: ""
  property int pending: 0
  property string operation: ""
  readonly property bool working: pending !== 0 || helper.running
  title: "Preference profiles"
  iconName: "layout-list"
  collapsible: true
  expanded: false
  onToggled: {
    expanded = !expanded
    if (!expanded) preview = null
  }
  onPortableChanged: preview = null
  function run(action, url) {
    preview = null
    message = ""
    failed = false
    filename = decodeURIComponent(url.split("/").pop())
    operation = action
    const keys = JSON.stringify(portable.map(field => field.key))
    if (prefs.backend.enabled) {
      pending = prefs.profile(action, url, keys)
      if (!pending) finish("", "Preferences service unavailable. Try again.")
      return
    }
    helper.command = ["python3", "-B",
      Quickshell.env("HOME") + "/dotfiles/linux/config/system-settings/profiles.py", action, url, keys]
    helper.running = true
  }
  function finish(text, diagnostics) {
    pending = 0
    if (diagnostics) {
      failed = true
      message = diagnostics
    } else if (operation === "export") {
      message = "Saved " + filename
    } else if (expanded) {
      review(JSON.parse(text))
    }
  }
  Connections {
    target: profiles.prefs?.backend?.enabled ? profiles.prefs : null
    function onProfileFinished(id, text, diagnostics) {
      if (profiles.pending === id) profiles.finish(text, diagnostics)
    }
  }
  function review(values) {
    const rows = []
    const previous = {}
    const changes = {}
    let supported = 0
    for (const field of portable) {
      const key = field.key
      if (values[key] === undefined) continue
      supported++
      const current = prefs.value(key, undefined)
      if (current === values[key]) continue
      rows.push(field.label + ": " + current + " → " + values[key])
      previous[key] = current
      changes[key] = values[key]
    }
    const skipped = Object.keys(values).length - supported
    message = filename + (skipped ? " · " + skipped + " unsupported in this session" : "")
    if (!rows.length) message += " · No changes"
    else preview = { rows, previous, changes }
  }
  Process {
    id: helper
    stdout: StdioCollector { id: output }
    stderr: StdioCollector { id: errors }
    onExited: (code, status) => {
      profiles.finish(output.text, code || status ? errors.text.trim() || "Unable to read or write the profile." : "")
    }
  }
  FileDialog {
    id: save
    fileMode: FileDialog.SaveFile
    defaultSuffix: "json"
    title: "Save a new profile"
    nameFilters: ["Settings profiles (*.json)"]
    options: FileDialog.DontConfirmOverwrite
    onAccepted: profiles.run("export", selectedFile.toString())
  }
  FileDialog {
    id: load
    title: "Preview a settings profile"
    nameFilters: ["Settings profiles (*.json)"]
    onAccepted: profiles.run("preview", selectedFile.toString())
  }
  component Caption: Text {
    Layout.fillWidth: true
    wrapMode: Text.Wrap
    textFormat: Text.PlainText
    font.family: profiles.controller.fontFamily
    font.pixelSize: Design.settings.label
    color: profiles.controller.controlSecondaryText
  }
  Caption {
    text: "Save a named JSON file, such as Work.json. Profiles include settings with defaults for this session, including unchanged values."
  }
  Flow {
    Layout.fillWidth: true
    spacing: 8
    enabled: profiles.history.ready && profiles.prefs.ready && !profiles.working
    SettingsButton { controller: profiles.controller; text: "Export profile…"; onClicked: save.open() }
    SettingsButton { controller: profiles.controller; text: "Import profile…"; onClicked: load.open() }
  }
  Caption {
    visible: !!text
    text: profiles.working ? "Working…" : profiles.message
    color: profiles.failed ? profiles.controller.controlWarningText : profiles.controller.controlPrimaryText
  }
  Repeater {
    model: profiles.preview?.rows ?? []
    delegate: Caption { required property string modelData; text: modelData }
  }
  RowLayout {
    visible: !!profiles.preview
    SettingsButton {
      controller: profiles.controller
      text: "Cancel"
      onClicked: { profiles.preview = null; profiles.message = "" }
    }
    SettingsButton {
      controller: profiles.controller
      primary: true
      text: "Apply profile"
      enabled: profiles.history.ready && !!profiles.preview && profiles.prefs.matches(profiles.preview.previous)
      onClicked: {
        if (profiles.history.saveEdit(profiles.filename + " applied", profiles.preview.previous, profiles.preview.changes)) {
          profiles.preview = null
          profiles.message = ""
        }
      }
    }
  }
}
