# Asset Hot-Reload

Live-reload character costume and stage `.dat` files in `tgg-melee` while iterating in [tgg-blender](https://github.com/texturesgg/tgg-blender) or any Melee DAT editor. Offline only (`"class": "offline"`): automatically disabled in netplay.

## Features

- **In-place fighter swap**: pushing a fighter costume (e.g. `PlFxNr.dat`) swaps the active fighter's `DObj`s, textures, materials, and `MatAnim` eyes live without restarting the match or moving the camera, even while paused.
- **Stage reload**: pushing a stage `.dat` (e.g. `GrPs.dat`) reloads the preview match automatically.
- **MEP-1 looks check**: HUD toast shows whether each push is cosmetic-safe (`looks only`) or introduces a gameplay difference.
- **Asset Preview screen**: solo preview launcher on the main menu (under **VS. Mode**) with stock icon and stage preview, active override list, `Space` pause, `Right` +1 frame step, `F5` reload, and `Delete`/`Z` clear.

## Drop-folder protocol

Any tool can trigger a hot-reload by writing two files into `<tgg_data_dir>/mod-data/tgg.asset-hotreload/`:

1. Atomically write the `.dat` using a lowercase filename (`a-z`, `0-9`, `.`, `-`, `_`, max 64 chars), e.g. `staged_plfxnr.dat`.
2. Atomically write `trigger.txt`:
   ```text
   <unique_seq>
   PlFxNr.dat
   staged_plfxnr.dat
   1
   ```
   Line 4 is optional (`1` = reload match for stages, `0` = stage only).
