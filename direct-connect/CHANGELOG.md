# Changelog

## 1.0.2

- Returns to solo character select between Find a match games with your last fighter and costume selected.

## 1.0.1

- Reports live queue, room, and matched player state to tgg-studio over the companion channel, and accepts in-place queue search, room host/join/leave, and leave-match commands.

## 1.0.0

- Rooms take as many games as netplay plays together (4 today). Each joiner connects to the host; the host leads the menus. If anyone leaves, the others connect again by themselves and the room says who left. Once the host starts, the room takes nobody new until that session ends.
- A joiner who can't reach the host directly gets through the host's relay, also when the host already reached the others directly.
- `TGG_DIRECT_CONNECT_REPORT=<file>`: a JSON line each time the room changes (code, link, players, state), for an app that started the game into a room.
- After each session through textures.gg, a line in `played-with.jsonl` in the data folder: who you played with, when, and the room or queue.
- Made for mod API 1.0. It uses parts of the API that still change, so each tgg-melee update comes with a new version of it.

## 0.6.0

- Before downloading the host's mods, it says they're native code that runs on your computer and who published them. It only asks about native code from publishers who aren't official.
- Find a match: pairs you with someone with the same gameplay mods, nearby first. VS is 4 stocks, 8 minutes, items off, a random legal stage each game, drawn the way Slippi's unranked does (no repeats against the same person until every stage has come up). Play again or find someone else after each match.
- Modes from other mods that play online can be searched too.
- Shows how many are searching. If the connection fails, both players go back to searching.
- `TGG_DIRECT_CONNECT=search[:mode[:character[:costume]]]` starts a search from the command line.
- Needs tgg.netplay 0.10 and mod API 0.10.

## 0.5.0

- Works with tgg.netplay 0.9, the version current games play with. Needs tgg.netplay 0.9 and tgg.http.

## 0.4.0

- Online is on the main menu, in the game's own look: Make a room, Join a room, Host by address, Join by address.
- Rooms with a 4-letter code, typed on the game's keyboard. The room code leads every Online line.
- After connecting, everyone picks on the game's own character select, and the host picks the stage.
- Up to four players.
- Players' names (Name Tag, else textures.gg name) and ping on the character select panels.
- Falls back on a relay when two games can't reach each other directly, and says so.
- Needs tgg.netplay 0.6 and tgg.http.
