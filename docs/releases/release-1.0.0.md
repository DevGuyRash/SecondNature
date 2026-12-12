# Second Nature 1.0.0

Second Nature brings survivor care, hauling, defense and navigation together in one client mod for Project Zomboid Build 42.22 and later. Open **Options → Mods → Second Nature** to choose modules, change key bindings and adjust text size and contrast. All four modules start enabled. Switch one off and reload the world to remove its controls, menus and background work. Settings and saved data start fresh. Reloading Lua retires the old event handlers so you do not receive the same event twice.

## Autopilot

- Open Autopilot for care, cooking, supplies and training. The default shortcut is **0** when the key is free. While a job runs, **Switch to** groups activities by skill category and chores by where you can do them, both in the window and in the right-click menu.
- Moderate hunger no longer repeatedly interrupts meditation when there is no food to fetch. Blacksmith training searches for recipes in the background. Sprinting and Nimble practice stay on the chosen line of squares.
- Choose **Follow player** near another survivor on foot. You walk when close, run to catch up and match a sprint when you have the endurance. Move or aim to take control. If the leader slips out of sight, you stop moving. Follow ends after 2.5 seconds without sight of them.
- With Lifestyle's Art module enabled, train **Inventing** at a workbench. Inventing, research and production share one XP bar in Skills. Autopilot looks for supplies, uses Lifestyle's actions and leaves special research choices and scrapping to you.
- **Vitals** shows which way each value is moving. Choose decimal readings on hover, beside the bar or in both places.
- Set the minimum success chance for Mechanics training with a slider from 25% to 100%. It starts at 100%.
- After a reload, Autopilot can return borrowed care supplies and retry an interrupted return. In multiplayer, it keeps your survivor's preferences, reading history, pain care, parked bags and decision to resume or stop in the client file.

## Logistics

- Press **F7** to plan a job or check its progress. Search by name, category or tag with several terms or a regular expression. Pick a room, floor, building, radius or marked area and deliver the matches to a container, labelled bin or vehicle trunk.
- Smart Take Matching ignores held, worn and attached gear when deciding what to collect. Bulk moves respect equipment and Favorites. Confirmed set-downs record the item and location in the local log. Logistics warns about protected drops and items subject to sandbox cleanup.
- When you spot a find while searching, right-click the ingredient in crafting or building to gather it. Check the updated count before you start. Settings descriptions wrap at large text sizes.
- Drag eligible items from your main inventory onto the **Spotted** tab or list to put them on the floor at your feet. Dismiss the prompt to keep them. The preview itself stores nothing.
- Item cards use color to flag things like imminent spoilage, low condition and loads that put you over capacity. Bait cards show eligible fish by habitat, Fishing level and reel requirements. Each local player sees animal details according to their own Husbandry skill.

## Defense

- Press **Insert** to hand over control or take it back. Defense can still be overwhelmed. When you are away, Autopilot defaults to **Fight or flee first, then log off**. It resumes work when danger passes. If Defense is off, this option logs off when danger comes close.
- Defense checks close moves for bite risk. If a fight becomes unsafe, it can follow an available escape until the next plan. It considers an escape first when time runs short and backs away at the speed it planned.
- **Kills** counts the current session. Click to cycle through counts or hover for the last 30 minutes, day, week, individual fights and total. Right-click for a custom time window or an optional streak. Hide the counter in Defense settings.

## Map

- Press **Ctrl+F** on the world map to find places and items, check remembered containers and plan a trip. Large saved collections load and validate in smaller steps. The map keeps the existing road network available while it rebuilds long streets and junctions.
- Follow the remaining route on the map and minimap. Dots show walking and a solid line shows driving. Unexplored crossings stay dashed. The route color and the indicator change together as you approach a turn. Choose colors for this session under **Route**. Automatic zoom starts on. Zoom manually to take over, or turn it off under **Route**.

## Playing on a server

Second Nature runs on the client. If your client loads it on a server that does not list it, door and vehicle actions use the standard game behavior. On servers that list the mod, those actions can recheck the door or vehicle when they finish. Server rules still apply.
