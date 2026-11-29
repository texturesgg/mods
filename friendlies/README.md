# Friendlies

Adds **Friendlies** to the main menu (right below VS Mode) for 2-to-4 player online rooms: two players play live while the remaining 1-2 watch live with zero rollback delay.

## Modes

- **King of the Hill**: winner stays; loser rotates to the back of the queue.
- **Rotation**: oldest active player rotates to the back of the queue after each game.
- **Manual**: host picks which two players take P1 and P2.

## Controls

| Button | Who | Does |
|---|---|---|
| Left / Right | Host | Switch mode (or pick seats in Manual) |
| Up / Down | Host | Select row in Manual mode |
| A / Start | Host or active players | Open Melee's native Character & Stage Select |
| X | Host or active players | Quick rematch on the last stage once both active seats have picked a character |
| B | Host | Return to the main menu |

## How it works

A Luau script mod (`scripts/sim.luau`, `scripts/view.luau`, `scripts/defaults.luau`). Shared state tracks mode, seats, queue, wins, and streak; `tgg.match.choose` runs Melee's native CSS and SSS and `tgg.match.play` assigns the active session sides via `MatchPlayer.side`. Spectators receive confirmed frames from `tgg.netplay` without holding back active players.

Requires `tgg.netplay` `>=1.0.1` for explicit seat mapping and live spectating.

## Build

```sh
tgg mod build    # packs build/tgg.friendlies-<version>.zip
tgg mod dev      # build, install and run the game
```
