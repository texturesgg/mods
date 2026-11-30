# Combo Counter

Tracks live combos for every player and draws a hit counter and total combo damage above the
attacker's HUD, with escalating colors and an optional hit tint on the victim.

Display-only: it never modifies simulation state, so you can stack it with Competitive or any
online queue without splitting matchmaking.

## Settings

On the Mods page (Y on the main menu):

| Setting | Does |
|---|---|
| Minimum hits | Smallest string shown on screen (default `2`, range `1` to `10`) |
| Tint on combos | Brief escalating color flash on the victim for each combo hit |

Both settings are local-only.

## How it works

- `scripts/sim.luau` tracks each victim's active combo across `fighter_damaged`, `fighter_update`,
  and `fighter_ko` using hitstun/tumble/knockdown/grab states plus a 45-frame grace timer.
- Every confirmed hit or combo end is sent via `tgg.post`, so rollback re-runs never double-count.
- `scripts/view.luau` receives confirmed events in `tgg.on.posted` and draws the badge above
  `player.hud_x`/`player.hud_y` in `tgg.on.hud_draw`.

## Build

```sh
tgg mod build    # packs build/tgg.combo-counter-<version>.zip
tgg mod dev      # build, install and run the game
```
