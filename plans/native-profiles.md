# Native preference profiles

The starting checkout already routed Rust sessions through the preferences
channel. The CLI and channel now share `qs_backend::settings::profiles` and
the same schema, validation and preference store. `SettingsProfiles.qml`
submits requests through `SystemPreferences` in both modes. `QS_BACKEND=python`
keeps the original `profiles.py` for rollback, including launcher fallback.
Never retry an interrupted export automatically: it may have succeeded.

Export selects only requested resettable fields, syncs a private temporary
file in the destination directory and publishes without replacing anything.
Preview checks the opened regular file, bounds reads to 64 KiB plus one
byte and validates the merged snapshot without writing it. The existing
session filter, confirmation, expected-value check and edit history still
govern Apply and Undo.

## Isolated checks

Rust 1.81, `CARGO_BUILD_JOBS=2`, from `linux/config/quickshell/backend`:

- `cargo build --locked --release --bin qs-backend`
- `cargo test --locked --release --test profiles`

From `linux/config/quickshell`:

- `node --test --test-name-pattern='profile requests|queued patches' tests/system-preferences.test.cjs`
- `python3 -B tests/lint_qml.py SettingsProfiles.qml SystemPreferences.qml`

Median of 11 fresh processes per cell, alternating implementation order.
`wait4` measured user + system CPU and peak RSS. Both commands used isolated
HOME and DOTFILES_PREFERENCES, synthetic fields generated from schema ranges
and reset values, all 35 portable keys, fresh export paths and the same
Python-generated preview file. Parsed exports matched. Python used
`python3 -B profiles.py`; Rust used `qs-backend settings profiles`.

| Operation | Python CPU ms | Rust CPU ms | Python RSS KiB | Rust RSS KiB |
| --- | ---: | ---: | ---: | ---: |
| Export | 41.060 | 6.065 | 15332 | 10864 |
| Preview | 40.441 | 5.305 | 15312 | 10892 |

These figures include startup and do not measure incremental cost inside
the running IPC service. No live desktop, dialogs, Apply or Undo were
exercised on either session.
