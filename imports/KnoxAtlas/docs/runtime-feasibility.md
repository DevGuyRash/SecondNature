# Runtime feasibility

The original independent multiplayer activation required by PRD.md does not survive the installed game's native join lifecycle. General nonblocking provider HTTPS also remains unavailable. The user subsequently approved normal server activation and Workshop snapshot packs in the [scope addendum](approved-scope.md), allowing product implementation to proceed. The findings below preserve the original experiment's results rather than changing them into passes.

## Tested environment

The live probe uses Project Zomboid 42.21.0, native revision `4a0e9546ec`, on Linux with the game's Java 25.0.1 runtime. The Steam installation reports build ID `25485521`. The game JAR SHA-256 is `e1a69eb743ede60b213a0fe7f8b83d4fcab773036d256cc4543a336f3b058a33`. The probe fixture SHA-256, calculated over sorted relative paths and their bytes, is `b23dfadb4a4353ccba681b38e25fcedf5aded9b76629027abe0664369967a457`.

The subject is a separate, non-debug client using a fresh cache and an isolated 1280×720 Xvfb display. It invokes the stock game JRE directly with explicit arguments, without an injector or Java agent. The server is a disposable loopback dedicated server with `Mods=` and `WorkshopItems=` empty and `DoLuaChecksum=true`. The subject's connection log reports `role="user"`. The user's running game is untouched.

These native tests use `-nosteam` for isolated loopback networking and a staged mod under the disposable client's native mods directory. They do not prove actual Workshop subscription, Steam-authenticated multiplayer, pre-release compatibility, Windows support, or hosted multiplayer. Source inspection covers the shared native mod-selection path, but is not a substitute for those unperformed live lanes.

## G1. Independent multiplayer activation

The native Mods screen discovers the versioned probe. Enabling it and accepting the selection produces `client_lua_load`, `OnGameBoot`, and `OnMainMenuEnter` observations. The native file writer persists all three below the disposable cache's Lua directory. This positive control establishes that the package and its lifecycle handlers work before connection.

An ordinary account then joins the empty-mod server through the actual Multiplayer screen, completes character creation, and enters the world. The server records `player-connect` and `fully-connected` for that ordinary user. The client produces no probe load, `OnConnected`, `OnCreatePlayer`, or `OnGameStart` record in the multiplayer Lua environment. Its persisted probe journal still contains only the pre-connection records.

Native bytecode explains the observed removal. `ConnectToServerState.CheckMods()` replaces `GameClient.instance.serverMods` with the server's list. `receiveServerOptions()` calls `Core.ResetLua("client", "ConnectedToServer")`. The reset clears Lua events, recreates the Lua environment, resets mounted mod files, and reloads mods. In the client branch, `ZomboidFileSystem.loadMods(String)` combines qualifying local translation mods with the server's mod list. It does not include arbitrary locally enabled client Lua mods. `LuaManager.LoadDirBase()` subsequently loads only mounted mod IDs.

The local translation exception cannot carry Atlas code. `isValidTranslationModSubDir()` restricts media files to the shared translation directory and `.txt` or `.json` extensions. Disguising runtime code as a translation, preserving callbacks across the reset through unsupported mechanisms, weakening checksums, or using a loader would violate the requested installation and integrity constraints.

G1 therefore fails in the tested native non-host MP environment. The complete T01 lifecycle matrix remains incomplete. The remaining SP, Steam-authenticated, hosted, second-client, restart, and package-update cases must not be reported as passed.

## G4. Safe automatic external refresh

In the actual probe Lua environment, `httpRequest`, `sendHTTPRequest`, `downloadFile`, `HttpRequest`, `newHTTPRequest`, `fetch`, `getUrlInputStream`, and `luajava` are absent. The browser-opening `openUrl` and public-server-list function are present. The probe inventories these names without calling them.

Inspection of `LuaManager.GlobalObject` finds no general provider HTTP API. Its non-Steam `getPublicServersList()` implementation uses a fixed public-server endpoint and synchronous URL reads with ten-second timeouts. It has no provider URL, response limits, callback, or cancellation contract. `openUrl` opens a browser rather than returning response data. Steam Workshop item-detail queries concern Steam UGC metadata. They do not provide arbitrary HTTPS responses.

`LuaManager.Exposer` has an explicit class allowlist. The installed archive contains Java networking implementations, but the required HTTP clients and thread/executor interfaces are not registered for ordinary Lua use. Their Java presence does not make them supported Lua capabilities. Coroutines cannot interrupt a blocking Java call.

G4 is unavailable and automatic provider refresh is blocked. No HTTPS request, delayed-response test, cancellation test, protocol test, or frame-health measurement has passed. The [official Lua globals reference](https://projectzomboid.com/modding/zombie/Lua/LuaManager.GlobalObject.html) is a discovery reference, not a runtime certification. The [official modding statement](https://projectzomboid.com/blog/news/2026/10/a-note-on-java-mods-and-modding/) distinguishes supported Lua modding from Java loaders.

## Concrete alternative requiring a product decision

Keep KnoxAtlas as one independent Workshop mod whose production behavior is entirely client Lua. Support singleplayer and ordinary multiplayer servers that enable its Workshop item and mod ID. This requires normal server mod activation, although the feature code remains client-side. It changes the PRD's requirement that the server omit Atlas.

Use resolved game data, private observations, and permissioned static provider snapshots shipped with the mod or optional Workshop provider packs. Steam delivers package updates. The runtime reads validated local data and continues offline. There is no companion executable, local service, Java loader, browser bridge, or LuaBuddy dependency. This changes the live HTTPS refresh requirement. Refresh-now HTTP, interval revalidation, HTTP validators, and live provider fetches remain unsupported rather than being relabeled as working.

An alternative smaller release could support singleplayer only with the same snapshot policy. Retaining the original independent multiplayer and live HTTPS requirements instead requires a supported runtime capability that the installed build does not supply or a verified compatible utility dependency. No such dependency has been established.

PRD.md requires a concrete alternative for approval when the normal runtime cannot supply a required capability. The user approved the normal server activation and snapshot-pack alternative, then clarified that all runtime code must remain client Lua and future LuaBuddy injection must remain optional and external. The original PRD remains unchanged.

## Other gates and implementation limits

The probe alone did not establish G2, G3, G5, G6, or the complete G7. Product implementation subsequently proceeded under the approved server-activation and snapshot scope. The client modules and native UI now exist, and later gameplay exercised map rendering, catalog search, settings, route library operations, optional snapshots, and legitimate inspection memory. The [current qualification record](qualification.md) supersedes the probe-era implementation status while preserving the original G1 failure and unavailable G4 transport.

Complete native-map parity, certified road coverage, inventory synchronization, telemetry units, package updates, migrations, all provider requirements, and accepted performance budgets remain unqualified. A later partial capability observation does not pass the complete original gate.

An actual Claude CLI invocation failed with `Failed to authenticate: OAuth session expired and could not be refreshed`. The user's subsequent “No Claude for now” instruction permits GPT UI implementation and review for this build.

Raw source inspection, process manifests, server settings, logs, probe observations, and screenshots are retained outside Git in the `app-verification/KnoxAtlas/2026-11-09-native-gates` evidence directory. The verification instructions explain how to reproduce the probe. These records do not establish full product completion.
