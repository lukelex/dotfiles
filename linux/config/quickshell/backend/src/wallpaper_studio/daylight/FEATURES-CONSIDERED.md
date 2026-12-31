# Daylight wallpaper: features considered

Daylight is a collection of illustrated still landscapes. A glance should
convey the time of day, season and weather. Someone working in front of
the desktop should be able to forget the wallpaper is changing.

This register covers the renderer, scene selection, transitions and power
policy. [Effect visibility](README.md) explains why a particular effect
may be absent. [Scene guidelines](../AGENTS.md) define the artwork and
performance requirements for changes.

## Decision summary

| Status | Features | Decision |
| --- | --- | --- |
| Implemented | Solar and lunar lighting, landscape materials, seasons, weather continuity, rare atmospheric effects | Keep the illustrated style and scheduled stills. |
| Implemented | Gallery, custom photos, midnight rotation, collections, weather weighting, mixed displays, power controls | Preserve explicit choices and independent controls. |
| Proposed next | Wind on water and reflections | Start with one landscape. Compare calm and windy frames before extending the effect. |
| Proposed | Wind on vegetation, cloud drift and rain | Evaluate separately. Wind speed is available; direction is missing from the shared snapshot. |
| Open decision | Season-aware midnight shuffle | Decide what “matching the season” means across hemispheres. |
| Experiment | Two-minute twilight updates on battery | Measure visual loss, CPU time and battery discharge before changing the default. |
| Deferred | Live geomagnetic activity, ice-crystal observations and vertical temperature profiles | Existing observations support illustrative approximations. Additional data sources need a separate decision. |
| Excluded by design | Continuous motion, lightning flashes, extra polling and always-running wallpaper workers | Preserve stillness, reduced motion and idle power use. |

Proposals describe possible work. They do not imply that a setting exists
or that every idea will ship.

## Implemented features

### Light, landscape and water

| Feature | Visible behavior | Scope and limits |
| --- | --- | --- |
| Local daylight | Sun position, sky gradients, twilight and warm low-angle light follow the local solar cycle. | Offline calculations use time and the configured location or system time zone. Choosing a landscape does not move the clock to that place. |
| Terrain lighting | Sun-facing slopes brighten, shaded faces retain depth and snowy summits catch alpenglow. | Preserve the skyline as lighting changes. Zhangjiajie’s pillars block direct light while gaps admit rays. |
| Moon and stars | Moon position, phase, illuminated limb, night brightness and stars respond to the sky. | Visible moonlight depends on phase, elevation and cloud cover. The dark part of the disc retains the sky behind it. |
| Landscape materials | Rock, forests, snow, shorelines and landmarks use scene-specific shapes, textures and palettes. | Geography stays anchored across refreshes, seasons and display crops. |
| Reflections | Water mirrors the landscape with ripple distortion, shoreline blending, local color and sun or moon highlights. | Terrain can block a glint. Alpine lake and Bora Bora use different moonlight trails. Foreground artwork must stay out of reflections where appropriate. |
| Custom photos | Local daylight adjusts the colors of a chosen image. | A photo has no built-in terrain geometry. Scene-specific features and ambient transitions apply to illustrated landscapes. |

### Weather and its recent history

**Dynamic weather** uses the shared Clock & weather reading. A missing or
stale reading falls back to astronomical lighting. Local history is
disposable, shared across displays and scoped to the observed location.
Previewing a condition must leave scheduled history untouched.

| Feature | Behavior over time |
| --- | --- |
| Cloud cover | Sky, direct light and landscape colors ease toward a new cover value over 30 minutes. A reversal starts from the interpolated value. |
| Rain and drizzle | Precipitation responds to the current reading immediately. Wet ground darkens and catches highlights. Dampness fades over 90 minutes from the last rain observation. |
| Snow and thaw | Snow accumulates and melts with temperature and sunlight. Sheltered slopes retain snow longer; meltwater can leave damp ground. |
| Fog and mist | Fog softens contrast. After it lifts, low mist lingers around valleys and water, clearing faster in sunlight and warming air. |
| Distant thunderstorms | `cloud-lightning` adds a stationary forked bolt and local cloud illumination behind the skyline. Water receives a softer glow. Ordinary rain has no bolt. |

### Occasional atmospheric effects

