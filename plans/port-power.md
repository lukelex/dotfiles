# Battery warning power profiles

The Rust CLI and resident battery action read `ActiveProfile` from
`org.freedesktop.UPower.PowerProfiles` on the system bus. The warning only
offers a lower profile for performance or balanced. Activation reads again
and requests one step: performance → balanced → power-saver. The daemon
authorizes the caller through its normal system policy. No elevation or
credential handling is added.

The probe reuses the shared read connection. Each warning check or action
owns its connection and addresses the resolved unique owner for Get and Set.
The platform helper remains available when the system connection cannot open
or the name has no owner. A failed owner lookup for other reasons fails
closed. Once selected, the provider never falls through to another helper.
Get and Set have 3 s and 5 s limits. Resident requests check disconnects
before dispatch and at most 40 ms apart while waiting for property replies.
Cancellation cannot undo a dispatched Set. Never replay it automatically.
`QS_BACKEND=python` retains the original `scripts/battery` rollback path.

## Isolated validation

Rust 1.81, `CARGO_BUILD_JOBS=1`, from `linux/config/quickshell/backend`:

- `cargo build --locked --release --bin qs-backend`
- `cargo test --locked --release --test power_profiles` (the wrapper runs
  the ignored fixture in a fresh `dbus-run-session`)
- `rustfmt --edition 2021 --check src/battery.rs src/power_profiles.rs tests/power_profiles.rs`

From Quickshell, `node --test --test-name-pattern='lower-profile|lower power profile' tests/{notifications,notification-icons}.test.cjs`.
No live desktop, hardware, policy agent or real daemon was exercised.

## CPU and memory

`battery lower-profile`, performance → balanced, median of 21 fresh release
processes per version after warmup, alternating order. `wait4` measured
user + system CPU and peak RSS, including startup. A private bus owned the
profile name. The baseline used a minimal shell stand-in for `powerprofilesctl`
that returned performance and checked the requested target. The native client
exchanged Get and Set with a mock service outside the measured processes.

| Version | CPU ms | Peak RSS KiB |
| --- | ---: | ---: |
| ab4d1924 with CLI stub | 27.586 | 16800 |
| Native | 21.790 | 17052 |

CPU fell by 5.796 ms; peak RSS rose by 252 KiB. These figures do not
estimate resident service overhead or real authorization costs.
