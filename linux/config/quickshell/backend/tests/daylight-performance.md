# Daylight wallpaper benchmark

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
