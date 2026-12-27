SettingsStatus {
  required property var preferences
  required property var keys
  function matchesKey(key, candidates) {
    return candidates.some(candidate => key === candidate || key.startsWith(candidate + "."))
  }
  failed: preferences.error !== "" && keys.some(key => matchesKey(key, preferences.errorKeys))
  readonly property bool pending: preferences.busy && keys.some(key => matchesKey(key, preferences.activeKeys))
  text: failed ? preferences.error : pending ? "Applying changes…" : ""
}
