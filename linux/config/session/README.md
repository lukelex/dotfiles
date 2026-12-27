# Device notifications

`systemctl --user restart dotfiles-notifications.target` restarts the enabled
USB and Bluetooth watchers together. Each watcher can still be managed alone.
Use `systemctl --user list-dependencies dotfiles-notifications.target` to
check membership.

On desktops installed before this target existed, sync the desktop resources
first. For each previously enabled watcher, refresh its enablement links once
so it no longer starts directly from `default.target`. Omit disabled watchers:

```sh
systemctl --user reenable bluetooth-notify.service usb-notify.service
systemctl --user start dotfiles-notifications.target
```

## Graphical session lifetime

On X11, `linux/xprofile` runs shared autostart before i3 starts. i3 runs
`quickshell --session-start` on startup and reload. Hyprland runs shared
autostart from `hyprland.lua`; the Wayland branch starts Quickshell after
idle setup. Both launchers check IPC sockets, import the current display
environment and restart the shell to disconnect it from previous displays.

The observed i3 session had an inactive `graphical-session.target`. Neither
launcher provides a matching systemd logout hook. Keep explicit startup until
both sessions can reliably signal readiness and teardown. A shell restart
must leave idle handling and an active lock alone.

Keep the inert `xautolock.service` while old installations can have startup
links to it. The idle backend also handles stopping a legacy owner. Keep the
five-minute sunset timer separate from Gammastep: it checks cached daylight
times and offers a preference change, while Gammastep applies color settings.
`Persistent=` only affects calendar timers.

## Local X11 baseline

One 30-second live sample, before the Gammastep unit cleanup. CPU is the
change in cgroup `cpu.stat` usage as a percentage of one core. Memory is
`memory.stat` anonymous MiB at the end. Switches are voluntary context
switches from `/proc` for threads present at both endpoints, not hardware
wakeups. Scheduler wakeup counters were unavailable.

| Service | CPU % | Anonymous MiB | Switches |
| --- | ---: | ---: | ---: |
| bluetooth-notify | 0 | 2.21 | 0 |
| usb-notify | 0 | 2.20 | 0 |
| network-monitor | 0.224 | 2.66 | 114 |
| gammastep | 0.009 | 0.23 | 30 |
| dotfiles-idle | 0.010 | 0.48 | 203 |
| quickshell | 1.093 | 158.41 | 2004 |
| kmonad-device-manager | 0.617 | 26.55 | 6253 |

The two notification watchers showed no measurable CPU use during this
sample. Keep them independent. Recheck KMonad with controlled keyboard
activity before attributing its switches to idle work.
