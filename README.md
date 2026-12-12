# Second Nature

![Second Nature logo](workshop/preview.png)

Second Nature is one Project Zomboid Build 42 client mod that looks after your survivor and your loot. It has four modules, each of which you can switch off.

- **Autopilot** keeps your survivor fed, watered, rested and patched up while you play or step away, and trains skills for you. With [Lifestyle: Hobbies](https://steamcommunity.com/sharedfiles/filedetails/?id=3403870858) it trains Yoga and Meditation to level 10.
- **Logistics** runs loot and hauling jobs between containers, rooms, buildings and vehicles, keeps labelled storage, puts things away, and adds Smart Take, Match, Condense, an item card, and pouring and eating helpers.
- **Defense** keeps your survivor unbitten: it fights, runs, hides and shelters, on a key or by itself when you are asleep, away or busy. It can still be overwhelmed by enough zombies.
- **Map** adds search to the world map, remembers what you saw in containers, plans routes and trips, and keeps track of vehicles and fuel.

## Install

1. Subscribe to [Second Nature](https://steamcommunity.com/sharedfiles/filedetails/?id=3847462147). For Yoga and Meditation, also subscribe to [Lifestyle: Hobbies](https://steamcommunity.com/sharedfiles/filedetails/?id=3403870858); everything else works without it, except Autopilot's toilet and hygiene care.
2. Enable **Second Nature** for your game and restart the client.
3. For a manual installation, delete any existing `mods/SecondNature` folder in your Zomboid user folder first (old files would load beside the new ones), then copy `mods/SecondNature` into its `mods` directory. Linux normally uses `~/Zomboid/mods/SecondNature`.

If you have a development copy under `~/Zomboid/Workshop/SecondNature/Contents/mods/SecondNature`, check which directory the game selects for mod ID `SecondNature`; a copy in `mods` does not replace the one in that staging directory.

**Mod ID:** `SecondNature`. Servers list it in `Mods=` and the Workshop item in `WorkshopItems=`.

Second Nature is client Lua for Build 42.22 and later, plus one small shared file (`SecondNature/Actions.lua`: three timed actions that subclass the game's door and car actions and look at the door or the car again when they complete). On a server that lists Second Nature among its mods the server builds those actions too; on one that does not (a client that loads the mod through LuaBuddy, say) the client queues the game's own door and car actions instead, which cannot look again. It has no server commands, events or data and needs no server setup. With Lifestyle, its normal gameplay requirements still apply. The mod does not bypass server checks.

## The settings page

Everything is on one page: **Options > Mods > Second Nature**.

- **Modules:** a tick box for each of Autopilot, Logistics, Defense and Map, all on by default. A module that is off adds nothing to the game: no menu entry, key, window or tooltip, and its settings and key bindings leave the page. A change applies the next time you load a world.
- **Look:** text size (normal or large) and contrast (normal or high). They apply to the windows and cards of every module. Autopilot's HUD panels have their own theme and text size in **HUD settings**.
- **One section per module** with its own options and buttons.
- **Key bindings** you can set are options on this page, so the game checks them against its other keys. Defaults: **0** opens the Autopilot window (only while nothing else uses it), **F7** shows the current Logistics job or opens its planner, **Insert** takes control for Defense or gives it back. Map's find key and Autopilot's HUD key are unassigned until you choose one.

## Autopilot

Autopilot looks after needs while you play or are away (the [Autopilot guide](docs/modules/autopilot/guide.md) has every detail): it eats, drinks, treats wounds, rests, sleeps, keeps warm and clean, cooks when only raw food is left, and fetches what it needs from nearby containers and returns what it borrowed. Danger comes in degrees: chased, touched or on fire, it stays hands off; a zombie only in view, it stays where it is but still eats, drinks and bandages. A job you left running starts again when you load in or rejoin (**Carry on after loading**, on by default). A job ends on **Stop**, on death, or when it cannot continue (the Log tab says why).

**Zombies while you are away.** By default (**If zombies come while you are away: Log off**), when zombies come close while you are away, the survivor leaves the game safely: it saves and quits in single player and disconnects on a server, and a note is shown when you load again. You can choose **Hide first, then log off** (it shuts itself in a room with a door if that looks safe) or **Keep still only** (it never logs off). If you are present it never logs you off: it pauses and warns.

### Start a job

With Lifestyle, right-click and open its **Wellness** menu, then choose **Second Nature**. Without Lifestyle, right-click your survivor for the **Second Nature** entry. While a job runs, right-click **your survivor** for **Stop**, **Switch to** and **Show window**.

| Job | What it does |
| --- | --- |
| Yoga, Meditation | Train that skill to level 10 with Lifestyle's own actions and XP. At level 10, practise while idle. |
| Yoga and Meditation | Take turns. |
| Reloading | Train Reloading to level 10 by loading and unloading magazines and guns, then put everything back. Also in the item menu: **Train Reloading with this**. |
| Reach a moodle tier | Practise until a Mindfulness or Zen tier is active, then stop. |
| Autopilot | Look after needs in the background without training. |

A job that is blocked says why. Loading a save or rejoining a server starts no new job, but one that was running resumes (**Carry on after loading**).

### Here, away and working

- While you use the controls, it fits a carried bite or sip between actions.
- While you stand still, it eats or drinks what is within reach.
- After 15 seconds without input (changeable in Settings), or at once with **I am going AFK**, it does full care.

You can eat, drink or let another mod run actions while Autopilot is active: it pauses, keeps your actions in order and resumes when things are quiet.

### Care in detail

- **First aid** follows the game's doctor menu, most dangerous wound first, and fetches everything a wound needs before it starts. It washes dirty bandages, and sterilizes clean ones with alcohol or by boiling them. Treat one wound, all of them, or swap a dressing from the Body tab or the Health tab's right-click menu.
- **Cooking.** It cooks raw food on a powered stove, oven, microwave or grill, or lights a fireplace, antique stove, charcoal grill or campfire when there is no power, burning the least valuable fuel first and never books, money or keepsakes. It makes dishes from the game's recipes, and **Autocook** (from an oven or microwave's right-click menu, or when you switch one on with raw food inside) watches each item, takes food out when it is cooked, and switches the appliance off when it can, before anything would burn.
- **Water** bottles, canteens and water bags are kept full, worn ones too. It sleeps in a bed in the same building and walks back.
- **Looking ahead.** It shows how long known food and drink last in real time and what would go wrong first, and warns you as you leave.
- **Diet goal.** Auto keeps a healthy weight; you can prefer high protein, more or fewer calories, low carb or low fat.
- **When idle** it can cook spoiling food for XP, eat before night, build Mindfulness ahead, fill bottles and read skill books, each behind its own switch.
- **Last resort.** After a minute of Dying of Thirst with nothing clean left, it drinks plain unsafe water. It never eats rotten or poisonous food.
- **Rejoin.** On the main menu, or when a server goes away, it rejoins your last server after a countdown you can cancel. It stops for a ban, a kick that is not a restart, a wrong password or another game version; a kick for a restart, maintenance or an update is retried.
- **How far it reaches.** **Look for supplies** is nearby supplies (default), only within reach, or only what you carry, within a radius of 10 tiles outdoors by default, and a whole building indoors. It does not force doors, enter vehicles or break windows. **Outdoor trips** are only when it is quiet (default), never, or always, as you choose.

### The window

Press **0**, or choose **Show window**. Closing it never stops a job.

| Tab | What it shows |
| --- | --- |
| Now | Needs and the jobs you can start, or what it is doing and why, with **Stop** and **Switch**. |
| Body | Wounds, nutrition, moodles and what is coming up, read live from the game. |
| Supplies | Known food, drink, reading and painkillers, how far care may reach, and what is borrowed. |
| Kitchen | Every stove, grill, fire, fridge and freezer nearby, and the dishes it could make. |
| Log | Recent decisions with their reasons, and **Copy report**. |
| Guide | What Yoga, Meditation, Mindfulness and Zen do at your rank. |
| HUD | The on-screen panels. |
| Settings | The Autopilot options, applied as you click, with some that are only here (supply preferences, idle training goals). |

Food gets its own tooltip: fresh, stale or rotten and when it turns, cooking and burning times, and what eating it does to this survivor. Hover Lifestyle's Zen or Mindfulness moodle for a live countdown, and Strength or Fitness in the Skills pane for when going untrained next costs XP.

### On-screen HUD

![The Vitals panel docked beside the body figure, a wound on each arm and a broken shin](docs/modules/autopilot/hud/hud.png)

Two panels stay on screen: **Vitals**, the stats you choose (every stat and moodle the game has, other mods' too, and skills), and a **body figure** with each hurt part coloured, a health bar and wound badges. Hold a panel to move it, drag its corner to resize it, and right-click it for options, including **treat all** and **HUD settings**. A key to show or hide it can be set on the settings page.

![The HUD settings window: each stat ticked, how it shows, which way it counts, dragged into order](docs/modules/autopilot/hud/settings-stats.png)

HUD settings has five tabs (Stats, Warnings, Layout, Style, Body), with the panels on screen as the live preview. Four themes are included.

![Field, Ember, Contrast and Glass](docs/modules/autopilot/hud/themes.png)

## Logistics

- **Jobs.** Loot runs and hauling between containers, rooms, buildings, vehicles and the floor, with a plan page, saved setups and a job bar. **F7** shows the job in progress or opens the planner.
- **Storage.** Labels on containers, where each kind of item belongs, putting things away when the survivor comes home, and remembered bins.
- **Where did I put it?** With Logistics enabled, [item locations](docs/modules/logistics/index.md#item-locations) record confirmed set-downs, including the floor tile or storage container. Search `Zomboid/Lua/SecondNature/log/logistics/jsonl/log-*.txt` for the item type or ID. A protected item leaving your inventory this way also gets an on-screen warning. These are last sightings, not a promise the item is still there.
- **Inventory tools.** **Smart Take** on the loot window, **Match** and **Condense** and **Put Away** on the inventory window, and keyboard scrolling of the inventory pane under the pointer (Home, End, Page Up, Page Down).
- **Item card.** A card for any item with everything the game knows about it, and a "Goes to ..." line from your storage labels.
- **Pouring and eating.** Pour between vessels, fill from fixtures and dispensers, and eat or drink until full.

Nothing in Logistics pauses the game or changes its speed. A job gives way to Autopilot's care and to Defense's fight.

## Defense

Defense watches the zombies that matter around you, and when it takes over it fights, runs, hides, shelters, climbs, uses windows and doors, and tends to its weapon and wounds.

- **Insert** takes control at once and gives it back. Holding a movement key (1.5 seconds by default) or aiming gives it back too. A status line says what Defense is doing, and a ring on the ground shows where the zombies are.
- **Automatic takeover:** never, when you are asleep or away, when busy, sitting or idle (default), or on any danger. It never takes over while you drive.
- **Fight back:** never, only when cornered, winnable fights (default), or clear the area.
- It plans in small slices within a per-frame time budget so that it does not freeze the game. It picks the safest option it finds, but a bite can still happen when every option is bad.

## Map

- **Search** on the world map for items, recipes, vehicle models, rooms, buildings, streets, saved places and routes, with a filter builder and an explanation of each result. What is known (seen, likely, saved) is kept apart in every result.
- **Memory.** What the survivor saw in each container, what changed since, reminders, a watch list and restock estimates. It records only what the survivor really looked at.
- **Routes and trips.** Multi-stop routes on the street graph, turn rules, fuel and daylight checks, a trip strip while driving, vehicle memory, and learned pace and fuel use.
- Places and routes can be exported and imported as text files.

Map keeps its data on your computer, sends nothing to a server and reads no account or character name. Besides the key you can set, **Ctrl+F** on the world map opens the search.

## Lifestyle: Hobbies, multiplayer and your data

- **Lifestyle: Hobbies is optional.** It is needed for Yoga and Meditation training, the Mindfulness features, and Autopilot's toilet and hygiene care. No Lifestyle files are bundled. Tested on 42.22.2 with Lifestyle 0.4.0.3.
- **Client side.** Servers that do not list Second Nature are fine; see Install for the one shared file.
- **Saved data and logs** are on your computer, in `Zomboid/Lua/SecondNature/` (settings are in the game's `Zomboid/Lua/ModOptions.ini`). Each module keeps its files in its own folder there; logs are under `log/<module>/`, and Autopilot's are still `autopilot/log-N.txt`. Second Nature sends nothing of its own to a server. The one thing shared is a marker on a stove Autopilot is cooking on, so two players on a server do not both switch it. A copy of each survivor's values is also kept in the game's save, as mod data the mod never transmits. If something goes wrong, the **Log** tab's **Copy report** puts the current state and recent events on the clipboard.

## More

- [Documentation](docs/index.md): architecture, core services, each module, saved data, testing and releasing.
- [Release notes](docs/releases/index.md)
- [Autopilot](docs/modules/autopilot/index.md), [Logistics](docs/modules/logistics/index.md), [Defense](docs/modules/defense/index.md), [Map](docs/modules/map/index.md)
- [Saved data](docs/data/index.md)
- Planned work and known bugs are [GitHub issues](https://github.com/DevGuyRash/SecondNature/issues).

## Build and verify

Python 3.10+ and `luac5.1` are development tools. The installed mod needs neither.

```sh
python3 tools/build.py
python3 tools/verify.py
```

The archive contains only Second Nature and its license, under `Contents/mods/SecondNature`. The authoritative version is `mods/SecondNature/42/mod.info`. See [Testing](docs/testing/index.md) and [Workshop publishing](docs/releasing/workshop.md); this repository owns [workshop-publisher.json](workshop-publisher.json).
