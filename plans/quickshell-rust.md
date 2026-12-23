# Quickshell backend migration

Goal: reduce total desktop CPU time and private memory without losing events,
privacy indicators or supported actions. Rust is the startup default; Python
remains the reference and fallback. Build in `linux/config/quickshell/backend`.

## Standalone comparison

From that directory, run `cargo test --locked` (requires Node, Python,
python-gobject, dbus-daemon, jq, ImageMagick, pkg-config, and development files
for SQLite 3.35+, libudev, libdbus, libpulse, GIO and TLS-enabled libcurl 7.68 or newer).
`cargo build --release --locked` builds `qs-backend`, `qs-audio`, `qs-desktop`,
`qs-picker`, `qs-clipboard` and `network-monitor`. Keep `qs-picker` beside `qs-backend` for
screen sharing. The picker isolates GTK; the shared backend still links GIO
and PulseAudio for resident services. Run one command
at a time, stopping with Ctrl+C:

```sh
python3 run.py python webcam
python3 run.py rust webcam
python3 run.py python x11-input
python3 run.py rust x11-input
```

Webcam prints one JSON array per sample. X11 emits `changed` only for pointing
device topology changes. The launcher replaces itself so its PID
and memory measurements belong to the selected monitor. Neither controls QML.
For Bluetooth use `python3 -B benchmark.py --module bluetooth --seconds 13`
to compare on a private bus. `run.py python bluetooth` and `run.py rust bluetooth`
register on the configured system bus; run only one agent at a time.

## Port order and evidence required

1. **Direct webcam access** (`scripts/webcam-status.py` → `src/webcam.rs`).
   Snapshot, inotify and shared stream tests cover the one-second heartbeat,
   simulated unplug/replug, active consumers and fallback scans. Keep PipeWire
   in QML. The connector fixture stops the backend with SIGSTOP and verifies
   that the watchdog replaces it without starting capture.
2. **X11 input events** (`../system-settings/x11_input.py`, `watch`).
   Rust watcher and pointer-filter test implemented in `src/x11.rs`.
   The Xvfb fixture compares keyboard filtering, pointer disable/enable,
   creation, reattachment and server disconnect. Missing displays and Wayland
   are rejected. Physical hotplug remains a desktop check.
   Preserve `SystemPreferences.qml` refresh behavior. Do not start on Wayland.
   Rust uses XI2 for inventory and writes, XKB for keyboard repeat, and the
   same file lock and schema as Python for preference writes.
3. **Bluetooth agent** (`bluetooth-agent.py`). Standalone Rust port in
   `src/bluetooth.rs` and `src/bluetooth/prompts.rs`. Both agents run the same
   private-bus fixture for registration, scan sightings, connect/disconnect,
   prompts, invalid answers, partial failure, cancellation, EOF, multi-adapter
   discovery, the 60-second deadline, removal/reappearance, display-only prompts,
   forget, BlueZ owner loss and SIGTERM cleanup. Only device ownership, pairing
   status and adapter power are retained from the object tree.
4. **Storage** (`src/storage.rs`, `src/storage/watch.rs`). Rust inventory and
   actions use util-linux and udisksctl. Both implementations validate
   settings and coordinate udiskie through a common lock and PID file.
   `run.py python usb-storage` and `run.py rust usb-storage`
   read a snapshot. `target/release/qs-backend usb-storage watch` subscribes to
   UDisks2, mountinfo, fstab and preference changes until its pipe closes.
   Shared tests cover fixture actions, failures and snapshots; private-bus tests
   cover burst coalescing, atomic preference replacement and UDisks owner loss
   and recovery. Isolated tests cover mount namespace changes and automount
   startup. The watcher adds `diskSequence` as a decimal string. Capture it
   with the path and pass both to `usb-storage mount|unmount PATH SEQUENCE`.
   The path-only command remains for reference comparisons and cannot detect
   replacement at the same path. Start the watcher only while visible.

### Additional parity checks

Run from `linux/config/quickshell/backend`. The first command also runs in CI.
The mount test requires unprivileged namespaces. Discovery tests use a private
bus and take a minute each, so run them outside the Node wrapper's timeout.

```sh
cargo test --locked x11_virtual_devices -- --ignored  # Xvfb and xinput
cargo test --locked storage_mount_namespace -- --ignored
QS_TEST_DISCOVERY_DEADLINE=1 cargo test --locked bluetooth_private_bus
QS_TEST_DISCOVERY_DEADLINE=1 python3 -B ../tests/bluetooth-agent.test.py PrivateBusTests.test_discovery_deadline
```

Weather, timezone, wallpaper and settings commands are short-lived. Weather
shares cache files, refresh locking and cooldowns with Python. Credentials
travel over a private pipe. Timezone suggestions listen for local VPN changes
and recheck safety before and after lookup and before applying. Settings use
the schema exported by `build.rs`, guarded updates and atomic replacement.
`qs-desktop` takes JSON on stdin for the seven desktop settings pages.

## Combined monitor process

`target/release/qs-backend serve` starts with no subscriptions. It emits
`{"event":"ready","version":1}` and reads one JSON command per line (64 KiB
maximum). For example:

```json
{"op":"start","module":"webcam","generation":1}
{"op":"start","module":"usb-storage","generation":1}
{"op":"stop","module":"usb-storage","generation":1}
```

Each active monitor has its own blocking thread. The server tags output with
`module`, `generation`, `event` and `data`. A `data` frame contains the
module payload; `x11-input` sends `"ready"` then inventory snapshots. `bluetooth`
also accepts `op: "request"` with the existing agent command in `data`. Wait
for the agent's own ready payload before sending actions. USB requests carry
`{id, action, path, identity}`. IDs increase within a generation. Capture
`diskSequence` for a volume or `mountId` for an fstab target. Automount uses
`on` or `off` as its path. The worker sends a result followed by a fresh
inventory. A missing or stale identity fails before launching an action.

`displays` sends `ready` and `changed` invalidations. `headset`, `vpn`,
`open-effects` and `power-profile` wait for a request with `{id, fast}` and
return `{id, code, text, error}` on request and subsequent changes. A newer
request invalidates earlier observations. `fast` selects the pending VPN
confirmation interval. The same request protocol covers `timezone-safety`,
`system`, `brightness`, `night-light`, `inhibitors`, `i3-mode` and `i3-layout`.
The audio mixer uses `qs-audio audio-mixer [JSON]`
for snapshots and verified actions, with ordered channels and the same
identity tokens as the Python reference. `qs-audio audio-devices` reads
both device lists and defaults. Mutations resolve, write and confirm on
one connection. Connection failure permits a pactl fallback; a write
without confirmation is never replayed.

Wait for `stopped` or `failed` before restarting a module with a higher
generation. Ignore frames from old generations. `rejected` is a command
failure, not a worker exit. A malformed or oversized line emits `invalid`
without echoing its contents. EOF or termination closes all worker channels.

