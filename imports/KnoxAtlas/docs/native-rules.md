# Native rules and observation limits

`KnoxAtlas/Rules.lua` describes the native loot eligibility implementation in Project Zomboid `42.22.2`. It reads the current session's relevant settings through supplied, read-only getters. It never invokes loot generation, opens a container, requests inventory synchronization, executes server Lua, or changes a game setting.

## Supported source

The inspected separate installation is Project Zomboid `42.22.2`, revision `3d39148846`, Steam public build `26486631`, with bundled Java `25.0.5+8-LTS`. Its `projectzomboid.jar` SHA-256 is `3c4a7c5f149d784758c6fb5f8fa85f3a21d572e38bc081400e89035f8120d287`. Ordinary bound Lua returns `42.22` from `getGameVersion()` and `42.22.2` from `getCore():getGameAndBuildVersion()`. The production Bridge reads the full Core value for `build` and keeps the global value as `nativeBuild`. The adapter accepts the exact runtime version string `42.22.2`. A base-only value and other strings remain unavailable until their implementation is verified separately. This version check identifies the verified native implementation family. It does not attest that no mod changes gameplay.

The following facts come from fresh `javap -c -p` captures against that JAR in `compat42-22-2/native-audit-isolated`. Its checker passed all 26 captured file hashes and 16 instruction-order contracts. Ordinary bound Lua also verified the relevant option types and public safehouse setting. The repository contains no extracted proprietary source or bytecode.

| Native method and bytecode offsets | Verified behavior |
|---|---|
| `LootRespawn.getRespawnInterval`, `0` through `9` | Both local games and the server read `SandboxOptions.hoursForLootRespawn`. There is no separate multiplayer interval branch. |
| `SandboxOptions` constructor, `1131` through `1185` | The relevant names are `SeenHoursPreventLootRespawn`, `HoursForLootRespawn`, `MaxItemsForLootRespawn`, and `ConstructionPreventsLootRespawn`. The integer settings accept zero through `2147483647`. The interval is already in hours. |
| `LootRespawn.respawnInContainer`, `12` through `35` | The necessary count predicate is `container.getItems().size() < MaxItemsForLootRespawn`. Equality blocks the attempt. |
| `LootRespawn.respawnInChunk`, `0` through `50` | The visit and construction settings come from `SandboxOptions`. Only the `SafehousePreventsLootRespawn` branch reads `ServerOptions`, and that branch requires `GameServer.server`. |
| `LootRespawn.respawnInChunk`, `72` through `194` | The ground-level square must have a zone of type `TownZone`, `TownZones`, or `TrailerPark`. Construction blocks the square when the construction setting is enabled. A positive visit restriction requires zone hours since last seen strictly greater than the restriction. An enabled safehouse restriction blocks a claimed square. |
| `LootRespawn.respawnInChunk`, `264` through `417` | The method examines the chunk's levels and excludes objects of class `IsoDeadBody`, `IsoThumpable`, and `IsoCompost`. A container must be explored and have `hasBeenLooted` set. |
| `Zone.getHoursSinceLastSeen`, `0` through `13`, and `Zone.setHourSeenToCurrent`, `0` through `24` | Zone visit age is world-age hours minus the stored integer hour of the last visit. The comparison concerns the zone's state, including other players' visits. A personal observation timestamp cannot replace it. |
| `LootRespawn.respawnInContainer`, `36` through `196` | Passing the count predicate permits a generation attempt. A generation attempt can add no items. The threshold is neither a refill yield nor a final occupancy cap. |

The native count is the number of direct `InventoryItem` objects in `ItemContainer.getItems()`. It is not the inventory UI's stack count, item weight, `InventoryItem.getCount()`, or a recursive count of items inside bags. A bag is one direct entry in its enclosing container. Its contents require their own legitimate inspection.

## Session synchronization

`ConnectionDetails.writeSandboxOptions`, offsets `0` through `10`, serializes the server's native `SandboxOptions`. `ConnectToServerState.receiveSandboxOptions`, offsets `0` through `22`, loads those options, applies them, and writes `SandboxVars` through `toLua`. `GameClient.receiveSandboxOptions`, offsets `0` through `22`, applies the same sequence for later native sandbox updates.

`ServerOptions` builds `publicOptions` from all registered option names in its constructor at offsets `2547` through `2669`, then removes its credential fields and Discord identifiers. `SafehousePreventsLootRespawn` remains public. `ConnectionDetails.writeServerOptions`, offsets `0` through `61`, sends only that public list. `ConnectToServerState.receiveServerOptions`, offsets `0` through `40`, writes the received name-value pairs through `ServerOptions.putOption`.

