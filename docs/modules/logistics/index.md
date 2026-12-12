# Logistics

Logistics moves the survivor's things around for them.

- **Jobs**: loot runs and hauling between containers, rooms, buildings, vehicles and the floor, with a plan page, saved setups and a job bar.
- **Storage**: labels on containers, where each kind of item belongs, putting things away automatically when the survivor comes home, remembered bins.
- **Inventory tools**: Smart Take, Match, Condense, picking stacks, keyboard scrolling of panes, Escape and right-click handling.
- **Item card**: the core's item card (`Core/UI/Tooltip`) with Logistics' "Goes to ..." section on it, so a card stands in for the game's item tooltip with everything the game knows about the item.
- **Pouring and eating**: pour between vessels, fill from fixtures and dispensers, eat or drink until full.
- **Spotted finds**: the loot window lists nearby forage finds you have spotted and recognised. Right-click an ingredient in the crafting or building window to pick a matching find. Hover a choice to see how far away it is. Your survivor walks to the find and gathers the whole find through the game's forage action. The recipe can use the real items once they arrive. You still choose when to craft or build. Drag eligible items from your main inventory onto Spotted to offer placement on the floor at your feet. Choose the floor option to put them down, or dismiss the menu to keep them. The list itself holds only previews.

The module can be switched off completely on the settings page (`modules.logistics`): it then registers no handler, wrapper, key, window, tooltip section or menu entry (`tests/logistics/module_contract.lua` checks this against the registrations listed there). The switch is read when a world starts.

## Find and deliver items

In **Plan a job**, choose **Search** under **What**. Enter alternatives like `thread, sewing supply, food` or a case-insensitive pattern like `/^(sewing supply|food)$/`. Matches include the display name, full item type, native and custom categories, and game tags. A tag such as `base:SewingSupply` also matches `sewing supply`.

Under **From**, select a room, floor, building or marked area. Radius searches cover a circle of 1 to 30 tiles on the starting floor. The outdoor option skips indoor sources. Under **To**, select the container you want, such as a nearby trunk, or choose a vehicle for trunk-first loading with other available storage as a fallback. Preview the job before starting it. Saved setups keep the search and radius. A specific vehicle or trunk must be loaded and identifiable to reuse a setup. For other containers, right-click the destination to supply it again.

## What it takes from the core

