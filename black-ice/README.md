# Black Ice

Turns every stage into an ice rink. Ground traction drops to 10% (configurable), air friction drops
to 20%, and initial dash speed gets a 15% bump, so every character slides and wavedashes across
the stage with frosty trails at their feet.

## Settings

On the Mods page (Y on the main menu):

| Setting | Does |
|---|---|
| Traction (%) | Multiplier on every character's ground traction (default `10`, range `1` to `50`) |

Changes gameplay, so everyone in a netplay match uses the host's setting.

## How it works

- `scripts/sim.luau` clears its per-match `done` table in `match_setup` and scales `TRACTION`,
  `AIR_FRICTION`, and `DASH_SPEED` once per fighter in `fighter_spawn`.
- `scripts/view.luau` samples grounded sliding fighters into a short ring of puffs and projects
  them with `tgg.draw.world_to_screen`.

## Build

```sh
tgg mod build    # packs build/tgg.black-ice-<version>.zip
tgg mod dev      # build, install and run the game
```