`tests/server.py` checks that a blocked inventory doesn't delay camera
heartbeats, failed X11 startup doesn't stop Bluetooth, stale requests cannot
stop a replacement agent, invalid frames are discarded and EOF shuts down.

### Four Rust monitors on X11

`python3 -B benchmark.py --module combined --seconds 61 --runs 3` compared
the separate Rust commands with `serve`, including startup, shutdown and
child CPU, on a private bus with an empty BlueZ fixture. These are medians,
not whole-shell measurements.

| Mode | CPU % | PSS KiB | Private KiB | Voluntary switches/s |
|---|---:|---:|---:|---:|
| Four processes | 1.245 | 2632 | 1152 | 1.93 |
| Combined | 1.280 | 1752 | 1660 | 2.05 |

PSS fell 33%. Private memory increased by 508 KiB; shared executable pages
can become private when only one process maps them. CPU ranges overlapped.
The same comparison with fewer active modules gave the following medians:

| `--profile` | Separate CPU % | Combined CPU % | Separate PSS KiB | Combined PSS KiB |
|---|---:|---:|---:|---:|
| `desktop` (webcam + X11) | 1.195 | 1.182 | 1698 | 1417 |
| `camera` (webcam only) | 1.154 | 1.218 | 1271 | 1373 |

The shared server cost 102 KiB extra PSS with a single subscription. These
were both X11 runs before the UVC idle check described below.

## Gate before connectors

- Run each fixture through both implementations. Compare decoded payloads,
  ordering, errors, exit behavior and recovery. Use Rust tests for event timing
  and watch loss. The locked Cargo suite runs in the Node CI job.
- Measure release builds under matching idle and active workloads for 10 minutes
  each, three times. Record CPU seconds and context switches with `pidstat`,
  PSS and private pages from `/proc/PID/smaps_rollup`, event latency and child
  process counts. Include child costs and compare medians. Investigate any CPU
  or memory regression before promotion. See the preliminary measurements below.
- Require all four modules to pass before changing QML. Validate the combined
  process with recorded event streams, bounded requests, per-module errors,
  restart snapshots and stale-response tests. No parallel action owners.

## Connector and rollout phase

Desktop resource sync builds the locked release when the config link is in
place. From `linux/config/quickshell`:

```sh
scripts/backend status    # configured selection (default: Rust)
scripts/backend build     # no restart
scripts/backend rust      # build, select Rust and restart an active service
scripts/backend rebuild   # rebuild and restart without changing selection
scripts/backend python    # roll back without invoking Cargo
```

The selector writes `quickshell.service.d/60-dotfiles-backend.conf` in the
user systemd config. The launcher falls back to Python if the selected binary
is absent. Runtime failures restart the selected backend without resubmitting
actions. `SystemPreferences` owns one shared process. Bluetooth and storage
subscribe on page activation; storage stays subscribed during an action.

Independent owners read the selection **on their next start**.
Switching Quickshell never restarts an active lock, idle supervision, keyboard
repeat, monitor automation or network diagnostics. Log out and back in to
switch all graphical owners. The selector also dispatches settings, USB
startup, wallpaper, appearance, idle warnings, night light and updates. For a
lingering user manager, restart `network-monitor.service` separately with
`systemctl --user try-restart network-monitor.service`. Rollback follows the
same rules. `status` reports the configured selection, not running processes.

| Owner | Rust path | Recovery and compatibility |
| --- | --- | --- |
| `dotfiles-idle.service` | `session-idle start`, `check` and owner; logind signals and child pidfds | Serialize environment handoff, reject a second live graphical session and restart the pair on X11 child loss. Pass the validated session ID to `xss-lock` because logind cannot infer it from a user service PID. |
| `dotfiles-lock.service` | `session-lock serve`, `client`, `ready`, `dim` | Require X11 readiness pipe EOF with a surviving locker or GetActive from hypridle on this compositor. The client retains the sleep inhibitor until readiness, then waits on the supervisor pidfd. |
| i3 keyboard repeat | XKB and inotify | Shared session lock, immediate correction after a reset or preference replacement, 60-second reconciliation. |
| Display automation | RandR, Hyprland socket, inotify and three-second kernel checks | Native discovery, profile edits, autorandr and kanshi management. Arm the independent guard before apply, enforce a 20-second monotonic deadline and verify actual outputs before Keep. Settings reads on invalidation, after writes and at 30 seconds (2 seconds without subscriptions). |
| `network-monitor.service` | Separate `network-monitor` executable so libcurl stays out of the shell | Five-second route, link, ICMP, IPv4 DNS and HTTPS probes; additional targets at 30 seconds. Preserve JSONL transitions, snapshot coalescing, lock, permissions and seven UTC backups. Native probe output is diagnostic text, not byte-identical CLI output. |

OpenEffects listens for bypass and owner changes without activating a stopped
daemon. Native UPower takes priority over firmware profile notifications.
HeadsetControl still provides USB battery readings, with hidraw events and
minute reconciliation. NetworkManager events trigger NordVPN status checks;
only the vendor CLI confirms the connection and destination. The 2/10-second
confirmation/visible fallback remains. Mixer and device views share a
`qs-audio subscribe` process in Rust mode; reconciliation slows from 5 to 30 seconds with
an active subscription. No live IDs are persisted.

The windowless connector fixture runs actual QML services with a private bus,
fixture storage and stubbed input writes. It covers page reopen, scan errors,
mount acknowledgement, process replacement and watchdog recovery. Run from
`backend` after building:

```sh
cargo test --locked quickshell_connectors -- --ignored
PYTHONPATH=$PWD dbus-run-session -- python3 -B tests/connectors.py target/release/qs-backend xcb
PYTHONPATH=$PWD dbus-run-session -- python3 -B tests/connectors.py target/release/qs-backend wayland
```

Append `600` to a platform command to measure three alternating runs of each
implementation with all applicable services active. This measures the fixture
and its process tree, excluding the rest of the desktop UI. Both implementations
passed the action, page and crash checks on Xvfb and nested Hyprland. Physical
hotplug, live pairing and measurements on a hardware-backed desktop remain
promotion checks.

### Rendered desktop fixture, X11

From `backend`, build the release executable, then run
`python3 -B tests/desktop.py 600 2` (seconds per run, screen count).
Requires Bubblewrap, Xvfb, xdpyinfo, i3, PipeWire and Quickshell. This runs the
real `shell.qml` with private X11, D-Bus, PipeWire, home and PID namespaces.
An injected readiness check verifies panel registration, geometry, preferences,
camera heartbeats and input monitoring. Process checks count monitor instances.
The two-screen case deliberately exercises duplicate X11 output names.
Three alternating 60-second runs per implementation (`tests/desktop.py 60 2`)
used a frozen config and release binaries so edits could not reload the
fixture. Median CPU fell **81.3%**, private memory **17.4%**, and PSS **13.6%**.

| Implementation | CPU % of one core | PSS KiB | Private KiB |
| --- | ---: | ---: | ---: |
| Python | 0.2704 | 102277 | 75496 |
| Rust | 0.0505 | 88370 | 62384 |

