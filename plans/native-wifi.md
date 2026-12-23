# Wi-Fi details

`WifiConnectionDetails.qml` already sends Rust-mode reads to `wifi.rs`.
When IP4Config reports `UnknownProperty` for `NameserverData`, read
`Nameservers` on the same config object. Preserve server order and decode
network byte order. An empty modern list is authoritative. Malformed DNS
records and other errors use the existing bounded, read-only `nmcli` fallback.
Leaving `QS_BACKEND` unset retains the legacy QML path.

`ConnectivityService.qml` already delegates radio, discovery, connections and
forgetting to Quickshell Networking. No new mutation, retry, secret lookup,
scan or persistent state. The separate VPN and DNS profile editor retains
nmcli: activation completion and safe preservation of unrelated profile
settings require separate coverage. Diagnostic device dumps also stay intact.

## Isolated check

Run `CARGO_BUILD_JOBS=2 cargo test --offline --locked --bin qs-backend wifi`
from `linux/config/quickshell/backend`. The test owns a private dbus-daemon
and mocks a device without an active AP. No live bus, hardware, or desktop
session was tested.

With temporary instrumentation, 500 debug-build reads of two synthetic
IPv4 DNS servers on a reused private connection took 0.68 s CPU and
26,896 KiB peak test-process RSS. A simulated previous fallback (property
error followed by a bounded `/usr/bin/printf` child emitting equivalent
nmcli rows per read) took 1.14 s CPU and 27,152 KiB. Shell `time` includes
child CPU; `/proc/self/status` VmHWM excludes child memory. Single runs
include mock overhead and do not measure real nmcli or establish an RSS gain.
