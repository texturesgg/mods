# Vampire Melee

Every hit you land drains percent right off your own damage meter. By default you heal 100% of the
damage dealt, down to 0%, with a rising green popup and brief emerald flash on the attacker.

## Settings

On the Mods page (Y on the main menu):

| Setting | Does |
|---|---|
| Heal (% of damage) | Share of damage dealt removed from the attacker's percent (default `100`, range `25` to `200`) |

Changes gameplay, so everyone in a netplay match uses the host's setting.

## How it works

- `scripts/sim.luau` listens to `fighter_damaged`, checks `dmg.source_kind == tgg.source.FIGHTER`,
  reduces `dmg.source`'s percent via `fighter:set_percent`, and posts the confirmed heal with
  `tgg.post`.
- `scripts/view.luau` draws rising green `-N%` popups via `tgg.draw.world_to_screen` and flashes
  the attacker via `tgg.draw.fighter_tint`.

## Build

```sh
tgg mod build    # packs build/tgg.vampire-melee-<version>.zip
tgg mod dev      # build, install and run the game
```