This is a closed-settings, software-rendered desktop without physical devices,
host processes or live network and power services. It measures the background
cost of the shell and children, not the cost of scanning a populated host
`/proc` with cameras attached. Use the host webcam benchmarks for that.

### Shortcut and idle optimization checks

Save the previous release `qs-backend` as `$old` before rebuilding. From
`backend`, run these Bubblewrap fixtures:

```sh
python3 -B tests/brightness_benchmark.py "$old" target/release/qs-backend
python3 -B tests/idle_probes.py "$old" target/release/qs-backend
python3 -B tests/desktop.py 12 1 "$old"
```

With fake libddcutil and sysfs, 100 alternating samples per binary gave median
DDC increment times of 118.6 → 57.0 ms and panel times of 185.4 → 59.4 ms.
The worker spans one shortcut invocation. The fixture checks one discovery
scan instead of three and a single write on simulated failure.

With sounds subscribed and no headset, effects daemon or firmware profile,
62 seconds produced 17 → 3 periodic replies, 21 → 3 voluntary context
switches and 7 → 5 backend threads. Voluntary switches are a proxy for
wakeups. Missing firmware retries back off to once per minute.

Single-screen desktop medians across three runs with the same frozen QML:

| Backend | Tree CPU % | Surviving thread CPU % | Voluntary switches/s | Threads | PSS KiB |
| --- | ---: | ---: | ---: | ---: | ---: |
| Python | 0.0887 | 0.0548 | 3.82 | 10 | 135502 |
| Previous Rust | 0.0885 | 0.0432 | 2.74 | 20 | 131938 |
| Updated Rust | 0.0884 | 0.0424 | 2.75 | 18 | 129919 |

These short runs show two fewer idle threads. Tree CPU was at the resolution
of one scheduler tick; CPU and memory differences need longer runs to confirm.

### Integrated service fixture, X11

Before the final webcam optimization, three 600-second runs per implementation via `tests/connectors.py` with
`xcb 600`, reversing the order each round.
Both settings pages stay active. The fixture stops its readiness timer before
sampling. CPU uses `/proc` ticks including reaped children; memory sums
`smaps_rollup` across the live tree. Medians, KiB and percent of one core:

| Implementation | CPU % | PSS | Private |
| --- | ---: | ---: | ---: |
| Python | 3.3999 | 105102 | 73830 |
| Rust | 1.2882 | 77300 | 48896 |

Rust reduced median CPU by 62.1%, PSS by 26.5% and private memory by 33.8%.
CPU ranged from 3.384–3.421% for Python and 1.280–1.296% for Rust.

The fixture includes Quickshell, its native services and four connectors,
but no rendered panels. It measures a visible storage page, not the typical
closed-settings desktop. Earlier 12-second runs measured 2.573% vs 1.066%
CPU; use the longer measurements for comparison.

### Extended comparison (2026-12-20)

Three alternating ten-minute runs per implementation after the webcam
optimization, before the additional shortcut ports. CPU is percent of one
core. Concurrent benchmarks shared executable pages, so compare PSS and
private memory within each pair. The XCB fixture logged portal warnings
about an occupied document mount. Its connector checks passed.

| Workload | Python → Rust CPU | PSS KiB | Private KiB |
| --- | ---: | ---: | ---: |
| Rendered dual screen | 0.2488 → 0.0501 | 112198 → 102841 | 94892 → 86044 |
| Active XCB services | 6.2531 → 0.2136 | 115370 → 88073 | 101752 → 75252 |
| Bluetooth idle | 0 → 0 | 16545 → 780 | 15676 → 308 |
| X11 input idle | 0 → 0 | 6408 → 724 | 6120 → 300 |
| Visible storage | 1.4689 → 0.0017 | — | 0 → 2372 between reads |

Storage emitted 240 → 1 snapshots; first output took 38.22 → 10.75 ms.
Bluetooth startup took 73.54 → 4.41 ms. Camera use interrupted the original
webcam and combined trials; those samples are excluded.

The replacement standalone webcam comparison used three alternating
600-second runs per implementation, with binaries frozen before the later
inventory cache change. Two isolated idle UVC nodes with host `/proc` gave
0.5380% → 0.0130% CPU, 6373 → 1703 KiB PSS and 46.82 → 11.17 ms to first
output. The separate 128-process active fixture gave 1.5395% → 0.9584% CPU,
7085 → 1557 KiB PSS and 97.98 → 14.83 ms to first output. These are
synthetic workloads; active run times varied substantially with host load.

The replacement `--isolated-camera --module combined --runs 3 --seconds 600`
trial compared four separate Rust processes (webcam, X11 input, Bluetooth,
USB storage) with one `serve` process. Two idle UVC fixtures shared the
host process tree. Median PSS fell 3760 → 2879 KiB (23.4%), while CPU rose
0.0168% → 0.0190% of one core and voluntary switches rose 1.075 → 1.338/s.
Private memory rose 1708 → 2852 KiB. Executable pages shared among separate
processes are excluded from private memory, so PSS better represents the
group's footprint. The shared process remains the default.

### Webcam inventory cache

Quiet heartbeats check `/dev` and video class directory modification times.
Refresh the inventory on a timestamp change, watch event or the four-second
deadline. Missing timestamps, incomplete metadata, missing watches, empty
inventories and active consumers disable reuse. Directory timestamps are
only hints; a missed change can wait until reconciliation.

Compared with `22184105`, three alternating nine-second idle trials per
build on host UVC devices reduced median warm CPU from 0.0181% to 0.0088%
of one core. Three concurrent pairs of `serve` processes subscribed only
to webcam for 13 seconds measured 0.01918% → 0.00732% across worker threads.
These short trials do not establish a memory or startup improvement.

Rejected a descriptor prefix filter and PID path buffer reuse. In 240
randomized rounds of `webcam-snapshot` with a mock viewer and host `/proc`,
the variants beat the final cache build in 129 and 128 rounds respectively;
another cache-only build won 124. Neither gain was distinguishable from
run-to-run variation.

### Shared probe costs

Compare frozen copies of `f189e018` and the optimized release with
`dbus-run-session -- python3 -B tests/worker_benchmark.py OLD NEW` from
the backend directory. Use separate executable inodes without other running
copies for PSS. Nine randomized rounds per build, nine subscriptions, 21
warmups and 200 measured requests per active worker. The other six workers
remain subscribed without requests. CPU sums thread scheduler time; system
readings use host procfs and sysfs. The missing i3 socket and private bus
exercise unavailable services, not successful desktop transactions.

| Metric | Before | After |
| --- | ---: | ---: |
| System CPU µs/request | 135.58 | 120.06 |
| i3 mode unavailable µs/request | 18.17 | 15.39 |
| OpenEffects absent µs/request | 33.30 | 29.65 |
| PSS KiB | 2804 | 2411 |
| Anonymous KiB | 564 | 556 |