Logistics keeps nothing the core offers: its scans read squares through `Items/Find` (`World` gives it handlers: sources, the floor, observing what was seen), its reach checks are `Find.reach` (its approach check asks for the walk-to distance), room and capacity are `Items/Capacity`, and the vessels a pour fetches are `Items/Loans`. It logs through `Log.module("logistics")` (files under `Zomboid/Lua/SecondNature/log/logistics/`; one trace per request, so the lines of a job, its steps and its end belong together), reads its switches from `Data/Settings`, keeps its files through `Data/Store`, `Data/Schema` and `Data/Owner`, and registers every event and every wrapper of a game function through `Runtime/Hooks`. The survivor is always the explicit character (`Body`): "is the player acting" is `Body/Presence`, queued actions and their owner are `Body/Actions` and `Body/Control` (a job holds the survivor at the `jobs` priority), zombies are `Safety/Danger`. Windows, lists and dialogs are `UI/Kit` on `UI/Theme` (the main window's page rail is `Kit.window` with a vertical tab rail), menus are `UI/Menu` entries (every option has an icon, none repeats within a menu or submenu), the end-of-job card is `UI/Toast`, the item card and the "Goes to ..." lines are `UI/Tooltip` (a section), and "Show me" is `UI/Marker`. What a room, a floor and a building are is `World/Places` (`Places.around`, with the walking and exploration helpers `Survey` slices by), where a container is and how it is named is `Items/ContainerKey` (the keys its labels are saved under are unchanged), the carry arithmetic is `Items/Capacity`, the stock transfer actions are `Items/Transfer`, where an item is now and what an action made is `Items/Watch`, the safehouse rule and the containers of a square are `Items/Find`, and what its personal-gear receipts name is `Items/Loans`. What stays in the module is what only it does: `World` (the loaded sources and destinations a job plans over, with labels, bins and the vehicle it remembers, built on those services), `Matching`, `Catalog` and `Categories` (what an item is for), `Carry` (which better bag to wear), `Recovery` (staging personal gear), `Vessels` (a vessel borrowed for one pouring flow, never saved) and `Survey` (the sections of a place a job still has to search).

## Code

`mods/SecondNature/common/media/lua/client/SecondNature/Logistics/`. `Feature.lua` declares the module; each file below that registers something exports an `install()` (and a `gameStart()` when it must wrap again after other mods have loaded), which `Feature.install` calls only when the module is on.

| Area | Files |
|---|---|
| Declaration and settings | `Feature` (the module's install order, the item card's choices), `Options` (the switches, key bindings and window buttons, written once) |
| Session and entry | `App` (one session per local player: saved state, setups, categories, drivers), `UI` (the one place clicks start work or open a window), `Say` (the short on-screen messages) |
| The job engine | `Jobs` (planning and execution), `Native` (one stock operation at a time, with the server-settle timing), `Flow` (a request as a series of stock actions), `Feedback` (job result to the end-of-job card), `Carry`, `Pack`, `Condense` (bag arrangement), `Recovery` (personal gear left staged), `Routing`, `Survey` |
| What is where | `SetDown` (local item sightings and warnings), `World` (loaded sources and destinations), `Facts`, `Storage` (labelled storage and put-away), `Around` (the words of the "Around here" rows) |
| Labels and categories | `Labels`, `Categories`, `Catalog`, `Setups` (job requests and presets), `Describe` |
| Pouring and eating | `Pour`, `PourInventory`, `PourStacks`, `Vessels`, `Fixture`, `WorldFluids`, `Dispenser`, `TillFull`, `Opening`, `AutoNeeds`, `NeedsInventory` |
| Menus | `Menus`, `MenuRoot` (the shared "Logistics" submenu), `ObjectMenu`, `ItemMenu`, `StorageMenu`, `ConsumeMenu`, `PourMenu`, `DispenserMenu`, `WorldFluidMenu`, `FluidRows` |
| Panes, keys and game windows | `Selection`, `PaneClicks`, `NeatContainerHeaders`, `ContainerFocus`, `Navigation`, `GameWindows`, `Matching`, `AutoPutAway`, `StorageView`, `Spotted` |
| Windows | `MainWindow`, `PlanPage`, `PlanList`, `ListPages`, `InfoPages`, `Help`, `Picker`, `Review`, `JobBar`, `AreaPicker` |

The tests are in `tests/logistics/` and run in both verify lanes (plain Lua 5.1 and the game's own Kahlua), except the module contract, which lists the client tree and runs in the plain lane only.

## Settings

Page `SecondNature`, ids `logistics.<name>`. The window's Settings page and Options > Mods show the same options, both made from `Options.groups`.

- Ticks (38): `contextMenus`, `inventoryShortcuts`, `worldShortcuts`, `vehicleShortcuts`, `categoryShortcuts`, `savedShortcuts`, `matchingTransferButtons`, `smartTakeAllContainers`, `putAwayButton`, `condenseButton`, `storageTitles`, `storageTips`, `itemCard`, `itemCardOnly`, `autoPutAway`, `jobBar`, `confirmQuickMoves`, `confirmQuickCleanup`, `confirmBinReviews`, `rememberLastSetup`, `condenseRebalance`, `condenseUseUnequipped`, `condenseNested`, `tillFullEnabled`, `tillFullBothNeeds`, `autoDrinkEquipped`, `autoConsumeCarried`, `autoConsumeNested`, `autoConsumeRiskyOpen`, `pourLootToLoot`, `pourMostRoomFirst`, `pourEquippedFirst`, `pourMainOnly`, `escapeLeavesGameWindows`, `escapeClosesMenus`, `rightClickWhileMoving`, `detailedLog` and `activateClickedContainer`. Their defaults are in `Options.lua`.
- Key bindings: `logistics.currentJob` (F7: the job in progress, or the planner), `logistics.scrollTop` (Home), `logistics.scrollBottom` (End), `logistics.scrollPageUp` (Page Up) and `logistics.scrollPageDown` (Page Down), the last four for the inventory pane under the pointer.
- Buttons on the Options page: Settings, Categories and Help open the window's pages.

## Saved data

All of it is on the client, under `Zomboid/Lua/SecondNature/logistics/`, through `Data/Store` (two checked copies of each file, `<name>.a.txt` and `<name>.b.txt`) and `Data/Schema` (each file holds `{ v, value }`, version 1; see [saved data](../../data/index.md#logistics)).

| File | What |
|---|---|
| `categories` | the player's own item categories (global, shared by every world and survivor) |
| `<world key>/<player key>/state` | labels on items, kept items and kinds, the remembered vehicle, the loot list, the put-away trip |
| `memory/<world key>/<player key>` | what the player set on containers, the core's `World/Memory` user records: labels, vehicle part names and fill order, remembered trash cans |
| `<world key>/<player key>/setups` | saved job setups and presets, and the last job |
| `<world key>/<player key>/recovery` | personal-gear receipts left by a clean-up |
| `window-<player number>` | where the Logistics window was left |

The player key (`Owner.player`) is the user and the player number, not the survivor, so labels and setups outlive a survivor's death. Nothing is read or written until the world and player keys are known. The module keeps nothing in a character's mod data and sends nothing to a server.

## Item locations

If you lose a key ring, search the local files `Zomboid/Lua/SecondNature/log/logistics/jsonl/log-*.txt` for `Base.KeyRing` or the item's numeric ID. The game accepts text files, so each line in these files is one JSON object. For example, in the log directory:

```sh
rg -i 'keyring' jsonl/log-*.txt
jq -c 'select(.event == "item.location" and .id == 1234)' jsonl/log-*.txt
```

An `item.location` event gives the local player number `p`, clock and world time, `item` (full type), `id`, `action`, `location`, and the actual tile `x`, `y`, `z`. Storage records include a `container` key. A confirmed replacement by a stock single-player placement retains the previous identity in `originalId` and `originalItem`. For a floor item, `cleanup` reports what the client can verify. `disabled` means timed removal is off. `exempt` means the observed world object ignores sandbox cleanup. `eligible` includes the sandbox age threshold in `removalHours`, and `outside_policy` means the type falls outside the current removal rule. When the evidence is incomplete, `possible` and `placement_requested` distinguish an ordinary drop from a requested placement. A sighting neither predicts a despawn timer nor proves the item is still there. Eligible drops also trigger a cleanup warning. In a large batch the warning card groups extra alerts. If more than 128 arrivals are pending, the log separates unconfirmed entries (`item.location.unobserved`) and overflow counts (`item.location.overflow`) from confirmed sightings. The files rotate independently of the ordinary log. They contain coordinates, so check them before sharing.

- **Evidence.** With Logistics on, a drop, unequip that leaves an item on the floor, or transfer must start with a local carried item. Its matching ID and type must appear at a previously unoccupied eligible destination and be absent from the survivor. The observer checks loaded floor objects and identifiable storage, not a floor-pane listing or an action's success flag. It allows a replacement object with the same identity on a client. A stopped action counts only if already observed. A completed action gets up to five seconds for delayed changes. Repacking, picking up, ambiguous targets and unobserved moves are not recorded. This is not a survey of the world or of other players.
- **Protection.** Second Nature checks its own set-down actions at planning and at the game's validation calls. Held, worn, attached and fake-equipped items (such as a key ring), Favorites, and Logistics Keep items and types are protected, including Keep and Favorite contents of carried bags. An item already in transit from the world can still finish sorting under the existing Keep-type rule; a specific Keep or Favorite still stops it. A heavy-lift reservation only permits its own matching transfer, and the receipt and protections are checked again. Stock manual actions still work. If a protected set-down is observed, the affected player sees its type, reason and coordinates. A protection added after the game's last validation cannot retract a server operation.
- **Bag parking is a separate plan.** An activity already designed to remove a specific worn bag and restore it, such as Yoga or making room for a vehicle part, can still preview that bag's placement. A changed slot, hand, Favorite or Keep can veto its removal. The actual placement refuses a bag that is still worn. The parking receipt reserves the bag for restoration; it is not a successful location record. Ordinary placements never take equipment off to make the action pass.
- **Scope.** The last 128 observations belong to the local survivor for this session; the log is the longer-lived history. A batch is bounded to 128 pending observations. No sightings are added to the Map's permanent supply index. No inventory flags, world cleanup settings or server permissions are changed.

## Behaviour notes

- Nothing in Logistics pauses the game or changes its speed. Ordinary windows (the Logistics window, inventory and loot panes, crafting) never pause or hold up a job; a job pauses for the survivor's own input as the core's presence rules say.
- A job takes the survivor at the `jobs` priority of `Body/Control`: Autopilot's care and Defense's fight outrank it, and a job does not start while one of them holds the survivor.
- Pouring and Til Full flows never run while the player aims, attacks, shoves, or moves by input, and a held aim keeps them waiting until it is released.