| Effect | Conditions | Fidelity limit |
| --- | --- | --- |
| Rainbow | Recent rain, returning sunlight and a low sun. The arc appears opposite the sun and fades within 45 minutes of the last rain reading. | Terrain can hide part or all of the arc. Snowmelt alone cannot trigger it. |
| Sun pillar | Fresh, humid, subzero conditions with a low, visible sun and clear or partly cloudy sky. | Surface readings approximate suspended ice crystals. The pillar attenuates as terrain hides the solar disc. |
| Aurora | Lofoten and Jökulsárlón on sufficiently dark nights. Cloud cover, twilight and moonlight reduce contrast. | A repeatable offline pattern blends active and quiet nights. It cannot predict actual aurora sightings. |
| Mountain inversion | Cool, humid mornings in Alpine lake, Mount Fuji, Milford Sound, Scottish Highlands, Geirangerfjord, Dolomites and Patagonia. | A shallow cloud layer sits behind the nearest ridges. Existing mist reduces its strength. Surface readings cannot establish an actual inversion. |

### Seasons and scene selection

**Seasonal variation** follows the depicted region. Southern Hemisphere
scenes use a shifted annual cycle. Overlapping seasonal windows soften
changes around year boundaries. Depending on the scene, they affect
foliage, blossom, snowlines, fields, water tint and frost. For example,
Fuji's cherry branch keeps its structure as the blossom changes, and the
Highlands gain late-summer heather. Local weather remains independent.

The gallery offers 19 illustrated landscapes, fullscreen previews and a
custom photo. Weather previews include clear skies, scattered clouds,
overcast, fog, rain and snow. The preview picker has no dedicated
thunderstorm choice. A preview cannot reproduce an entire weather history.

**Midnight rotation** advances once per local date, including after a
missed midnight. It replaces a custom photo at the next change. Sequential
rotation follows catalog order. Shuffle removes the current landscape
before drawing. Exclusions and favorites-only filtering apply within the
selected collection; at least two eligible scenes must remain.

| Collection | Included landscapes |
| --- | --- |
| Mountains | Alpine lake, Zhangjiajie, Lofoten, Mount Fuji, Dolomites, Milford Sound, Scottish Highlands, Fitz Roy (Patagonia), Geirangerfjord, Jökulsárlón |
| Tropical | Anse Source d’Argent, Iguazú Falls, Bora Bora |
| Forests | Alpine lake, Zhangjiajie, Milford Sound, Algonquin (Canada), Arashiyama |
| Coastal | Anse Source d’Argent, Lofoten, Reynisfjara, Bora Bora, Milford Sound, Geirangerfjord, Jökulsárlón |
| Deserts | Sossusvlei, Grand Canyon |

Collections overlap. The unrestricted catalog also includes Val d’Orcia,
Tuscany. The [catalog and selection rules](../daylight.rs) are authoritative.

**Weather-aware shuffle** is optional and independent of rendering the
weather. At the existing midnight draw, each eligible match has weight
three and every other eligible scene has weight one. With one match and
two other candidates, the probabilities are 60%, 20% and 20%. Missing,
stale or unknown weather gives every candidate equal weight.

| Reading | Preferred landscapes |
| --- | --- |
| Snow | Alpine lake, Mount Fuji, Dolomites |
| Fog | Zhangjiajie, Scottish Highlands, Milford Sound |
| Clear day or night | Anse Source d’Argent, Bora Bora, Val d’Orcia |
| Drizzle, rain or thunderstorm | Iguazú Falls, Arashiyama, Geirangerfjord |
| Cloudy or partly cloudy | Lofoten, Reynisfjara, Fitz Roy |

### Scheduling, displays and power

The renderer returns its next deadline. The scheduler checks whether the
deadline has arrived. A check does not necessarily produce a frame.

| Solar elevation | Normal time between stills |
| --- | ---: |
| Below −10° | 15 minutes |
| −10° through +10° | 1 minute |
| Above +10° and below +21° | 3 minutes |
| +21° and above | 10 minutes |

- The renderer can shorten an interval when the sun crosses into a faster
  range. Changes to the selected scene, weather or displays can also
  invalidate the previous frame.
- Optional **Ambient transitions** use six-second crossfades and small
  changes in clouds, mist, water and auroras. At night the interval can
  shorten to five minutes for aurora scenes or ten minutes for water.
  Battery power and Reduce motion suppress ambient transitions.
- **Pause on battery** suspends scheduled changes. Without a separate
  output rotation, active Daylight checks once a minute on battery and
  every 15 seconds on AC. Indefinite and battery pauses stop the rotation
  timer. A timed pause still needs a clock check to expire.
- Native output sizes are grouped so matching displays reuse one render.
  Explicit output overrides stay independent. The renderer bounds cache
  use, pixel counts and worker concurrency.

## Open proposals

### 1. Wind-responsive landscapes

**Why water first:** reflection distortion already exists and can be
adjusted without changing the composition. The same speed should produce
a different visual response on a sheltered lake and an exposed coast.

