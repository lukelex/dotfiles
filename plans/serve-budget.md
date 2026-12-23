# Quickshell resident work, December 2026

Release comparisons against `a237a2e2` on one Linux host. These measure CPU
per operation in isolated fixtures. They do not predict daily savings or
establish a reduction in whole-desktop RAM.

| Operation | Before | After | Response bytes before → after |
|---|---:|---:|---:|
| Small request | 10.4 µs | 9.9 µs | 120 → 120 |
| Full description | 98.7 µs | 93.0 µs | 13,836 → 13,836 |
| External edit | 98.7 µs | 66.2 µs | 13,836 → 3,673 |
| Unchanged description | 93.0 µs | 14.2 µs | 13,836 → 110 |
| Four concurrent link reports | 406 µs | 349 µs | identical reports |
| Base64 | 5,627 µs | 345 µs | equivalent JSON |
| Time zone | 6,717 µs | 1,531 µs | equivalent JSON |

From `linux/config/quickshell/backend`, save the baseline release `qs-backend`
outside the checkout, then build and run:

```sh
cargo build --locked --release --bin qs-backend --bin qs-lookup --example serve_cost --example local_cost
taskset -c 2,4 target/release/examples/serve_cost "$BASE" target/release/qs-backend
target/release/examples/local_cost
```

Preference figures are nine rotating rounds using thread schedstat. Small
requests varied in direction. A 4 KiB writer consistently helped full frames
versus 512 bytes. Serializing into a fresh vector retained more anonymous
memory. Reusing a vector gave no clear benefit in `port_profile large`.
Acknowledged reloads still read the file. Reconnects and stale acknowledgements
get full descriptions. Anonymous memory after repeat reads was 2,404 → 2,376
KiB; PSS varied with shared pages. In a separate 50,000-read run with 1,000
i3 subscription cycles, anonymous memory stayed at 2,420 KiB and descriptors
at eight from the first 5,000-read sample to the last.

Network timings compare ten alternating rounds of 300 four-thread snapshots
on private loopback, checking all four strings against the old implementation.
Sharing raw messages gave little benefit. Sharing parsed links won each round.
For a within-build comparison run the release network-monitor test binary
under `unshare -Urn` with loopback up, `--ignored --exact
diagnostics::tests::concurrent_link_inventory`, and `BENCH_LINKS=shared`
or `BENCH_LINKS=separate` (1,000 snapshots). Dummy and veth devices were
unavailable. The inventory expires after each snapshot.

Picker timings use child user + system CPU including backend startup in
both arms, seven alternating rounds of 32 requests. The action path retained
32 KiB anonymous memory for Base64 and 200 KiB for time zones in separate
fresh processes. A persistent standalone helper cost 4.5–5.5 MiB PSS.
Keep other lookups isolated. Older backends retain the one-shot path.

No allocator or subscription ownership changes: one arena saved only 4 KiB
versus two in the worker fixture. The existing cached system bus read already
cost about 9 µs CPU versus 52 µs for a fresh client on a private bus.
