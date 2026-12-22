.pragma library
.import QtCore 6.7 as Core

// StandardPaths supplies an encoded file URL and honors XDG_STATE_HOME on
// Linux. Only fixed, application-owned filenames belong here.
function local(file) {
  const dir = Core.StandardPaths.writableLocation(Core.StandardPaths.GenericStateLocation)
  return dir + "/dotfiles/" + file
}

// These stores predate XDG_STATE_HOME support. Preserve existing Linux
// files even if a user has since selected another state directory.
function existing(file) {
  if (Qt.platform.os !== "linux") return local(file)
  return Core.StandardPaths.writableLocation(Core.StandardPaths.HomeLocation) + "/.local/state/dotfiles/" + file
}
