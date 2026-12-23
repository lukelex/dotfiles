# Shared backend costs at ab4d1924

Ranked by avoidable client CPU per occurrence. Multiply by actual event rates
before prioritizing a port. These are synthetic costs; no desktop was sampled.

1. Avoid restarting equivalent subscriptions. A worker with a bus match took
   542 µs CPU to start and stop. Keeping one blocked cost about 27 KiB and
   three descriptors. Share an existing source where lifetime and filtering
   agree. Preserve separate queues for independent signal consumers.
2. Use `qs_backend::system_read` for repeated short reads where applicable.
   It saved 112 µs CPU per request versus reconnecting (4.6× lower cost).
   It already exists; this benchmark gives no reason to expand the cache.
3. Suppress redundant large snapshots before encoding. At 60 identical
   large frames/s the buffered encoder alone would use about 4.6 ms CPU/s.
   A reusable vector reduced sink writes but retained 32 KiB. Measure actual
   output contention before adopting it. Small frames cost under 0.4 µs.
4. Leave sleeping workers alone absent descriptor or memory pressure. The
   whole process used under 50 µs CPU in each one-second idle window.

## Reproduce

Linux, Rust 1.81.0, locked release profile, warm Cargo cache, `dbus-daemon`
on PATH. From `linux/config/quickshell/backend`:

```sh
export CARGO_BUILD_JOBS=1
cargo test --release --locked --offline --example port_profile
cargo build --release --locked --offline --example port_profile
for run in 1 2 3; do
  for mode in connections threads watch small large; do
    target/release/examples/port_profile "$mode" || exit 1
  done
done
```

Each mode starts in a fresh process. Bus modes spawn a private daemon with
an empty environment and a temporary Unix socket, verify its printed address
and set both bus addresses before connecting. Only the daemon's `GetId` and
match registration are needed. No system or desktop services, user payloads,
shell instance or compositor required.

## Measurements

Median of three run means, independently for process CPU (all client threads,
`CLOCK_PROCESS_CPUTIME_ID`) and elapsed time (`Instant`). Units µs/op.

| Operation | Count/run | CPU | Elapsed |
| --- | ---: | ---: | ---: |
| GetId, fresh connection | 1000 | 142.63 | 496.41 |
| GetId, retained connection | 1000 | 28.83 | 67.94 |
| GetId, warmed system_read | 1000 | 30.97 | 71.77 |
| Thread + socket pair start/ready/close/join | 500 | 88.13 | 95.72 |
| Same with Bus and one match | 500 | 541.89 | 1338.25 |
| One-byte socket echo, threads | 10000 | 13.66 | 19.93 |
| Same with watchers | 10000 | 12.65 | 20.60 |
| 17 threads blocked for one second | 1 | 44.78 | 1000332 |
| 17 watchers blocked for one second | 1 | 34.66 | 1000818 |
| 124 B buffered / reused | 200000 | 0.332 / 0.297 | 0.350 / 0.325 |
| 16846 B buffered / reused | 781 | 77.26 / 45.78 | 84.39 / 46.32 |

Median within-process deltas from `/proc/self/smaps_rollup`. RSS and
private clean + dirty deltas agreed in these runs. Descriptor counts use
`/proc/self/fd`; the directory handle cancels in differences.

| Added resources | KiB total | KiB each | Extra descriptors |
| --- | ---: | ---: | ---: |
| 32 connections after one warm client | 284 | 8.88 | 32 |
| 16 workers after one warm worker | 268 | 16.75 | 32 |
| 16 workers with matches after one warm watcher | 436 | 27.25 | 48 |

The example imports `src/bus.rs` directly and calls the library cache.
Workers model `src/server.rs` with a thread and control socket pair. Each
watcher registers one synthetic signal rule, drains startup messages and
then blocks on control input. Echo rotates across 17 workers. This excludes
module initialization, active signal dispatch, timers and concurrent cache
misses. Daemon CPU/RAM, kernel socket memory and virtual stack reservations
are excluded. Resident snapshots miss transient peaks and include allocator
and first-touch effects.

JSON mirrors `Subscription::event` and `line` with a flattened envelope,
1 or 256 prebuilt `Value` rows and a newline. A 512-byte `BufWriter` made
1 or 33 writes to a counting sink; the reused vector made one per frame.
After frame construction, buffered loops added 4/8 KiB resident respectively,
then vector loops added another 4/16 KiB (capacity 128/32768 B). These
sequential deltas include page reuse. Large frame construction itself added
328 KiB including first touches. No stdout locking, pipe syscalls, reader
backpressure or QML parsing. Fixed order and host scheduling limit precision:
large buffered CPU ranged 46–93 µs and paired vector savings ranged 2–31 µs.
Small differences between idle and echo cases are noise.
