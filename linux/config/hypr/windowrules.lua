-- For screensharing. See https://wiki.hyprland.org/Useful-Utilities/Screen-Sharing/#xwayland
hl.window_rule({
  match = {
    class = "^(xwaylandvideobridge)$",
  },
  opacity = "0.0 override",
  no_anim = true,
  no_initial_focus = true,
  max_size = { 1, 1 },
  no_blur = true,
})

hl.window_rule({
  match = { title = "^Quickshell AI Answer$" },
  float = true,
  center = true,
  no_initial_focus = true,
})

hl.window_rule({
  match = {
    title = "^Quickshell System Settings$",
  },
  float = true,
  center = true,
})

hl.window_rule({
  match = {
    class = "^dev\\.dotfiles\\.hypr-share-picker$",
  },
  float = true,
  center = true,
})
