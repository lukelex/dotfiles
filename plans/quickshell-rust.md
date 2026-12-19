# Quickshell backend migration

Goal: reduce total desktop CPU time and private memory without losing events,
privacy indicators or supported actions. Python stays the reference and live
default. Build alongside it in `linux/config/quickshell/backend`.

## Standalone comparison

From that directory, run `cargo test --locked` (requires Node, Python,
python-gobject, dbus-daemon, pkg-config and libdbus development files).
`cargo build --release --locked` builds the comparison binary. Run one command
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
   Keep describe/apply and locked preference writes with the existing helper.
3. **Bluetooth agent** (`bluetooth-agent.py`). Standalone Rust port in
   `src/bluetooth.rs` and `src/bluetooth/prompts.rs`. Both agents run the same
   private-bus fixture for registration, scan sightings, connect/disconnect,
   prompts, invalid answers, partial failure, cancellation, EOF, multi-adapter
   discovery, the 60-second deadline, removal/reappearance, display-only prompts,
   forget, BlueZ owner loss and SIGTERM cleanup. Only device ownership, pairing
   status and adapter power are retained from the object tree.
4. **Storage** (`src/storage.rs`, `src/storage/watch.rs`). Rust inventory and
   actions use util-linux and udisksctl. Shared Python owns validated settings
   and udiskie lifecycle. `run.py python usb-storage` and `run.py rust usb-storage`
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

Keep infrequent weather, timezone, wallpaper and settings actions in place.
Profile audio, connectivity, VPN and power timers separately; prefer native
Quickshell signals to duplicating subscriptions in Rust.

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
standalone payload; `x11-input` sends `"ready"` then `"changed"`. `bluetooth`
also accepts `op: "request"` with the existing agent command in `data`. Wait
for the agent's own ready payload before sending actions. USB requests carry
`{id, action, path, identity}`. IDs increase within a generation. Capture
`diskSequence` for a volume or `mountId` for an fstab target. Automount uses
`on` or `off` as its path. The worker sends a result followed by a fresh
inventory. A missing or stale identity fails before launching an action.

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
scripts/backend status    # configured selection (default: Python)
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
All six five-second two-screen smoke runs passed after fixing the duplicate
registry keys. Median private memory was 88168 KiB (Python) vs 76956 KiB
(Rust); the CPU tick counts were too small to compare.

This is a closed-settings, software-rendered desktop without physical devices,
host processes or live network and power services. It measures the background
cost of the shell and children, not the cost of scanning a populated host
`/proc` with cameras attached. Use the host webcam benchmarks for that.

### Integrated service fixture, X11

Three 600-second runs per implementation via `tests/connectors.py` with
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

`python3 -B benchmark.py --module usb-storage --seconds 30` used the same
read-only inventory for both implementations and checked decoded output.
Medians of three runs include startup and child CPU. Python models page open
plus a fresh helper every 2.5 seconds; Rust starts one standalone watcher.

| Implementation | First ms | CPU % | Outputs | Private KiB between reads |
|---|---:|---:|---:|---:|
| Python | 36.2 | 1.560 | 12 | 0 |
| Rust | 51.2 | 0.170 | 1 | 1444 |

The watcher saves CPU over repeated reads but costs 15 ms on first display
and retains memory while visible. Between-read memory excludes transient
helpers. Measure combined-process overhead separately before switching.

### Original Python baselines

- Existing X11 watcher: 6116 KiB private, 6793 KiB PSS, 14828 KiB RSS.
- Bluetooth agent registered on a private empty mock BlueZ bus: 15716 KiB
  private, 19167 KiB PSS, 32404 KiB RSS. Both watchers recorded zero additional
  scheduler time during one 13-second idle window. No active traffic measured.
- USB snapshot: median of 15 runs, 33.8 ms elapsed, 33.7 ms CPU including
  children, 16668 KiB peak RSS (largest process, not summed). At one snapshot
  per 2.5 seconds this projects to 1.35% of a core while visible.
