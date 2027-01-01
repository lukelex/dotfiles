local SUPER = "SUPER"

-- Window Manager
hl.bind(SUPER .. " + H", hl.dsp.focus({ direction = "l" }))
hl.bind(SUPER .. " + L", hl.dsp.focus({ direction = "r" }))
hl.bind(SUPER .. " + K", hl.dsp.focus({ direction = "u" }))
hl.bind(SUPER .. " + J", hl.dsp.focus({ direction = "d" }))

hl.bind(SUPER .. " + LEFT", hl.dsp.focus({ direction = "l" }))
hl.bind(SUPER .. " + RIGHT", hl.dsp.focus({ direction = "r" }))
hl.bind(SUPER .. " + UP", hl.dsp.focus({ direction = "u" }))
hl.bind(SUPER .. " + DOWN", hl.dsp.focus({ direction = "d" }))

hl.bind(SUPER .. " + SHIFT + H", hl.dsp.window.move({ direction = "l" }))
hl.bind(SUPER .. " + SHIFT + L", hl.dsp.window.move({ direction = "r" }))
hl.bind(SUPER .. " + SHIFT + K", hl.dsp.window.move({ direction = "u" }))
hl.bind(SUPER .. " + SHIFT + J", hl.dsp.window.move({ direction = "d" }))

hl.bind(SUPER .. " + SHIFT + LEFT", hl.dsp.window.move({ direction = "l" }))
hl.bind(SUPER .. " + SHIFT + RIGHT", hl.dsp.window.move({ direction = "r" }))
hl.bind(SUPER .. " + SHIFT + UP", hl.dsp.window.move({ direction = "u" }))
hl.bind(SUPER .. " + SHIFT + DOWN", hl.dsp.window.move({ direction = "d" }))

hl.bind(SUPER .. " + F", hl.dsp.window.fullscreen({ action = "toggle" }))

local digit = { "1", "2", "3", "4", "5", "6", "7", "8", "9", "0" }
local ws = { 1, 2, 3, 4, 5, 6, 7, 8, 9, 10 }

for i = 1, 10 do
  hl.bind(SUPER .. " + " .. digit[i], hl.dsp.focus({ workspace = ws[i] }))
  hl.bind(SUPER .. " + CTRL + " .. digit[i], hl.dsp.window.move({ workspace = ws[i], follow = false }))
  hl.bind(SUPER .. " + SHIFT + " .. digit[i], hl.dsp.window.move({ workspace = ws[i] }))
end

hl.bind(SUPER .. " + SHIFT + SPACE", hl.dsp.window.float({ action = "toggle" }))
hl.bind(SUPER .. " + SPACE", hl.dsp.exec_cmd("u_hypr-focus-mode-toggle"))

hl.bind(SUPER .. " + b", hl.dsp.focus({ workspace = "previous" }))
hl.bind(SUPER .. " + CTRL + T", hl.dsp.exec_cmd("qs ipc call bar openCalendar"))
hl.bind(SUPER .. " + CTRL + W", hl.dsp.exec_cmd("qs ipc call bar openConnectivity"))
hl.bind(SUPER .. " + CTRL + V", hl.dsp.exec_cmd("qs ipc call bar openAudioOutput"))
hl.bind(SUPER .. " + CTRL + M", hl.dsp.exec_cmd("qs ipc call bar toggleDoNotDisturb"))
hl.bind(SUPER .. " + CTRL + N", hl.dsp.exec_cmd("qs ipc call notifications toggleCenter"))
hl.bind(SUPER .. " + q", hl.dsp.window.close())
hl.bind(SUPER .. " + SHIFT + Q", hl.dsp.window.kill())

-- Layout setting
hl.bind(SUPER .. " + m", hl.dsp.layout("swapwithmaster master"))
hl.bind(SUPER .. " + e", hl.dsp.layout("orientationcycle"))
-- Direct general:layout keyword changes emit no socket event, so after setting
-- the layout these poke the bar for instant OSD feedback (like u_hypr-cycle-layout).
hl.bind(SUPER .. " + SHIFT + M", hl.dsp.exec_cmd("hyprctl keyword general:layout master; qs ipc --path \"$HOME/dotfiles/linux/config/quickshell/shell.qml\" call bar refreshLayout 2>/dev/null || true"))
hl.bind(SUPER .. " + SHIFT + D", hl.dsp.exec_cmd("hyprctl keyword general:layout dwindle; qs ipc --path \"$HOME/dotfiles/linux/config/quickshell/shell.qml\" call bar refreshLayout 2>/dev/null || true"))
hl.bind(SUPER .. " + SHIFT + E", hl.dsp.exec_cmd("u_hypr-cycle-layout"))