`ConnectToServerState.Finish` receives public server options at offset `31`, sandbox options at `55`, and the world dictionary at `199`. `receiveWorldDictionary` emits `OnConnected` at offsets `8` through `11`, after those initial option receivers. Bridge can mark the two synchronization flags only after observing that normal native event for the current connection. Merely reading a non-null native default does not prove synchronization. A late external injection that missed the event must leave those flags false.

The production adapter accepts the following input shape. The getters receive only the names listed above. The public option getter receives only `SafehousePreventsLootRespawn`.

```lua
local rules = Rules.snapshot({
	build = "42.22.2",
	multiplayer = true,
	sessionReady = true,
	sandboxSynchronized = observedNativeOnConnected,
	publicOptionsSynchronized = observedNativeOnConnected,
	definitionSignature = activeDefinitionsFingerprint,
	readSandbox = function(name)
		return getSandboxOptions():getOptionByName(name):getValue()
	end,
	readPublicOption = function(name)
		return getServerOptions():getOption(name)
	end,
})
```

Bridge owns safe native calls and the lifecycle evidence behind these flags. `sessionReady` requires the initialized game session. Local sessions require `multiplayer=false`; an absent mode never implies a local game. Local sessions do not read `ServerOptions` because the native safehouse branch is absent there. Multiplayer sandbox verification and public option verification are independent gates.

Each normalized property contains `value`, `source`, `verified`, `units`, `nativeOption`, `readFrom`, `adapterVersion`, and `applicability`. The property names are `threshold`, `intervalHours`, `visitBlockHours`, `constructionPreventsLootRespawn`, and `safehousePreventsLootRespawn`. A valid value without the required lifecycle evidence has source `unverified`. Only a valid, synchronized property has source `verified_session_property`. Missing or malformed values remain unverified. No historical default fills a missing value.

The stable `signature` changes when a normalized value, verification state, build, session mode, or definition fingerprint changes. The caller can use it as the rules generation for retained observations and learning.

## Schedule and hidden conditions

`LootRespawn.update`, offsets `16` through `41`, computes the bucket marker `7 + floor(worldAgeHours / intervalHours) * intervalHours` for nonnegative world ages. A marker change triggers checks of loaded server chunks or local player chunks. The constant seven is part of the stored marker. It does not shift the sweep transition time by seven hours.

`LootRespawn.checkChunk`, offsets `14` through `74`, rejects world ages below the interval. It checks a chunk only when the current bucket marker exceeds that chunk's stored `lootRespawnHour`. The method advances the chunk's marker before attempting container work. An unsuccessful or blocked attempt does not retry during that same bucket through this method.

`LootRespawn.chunkLoaded`, offsets `0` through `11`, calls `checkChunk` immediately outside the periodic sweep. A chunk can therefore catch up partway through the current bucket when it loads. The native method does not process unloaded chunks or replay every missed interval. Client `LootRespawn.update` and `chunkLoaded` return without generating loot.

The snapshot reports schedule family `world_age_buckets_with_chunk_load`, time basis `game_hours`, nominal sweep phase zero, bucket marker offset seven, and `catchUpOnChunkLoad=true`. A verified interval of zero sets `schedule.enabled=false`. The existing learning module accepts only a plain periodic schedule for an exact conditional next-tick calculation. This richer family deliberately leaves that calculation unknown. A next global sweep is not necessarily the earliest next check for one container.

The adapter always marks `coverage.fullEligibilityVerified=false` and `locationEligibility.verified=false`. It has no verified current server chunk marker, zone visit age, construction state, safehouse membership, object eligibility, container exploration history, untouched current count, or guarantee about custom loot behavior. Settings explain these restrictions without proving that a particular location passes them.

`Rules.countEligibility(rules, directItemListSize)` evaluates only the verified strict count predicate. Its `passes` field is absent when the value or predicate is unverified. A passing result retains `overallEligibility="unknown"` and `currentContents="unverified"`. The supplied count is a conditional input. A remembered count cannot silently become the current pre-respawn count after unseen activity.

## Save and disconnect boundaries

