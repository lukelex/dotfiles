# Native display inventory

For simple X11 layouts, read EDIDs, modes, primary output and active CRTCs
on one bounded RandR connection. Probe before reading and check timestamps
and primary again at the end. Preserve autorandr ordering and EDID identity.
Use the original autorandr config and fingerprint pair on uncertainty,
including missing or invalid EDID, rotation, transforms, panning, and mixed
internal/external setups where lid policy matters. The existing mode and
detail readers retain their xrandr fallbacks.

Wallpaper fullscreen checks share the i3 tree reader when I3SOCK is set,
with i3-msg fallback. Hyprland already reads monitor inventory via IPC.
Apply, guard, confirmation, recovery and image processing are unchanged.

## Isolated measurements

Rust 1.81 debug builds, two build jobs. Linux wait4 means per process:
user plus system CPU including reaped children, and peak RSS (largest
process, not simultaneous total). Temporary measurement harnesses removed.

| Fixture | Previous path CPU / RSS | Native CPU / RSS |
| --- | ---: | ---: |
| X11, 100 conversions per test process, 5 processes | 285.33 ms / 28,799 KiB | 35.42 ms / 28,363 KiB |
| i3, 50 wallpaper processes, one check each | 49.14 ms / 26,167 KiB | 41.67 ms / 26,316 KiB |

X11 compares `parse` with two bounded `/bin/sh` printf fixtures per iteration
against `simple_layout` on predecoded RandR data (one primary 1920x1080
59.94 Hz DP output with a checksummed EDID). This isolates conversion and
process overhead. It excludes X server I/O, real autorandr work and mode
enumeration. No Xvfb or live hardware test. The i3 fixture served a focused
fullscreen node on a private socket. The fallback used a shell wrapper to
pass that socket to real i3-msg with `-s`; native used I3SOCK. All calls
returned exit 3. Small RSS differences may reflect startup variation.

Targeted checks: locked Cargo build, `randr::` library tests, `displays::`
binary tests, `display_ipc` integration test and `tests/monitors.py` with
private command fixtures and a simulated Hyprland socket.