[WeatherService](../../../../WeatherService.qml) exposes wind speed.
[WallpaperLibrary](../../../../WallpaperLibrary.qml) currently forwards
condition, observation time, city, temperature and humidity. It does not
forward wind. The shared [weather snapshot](../../weather.rs) contains
speed only. Neither a direction nor a gust measurement can be inferred
from that value.

| Stage | Candidate behavior | Acceptance check |
| --- | --- | --- |
| Water and reflections | Start with Alpine lake. Reduce distortion in calm air, break reflections into shorter strokes in stronger wind and cap the effect. Compare against an exposed coast before expanding. | Preserve shorelines, reflected landmarks, glints and ice. Missing wind reproduces the existing frame; zero wind remains a valid calm reading. |
| Vegetation | Adjust small exposed tips, leaves or grass within the existing silhouette. | Trunks, branches and landmarks keep their position. No repeated swaying or extra frames. |
| Cloud drift | Let speed influence the distance between existing ambient samples. | Keep cloud cover and its 30-minute transition independent. Respect ambient, battery and reduced-motion controls. |
| Rain | Vary the slant of existing streaks within a narrow range. | Preserve rain intensity and wetness. Keep the illustrated direction unless a real direction and a scene orientation become available. |

Before implementation, verify provider units, normalize speed once, and
test equivalent metric and imperial readings. Treat missing, stale,
negative and non-finite inputs as unavailable. Check calm, moderate and
strong wind with identical scene, time and weather. Avoid repainting on
every speed fluctuation. Measure each stage separately.

### 2. Season-aware midnight shuffle

The existing seasonal setting changes artwork. It gives no scene a higher
chance of selection. The open choice is whether to favor landscapes that
match the user's local season or landscapes showing a distinctive regional
season, such as Fuji in blossom. Those goals diverge across hemispheres.

Before implementing, decide how seasonal and weather preferences combine.
Check a two-scene pool, overlapping matches, excluded favorites, opposite
hemispheres and the year boundary. Preserve a chance for every eligible
scene and keep the draw at midnight. Do not silently change the meaning
of the existing seasonal artwork switch.

### 3. Battery-only twilight cadence

The [power audit](../../../tests/daylight-power.md) measured 361 frames
in one simulated day at 45° N around the March equinox. The 229 one-minute
frames accounted for about 63% of renderer CPU time. Halving their frequency
could save roughly 30% of renderer CPU time in that workload. Actual
battery savings remain unknown.

Compare one-minute and two-minute updates on battery with AC unchanged.
Check the sun crossing a ridge, light between Zhangjiajie’s pillars,
twilight color changes, midnight rotation, resume and return to AC.
Measure total CPU, peak memory and frame count over identical solar days.
For battery discharge, alternate equal-duration enabled and paused runs at
fixed brightness and workload, including wallpaper application. Record
timer callbacks separately from hardware wakeups.

## Deferred and excluded approaches

- **Live geomagnetic data:** reconsider only if an existing trusted source
  can provide fresh readings with known location coverage and a clear
  offline fallback. The current artwork makes no forecast claim.
- **Direct atmospheric observations:** measuring a temperature inversion
  requires temperatures at different heights. Surface humidity and
  temperature alone cannot confirm ice crystals. Keep those effects
  illustrative unless suitable data becomes available.
- **Continuous animation and flashing lightning:** waves, precipitation,
  vegetation and lightning belong in still frames. Avoid loops, burst
  renders and brightness flashes that compete with desktop work.
- **Dedicated wallpaper feeds or services:** reuse the shared weather
  snapshot and current schedule. Avoid independent polling, extra timers,
  network requests and resident processes for individual effects.

## Evidence required for future changes

1. Save the preceding release and render matching isolated previews.
   Change one effect at a time. Include an active case and a control where
   it must disappear.
2. Inspect gallery and full-resolution frames at dawn, noon, dusk and
   night. Include seasonal extremes, portrait and ultrawide crops,
   occlusion, reflections, stale readings and disabled options.
3. Run focused Rust tests and wallpaper integration tests. Check unaffected
   gallery images against the saved release. Verify desktop behavior
   independently on X11 and Wayland when changing application or scheduling.
4. Extend the [budget workload](bench/budget.rs) to activate the effect.
   Compare 1080p, 4K and 5120×1440 against both the preceding build and
   fixed revision `c812e664`. The limits are 5% additional CPU, 2 MiB
   additional peak RSS and no extra idle wakeups. Investigate repeatable
   wall-time increases above 10%. See [benchmark instructions](../../../tests/daylight-performance.md).
5. Record results and remaining uncertainty. Update this register and the
   [visibility guide](README.md) when a proposal ships or its scope changes.