Reversing build order gave 136.55 → 113.41, 18.98 → 15.11 and
33.13 → 29.56 µs, with PSS 2803 → 2408 KiB. Changes include typed probe
responses, buffered JSON writes, direct sysfs reads, skipping DRM connectors
and bounding glibc arenas in `serve`. Thin LTO with one codegen unit trades
longer builds and 76 KiB more anonymous memory than the intermediate build
for about 275 KiB less total PSS. The release rebuild took 68 seconds.
Settings describe/validate CPU was 1.44 → 1.40 / 1.37 → 1.30 ms; the
KMonad snapshot was 5.55 → 5.63 ms (nine batches of 35).

Stack poll arrays gave inconsistent results. A single allocator arena saved
another 8 KiB but slowed 500 concurrent four-probe batches from 82.3 to
87.2 ms median over twelve runs. Keep two arenas unless overridden through
`MALLOC_ARENA_MAX`.

### Lock widgets and fixed weather locations

Compared with `fa373974`, seven alternating batches of twelve read-only
host UPower queries per build, with a temporary ring cache, gave matching
labels and SVG. Median CPU ms per invocation including CLI children:

| Widget | Before → after | Reversed order, before → after |
| --- | ---: | ---: |
| Battery label | 12.43 → 1.47 | 11.16 → 1.38 |
| Battery ring | 13.77 → 1.66 | 11.35 → 1.44 |

Both use one system bus connection per invocation. An empty UPower
inventory is authoritative. Unsupported percentage formats, missing
properties and bus errors retain the CLI path.

Nine alternating batches of 24 cached notification renders with a synthetic
100-record history (512-byte bodies), mock converter and temporary HOME
gave 1.56 → 1.31 ms CPU for visible titles, 1.58 → 1.32 ms redacted and
1.18 → 1.01 ms hidden. Four records gave 1.15 → 1.12 ms. The renderer
retains only the first four eligible rows, consumes the remaining JSON
and skips history reads when preferences hide the widget.

An unchanged private fixed-city cache file now survives a snapshot instead
of being atomically replaced on every call. The response still uses the
current time for the configured city. Repeated CPU comparisons with a
40-slot forecast varied in direction; the measured gain is zero rewrites
instead of one per cached snapshot. Automatic location expiry is unchanged.

### Network worker comparison

The monitor reuses blocking ping workers, starting the gateway worker only
when a gateway exists. DNS uses the resolver's completion timestamp and a
private response channel for each request. Late replies cannot satisfy a
later query. Keep the four-second DNS budget and five-second sample period.

Four alternating release test processes per build, each taking five batches
of 200 `probes::sample` calls in `tests/network.py`'s private loopback
namespace without a listening HTTPS endpoint, measured 0.509 → 0.344 ms
process CPU per sample and 1700 → 1656 KiB anonymous memory. Reversing
order gave 0.496 → 0.355 ms and 1698 → 1654 KiB. A separate reusable sysfs
buffer gave no consistent improvement and was removed.

With the full `tests/network_tls.py` fixture below, two trials per release
in ABBA order averaged 3.59 → 3.55 ms warm CPU/sample and 3798 → 3770 KiB
private memory. This small CPU difference was within run-to-run variation.
Trust removal, recovery and address changes passed in all four runs.

### Audio switching

Compared with `2ae9abad`, switching queries one named device and its
direction's streams before and after setting the default. Both checks retain
the object serial and index. A failed move still checks the complete stream
inventory, even if the destination has since vanished.

```sh
PYTHONPATH=$PWD QS_AUDIO_BEFORE=/path/to/old/qs-audio QS_EXTRA_SINKS=24 \
  dbus-run-session -- python3 -B tests/service_benchmark.py --audio --runs 9
```

Private PipeWire, null sinks, one playback stream. Nine alternating batches
of twelve selections of the current default. Median helper CPU with two
sinks was 4.10 → 3.68 ms. With 26 sinks it was 5.53 → 3.82 ms and 5.24 →
3.82 ms on repetition. Wall time in the latter run was 11.30 → 8.79 ms.
Server CPU is excluded. Device and mixer reads varied in both directions;
in the last run they cost 4.67 → 4.89 and 4.85 → 5.04 ms. Moving JSON
subtrees instead of rebuilding them gave no consistent win and was dropped.

The fixture separately verifies playback migration and recording selection
and mute. Both builds left an explicitly targeted `pacat` recording on
its original monitor when switching to another monitor in the policy-only
fixture. Migration of a real microphone stream remains unverified.

Display automation retained its three-second check: a reused file buffer
won only two of four paired signature trials (nine batches of 300 checks
per trial, host DRM/lid state and temporary 4 KiB profile).

### Desktop helpers

`scripts/native` reads the same drop-in as `scripts/backend` and executes
`qs-backend helper NAME` or `qs-desktop theme`. The original Bash bodies
remain available with the Python selection or a missing executable. The
XDPH launcher uses the same selection for supervision; GTK presentation
stays in Python. Existing services pick up changes on their next start.
Neither a selection change nor a build stops a running lock or battery owner.

USB uses libudev and wakes at the earlier of one second after the last
event or three seconds after the first. BlueZ and i3 deliver changes by
signal and IPC. Emergency suspend checks a fresh UPower snapshot for a
present, discharging system battery at or below 5%, independently of the
shell. Explicit sleep requires lock readiness. The optional exposure meter
uses two V4L2 control reads per sample and closes the device between samples
to avoid keeping the privacy indicator active. It never starts capture.

The battery owner ignores device property changes outside the same `BAT`
paths it considers during enumeration. Device additions/removals and owner
changes still invalidate the inventory, and all signals can retry a failed
query. Two sets of five alternating private-bus runs replayed 100 mouse
percentage changes 5 ms apart with an empty battery inventory. Excluding
startup, median owner CPU from `/proc/PID/schedstat` fell 6.13 → 3.45 ms
and 6.02 → 3.19 ms. `EnumerateDevices` calls fell 100 → 0. Signal delivery
still wakes the owner. This measures a burst, not normal idle CPU.

From the backend directory:

```sh
PYTHONPATH=$PWD python3 -B tests/shortcut_benchmark.py --runs 3 --batch 10 --seconds 6
```

Private namespaces, mock devices, private bus, empty battery inventory,
absent camera, stub hardware commands, no network. Medians include the Bash
entry point, startup and child CPU. Each owner runs separately for six
seconds after 350 ms settling. Memory sums the process tree. Standalone
PSS includes code that other desktop owners normally share.

| Owner | CPU ms Bash → Rust | Anonymous KiB | PSS KiB |
| --- | ---: | ---: | ---: |
| USB notifications | 13.52 → 4.53 | 1480 → 308 | 2089 → 991 |
| Bluetooth notifications | 7.04 → 4.32 | 860 → 320 | 1080 → 1011 |
| Battery policy | 7.97 → 4.66 | 420 → 324 | 721 → 1168 |
| Workspace notifications | 4.00 → 4.38 | 800 → 304 | 1032 → 921 |
| Optional exposure meter | 55.92 → 4.69 | 468 → 300 | 787 → 1182 |

