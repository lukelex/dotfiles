# Daylight wallpaper power audit

Measured on 2026-12-30 on X11 with the laptop discharging. The tests used
an isolated Quickshell instance and a temporary renderer cache. The live
wallpaper and power policy stayed unchanged.

## Idle scheduler

In a temporary copy of `WallpaperLibrary.qml`, log `objectName` and
`Date.now()` in the rotation timer's `onTriggered` before `rotateIfDue()`.
Run five instances together with `qs -p` in a separate `ShellRoot`, with
`mode: "daylight"`, an empty folder, `browsing: false` and `applying: true`
to exercise the timer without launching a render. Start counting 500 ms
after startup. Count triggers directly: `rotateIfDue` and `checkRule` can
both update `now` in the same callback.

| Configuration | Triggers in 63 s | Checks/hour at steady state |
| --- | ---: | ---: |
| AC | 4 | 240 |
| Battery | 1 | 60 |
| Battery with a separate five-minute output rotation | 4 | 240 |
| Battery with pause on battery enabled | 0 | 0 |
| Indefinite pause | 0 | 0 |

The shared main thread used 3.13 ms CPU over 63 s across all five instances
including logging (`/proc/PID/schedstat`, first field). The callbacks grouped
into four time slots. These are application timer counts; hardware wakeups
cannot be inferred from them. Independent weather refreshes, the compositor
and other shell components are outside this probe.

## Full-day renderer replay

Copy the release `qs-wallpaper` executable to a temporary directory and
set `XDG_CACHE_HOME` to that directory and `DISPLAY` to an empty string.
Starting with the following `daylight` argument, run a fresh process per
frame, replacing `time` with the returned `next` until it reaches
`1774051200000`. Repeat with 3840×2160. Sum child user and system CPU time
and record maximum child RSS with `getrusage(RUSAGE_CHILDREN)`.

```json
{"time":1773964800000,"latitude":45,"longitude":0,"scheduled":true,"preview":false,"source":"","displays":[{"name":"TEST","width":1920,"height":1080}]}
```

This models Alpine Lake on March 20 at 45° N, with no weather changes,
ambient transitions or pauses. Both runs produced 361 stills. The 229
one-minute frames near sunrise and sunset used 63% of CPU time. Other
intervals were 3 minutes (43), 10 minutes (47), 15 minutes (40), and
two shortened intervals crossing solar thresholds.

| Resolution | Replay elapsed | CPU per simulated day | Mean share of one core over 24 h | Peak RSS |
| --- | ---: | ---: | ---: | ---: |
| 1920×1080 | 18.56 s | 41.18 s | 0.048% | 23.1 MiB |
| 3840×2160 | 50.86 s | 139.39 s | 0.161% | 48.7 MiB |

These numbers cover rendering and PNG publication. They exclude applying
each wallpaper, display power, other resolutions, weather changes and
resume events. Continuous replay also changes CPU frequency and cache use
compared with spacing the frames out over a real day.

## Battery readings

In a separate replay, read `/sys/class/power_supply/BAT0/energy_now` at
each window boundary. The battery reported 44.29 Wh full capacity.

| Window | Seconds | Whole-system discharge |
| --- | ---: | ---: |
| Before | 30.03 | 60 mWh |
| 1080p replay | 17.28 | 110 mWh |
| Between runs | 30.03 | 170 mWh |
| 4K replay | 49.83 | 440 mWh |
| After | 30.01 | 190 mWh |

Background power ranged from 7.2 to 22.8 W outside replay. The package
energy counter was unreadable with the session's permissions. The battery
samples cannot isolate the wallpaper's daily energy cost. A controlled
comparison would alternate equal-duration paused and enabled windows at
fixed brightness and workload, including application of the frames.

The largest measured opportunity is the one-minute twilight cadence.
Compare a two-minute battery-only cadence against the current one before
changing defaults, especially around sunrise, sunset and terrain occlusion.
