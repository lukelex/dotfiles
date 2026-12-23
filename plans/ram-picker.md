# Application picker lookup memory

With `QS_BACKEND=rust`, `PickerLookup.qml` sends local lookups to
`qs_backend::picker`. The existing GTK-linked `qs-picker emoji` registers
GTK's English catalog. The other modes run in `qs-lookup`, so searching for
a symbol or converting text does not load GTK. Both exit after one request.
The same QML process owner handles cancellation, timeouts, debouncing and
emoji caching. File search keeps `fd` and its 100-result limit. Unicode and
Zeal retain only the best 50 and 12 matches respectively.

Build the release binaries together before enabling the Rust backend. The
desktop package list now includes libunistring (character names) and libplist
(XML and binary docset metadata). Selecting the Python backend restores the
existing helper commands. Exchange rates, dictionary, translation and the
OpenCode session adapter still use Python. No provider requests were made.

## Isolated measurements

Median of five fresh processes per cell on this host, Rust 1.81 release,
two build jobs. Linux `wait4` measured peak RSS and user plus system CPU time
for each invocation, including reaped child CPU. For file search, RSS is the
largest individual process peak, not the sum of simultaneous allocations.
These figures exclude Quickshell, the common outer timeout and any retained
QML data. They describe transient costs when the picker runs.

| Mode | Python KiB | Rust KiB | Python CPU ms | Rust CPU ms |
| --- | ---: | ---: | ---: | ---: |
| Emoji | 56,980 | 31,120 | 243.77 | 41.26 |
| Unicode | 12,980 | 5,636 | 168.41 | 24.52 |
| Zeal keywords | 13,928 | 4,592 | 31.67 | 1.29 |
| Zeal suggestions | 24,996 | 6,124 | 81.01 | 6.75 |
| Files | 23,900 | 23,820 | 81.82 | 9.72 |
| Base64 | 13,960 | 4,760 | 37.26 | 1.53 |
| Time zones | 17,052 | 4,908 | 59.73 | 2.82 |

File search had no meaningful peak RSS reduction. A separate run of the
same `fd` command alone peaked at 23,960 KiB. All seven benchmark queries
returned matching JSON. Additional comparisons covered 40 file extensions
and `U+4E00`.

Use an empty environment with a private HOME, XDG_CONFIG_HOME and
XDG_DATA_HOME, `PATH=/usr/bin`, `TZ=UTC`, `LANG=C.UTF-8` and
`GSETTINGS_BACKEND=memory`. Compare parsed stdout from `python3 -B
scripts/picker-{data,tools,zeal}.py MODE` and the release executable with
the same mode and one JSON line on stdin. Emoji and keyword discovery need
no input. The synthetic Test docset has `Array.map0` through `Array.map9999`
in SQLite `searchIndex(name TEXT)` and the search is `["test","arr mp"]`.
File search uses `file #` against 100 files named `file #0.txt` through
`file #99.txt`. The remaining inputs are `right arrow`, `encode 你好` and
`23:30 UTC to Tokyo`.

## Validation and boundaries

From `linux/config/quickshell/backend` run `cargo test --locked --release
--lib picker::` and `cargo test --locked --release --test picker`. The latter
compares CLI JSON against the Python helpers, including the full GTK catalog,
isolated SQLite docsets and temporary files (file cases need `/usr/bin/fd`).
The time tests cover date rollover and London DST folds and gaps. Focused
Node picker tests and Qt lint cover the reference helpers and changed QML.

Unicode versions can differ between libunistring, GLib and Python. The
algorithmic CJK ranges follow Unicode 16. Uncommon file suffixes can differ
between the MIME fallback tables. Zone discovery uses `/usr/share/zoneinfo`;
Python-specific timezone packages and custom search paths are outside the
tested setup. Zeal reads conventional `[docsets]` path entries. No live
desktop, service, hardware, network or personal data was used for validation.
