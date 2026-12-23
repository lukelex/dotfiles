# Quickshell X11 screen management

The idle supervisor, Keep Awake and settings apply use `x11rb` for the
screen policies previously expressed as `xset` arguments. Keyboard repeat
is separate. Wayland, xss-lock's sleep inhibitor and session selection,
xautolock and the locker command are unchanged.

- `s off` sets only the timeout to zero. Keep Awake additionally disables
  DPMS. `s on` restores server defaults, including the cycle and flags.
- Restoring Keep Awake still enables xautolock first, tries `s on +dpms`,
  then applies the configured standby timeout. `dpms N 0 0` enables DPMS
  before setting all three timeouts; zero is valid. Missing DPMS is a
  no-op for the DPMS part, as with xset on Xvfb.
- Each invocation runs in a short-lived `qs-x11-screen` process because X11
  connection setup and checked replies can block. The original 1/2/15 s
  deadlines and process-group cancellation cover setup, dispatch and
  fallback. Preflight errors exec xset in the same worker. A send error,
  lost reply or timeout never triggers a replay. Set `QS_USE_XSET=1` in
  the calling process environment to use xset directly.

## Validation

Build both `qs-backend` and `qs-x11-screen` in release mode. A standalone
backend without its sibling runs the same worker via `/proc/self/exe`;
that path costs more to start (~11 ms CPU in the initial measurement).

Rust 1.81, private Xvfb with `-noreset`, 100 sequential `s off` invocations.
Linux `wait4` child user + system time and maximum individual RSS, excluding
the parent and X server:

| Command | Total CPU | Peak RSS |
| --- | ---: | ---: |
| xset | 77.65 ms | 2928 KiB |
| qs-x11-screen | 53.03 ms | 2616 KiB |

The Rust screen and cancellation tests, private helper and service fixtures,
and 20 system preference tests passed. The Xvfb test checks cycle and flag
preservation, default restoration and explicit rollback. A temporary synthetic
X11 peer advertised DPMS and verified enable before `(1200, 0, 0)`, disable
after saver inhibition and enable after restoration. Disconnecting after
enable returned failure despite a successful xset stub. Physical monitor
power, live locking and suspend were not exercised.
