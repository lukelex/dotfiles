# Desktop services

`dotfiles-desktop.target` groups Quickshell, Gammastep and
`dotfiles-notifications.target`. Quickshell pulls the target in after the
session launcher imports the display environment. The target binds to the
shell, so stopping Quickshell also stops color adjustment and device
notifications. Restarting the whole target refreshes all enabled members.
The lock, idle owner, keyboard manager, connectivity monitor, firmware
profile and scheduled tasks remain independent.

**Super+D** opens [Pickbolt](https://github.com/lukelex/pickbolt) on i3 and
Hyprland. Quickshell loads the window from `~/.local/opt/pickbolt/ui/` and
supplies its desktop services. Run only the desktop shell in this setup.
Check available commands with
`qs -p "$HOME/dotfiles/linux/config/quickshell/shell.qml" ipc call pickbolt commands`.

`systemctl --user restart dotfiles-notifications.target` restarts the enabled
USB and Bluetooth watchers together. Each watcher can still be managed alone.
Use `systemctl --user list-dependencies dotfiles-notifications.target` to
check membership.

On existing desktops, sync the desktop resources first. Refresh enablement
links once for previously enabled units so they no longer start directly from
`default.target`. Omit disabled units. Start the group from a running session:

```sh
systemctl --user reenable bluetooth-notify.service usb-notify.service
systemctl --user reenable gammastep.service dotfiles-notifications.target
systemctl --user start dotfiles-desktop.target
```

## Graphical session lifetime

On X11, `linux/xprofile` runs shared autostart before i3 starts. i3 runs
`quickshell --session-start` on startup and reload. Hyprland runs shared
autostart from `hyprland.lua`; the Wayland branch starts Quickshell after
idle setup. Both launchers check IPC sockets, import the current display
environment and restart the shell to disconnect it from previous displays.

The observed i3 session had an inactive `graphical-session.target`. Neither
launcher provides a matching systemd logout hook. `ExecCondition` rechecks
the compositor sockets before every shell start, including automatic restarts.
`ExecStartPost` requests the group asynchronously only after that check.
An unconditional `Wants=` would pull in watchers even on a skipped restart.
The group follows shell lifetime, so teardown relies on the shell exiting
when the display goes away. Never enable the desktop target at user login.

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

## Repeatable diagnostics

From the repository root:

```sh
linux/install/verify --desktop --session
systemctl --user list-dependencies dotfiles-desktop.target
systemctl --user --failed
systemctl --user show -p NRestarts -p Result -p MemoryCurrent network-monitor.service
journalctl --user -b -u network-monitor.service -n 30
cargo run --locked --manifest-path linux/config/quickshell/backend/Cargo.toml --example service_cost -- 30
```

The last argument is the sample length in seconds. Compare the same session,
input activity and panel visibility. Unit CPU includes short-lived children;
per-process CPU and voluntary switches per second cover surviving threads
only. Anonymous memory excludes file cache. A follow-up X11 sample showed
0.288% CPU and 52.94 switches/s in the KMonad manager versus 0.015% and
4.56/s in its engine. This does not identify a specific wakeup source.

- The manager source uses filesystem watches plus a two-second reconciliation
  fallback by default. Keep it for missed events and watcher failures.
- USB blocks on udev except while batching. Bluetooth subscribes to BlueZ
  property changes. Both measured 0.000% CPU in the follow-up sample.
- The network monitor probes every five seconds to see upstream failures
  without a local link change (0.288% CPU during the follow-up).
- The notification services restrict sockets to local IPC plus netlink for
  USB. Avoid applying those restrictions to connectivity probes or the shell,
  which launches applications. Keep lock readiness and unlock semantics
  independent of shell restart policy.