USB idle voluntary switches dropped from five per second to zero. The
battery run ends before the old 30-second timer repeats.

| Shortcut | CPU ms Bash → Rust |
| --- | ---: |
| Volume / microphone up | 68.34 → 5.30 / 74.13 → 6.71 |
| Panel up / keyboard read / external read | 61.06 → 6.34 / 2.87 → 2.12 / 7.26 → 4.19 |
| Firmware status / media toggle without playerctld | 1.43 → 2.10 / 2.06 → 2.78 |
| Theme toggle / night status / missing weather cache | 17.68 → 5.39 / 3.24 → 3.26 / 1.07 → 2.00 |
| Hyprland layout / focus mode | 6.98 → 4.94 / 10.72 → 4.16 |
| Screenshot / empty review inbox | 15.00 → 8.19 / 7.96 → 3.20 |

These measure orchestration costs. WirePlumber, DDC, NordVPN, GitHub CLI,
Fastfetch, screenshot and clipboard tools still provide their native operations.

## Additional service measurements (2026-12-19)

Run after the locked release build, from `linux/config/quickshell/backend`:

```sh
cargo test --locked desktop_owners_and_probes
cargo test --locked network_namespace -- --ignored
PYTHONPATH=$PWD dbus-run-session -- python3 -B tests/service_benchmark.py
PYTHONPATH=$PWD dbus-run-session -- python3 -B tests/service_benchmark.py --audio
PYTHONPATH=$PWD dbus-run-session -- python3 -B tests/service_benchmark.py --widgets
PYTHONPATH=$PWD dbus-run-session -- python3 -B tests/service_benchmark.py --startup --seconds 6
PYTHONPATH=$PWD dbus-run-session -- python3 -B tests/lock.py target/release/qs-backend --seconds 5
PYTHONPATH=$PWD dbus-run-session -- python3 -B tests/pages.py --runs 3
PYTHONPATH=$PWD python3 -B tests/monitors.py --runs 3
PYTHONPATH=$PWD python3 -B tests/service_benchmark.py --locking
# Also run service_benchmark.py with --telemetry, --settings, --weather and --power separately.
PYTHONPATH=$PWD PARENT_NET_NS=$(readlink /proc/self/ns/net) \
  PARENT_MOUNT_NS=$(readlink /proc/self/ns/mnt) \
  unshare --user --map-root-user --mount --net --propagation private \
  python3 -B tests/service_benchmark.py --network
```

Three alternating runs per implementation. The standalone measurements include
startup, 0.8 seconds settling, 11 seconds of monitoring, shutdown and reaped
child CPU. Memory is the owner's private memory at the end of the observation.
The idle fixture uses a private logind bus and stub children. Display automation
uses stub X11 commands with no live display. Networking uses loopback routes,
local name resolution and a refused HTTPS connection, with journal and nmcli
stubs. These are short comparisons, not sustained production CPU estimates.

| Owner | Python CPU ms | Rust CPU ms | Python private KiB | Rust private KiB |
| --- | ---: | ---: | ---: | ---: |
| Session idle | 113.09 | 8.51 | 6108 | 2320 |
| Display automation | 65.57 | 7.93 | 14040 | 2180 |
| Network diagnostics | 103.60 | 31.72 | 11152 | 3692 |
| Lock supervisor + client (5 s) | 137.36 | 35.00 | 12692 | 716 |
| Keyboard repeat (6 s, Xvfb) | 110.77 | 2.45 | 316 | 2408 |

The locked client made 20 recurring `systemctl` calls in five seconds vs
zero in Rust. Lock acquisition precedes dimming, audio and notification
cleanup. Optional rendering is bounded to two seconds, with black i3lock
or minimal Hyprlock fallback. Idle deferral is separate from explicit lock
and sleep. Resume cancels a deferred Rust request by removing its watched
runtime token. The standalone repeat owner costs more resident memory
than the sleeping shell but eliminates its five-second Python/xset loop;
between-read memory excludes the shell's transient children.

Follow-up on 2026-12-20: with the release binary shared by four live X11
owners, keyboard repeat used 464 KiB private. Bash plus its sleeping child
used 412 KiB on Xvfb. The original standalone result includes executable
pages charged to a single process.

Replacing the cached JSON field objects with typed settings records reduced
anonymous memory in the repeat owner from **448 to 392 KiB**. In five
alternating Xvfb runs, the four Rust processes together (idle, displays,
keyboard repeat and `serve` with webcam and X11 input) used 3937 → 3854 KiB
PSS and 1624 → 1516 KiB anonymous memory. These totals exclude the private
logind fixture, stub idle children and X server. The display commands used
a fixed one-output fixture. The executable grew by 34 KiB. Standalone repeat
PSS rose from 2263 to 2418 KiB in the same build comparison.

`settings validate` used 1.055 → 0.978 ms CPU and `settings describe`
1.363 → 1.169 ms (medians of five 55-command batches per build). The
description was byte-identical across builds.

The display page fixture ran for 6.5 seconds without changes. It made four
Python snapshot calls with the original timer versus one with the Rust event
source (204.65 vs 5.74 ms CPU including the initial read).

For the following table, `--queries` runs three batches of 30 requests each.
Values are medians of per-batch means. CLI fixtures isolate launch and parsing
costs; they do not measure physical USB, real VPN or audio server latency.
The effects service uses a private D-Bus peer. Rust worker memory is the
increment over an empty backend, measured separately per worker; shared
pages make these values non-additive. CLI-only paths retain no helper between
requests. An initial headset regression led to replacing the extra `timeout`
process with bounded pipe reads, pidfd deadlines and cancellation on close.

| Query | Legacy CPU ms | Rust CPU ms | Rust private increment KiB |
| --- | ---: | ---: | ---: |
| Mixer snapshot | 28.348 | 2.024 | 0 |
| OpenEffects | 1.411 | 0.097 | 304 |
| Headset battery | 1.402 | 1.065 | 332 |
| VPN status | 1.808 | 1.024 | 388 |
| Firmware power profile | 1.743 | 0.065 | 104 |

### Clipboard history (2026-12-22)

The shell and shortcut fallback use `scripts/backend run clipboard` with
`fallback` added for rofi/fuzzel. The Rust library owns the protocol, capture,
storage and restore. A separate `qs-clipboard` process keeps SQLite and private
clipboard bytes out of `serve` and can set a private umask without affecting
other workers. The original Python worker remains available for rollback and
missing builds. Both use `$XDG_STATE_HOME/dotfiles/clipboard/history.sqlite`,
the same content keys, pinned order and thumbnail files. File type search
terms for new entries come from `mime_guess` and can differ from Python's
host MIME database. No import or history rewrite is needed.

```sh
cargo test --locked --release --test clipboard
QS_CLIP_BENCH=1 cargo test --locked --release --test clipboard compare_workers -- --ignored --nocapture
```

Median of seven alternating rounds in temporary homes, Python → Rust:

