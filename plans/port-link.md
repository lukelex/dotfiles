# Wi-Fi link details

The Rust channel and `helper wifi` already use NetworkManager for frequency
and BSSID, then nl80211 for station rates. Keep that path and its partial
results. The separate QML radio read in compatibility mode now tries
`helper wifi-link` alongside the existing nmcli address read.

GET_SCAN reads cached BSS records without starting a scan. Require one
associated BSS on the requested interface and a complete dump. Match the
GET_STATION reply by interface and BSSID. Reuse the rate decoder (100 kbit/s
units, wide value preferred). Only publish a complete frequency/RX/TX set.
Missing binaries, incomplete data, multi-link associations, fractional MHz
and errors leave `iw dev … link` responsible for the entire radio result.
QML gives the helper two seconds and iw the remainder of four seconds;
adapter changes restart the read. Socket receive timeout stays at 500 ms.
No new polling, scan, configuration changes or network monitor integration.

## Synthetic checks

From `linux/config/quickshell/backend` with Rust 1.81 and `CARGO_BUILD_JOBS=1`:

```
cargo test --offline --locked --release --bin qs-backend wifi::
cargo build --offline --locked --release --bin qs-backend
```

The tests use synthetic netlink frames and a private D-Bus fixture.
QML lint and an isolated Node evaluation of the link exit handler cover
syntax and simulated success, malformed JSON, missing helper, expired
deadline, partial iw output and adapter replacement. No live kernel replies,
hardware, network, desktop sessions or rendering tested.

55 Node Wi-Fi and connectivity tests and six Rust Wi-Fi tests passed.
Timed the release test executable directly with `wifi::tests::bench_link
--ignored` and zsh `TIMEFMT='%U %S %M'`. For 200,000 iterations of a
33-record dump, rate decoding and JSON serialization: 0.23 s CPU, 12,968
KiB peak RSS. The existing QML text parser run in Node on 200,000 equivalent
three-line iw outputs took 0.28 s CPU, 60,388 KiB peak RSS. These are
separate runtime footprints and different stages of processing. They exclude
real iw, helper launches per read, sockets and Qt; no end-to-end savings
can be inferred.
