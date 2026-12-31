# Daylight wallpaper scenes

Apply these rules to built-in landscapes and their shared renderer. Use
[Fuji](daylight/fuji.rs) as the reference for visual quality and rendering
cost. Give each location its own composition, palette and materials.

## Before editing

1. From `linux/config/quickshell/backend`, save a release `qs-wallpaper`
   baseline using [the benchmark instructions](../../tests/daylight-performance.md).
   Keep it outside the build directory. Render the existing scene first.
2. Pick a real viewpoint. Use reference photographs to study the skyline,
   landforms, scale and light. Identify the focal point, the shapes that
   make the place recognizable and where the eye can rest behind desktop UI.
3. Start with one scene. Keep location-specific work in its Rust module or
   artwork. Change shared rendering only when the effect belongs across scenes.

## Paint a recognizable place

- Block in the largest light and dark shapes first. At gallery size, the
  location should read from its silhouette, overlaps and proportions alone.
  Avoid repeating a centered valley, level shore and matching foregrounds.
- Give prominent forms internal structure. Follow gullies with snow, rock
  strata with ledges and field contours with furrows. Use irregular clusters
  and occasional scale cues such as trees, paths or buildings. Avoid uniform
  noise, identical spacing and visible repeats.
- Reserve the strongest edges and detail for the focal point and nearby
  objects. Reduce contrast, saturation and detail toward the horizon.
  Keep quiet areas even at full desktop resolution.
- Let sun and moon direction change which faces are lit. Keep shaded areas
  coherent under overcast skies. Respect occlusion: a hidden sun should lose
  its direct glint. Reflect the actual shoreline and break it into horizontal
  strokes appropriate to the water, distance and weather.
- Anchor geography and detail to scene coordinates. Use the existing `View`
  for crops and panoramas. Frame-relative elements are for near objects such
  as Fuji's cherry branch. Changing time, weather, resolution or season must
  preserve the underlying shapes, including branches when leaves fall.

## Keep rendering light

- The cumulative Daylight budget is fixed at `c812e664`. Do not move it
  without explicit approval. Run `cargo test --locked --lib daylight_budget
  -- --ignored --nocapture` from the backend before shipping renderer or
  scheduler changes. Both the fixed build and the preceding build must pass:
  at most 5% more CPU, 2 MiB more peak RSS and no additional idle wakeups.
  Offset excess cost before shipping. Extend the workload for any new
  conditional effect; always test the conditions which actually activate it.
- Preserve scheduled still frames, power controls and worker limits. Add no
  idle work, polling, animation loop, network request or resident process.
- Compute palettes and geometry once per frame, column or scanline. Reuse
  samples for reflections. Restrict expensive detail to visible regions and
  skip it entirely for other scenes. Prefer small indexed masks to extra
  full-frame buffers. Release scratch storage before encoding.
- Keep the default path cheap when seasons, weather or ambient changes are
  off. Do not trade more CPU or wakeups for a faster wall-clock result.

## Verify before handing off

Run from `linux/config/quickshell/backend`. This example renders a fixed
spring evening into an isolated cache. Substitute the target scene and use
separate cache directories for before and after; `daylightInspect` overwrites
its last preview.

```sh
cargo build --release --bin qs-wallpaper
cache=$(mktemp -d)
XDG_CACHE_HOME="$cache" target/release/qs-wallpaper daylightInspect \
  '{"source":"scene:fuji","time":1782064800000,"latitude":45,"longitude":0,"preview":true,"weather":"sun","seasonDate":"2026-04-11"}'
cargo test --lib wallpaper_studio::
node --test ../tests/wallpaper-power.test.cjs
```

- Inspect actual images at gallery size and full resolution. Compare matching
  inputs at noon, low sun, night and overcast or snow; include seasonal
  extremes and the defaults with `seasonDate` and `weather` omitted. Check
  portrait and ultrawide edges, reflections, clipping and repeated patterns.
  Use `daylightGallery` to check unaffected scenes against the baseline.
- Add focused Rust tests for shape, lighting or seasonal invariants. Use
  `scheduled_frames` for pixel-preserving changes. For intentional artwork
  changes, use `landscape_frames` (optionally set `DAYLIGHT_SCENES` to a
  comma-separated list of scene names). `fuji_frames` covers more seasons
  specifically for Fuji.
- Compare release builds at 1080p, 4K and 5120×1440. For new scenes, name a
  comparable existing scene. Report wall time, total CPU time and peak RSS
  per frame, separating default from seasonal results. Investigate repeatable
  increases above 5% CPU, 10% wall time or 2 MiB peak RSS at any resolution.
  Optimize or explain the tradeoff before expanding the change.
- Share matching previews, measurements and untested cases. CPU time is a
  proxy for energy use; only claim battery savings with power measurements.
  Leave live wallpaper selections untouched and remove temporary caches.