| Metric | X11 commands | Wayland commands |
| --- | ---: | ---: |
| Empty worker PSS (KiB) | 11,469 → 1,408 | 11,752 → 1,416 |
| Empty anonymous memory (KiB) | 8,312 → 596 | 8,312 → 592 |
| Populated worker PSS (KiB) | 11,099 → 1,575 | 11,851 → 1,529 |
| Startup CPU (ms) | 41.00 → 2.51 | 41.81 → 2.30 |
| Capture CPU (ms/entry) | 5.95 → 3.67 | 5.95 → 3.51 |
| List CPU (µs/request) | 243 → 102 | 263 → 93 |

The benchmark invokes both workers directly. Startup includes configure and
shutdown. Capture includes child CPU for fixture commands and subtracts startup
over 32 distinct ~1 KiB text copies. Listing measures both worker threads over
100 requests for those 32 entries. Both command sets are simulated; these
figures exclude actual compositor transfers, images and the shell launcher.
A separate Xvfb check used real xclip and ImageMagick for byte-exact text
restoration and PNG thumbnail generation. Wayland hardware was not exercised.

### Lock media, GTK and notification updates (2026-12-22)

`qs-backend` supervises the chooser, validates XDPH handles and handles
cancellation. GTK now loads only for the companion chooser or its dependency
check. The portal entry point falls back to Python if either binary is missing.
Use release builds from before and after the split:

```sh
dbus-run-session -- python3 -B tests/worker_benchmark.py OLD NEW
PYTHONPATH=. dbus-run-session -- python3 -B tests/lock_media.py OLD NEW
```

Across two runs with reversed order, median anonymous memory for the
nine-worker fixture fell from 3,644–3,648 to 1,036–1,040 KiB. PSS fell from
9,651–10,330 to 2,368–2,642 KiB. Steady-state request CPU was similar.
Single-player lock media reads took 26.45 → 4.15 and 29.62 → 3.60 ms CPU
including children (seven batches of ten). With GTK still linked, the direct
MPRIS read alone took 24.81 and 23.28 ms. The fixture uses a private player
and real playerctl for the original build. Multiple players and incomplete
metadata continue through playerctl. Artwork remains local-file only.
Seven alternating batches of eight isolated lock reads also showed lower
startup CPU for DND (21.53 → 3.26 ms), audio (24.78 → 5.00 ms) and failed
unlock counts (23.50 → 5.11 ms). Audio and security used shell stand-ins
for wpctl and faillock; their actual tool costs are additional.

An isolated offscreen Quickshell history view with one 56-second-old entry
updated its clock 11 → 2 times over 10.5 seconds. Both displayed `1m` at
the end. The shared minute clock reconciles longer intervals, retention,
midnight and resume. This measures binding updates, not whole-desktop CPU.

`python3 -B tests/desktop.py 12 2 OLD` compared the same updated QML with
both Rust builds on isolated dual-screen Xvfb/i3. Across three short runs
per build, median PSS fell 139,497 → 133,960 KiB and private memory fell
114,260 → 111,520 KiB. CPU was 0.1771% → 0.0887% of one core, but thread
CPU was 0.0494% → 0.0542%. The sample is too short to establish a steady
CPU improvement. An earlier 60-second-per-run Python/Rust comparison used
the pre-split binary and cannot establish the impact of this change.

### Storage, Bluetooth and i3 events (2026-12-20)

Run from the backend with two frozen release executables:

```sh
dbus-run-session -- python3 -B tests/storage_benchmark.py OLD NEW
PYTHONPATH=. dbus-run-session -- python3 -B tests/bluez_benchmark.py OLD NEW
python3 -B tests/i3_benchmark.py OLD NEW
```

The storage watcher keeps the previous inventory for preference-only edits.
Eight successive changes to a temporary automount preference plus startup
used 67.5 → 9.3 ms CPU including children (five alternating trials, reversed
run 76.8 → 12.0 ms). Only startup reads the host inventory in the new run.
Actions still check identity, refresh after failures and discard the cache.
Mount, fstab, UDisks and queue overflow events still refresh inventory.

BlueZ filters GATT traffic at the bus and walks changed property names
without unpacking advertisement bytes. Seven alternating private-bus trials
of 2,000 signals each, median receiver CPU ms, excluding bus and sender:

| Receiver and signal | Before → after | Reversed run, before → after |
| --- | ---: | ---: |
| Pairing agent, unrelated GATT | 22.80 → 0.07 | 20.85 → 0.07 |
| Pairing agent, RSSI and manufacturer data | 27.53 → 23.91 | 25.38 → 19.50 |
| Notification listener, manufacturer data | 23.49 → 20.35 | 22.54 → 18.99 |

The agent installs two additional match rules when opened. Borrowing the
message paths and sender had no consistent separate CPU effect. Real radio
traffic and pairing were outside this fixture.

i3 layout and workspace listeners decode only the fields they consume.
Seven alternating runs of 100 synthetic events each, median process CPU
µs/event and anonymous KiB after the batch:

| Fixture | CPU before → after | Memory before → after |
| --- | ---: | ---: |
| Layout, 8 windows | 78.0 → 43.0 | 380 → 340 |
| Layout, 100 windows | 639.1 → 132.4 | 556 → 372 |
| Workspace, 8 windows | 33.4 → 3.8 | 360 → 308 |
| Workspace, 100 windows | 393.6 → 47.5 | 708 → 328 |

The workspace batch uses urgency changes and a final focus event as a
barrier, with no desktop notification process. Layout uses persistent
`serve` requests over a private i3 socket. Both runs showed gains at both
sizes; absolute CPU times varied with host load.

### Settings reads and validation (2026-12-20)

Run `python3 -B tests/settings_benchmark.py OLD NEW` from the backend with two
release directories. It checks responses before alternating builds. These are
median CPU ms per call including children, excluding work in D-Bus services.
Page reads use seven batches of eight; settings commands use nine batches of 40.

| Read | Previous Rust | Updated Rust |
| --- | ---: | ---: |
| Date and time | 9.559 | 3.420 |
| Startup apps | 5.877 | 3.129 |
| Updates | 12.982 | 11.407 |
| Appearance | 13.332 | 11.120 |
| Default apps | 7.404 | 7.692 |
| User environment | 1.568 | 1.772 |
| Validate | 1.197 | 1.132 |
| Describe | 1.271 | 1.199 |

Direct systemd reads retain command fallbacks. Appearance reads the theme
helper's state file directly. The desktop executable now loads libdbus even
on unrelated pages; the environment page consistently cost ~0.15–0.20 ms
more. Default apps also cost slightly more in the final runs. Smaller pacman
log reads, buffered output and moving JSON subtrees gave inconsistent results.

The build exports UI fields separately from validation rules. On private
Xvfb, nine alternating keyboard-repeat starts per build gave median anonymous
memory of 404 KiB originally, 384–388 KiB with the split, and 376–380 KiB
with typed notification rules. Borrowing strings alone reached 392 KiB.
PSS varied with executable sharing. The description stayed byte-identical,
with anonymous memory 396 → 364 KiB while blocked on a 4 KiB output pipe.

