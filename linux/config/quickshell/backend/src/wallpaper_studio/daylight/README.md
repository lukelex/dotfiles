# Daylight wallpaper effects

See [Features considered](FEATURES-CONSIDERED.md) for the full inventory,
open decisions, tradeoffs and verification criteria.

All four atmospheric effects on the original roadmap are implemented:
rainbows, sun pillars, auroras and mountain inversions. Their visibility
depends on the scene and conditions.

## Missing or limited effects

| Effect | Current behavior | What is missing |
| --- | --- | --- |
| Wind on water and vegetation | Ambient variation changes water and cloud patterns on scheduled frames. | Wind readings do not affect ripples, trees or cloud drift. |
| Aurora activity | Lofoten and Jökulsárlón use a repeatable offline activity pattern, attenuated by twilight, clouds and moonlight. | No live geomagnetic input. |
| Sun pillars and inversions | The renderer estimates suitable conditions from surface temperature, humidity, sunlight and weather. | No direct observations of ice crystals or vertical temperature gradients. |

These are limits of the current illustrations, not commitments to add
weather feeds or continuous animation. Keep any future effects on the
existing still-frame schedule and follow the [scene guidelines](../AGENTS.md).

## Implemented effects that can be easy to miss

- **Distant lightning** appears only with `cloud-lightning`. A stationary
  forked bolt lights the clouds behind the skyline. Reflections carry a
  softer glow. The bolt is easiest to see at night and can be hidden by
  terrain. There are no flashes or additional frames.
- **Rainbows** depend on recent local rain and low sunlight. The last
  rain observation stops contributing after 45 minutes. Terrain can hide
  the entire arc.
- **Sun pillars** need a fresh, humid, below-freezing reading, a low sun
  and a clear or partly cloudy sky. A blocked solar disc suppresses the
  pillar.
- **Mountain inversions** appear on cool, humid mornings in Alpine Lake,
  Fuji, Milford Sound, the Scottish Highlands, Geirangerfjord, the
  Dolomites and Patagonia. Lingering fog reduces the inversion layer.
- **Weather continuity** includes gradual cloud changes, drying surfaces,
  snow accumulation and thaw, and lingering mist. Scheduled frames use
  local observation history. Gallery previews do not advance that history.

See the [renderer](../daylight.rs), [lightning](lightning.rs), [cloud history](clouds.rs),
[fog and inversions](fog.rs), [snowpack](snow.rs) and [auroras](terrain.rs).

## Related work still open

- **Season-aware midnight shuffle:** seasonal artwork and weather-weighted
  shuffle exist independently. The season does not affect selection odds.
- **Battery-only twilight cadence:** the [power audit](../../../tests/daylight-power.md)
  proposes comparing two-minute updates with the current one-minute interval.
  The experiment and controlled battery comparison remain open.
