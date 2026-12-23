# Network monitor snapshot diagnostics

Keep the snapshot trigger, cooldown, private JSONL log and diagnostic keys.
Read link state, addresses, all IPv4/IPv6 route tables, neighbours and selected
link counters through rtnetlink. Read device state/reason, driver, type,
management status, gateways and DNS through NetworkManager properties.
The native device report omits profile names, DHCP options and secrets.
Addresses and MACs remain sensitive. Native output is diagnostic text; it
uses numeric kernel and NetworkManager codes and differs from CLI formatting.

Each diagnostic keeps its three-second deadline and 24,000-character cap.
Allow 750 ms for native reads and use the remaining budget for the original
command on failure, including interrupted dumps and unsupported multipath
routes. Fallback can still include the original nmcli profile information.
Limit stalled D-Bus setup to one worker. Journal and resolver snapshots and
the recurring connectivity probes are unchanged.

## Isolated validation

Rust 1.81, one build job, locked offline release build. Run the network-monitor
test executable with `--include-ignored` inside `unshare -Urn` with loopback up
and `dbus-run-session` with `DBUS_SYSTEM_BUS_ADDRESS` set to the private
session address. The mock covers missing service and successful device and
IP config reads. Also exercised dumps with a dummy interface, a permanent
neighbour and a default route. No live NetworkManager, uplink or journal tests.

For 100 sequential sets of four IP diagnostics on isolated loopback, run
`--ignored isolated_dumps` with `BENCH_CLI=1` for the old command path and
unset for native. zsh `time` (`%U %S %E %M`) reported:

| Path | User + system CPU | Wall | Peak RSS |
| --- | ---: | ---: | ---: |
| ip | 0.32 + 0.74 s | 1.28 s | 10,624 KiB |
| rtnetlink | 0.01 + 0.03 s | 0.05 s | 10,504 KiB |

Single runs include the test harness. RSS is a peak, not summed across
processes. This excludes NetworkManager, journal reads and production
concurrency; the small RSS difference is inconclusive.
