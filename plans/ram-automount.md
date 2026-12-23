# USB automount

The Rust `usb-storage startup` path starts a detached copy of the backend
when `storage.usbAutomount` is enabled. It needs neither the storage panel
nor the shell server, a display, or a session bus. The parent waits for
subscriptions and a successful initial UDisks2 inventory. Failure removes
the PID file and reports an error. The preference remains available for a
later startup retry.

Login records attached volumes without mounting them. Explicit enable also
considers attached partitions. The worker sleeps on the system bus and
PID-file events, draining queued signals before refreshing its baseline.
Manual unmount leaves identity in the baseline. A new UDisks owner gets a
fresh baseline. A disconnected system bus requires another startup.

Only USB partitions with a filesystem, empty MountPoints, HintAuto, and
neither HintIgnore nor HintSystem qualify. The worker rechecks the drive,
media detection time, UUID, object path, and service owner before Mount.
It requests no interactive authorization. Missing or malformed required
properties exclude a device. It never unlocks, unmounts, or powers off a
drive. Whole disks, non-USB media, udiskie-specific rules and notifications
are outside this USB partition policy. UDisks has no atomic conditional
Mount; replacement between the final check and call remains possible.
Background failures wait for a new arrival or explicit enable.

The existing Python fallback still starts udiskie. A running legacy owner
is reused until disabled. Rust recognizes both command lines and stops
via pidfd under the shared lock. Legacy takeover or disable unlinks the
PID file, causing the native owner to exit. Already dispatched UDisks
requests can finish after disable.

## Isolated checks

From `linux/config/quickshell/backend`, Rust 1.81, `CARGO_BUILD_JOBS=2`:

```
cargo test --release --offline --test automount
QS_MEASURE_AUTOMOUNT=1 cargo test --release --offline --test automount -- --nocapture
QS_TEST_RUST_BACKEND=$PWD/target/release/qs-backend node --test ../tests/usb-storage.test.cjs
node --test ../tests/usb-storage.test.cjs
```

The fixture runs an isolated dbus-daemon without service activation and
answers UDisks calls in memory. The optional measurement uses an empty
inventory, a temporary home, no display and the same private bus for both
processes. After 500 ms settling, `/proc` CPU ticks over two seconds and
`smaps_rollup` for each resident process gave:

| Process | RSS (KiB) | PSS (KiB) | CPU ticks |
| --- | ---: | ---: | ---: |
| udiskie -a | 38,360 | 24,520 | 0 |
| Rust release worker | 8,776 | 3,043 | 0 |

This single idle sample saves about 21 MiB PSS. Shared pages and real
device counts will vary. No hardware, desktop login, real mounts, live
services, or authorization prompts were exercised.
