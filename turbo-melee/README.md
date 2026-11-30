# Turbo Melee

Cancel any attack on hit the instant hitlag ends. Landing a jab, tilt, smash, aerial, or hitting
special resets your fighter into `WAIT` on the ground or `FALL` in the air, so you can chain straight
into another attack, jump, dash, or special with zero ending lag.

## Settings

On the Mods page (Y on the main menu):

| Setting | Does |
|---|---|
| Flash on cancel | Brief golden-white flash on the fighter when a Turbo cancel fires (local-only) |

## How it works

- `scripts/sim.luau` records the attacker's current action in `fighter_damaged` when the hit comes
  from a normal, aerial, or hitting special (ignoring remote projectiles and throws).
- In `fighter_update`, once `fighter.hitlag == 0` and the fighter is still in that attack action,
  it calls `fighter:enter_action(tgg.action.WAIT)` (grounded) or `tgg.action.FALL` (airborne) and
  posts the cancel via `tgg.post`.
- `scripts/view.luau` listens on `tgg.on.posted` and flashes the canceling fighter with
  `tgg.draw.fighter_tint`.

## Build

```sh
tgg mod build    # packs build/tgg.turbo-melee-<version>.zip
tgg mod dev      # build, install and run the game
```