The 42.22.2 `IngameState.updateInternal` emits `OnTickEvenPaused` before checking exit. Its normal exit path calls `GameWindow.save` at offset `187` and emits `OnPostSave` at `207` through `210`. `IngameState.exit` later resets events at `867` and initializes Lua at `986`. `OnPostSave` is a lifecycle barrier before reset. Native save exceptions can precede it, so the event alone does not prove successful disk writes. Atlas must inspect its write results and tolerate repeated shutdown calls.

`GameWindow.exit` retains two guarded `OnPostSave` calls. `ServerDisconnectState.enter` resets event callbacks at `13`, then calls `ISServerDisconnectUI_OnServerDisconnectUI` at `16` through `21`. The narrow fallback covers that ordering in fixtures. Unexpected network loss remains unqualified in the real client.

## Container identity and inventory observations

The detailed container identity and initial inventory-completion findings below were established on the historical pinned 42.21 JAR. The 42.22.2 native audit rechecked the relevant settings and transaction bindings and retained conservative observation gates. It did not establish a new persistent container generation, inventory-completion marker, or fixture-origin guarantee. Session rule synchronization through `OnConnected` does not prove that a later container inventory has completed its initial network synchronization. Those are separate native lifecycles.

The external `native-observation-evidence8` directory retains `javap -c -p` output in `ItemContainer.txt`, `IsoObject.txt`, `LuaEventManager.txt`, `ContainerID.txt`, `AddInventoryItemToContainerPacket.txt`, and `RequestItemsForContainerPacket.txt`. Its `manifest.json` records the matching JAR hash, class names, successful command exits, and output hashes. This is source-method evidence. It is not a live verification of initial inventory completion.

The inspected `ItemContainer` ID does not provide a persistent serialized generation through the normal Lua path. Object indices describe positions within native object lists. Coordinates plus an object index can compose a locator, but they do not prove that the same physical container survives removal, replacement, or a world reset. `getEntityNetID` also incorporates position and object-index information and can create entity-manager state. It is not a passive durable generation getter.

Native explored state is insufficient as an initial inventory-completion signal. The inspected request path sets explored state before the response completes. `requestSync` does not supply a completion result, and a generic container-update event does not identify completion of the specific initial request. Atlas therefore labels ordinary multiplayer observations `stabilized`. A quiet interval is a heuristic, not verified complete synchronization. Singleplayer local observations can have `sync="verified"` while still retaining `identityQuality="composed"`.

The moved-thumpable flag provides limited evidence of a moved object when true. A false flag does not establish natural origin, and the inspected placement and persistence paths do not make that flag a durable origin record. Ordinary static-container observations therefore retain `origin="unknown"`. The code does not infer a natural fixture from a familiar sprite, coordinates, an object index, or a quiet inventory.

`Learning.updateRevisit` requires verified identity and synchronization with no contamination. Memory also records unknown origin as contamination for strict learning. Verified natural origin is an additional condition for the native-mechanics interpretation. The ordinary inspected native path cannot satisfy these conditions, so strict revisit training remains unavailable there. Fixture passes establish conditional algorithms and abstention behavior only. They do not establish an actual learned native refill schedule.

Iteration 7's ordinary multiplayer observations retained composed identity, stabilized synchronization, and unknown origin while recording four confirmed own actions. Singleplayer retained composed identity and unknown origin with locally verified synchronization. Both distinctions remained visible after the exercised storage operations. See [qualification status](qualification.md) for the exact gameplay scope.

## Verification scope

The production adapter was completed before its fixture was written. The contract fixture checks the public adapter behavior against nondefault values and the independently inspected native rules. It covers strict threshold equality, zero settings, false booleans, independent synchronization flags, an absent public getter, incomplete lifecycle evidence, unsupported exact builds, malformed values, generation changes, and integration with `Learning.ruleStatus`.

The fixture passes under both Lua `5.1` and the installed unmodified game's Kahlua engine. Both a historical 42.21 real non-admin client and the fresh ordinary 42.22.2 client on isolated dedicated servers observed five synchronized nondefault properties. The values were threshold `7`, interval `13` game hours, visit restriction `17` game hours, construction restriction `false`, and safehouse restriction `false`. The native observer recorded each value as a verified session property after the ordinary connection lifecycle. The [qualification record](qualification.md) identifies that evidence and its environment.

This session observation establishes those properties in the tested connection. It does not establish natural refill frequency, hidden current eligibility, complete inventory synchronization, or every mod combination.

```text
python3 tests/native/run.py --game /path/to/ProjectZomboid/projectzomboid --evidence /path/outside/repository tests/native/rules-contract.lua
```