### Per-operation comparisons

Median CPU milliseconds per operation, legacy → locked release. Each cell
lists results in the order of the operations. These are isolated fixtures;
absolute times vary with host load. The private PipeWire measurements exclude
the server and policy daemons. Startup uses a private logind and fake systemctl;
USB enable/disable use a stub daemon and one simulated partition.

| Operations | Legacy ms | Rust ms |
| --- | ---: | ---: |
| Audio devices / mixer / default switch | 8.97 / 40.01 / 10.81 | 2.46 / 2.89 / 3.29 |
| System and temperatures / brightness / night light / inhibitors | 8.03 / 7.93 / 3.55 / 2.70 | 0.22 / 2.12 / 0.15 / 0.11 |
| i3 mode / layout / X11 inventory / timezone safety | 1.21 / 1.27 / 76.35 / 55.07 | 0.07 / 0.30 / 1.44 / 1.33 |
| Settings describe / patch / input apply | 76.37 / 59.20 / 68.20 | 2.45 / 1.81 / 10.01 |
| Idle config / night-light config / profile preview / speaker tone | 51.10 / 54.03 / 132.55 / 29.88 | 2.36 / 2.50 / 5.68 / 3.60 |
| Idle check / session startup / suppressed warning / resume | 28.57 / 34.44 / 66.30 / 78.37 | 1.22 / 7.79 / 3.73 / 2.31 |
| USB startup (disabled) / enable / disable | 30.61 / 49.88 / 44.25 | 1.36 / 5.22 / 2.11 |
| Battery warning / lower profile / power notification / brightness write | 64.98 / 8.81 / 6.10 / 13.45 | 1.18 / 2.68 / 2.59 / 5.24 |
| Weather refresh / cached | 86.16 / 85.37 | 6.33 / 1.73 |
| Date and time / startup apps / updates / environment | 73.37 / 67.74 / 68.88 / 58.81 | 11.78 / 7.03 / 8.00 / 3.26 |
| Appearance / default apps / network settings / wallpaper choose | 174.04 / 160.47 / 178.20 / 125.38 | 8.34 / 9.90 / 5.35 / 5.38 |
| X11 monitor snapshot / details / validation | 56.77 / 54.36 / 68.76 | 4.86 / 2.46 / 1.41 |
| Wayland monitor snapshot / details / validation | 76.05 / 69.44 / 68.87 | 3.53 / 1.31 / 1.15 |
| Hyprlock render pipeline / cached X11 backdrop | 107.96 / 13.96 | 17.41 / 8.02 |
| Lock template filter / notifications / battery / network | 53.28 / 23.98 / 12.35 / 1.79 | 2.61 / 1.47 / 3.55 / 1.44 |
| Lock VPN / audio / media / privacy / DND | 3.49 / 6.51 / 6.63 / 5.43 / 2.30 | 2.24 / 2.37 / 2.32 / 2.42 / 1.12 |
| Lock weather / security / keyboard locks / layout | 8.23 / 5.50 / 4.70 / 5.51 | 1.06 / 2.12 / 2.47 / 2.46 |
| Greeting / quote / battery ring / artwork | 2.21 / 2.74 / 17.79 / 8.76 | 1.35 / 1.32 / 4.06 / 2.66 |

With the audio panel open, both subscriptions recorded zero warm CPU.
Private memory was 632 KiB for pactl vs 1112 KiB for Rust. A follow-up
showed most of the difference was clean file-backed pages (108 vs 564 KiB);
anonymous memory measured 540 vs 564 KiB. A size-optimized build saved
only 60 KiB, so the normal release profile remains in use.

### Restart verification and network measurements (2026-12-20)

On the first X11 login checked after restart, Quickshell's shared helper,
idle supervision, display automation, keyboard repeat and network monitoring
were all running the release Rust executables. The Quickshell, idle and network
units reported zero restarts. `xss-lock` held the sleep inhibitor but failed
its session lookup by PID. After adding `--session` to both owners, the real
`xss-lock` running under the rebuilt Rust owner requested the delay inhibitor
and dispatched a private logind `Lock` signal to a stub locker on Xvfb.
The running owner was left in place; verify the updated invocation at next login.

The HTTPS probes now use libcurl's multi interface. Each request still does
a fresh address lookup, connection and TLS handshake. The parsed trust store
can be reused across samples when libcurl uses a single CA file. A change of
device, inode or change timestamp discards the cache. The private namespace
test checks successful probes, certificate removal and recovery, and a changed
address within the default DNS cache lifetime:

```sh
cargo test --locked --test parity -- network_ --ignored
PARENT_NET_NS=$(readlink /proc/self/ns/net) PARENT_MOUNT_NS=$(readlink /proc/self/ns/mnt) \
  unshare --user --map-root-user --mount --net --propagation private \
  python3 -B tests/network_tls.py /path/to/previous/network-monitor target/release/network-monitor
```

Three alternating runs per release binary, using local HTTPS, private hosts
and CA files, and two successful additional targets at startup. Each run
averages two subsequent five-second samples using the monitor's process CPU
clock. Medians exclude the server and initial diagnostic snapshot. The test
now also includes one refused target to check mixed results.

| Network monitor | CPU ms/sample | PSS KiB | Private KiB |
| --- | ---: | ---: | ---: |
| Separate libcurl handles | 10.37 | 6909 | 5312 |
| Shared libcurl multi handle | 4.38 | 5432 | 3864 |

Both connectors passed on Xvfb and nested Hyprland. Remaining rollout checks:
physical camera capture, Bluetooth pairing, USB mounting, input hotplug,
display changes, authentication and lock-before-suspend on both desktops.
Repeat the long rendered and active-page trials on the target hardware.

## Webcam: avoiding redundant scans

On this two-node UVC laptop, the optimized release met the **<0.1% idle
CPU** target in all three runs. Medians for the Rust command before and
after, alternating order. CPU is percent of one core after first output.

| Workload | CPU before | CPU after | First output before → after | RSS KiB before → after |
|---|---:|---:|---:|---:|
| Idle, 21 s | 1.2326% | 0.0181% | 66.5 → 9.1 ms | 3484 → 3464 |
| Mock viewer on host, 14 s | 6.4655% | 0.8879% | 66.1 → 11.9 ms | 3296 → 3404 |

`serve` also met the target including startup and shutdown: 0.0771% with
just webcam and 0.0748% with webcam plus X11 (three 21-second runs each,
`benchmark.measure_group`, all samples below 0.085%). These short trials
overlapped, so executable page sharing makes private/PSS comparisons
misleading. No memory improvement is claimed. The active case tests open
descriptors, not video capture or encoding.

Two costs dominated on this laptop. A `/proc` pass visited roughly 18,000
processes, including over 17,500 unreaped zombies. Even after removing that
cost, reading thousands of descriptor links every four seconds was above the
0.1% idle CPU goal. Caching descriptor numbers was still too slow and cannot
establish whether a reused descriptor points at a camera.

