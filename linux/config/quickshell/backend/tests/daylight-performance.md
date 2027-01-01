# Daylight wallpaper benchmark

These measurements and commands describe the former in-tree renderer.
Current release checks run in [Dayridge](https://github.com/lukelex/dayridge).

## Historical release check

From `linux/config/quickshell/backend` in a checkout with full Git history:

```sh
cargo test --locked --lib daylight_budget -- --ignored --nocapture
```

The cumulative reference is `c812e664f5d8f8e9c5ca2abc34ba3b4489938341`.
Changing it requires explicit approval. The second reference is the previous
commit (`HEAD` for tracked local Quickshell edits, `HEAD^` for a clean
checkout, the target branch for CI's PR merge commit). Each comparison
is independent. Even a small change must be
optimized before shipping if the combined cost exceeds the fixed limit.
Historical builds come from Git archives, so `DAYLIGHT_BASELINE` and
`DAYLIGHT_BIN` cannot override the gate.

The gate compares scheduled dawn, noon, dusk, full moon and winter moon frames for
each built-in scene at 1920×1080, 3840×2160 and 5120×1440. Each case gets
six alternating pairs. A breach gets twelve more pairs and the final
decision uses all eighteen. The median paired CPU ratio must be at most
1.05 and the median difference in peak RSS at most 2048 KiB. An earlier
next-frame deadline fails even once. Identical executables need no timing
comparison. Run on an otherwise idle machine; the full matrix takes minutes.

The gate also replays 24 hours of `next_frame` decisions without painting
images. Both ambient settings are checked for every scene, even when the
executables are identical. The limits below come from `c812e664` at zero
longitude, starting at midnight UTC. The ambient columns show the limits
for scenes with moving water and auroras; other scenes keep the normal
limit. These counts exclude weather changes, user actions and resume events.

| Date | Latitude | Normal | Ambient water | Ambient aurora |
| --- | ---: | ---: | ---: | ---: |
| 2026-03-20 | 45° N | 361 | 382 | 443 |
| 2026-06-21 | 0° | 305 | 326 | 389 |
| 2026-06-21 | 68° N | 605 | 605 | 605 |
| 2026-12-21 | 68° N | 512 | 544 | 644 |
| 2026-12-21 | 45° S | 415 | 427 | 463 |

Run `cargo test --locked --lib daylight_budget_daily_frames` for the
schedule check alone. A change that adds frames fails even when each
individual frame stays within its CPU budget.

The same thresholds apply separately to 11 additional scene and weather
combinations at all three resolutions:

| Scene | Conditions |
| --- | --- |
| Alpine Lake | Fog, morning inversion, clearing clouds |
| Fuji | Accumulating snow, sun pillar |
| Milford Sound | Mist after fog, rainbow after rain |
| Bora Bora | Rain, increasing cloud cover |
| Lofoten and Jökulsárlón | Active aurora in each scene |

Each case has isolated caches. For transitions, an earlier observation
is written before timing each frame. `weather_cases_activate_the_expected_effects`
checks that the fixtures meet the effect conditions even when the release
binaries are identical. Add new conditional effects to both checks.

## Idle callbacks and energy

In addition to comparing the QML timer definitions, CI runs
`node --test ../tests/daylight-idle.cjs` with Quickshell installed.
It counts actual rotation timer callbacks over 63.5 seconds in an isolated
offscreen instance. Expect four on AC, one on battery, four on battery
with a separate five-minute output rotation, and zero during either
indefinite pause or pause on battery. The test blocks wallpaper application.
It does not count unrelated kernel wakeups, compositor work or hardware
power-state transitions.

To replay the 11 weather cases three times at each resolution, run:

```sh
cargo build --locked --release --bin qs-wallpaper
DAYLIGHT_BATTERY=/sys/class/power_supply/BAT0 cargo test --locked --lib weather_replay -- --ignored --nocapture
```

Omit `DAYLIGHT_BATTERY` for CPU and peak RSS alone. With it set, the
battery must expose `energy_now` in µWh and report `Discharging` at both
boundaries. The delta covers the whole machine during a burst of 99 frames.
Background load and battery gauge resolution can dominate the reading.
This is a diagnostic, not a daily wallpaper energy estimate or a CI limit.
See the [power audit](daylight-power.md) for a full-day schedule replay
and the measured variability of background discharge.

## Exploratory benchmarks

From `linux/config/quickshell/backend`, save the release executable before
editing the renderer, rebuild after editing, then compare:

```sh
cargo build --release --bin qs-wallpaper
cp target/release/qs-wallpaper /tmp/opencode/daylight-before
# Make renderer changes here.
cargo build --release --bin qs-wallpaper
DAYLIGHT_BASELINE=/tmp/opencode/daylight-before cargo test --lib scheduled_frames -- --ignored --nocapture
```

Without `DAYLIGHT_BASELINE` the test measures only the current build. Use
`DAYLIGHT_BIN` for a nonstandard build location. The benchmark launches a
fresh process per frame in a temporary cache with no X display. Each scene
gets two scheduled renders ten minutes apart. The second can reuse its
illustration, but must still compute the new lighting and encode a new PNG.
Cold here means a different scene or resolution in the illustration cache;
the OS file cache is left alone.

Each CSV row includes wall time through process exit, user plus system CPU
time across workers, and Linux peak RSS. Decoding and comparing RGB bytes
happens outside the timer. These measurements include monitor fallback,
rendering, encoding and atomic publication of the cache file. They exclude
applying the image, compositor work and the optional six-second fade.

## Comparing intentional artwork changes

Use `landscape_frames` when a new illustration is expected to change pixels:

```sh
DAYLIGHT_BASELINE=/tmp/opencode/daylight-before cargo test --lib landscape_frames -- --ignored --nocapture
```

Set `DAYLIGHT_SCENES=alpine,lofoten` to narrow the comparison to specific
gallery entries. The test runs each scene at default noon and in low October
sun with seasonal colors, twice per resolution, reversing build order on
the second pass. The binaries have separate caches. Pass 0 at noon includes
initial SVG rasterization, so compare it separately from warm frames when
investigating an illustration. Set `DAYLIGHT_WEATHER=1` to run July clouds
and January snow instead. Keep both builds fixed throughout each run.

### Landscape collection

The baseline was a saved release build with the new Fuji scene and the
previous artwork for the other 18 scenes. The second build also includes
the snow accumulation changes in `c6938c6b`. A small `wait4` runner used
the requests and ordering above to avoid inheriting the test process's
peak memory at 1080p. The table gives the mean per frame for the 18 changed
scenes, with two passes per build and condition (864 processes total).
Each scene has equal weight. The October sample uses the same June solar
clock as the default, shifted six hours earlier, with `seasonDate` set to
October 17 to exercise foliage changes.

| Resolution | Condition | Wall ms, before → after | CPU ms, before → after | Peak MiB, before → after |
| --- | --- | ---: | ---: | ---: |
| 1920×1080 | Default | 92.7 → 83.3 | 208.0 → 180.1 | 25.8 → 25.9 |
| 1920×1080 | October | 69.7 → 62.0 | 168.9 → 141.4 | 24.6 → 24.6 |
| 1920×1080 | Clouds | 92.9 → 84.4 | 231.2 → 198.9 | 25.7 → 25.8 |
| 1920×1080 | Snow | 153.3 → 86.1 | 310.5 → 238.3 | 24.6 → 24.7 |
| 3840×2160 | Default | 242.0 → 217.0 | 782.1 → 627.2 | 58.1 → 57.8 |
| 3840×2160 | October | 188.3 → 162.4 | 627.3 → 482.4 | 56.4 → 55.7 |
| 3840×2160 | Clouds | 219.5 → 187.4 | 791.6 → 627.1 | 58.1 → 58.0 |
| 3840×2160 | Snow | 251.3 → 197.8 | 1107.9 → 796.3 | 56.7 → 56.6 |
| 5120×1440 | Default | 204.4 → 192.8 | 636.2 → 544.7 | 53.3 → 53.1 |
| 5120×1440 | October | 167.9 → 150.4 | 540.7 → 445.8 | 51.5 → 51.1 |
| 5120×1440 | Clouds | 215.9 → 186.4 | 747.5 → 615.7 | 53.2 → 53.2 |
| 5120×1440 | Snow | 250.1 → 198.7 | 1064.5 → 780.2 | 52.0 → 52.1 |

One 1932 ms baseline render of Jökulsárlón inflates the 1080p snow wall
time above. Four extra paired passes for that scene averaged 72.9 → 67.7 ms.
The review thresholds were exceeded by Alpine and Sossusvlei at 5120×1440
and Jökulsárlón at 1080p. None repeated in four additional paired passes.

Clear water reuses the RGB rows above the shore, keeping the extra pass
within the output buffer. Fog and precipitation need separate shading so
the weather in front of the camera does not appear in the reflection.
Broad terrain colors and clouds are interpolated along each scanline;
silhouettes and foreground masks retain the output resolution. Worker
limits and the adaptive scheduler are unchanged. With a meadow replacing
the lake, the Dolomites scene now qualifies for the ordinary 15-minute
night interval even with ambient effects enabled. These timings measure
rendering cost and do not measure battery discharge.

## Fuji illustration

For an intentional change to Fuji's artwork, use the paired benchmark
instead of the pixel equality check:

```sh
DAYLIGHT_BASELINE=/tmp/opencode/daylight-before cargo test --lib fuji_frames -- --ignored --nocapture
```

Each release binary renders the default midday scene, spring sun, winter
snow, summer clouds and an autumn night four times per resolution. The
benchmark alternates which binary runs first. These are equally weighted
samples, not an estimate of daily battery use.

Compared with `e5aa9717`, a separate small `wait4` runner using the same
requests measured these means across 20 frames per build and resolution.
Using a small parent avoids counting the Rust test runner's pre-exec memory
in the 1080p peak RSS.

| Resolution | Wall ms, before → after | CPU ms, before → after | Peak MiB, before → after |
| --- | ---: | ---: | ---: |
| 1920×1080 | 64.7 → 58.0 | 173.8 → 137.4 | 22.2 → 22.7 |
| 3840×2160 | 190.0 → 165.0 | 730.3 → 559.5 | 47.3 → 48.4 |
| 5120×1440 | 192.6 → 154.6 | 710.0 → 507.4 | 43.3 → 43.7 |

Most savings came from replacing per-pixel seasonal foliage and branch work.
With seasons disabled at midday, 1080p CPU time went from 110 to 114 ms
and 4K from 439 to 445 ms. The cherry uses a temporary indexed image in
one corner and is released before PNG encoding. Refresh intervals and worker
limits are unchanged.

## Results against the renderer from `60a039a8`

One paired run per scene, resolution and pass, averaged across 15 scenes.
Times depend on host load and CPU frequency; compare paired runs, not
absolute timings from separate sessions. All 90 decoded images matched.

| Resolution | Pass | Wall ms, before → after | CPU ms, before → after | Peak MiB, before → after |
| --- | --- | ---: | ---: | ---: |
| 1920×1080 | First | 477 → 123 | 421 → 267 | 45 → 34 |
| 1920×1080 | Next | 468 → 84 | 411 → 202 | 45 → 32 |
| 3840×2160 | First | 957 → 226 | 921 → 723 | 123 → 59 |
| 3840×2160 | Next | 962 → 159 | 923 → 536 | 123 → 56 |
| 5120×1440 | First | 834 → 200 | 802 → 622 | 111 → 54 |
| 5120×1440 | Next | 828 → 141 | 795 → 452 | 111 → 50 |

The four illustrated scenes cache the displaced artwork and original alpha
plane. The two largest scheduled output slots can each retain up to 48 MiB
of pixel data. The cache is optional: a miss rebuilds from the embedded SVG.
At 4K Zhangjiajie took 510 ms on first render and 204 ms on the next one,
versus 1649 and 1675 ms before.

In a separate worker-count sweep on the 14-logical-CPU host, raising the
limit from six to twelve saved 21–34 ms on three warm 4K scenes but cost
110–170 ms more CPU per frame. Ten to twelve changed wall time by at most
6 ms. The renderer caps shading at six workers, including the caller, and
uses fewer on smaller systems and frames. Workers exit after rendering.
