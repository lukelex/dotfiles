# Network monitor memory

Compared release builds at `5fcc033c` and this change (Rust 1.81.0,
`CARGO_BUILD_JOBS=2`). The monitor moves probe strings and snapshot diagnostics
into JSON, serializes the borrowed route, and formats IPv4 answers into one
string. On glibc it asks the allocator to return free pages after snapshots
(startup and at most once per minute on changes).

## Measurements

Two simultaneous before/after pairs, each monitor in its own private namespace,
using `tests/network_tls.py` with the system CA bundle plus a temporary local CA:

| Warm measurement | Before | After |
| --- | --- | --- |
| Anonymous KiB at 11 s | 2864, 2860 | 2784, 2796 |
| PSS KiB | 6448, 6457 | 6235, 6244 |
| Private KiB | 3796, 3788 | 3580, 3556 |
| Process CPU ms/sample | 2.81, 2.79 | 3.05, 3.42 |

The most useful estimate is **64–80 KiB less anonymous memory**. File-backed
pages depend on other processes: across three additional runs per build,
baseline private memory ranged from 3644 to 7248 KiB. Those runs gave median
warm CPU of 3.28 vs 3.32 ms/sample. The paired runs were slower; two samples
per process are too few to resolve a small CPU regression. Warm CPU excludes
startup and the snapshot trim itself.

A separate temporary glibc interposer counted malloc/calloc/realloc calls and
requested bytes between JSONL writes across all threads. The two warm samples
went from 1561 calls / 634941 bytes each to 1548–1549 / 634090–634191.
Snapshot calls fell from 394 to 334. Requested bytes include realloc sizes
and transient TLS work; they do not measure resident memory. Replacing the CA
bundle still cost over 31000 allocations. Kept libcurl's existing parsed-store
reuse and invalidation, fresh connections, DNS, handshake and deadlines.

## Reproduction

From `linux/config/quickshell/backend`, save the baseline release executable
before rebuilding. Run each fixture in a fresh namespace:

```sh
export CARGO_BUILD_JOBS=2
cargo build --offline --release --bin network-monitor
unshare -Urnm sh -ec 'ip link set lo up
cargo test --offline --release --bin network-monitor'
export PARENT_NET_NS=$(readlink /proc/self/ns/net)
export PARENT_MOUNT_NS=$(readlink /proc/self/ns/mnt)
export TMPDIR="$PWD/target"
unshare -Urnm python3 -B tests/network.py target/release/network-monitor
unshare -Urnm python3 -B tests/network_tls.py target/release/network-monitor
```

For paired measurements run the TLS command concurrently for both builds.
Use a wrapper for each executable that saves `pid=$$`, starts a background
read of `/proc/$pid/smaps_rollup` after 11 seconds, then `exec`s the monitor
with all arguments. The fixture reports PSS, private memory and process CPU.
Temporary instrumentation was removed. Six Rust tests and both fixtures passed,
including trust removal/restoration and a hosts change inside the DNS cache
window. No live service, routed gateway, desktop session or public endpoint
was tested.