The Rust monitor keeps the one-second heartbeat, inotify watches and
four-second idle reconciliation. Startup, notifications (including overflow),
watch failure or replacement, and active consumers always trigger descriptor
scans. On an otherwise idle deadline it skips the scan only if **every**
capture node resolves to `uvcvideo` and reports `device/driver/module/refcnt`
as zero. Unknown drivers, built-in drivers without a count, malformed values
and nonzero references take the scan path. A nonzero count alone never lights
the indicator. Open metadata nodes and other module users can hold references.

Why zero works: Linux [UVC file operations](https://github.com/torvalds/linux/blob/master/drivers/media/usb/uvc/uvc_v4l2.c)
set the owner to `THIS_MODULE`. [V4L2 registration](https://github.com/torvalds/linux/blob/master/include/media/v4l2-dev.h)
passes that owner to the [character device](https://github.com/torvalds/linux/blob/master/drivers/media/v4l2-core/v4l2-dev.c).
[`chrdev_open`](https://github.com/torvalds/linux/blob/master/fs/char_dev.c)
pins the module through [final file release](https://github.com/torvalds/linux/blob/master/fs/file_table.c).
`O_PATH` handles bypass the driver and cannot capture. USB runtime suspend
is not an equivalent signal: opening a UVC file need not wake the hardware.

When scanning, enumerate live PIDs from the unified cgroup v2 hierarchy,
then check their actual `/proc/PID/fd` links. Fall back to walking `/proc`
if the PID view differs, a group cannot be read, descendant counts disagree,
or PID 1 or the monitor itself is missing. Process membership can change
during enumeration; the monitor never caches a negative result across scans.

Reproduce from `backend` using a saved pre-optimization binary. The active
case uses Bubblewrap to mount a regular file under a unique name in a mock
viewer's private `/dev`. It exercises the real host process tree without
opening hardware. The monitor cannot watch that private path, so it must
discover the consumer from descriptors alone.

```sh
python3 -B webcam_benchmark.py /path/to/previous/qs-backend --mode idle --seconds 21
python3 -B webcam_benchmark.py /path/to/previous/qs-backend --mode active --seconds 14
```

For long runs on a working desktop, use `benchmark.py --isolated-camera`
with `--module webcam` or `--module combined`. Bubblewrap mounts two
synthetic UVC capture nodes with zero module references and ordinary files
for inotify. It preserves the host process tree and freezes the release
executable for the duration of the comparison. The device names cannot
match normal `/dev/videoN` descriptors. The active webcam case still uses
the separate 128-process fixture. This measures the idle code path without
hardware sysfs latency. Omit the flag to measure the actual hardware;
the benchmark rejects a nonempty camera sample in either mode.

## Preliminary helper measurements (2026-12-19)

Run from `linux/config/quickshell/backend` after the release build:

```sh
python3 benchmark.py --seconds 61 --runs 3
python3 -B baselines.py
```

Linux 7.3.6-arch1-1. Median of three alternating-order runs per implementation.
CPU is scheduler runtime after the first sample as a percent of one core.
Memory is the median of heartbeat samples from smaps_rollup, in KiB.
First output includes startup and the initial scan.

| Webcam | First ms | CPU % | RSS | PSS | Private |
|---|---:|---:|---:|---:|---:|
| Idle Python | 84.3 | 1.514 | 14516 | 7296 | 6568 |
| Idle Rust | 48.2 | 0.968 | 2364 | 644 | 516 |
| Active fixture Python | 29.1 | 1.078 | 14248 | 6971 | 6304 |
| Active fixture Rust | 10.9 | 1.018 | 2332 | 579 | 484 |

Idle used the live process tree and two capture nodes with no direct users.
Active used a temporary process tree (128 processes, 8192 unrelated descriptors
and one simulated viewer). Python loads the fixture via runpy. Compare within
each workload only. Active CPU ranges overlap (Python 1.058–1.080%, Rust
1.006–1.156%). These initial idle results above 0.1% prompted the UVC
optimization described above.

### Follow-up: buffered webcam scans and X11 watcher

Webcam now reuses directory and link buffers and resolves descriptors relative
to the open fd directory. Repeating the 61-second comparison above gave:

| Webcam | First ms | CPU % | RSS | PSS | Private |
|---|---:|---:|---:|---:|---:|
| Idle Python | 79.3 | 1.535 | 14548 | 7242 | 6604 |
| Idle Rust | 46.5 | 0.914 | 2584 | 829 | 736 |
| Active fixture Python | 31.1 | 1.107 | 14248 | 6820 | 6304 |
| Active fixture Rust | 10.2 | 0.800 | 2460 | 670 | 612 |

The privacy reconciliation interval remained four seconds. Idle CPU was still
above target. The two Rust builds were measured separately, so the small
idle difference does not establish a speedup from buffering alone.

`python3 benchmark.py --module x11-input --seconds 13` ran three times per
implementation on X11. Both registered, recorded zero additional idle CPU
time and exited cleanly on pipe close. Medians in KiB:

| X11 watcher | RSS | PSS | Private |
|---|---:|---:|---:|
| Python | 14804 | 6703 | 6104 |
| Rust | 2528 | 693 | 604 |

Live hotplug and server disconnect still need verification.

### Bluetooth private bus

Three 13-second runs per agent on an empty mock BlueZ service. Readiness
includes agent registration. Both recorded zero additional idle CPU time.
No real discovery or pairing was performed. The mock service is excluded.

| Agent | Ready ms | RSS KiB | PSS KiB | Private KiB |
|---|---:|---:|---:|---:|
| Python | 84.6 | 32572 | 18128 | 15704 |
| Rust | 3.5 | 3684 | 1280 | 1200 |

### Storage page visible, no changes

`python3 -B benchmark.py --module usb-storage --seconds 15` used the same
read-only inventory for both implementations and checked decoded output.
Medians of three runs include startup and child CPU. Python models page open
plus a fresh helper every 2.5 seconds; Rust starts one standalone watcher.

| Implementation | First ms | CPU % | Outputs | Private KiB between reads |
|---|---:|---:|---:|---:|
| Python | 38.82 | 1.4906 | 6 | 0 |
| Rust | 11.58 | 0.0750 | 1 | 2228 |

Native preference reads removed the previous first-display regression.
The watcher retains memory while visible. Between-read memory excludes transient
helpers. Measure combined-process overhead separately before switching.

### Original Python baselines

- Existing X11 watcher: 6116 KiB private, 6793 KiB PSS, 14828 KiB RSS.
- Bluetooth agent registered on a private empty mock BlueZ bus: 15716 KiB
  private, 19167 KiB PSS, 32404 KiB RSS. Both watchers recorded zero additional
  scheduler time during one 13-second idle window. No active traffic measured.
- USB snapshot: median of 15 runs, 33.8 ms elapsed, 33.7 ms CPU including
  children, 16668 KiB peak RSS (largest process, not summed). At one snapshot
  per 2.5 seconds this projects to 1.35% of a core while visible.