hl.bind(SUPER .. " + SHIFT + minus", hl.dsp.window.move({ workspace = "special" }))
-- Special workspaces have no Lua id; addressable_name also works for regular ones.
local special_workspace_focus = {}
local toggle_special = hl.dsp.workspace.toggle_special("")
hl.bind(SUPER .. " + minus", function()
  local workspace = hl.get_active_special_workspace() or hl.get_active_workspace()
  local window = hl.get_active_window()
  if workspace and window and window.workspace == workspace then
    special_workspace_focus[workspace.addressable_name] = window
  end

  hl.dispatch(toggle_special)

  workspace = hl.get_active_special_workspace() or hl.get_active_workspace()
  window = workspace and special_workspace_focus[workspace.addressable_name]
  -- Window objects expire safely; don't follow a closed or moved window.
  if window and window.mapped and not window.hidden and window.workspace == workspace then
    hl.dispatch(hl.dsp.focus({ window = window }))
  end
end)

-- Submap for resizing windows
hl.bind(SUPER .. " + r", hl.dsp.submap("resize"))

hl.define_submap("resize", function()
  hl.bind("h", hl.dsp.window.resize({ x = -50, y = 0, relative = true }), { repeating = true })
  hl.bind("j", hl.dsp.window.resize({ x = 0, y = 15, relative = true }), { repeating = true })
  hl.bind("k", hl.dsp.window.resize({ x = 0, y = -15, relative = true }), { repeating = true })
  hl.bind("l", hl.dsp.window.resize({ x = 50, y = 0, relative = true }), { repeating = true })
  hl.bind("right", hl.dsp.window.resize({ x = 50, y = 0, relative = true }), { repeating = true })
  hl.bind("left", hl.dsp.window.resize({ x = -50, y = 0, relative = true }), { repeating = true })
  hl.bind("up", hl.dsp.window.resize({ x = 0, y = -15, relative = true }), { repeating = true })
  hl.bind("down", hl.dsp.window.resize({ x = 0, y = 15, relative = true }), { repeating = true })
  hl.bind("escape", hl.dsp.submap("reset"))
  hl.bind("RETURN", hl.dsp.submap("reset"))
end)

-- Mouse
hl.bind("SUPER + mouse:272", hl.dsp.window.drag(), { mouse = true })
hl.bind("SUPER + mouse:273", hl.dsp.window.resize(), { mouse = true })

-- Applications
hl.bind(SUPER .. " + RETURN", hl.dsp.exec_cmd("kitty"))
hl.bind("SUPER + SHIFT + p", hl.dsp.exec_cmd("systemctl --user restart quickshell.service"))
hl.bind("SUPER + CTRL + s", hl.dsp.exec_cmd('wf-recorder --geometry "$(slurp)"'))
hl.bind("SUPER + CTRL + p", hl.dsp.exec_cmd("1password --quick-access"))
hl.bind("SUPER + CTRL + f", hl.dsp.exec_cmd("kitty yazi"))
hl.bind("SUPER + CTRL + o", hl.dsp.exec_cmd("kitty oc"))
hl.bind("SUPER + CTRL + l", hl.dsp.exec_cmd("u_exit lock"))
hl.bind(SUPER .. " + d", hl.dsp.exec_cmd([["$HOME/dotfiles/linux/config/quickshell/scripts/open-applications.zsh"]]))
hl.bind("SHIFT + Print", hl.dsp.exec_cmd("u_screenshot window"), { repeating = true })
hl.bind("SHIFT + CTRL + Print", hl.dsp.exec_cmd("u_screenshot output"), { repeating = true })
hl.bind("Print", hl.dsp.exec_cmd("u_screenshot region"), { repeating = true })
hl.bind("SUPER + CTRL + r", hl.dsp.exec_cmd("kooha"))
hl.bind("SUPER + CTRL + c", hl.dsp.exec_cmd("u_clipboard wayland"))

-- Volume and Media
-- Session locks and shortcut inhibitors are separate checks in Hyprland.
local function hardware_key(key, command, repeating)
  hl.bind(key, hl.dsp.exec_cmd(command), {
    locked = true,
    dont_inhibit = true,
    submap_universal = true,
    repeating = repeating or false,
  })
end

hardware_key("XF86AudioRaiseVolume", "u_audio volume inc &", true)
hardware_key("XF86AudioLowerVolume", "u_audio volume dec &", true)
hl.bind("XF86AudioMicMute", hl.dsp.exec_cmd("u_audio microphone toggle"), { locked = true })
hardware_key("XF86AudioMute", "u_audio volume toggle")
-- While locked, leave playback to the locker's opt-in handler.
hl.bind("XF86AudioPlay", hl.dsp.exec_cmd("u_music toggle"))
hl.bind("XF86AudioNext", hl.dsp.exec_cmd("u_music next"))
hl.bind("XF86AudioPrev", hl.dsp.exec_cmd("u_music previous"))

-- System
hardware_key("XF86MonBrightnessUp", "u_backlight inc")
hardware_key("XF86MonBrightnessDown", "u_backlight dec")
