# Network settings: VPN and DNS

The Rust desktop helper pins the NetworkManager bus owner during each
operation. It resolves the selected UUID again, rejects ambiguous activations
and checks the saved object behind the active connection. VPN switches also
require the activation path shown by the page. Activation uses the saved
object and lets NetworkManager select the device and base connection.
NetworkManager handles authorization and existing secret agents handle
credentials. The helper never calls GetSecrets or registers an agent.

The 35-second switch budget includes confirmation: the returned activation
must match the saved path and UUID and reach ACTIVATED, or the deactivated
path must disappear. Checks run every 200 ms only while switching. A timeout
can leave a request in progress. Refresh before deciding whether to switch
again. No mutation is replayed on a bus error, denial or timeout.

DNS still edits the saved family and requires reconnection. Update2 replaces
the whole profile, while GetSettings omits secrets. Only ordinary saved
profiles with known secret-free sections, zero flags and a positive VersionId
use Update2. The helper rechecks the snapshot, sends the revision guard and
requests persistence in one write. Modern address, route and DNS arrays take
precedence over redundant compatibility fields. The native edit budget is
10 seconds, separate from the five-second profile query budget.

Protected Wi-Fi, enterprise authentication, VPN, WireGuard, unfamiliar
sections and missing revision support retain the bounded nmcli DNS editor
by UUID. Set `QS_NETWORK_NMCLI=1` in the helper environment to restore
both previous mutation commands before dispatch. The page and proxy
contracts are unchanged.

## Isolated validation

From `linux/config/quickshell/backend` with Rust 1.81 and `CARGO_BUILD_JOBS=1`:

```
cargo test --offline --locked --release --lib desktop::network
cargo build --offline --locked --release --bin qs-desktop
rustfmt --edition 2021 --check src/desktop/network.rs
```

Run the release lib test executable directly under zsh `time` with
`TIMEFMT='%U %S %M'` and arguments `--ignored benchmark_disconnect`.
Repeat with `BENCH_CHILD=1`. A single run of 500 disconnects on a reused
private bus took 0.30 s user + 0.13 s system, 16,868 KiB peak RSS. The
previous bounded command runner with `/usr/bin/true` standing in for nmcli
took 0.21 s user + 0.39 s system, 17,084 KiB peak RSS. These measure dispatch
and mock overhead; they omit profile discovery, actual nmcli work, connection
setup per action and tunnel latency. No memory improvement is established.

No live services, polkit dialogs, secret agents, desktop sessions, real
profile persistence or tunnel transitions were exercised.
