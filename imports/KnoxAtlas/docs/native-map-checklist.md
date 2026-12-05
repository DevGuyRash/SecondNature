# Native map checklist (UX-01)

What the game's own map does, run in the lab (`tools/lab.py`, Project Zomboid 42.22.2) once without KnoxAtlas (`start --no-atlas`) and once with it, with the same inputs. Each step is real input through `lab.py x` (xdotool); what it did is read back from the game's map (`ISWorldMap_instance.mapAPI`, the panels' visibility, the minimap) and looked at in a screenshot. A step passes when the game does the same with Atlas as without; the Atlas panels that are added (search box, trip card) are listed under "Differences", not hidden.

The lab keeps the map's panels in the same place, so the coordinates are the 1600x900 display's. The map opens from the map icon in the left column (35, 512); `m` opens it too until the keyboard focus is in a text field.

| # | Step | Input | What is read back | Pass when |
|---|---|---|---|---|
| 1 | Open | click the map icon (35, 512) | `ISWorldMap_instance:isReallyVisible()` | true; the game is paused ("- Game Paused -") |
| 2 | Legend and symbols panels | none (open by default) | `keyUI:isVisible()`, `symbolsUI:isVisible()` | both visible |
| 3 | Zoom with the wheel | wheel up twice, down twice at (800, 450) | `mapAPI:getWorldScale()` | twice the scale, then back |
| 4 | Zoom with the buttons | click `+` (1160, 865), `-` (1217, 865) | `getWorldScale()` | scale goes up, then down |
| 5 | Pan | drag from (900, 700) to (600, 560) | `getCenterWorldX/Y()` | the centre moves the way the map was dragged |
| 6 | Centre on the player | click `C` (1334, 865) | `getCenterWorldX/Y()` | the centre is the player's square |
| 7 | Symbol, add | give the player a pencil (`Base.Pencil`: the game says "Requires a pen or pencil."), click an arrow in the symbols panel, click the map at (900, 300) | `getSymbolsAPI():getSymbolCount()` | one more |
| 8 | Symbol, edit | click Edit Marking, click the symbol | the symbol's dialog or tool appears | it does |
| 9 | Symbol, remove | click Remove Marking, click the symbol | `getSymbolCount()` | back to the count before step 7 |
| 10 | Note | click Add Note, click the map, type a word, Enter | `getSymbolCount()`, the note's text | one more, the text kept |
| 11 | Legend toggle and Forget map | click `S` (the legend goes with the symbols: `ISWorldMap:onToggleSymbols`); click `?`, which in 42.22.2 is Forget map (`ISWorldMap:onForget`), and click it again | `keyUI:isVisible()`, `forgetUI` | the legend hides and shows with S; `?` asks "Remove all annotations and forget map knowledge?" and the second click closes the question |
| 12 | Minimap | hover the map icon, click the second icon that comes out | `getPlayerMiniMap(0):isReallyVisible()` | it toggles |
| 13 | Close | click CLOSE (1566, 865); open again with the icon; press Escape | `isReallyVisible()` | false, true, false |
| 14 | Key | press `m` with nothing focused | `isReallyVisible()` | it opens and closes the map |

Differences with Atlas on are written down in `tools/trace.py` (UX-01) after a run, with the date and the build, never from memory.
