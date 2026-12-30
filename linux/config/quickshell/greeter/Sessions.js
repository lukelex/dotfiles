.pragma library

// The installer replaces this list with the available fixed launchers.
var available = ["i3", "debug"]

// Store desktop families only. The installed launcher can change on upgrade.
function desktop(name) {
  if (name === "i3" || name === "debug") return "i3"
  return name === "hyprland" || name === "start-hyprland" ? "hyprland" : ""
}

function preferred(choices, saved) {
  if (saved !== "i3" && saved !== "hyprland") return 0
  return Math.max(0, choices.findIndex(name => name !== "debug" && desktop(name) === saved))
}

function launch(name) {
  if (name === "hyprland" || name === "start-hyprland") {
    return {
      command: [name === "start-hyprland" ? "/usr/bin/start-hyprland" : "/usr/bin/Hyprland"],
      environment: ["XDG_SESSION_TYPE=wayland", "XDG_CURRENT_DESKTOP=Hyprland", "XDG_SESSION_DESKTOP=Hyprland"]
    }
  }
  if (name !== "i3" && name !== "debug") return null
  const command = ["/usr/bin/startx", "/usr/share/dotfiles/greeter/i3-session"]
  if (name === "debug") command.push("debug")
  return { command, environment: ["XDG_SESSION_TYPE=x11", "XDG_CURRENT_DESKTOP=i3", "XDG_SESSION_DESKTOP=i3"] }
}
