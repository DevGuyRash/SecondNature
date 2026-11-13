# Use KnoxAtlas

Enable KnoxAtlas in Project Zomboid's normal mod menu. Open the native map and choose **Atlas**, or press **Ctrl+F7**. A multiplayer server must enable the `KnoxAtlas` mod ID through its normal configuration. The mod runs its executable Lua on the client. Players need no loader, Java component, command line, or companion feature mod.

The current package is a development build. It has not been published to the Steam Workshop. The installation instructions describe the package's native activation path. They do not establish that a fresh Workshop subscription has been tested.

## Find something

Choose **Explore**, enter a name or canonical ID, and submit the search. Open **Filters** for typed conditions, Boolean combinations, evidence, and scope. The query editor also accepts nested expressions. Open its query help for the supported grammar and regular-expression subset.

Read a result's evidence before using its location. A game definition describes what the game defines. A possible source describes a conditional association. A remembered item describes a past inspection. None establishes the current contents of an unloaded container. Unknown applicability, incomplete indexing, and unavailable locations remain visible.

Choose a row to inspect it. Use its checkbox to select it. Inspection and selection are separate. **Select page** selects the displayed page, while **Select all matching** captures the complete available result snapshot. Filtering afterward preserves the selected identities. The selection tray reports selected records that the current filter hides.

Use **Show** to display prepared locations without starting a trip. Large selections use explicit batches. Choose **Continue** to prepare the next batch. Unlocated definitions cannot become fabricated map pins. A located inspector can provide its own actions even when its record falls outside the current query.

For a local search, choose **Nearby** and review the center, radius, map, and floor. An entity search inside an area returns entities. An area group query tests the area's members. A saved query retains its expression and scope. Changed world, map, rules, or source policy opens a review before the saved query runs.

## Plan and revise a trip

Select located results and choose **Create route**. Review the ordered destinations and each approach. Interior and upper-floor destinations require a suitable reviewed approach. Coordinates alone do not establish a drivable entrance.

Choose **Show** when you only want map locations. Choose **Calculate** to inspect a route. Start guidance with the separate **Start trip** action after a feasible calculation is available. A pending calculation shows progress. Canceling a preview preserves the current plan.

When the departure is ambiguous, select **Choose departure road** in the route drawer or revision preview. Inspect an actual nearby projection, review its source, floor, and distance, then confirm **Use for this departure**. **Show on map** highlights the segment without starting guidance. If you already requested Start or Resume, the confirmation names that continuation. **Cancel departure selection** clears it. A new trip that already reset progress remains paused after cancellation.

The choice applies to the exact departure and current routing inputs. **Change departure road** clears it for another review. Movement, changed maps, source permission, revisions, or routing context can expire it. More than eight nearby projections require a closer departure or reviewed fixed origin. Unknown floors remain unknown, and an explicitly enabled inferred connection retains its uncertainty. The choice does not relax directions or hard restrictions, verify vehicle access, or count as navigation progress. Save and export retain the plan's origin policy without this temporary choice. Reconnect resolves the departure again.

Edit a destination or approach from its route row. Reorder with the row's keyboard or controller actions, or drag where available. Locks and dependencies restrict changes. Priorities affect an explicit **Optimize** operation. They do not reorder a manually authored itinerary as you edit them.

Select a road section to review its actual candidates, floor, interval, and direction. **Must use** requires traversal of the chosen interval. **Prefer** is a softer request. **Avoid** excludes it. Merely touching an endpoint does not satisfy a required section. Keep a hard highway, surface, or region restriction unless you explicitly approve a conflict resolution.

Review the recalculation scope before applying a road or row edit. Approach-only, selected-leg, from-row, and remaining-route actions have different boundaries. **Apply** accepts a compatible preview. **Cancel** retains the old plan. Use **Undo** or **Redo** to revise accepted edits. A changed map, vehicle, source policy, or plan can invalidate an older preview.

During guidance, use **Browse** to pan freely and **Recenter** to follow again. Pause guidance before leaving a trip. Arrival and objective completion remain separate. Reaching a building does not mark its items collected. Unknown road coverage or attributes can prevent a certified route. Explicit inference remains labeled and does not prove clearance, access, or freedom from obstacles.

## Save plans and manage progress

Use **Save** for the current named plan and **Save as** for an independent copy. The route library supports names, notes, tags, duplication, search, and deletion. Loading a saved plan opens a review. It does not silently start guidance or overwrite an unsaved draft.

Choose saved preferences or current preferences explicitly when the load review offers them. Review changed coordinates and unresolved road identities. A reusable plan and its current trip progress are separate. Start a new trip to reset execution, or use **Resume** when the retained world and progress are compatible.

An autosaved draft protects unfinished editing. Replacing a dirty draft offers **Save**, **Discard**, and **Cancel**. Named saved plans keep their own revisions. Review exports before copying them and choose whether to include private names or progress.

## Remember an inspection

Open a nearby container deliberately through the native inventory controls. Allow the configured inspection dwell and settling time. Passing a container does not inspect it. Confirmed transfers update the baseline after their native action completes.

Choose **Memory** to search retained contents, visits, and inspections. Check the observation age and synchronization label. Entered, inspected, empty, remembered contents, and manually complete describe different facts. A partial container set cannot establish that a whole building is cleared.

Vehicle, corpse, and dropped-bag observations require the corresponding settings and a currently valid native attachment. Their session identity can end when the object moves, disappears, or is reopened. Unknown origin stays unknown. Multiplayer inventory that appears stable remains distinct from verified synchronization.

Use notes, exclusions, own-storage markers, bookmarks, and reminders for private organization. These actions do not change the world or server rules. Direct visible rules describe eligibility conditions. Estimates and timers do not confirm a refill or current stock. Weak, conflicting, contaminated, or incompatible histories can leave an estimate unavailable.

## Choose sources and settings

Open **Settings** from Atlas or the game's Mods options. Choose global, world, or session scope where the control allows it. Session changes expire. Reset removes the chosen override and reveals the lower layer. A disabled control explains its unavailable capability.

Keep the bundled base-game snapshot enabled for offline definition and possible-source references. Optional external sources are separate choices. In **Sources**, review each publisher, applicability, evidence, allowed domains, regions, and field preferences before enabling it. Source changes invalidate the previous contribution while a new validated view is prepared. A pending validation label does not mean that the new data is already searchable.

Native definitions and native placement outrank external field preferences. A preferred external label does not relocate an entity or turn an annotation into game truth. Historical quest references remain references. They do not establish an active quest, a current placement, or a required companion mod.

Refresh rereads installed passive snapshot packs. Workshop updates distribute new files. The game does not make a general live HTTPS request for these sources. Public-cache purge removes reloadable provider data. It does not erase private plans or observations.

Use a separate private profile when Atlas cannot establish that a reset server is the same world generation. Review a profile switch and export important private records before **Forget profile**. Forgetting private data and purging public cache are separate actions.

## Work within the current limits

Route preparation admits at most the configured number of stops, with an upper limit of 300. It rejects overflow before changing the plan. Location detail preparation reads at most 100 identities per batch. Result counts and full selection counts can exceed that batch size.

The comparison dialog admits at most 100 selected records and reports larger selections as unavailable. Reduce the selection before opening a comparison. This limit does not truncate selection, tag, collection, or route counts.

Physical distance conversion and guidance sound are unavailable where the runtime supplies no verified capability. Guidance uses native tiles. Reduced motion is already active because Atlas uses instant panel and junction-zoom changes.

See [qualification status](qualification.md) for the tested build, workflows, failures, and remaining release checks. A development feature or a passing installed-engine contract does not establish that every gameplay context has passed.
