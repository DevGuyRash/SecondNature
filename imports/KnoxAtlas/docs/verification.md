# Verify KnoxAtlas

Use these checks to build the Workshop-layout artifact and distinguish portable behavior, native engine contracts, and actual gameplay. A passing portable report does not establish complete release qualification. The current results and missing lanes are recorded in [qualification status](qualification.md).

## Run portable verification

Install Python 3.10 or later and Lua 5.1, including the `lua5.1` and `luac5.1` commands. Run the verifier from the repository root.

```sh
python3 tools/verify.py
```

The command builds the complete runtime before running tests. It checks Lua syntax, the standalone mod ID, client-only executable Lua, ASCII runtime Lua source required by the native compiler, archive contents, file hashes, and Python syntax. It then runs developer-launcher safety checks, every Lua suite in `tests/domain`, the independent Python byte-regex oracle, and the Python literal-exporter fixtures. These checks do not run the licensed game files as Lua.

The default output is a new ignored `.local/evidence/verify-*` directory containing the archive, its manifest, per-check logs, and `report.json`. Use `--evidence /path/to/fresh-directory` to choose another location. The command refuses a nonempty evidence directory and returns a nonzero exit status when a check fails. A source-stability check also rejects runs whose runtime, packaged documentation, tools, or fixtures changed during verification. Keep generated evidence and downloaded dependencies out of Git.

GitHub Actions runs the same portable entry point on Ubuntu with Python 3.10 and Lua 5.1. It does not download the licensed game. Its artifact contains the report and archive. A configured workflow is not evidence that a remote CI run has passed.

## Run native engine contracts

Use a legally installed game directory that contains `projectzomboid.jar` and `jre64/bin/java`. Install JDK 25 or later for `javac`. Supply the game path explicitly.

```sh
python3 tools/verify.py --game /path/to/ProjectZomboid/projectzomboid --evidence /path/outside/repository/knoxatlas-verification
```

The native runner compiles the test-only `KahluaProbe.java` into a temporary directory, then executes the production client modules with the installed game's Kahlua engine. Its disposable home directories and compiled classes are removed after the run. It does not modify the game JAR, start a game client, connect to a server, or install a runtime dependency.

The suite includes coroutine boundaries, bounded JSON construction, Unicode conversion, object retention, scheduling, private-storage capacity, job factories, native rule contracts, transfer observation, catalog relations, room bindings, and the portable domain suites that can execute in Kahlua. Intentionally failing diagnostics and performance benchmarks are excluded. A fixture's name does not turn mocked game objects into live synchronization or real file-system evidence. The 9 MiB private-storage contract uses simulated file I/O, while the native storage I/O contract covers its separate adapter behavior.

The same `--game` verification runs `tests/native/workshop-package.py` against the built archive. It extracts the archive into an isolated disposable native cache, reads `workshop.txt` through `SteamWorkshopItem`, and calls the installed `validateContents` method. This checks metadata, preview format, version folders, mod IDs, and content types. The previous 16-bit PNG preview failed with `PreviewFormat`. The replacement exported from the original SVG as an 8-bit PNG passed the native validator in `workshop-package12/report.json`. This check does not authenticate Steam, publish an item, install a subscription, or qualify Windows or other game builds.

The native path also runs the passive road derivation proof on Linux 42.22.2. It compares source generation, complete stock and modified topology, native source events, and codec boundaries with three frozen first-party Lua implementations in `tests/fixtures/native-road-oracles`. Their manifest records exact hashes and their working-snapshot origin based on repository revision `17ec29d`. They are developer fixtures, contain no game files, and remain outside the Workshop archive. A fresh checkout needs no earlier agent cache or private V4 snapshot.

Run that proof alone with the installed game directory. Use a fresh output path with no existing log or JSON sidecar. The bounded verification uses one stock and modified replay with a 768 MiB Java heap, a 30-second compiler timeout, and a 600-second process timeout. Missing native libraries, street metadata, the reviewed JAR, JDK, or changed reference files fail the check. The five-repetition default is a separate diagnostic, not accepted gameplay performance evidence.

```sh
python3 tests/native/native-road-derivation.py --runtime /path/to/ProjectZomboid/projectzomboid --output /path/outside/repository/native-road-derivation.log --repetitions 1
```

Successful derivation returns a non-publishing result. Local passive-cache admission stays disabled while whole-application memory and gameplay latency remain unqualified. Native source currency describes an observation window. Detected source mismatches, permission changes, and known map, mod, or context changes still reject work. The proof does not establish a linearizable view of native world state.

The default native road proof also checks geometry reuse during a pending label upgrade, full label publication, repeated complete refresh, graph ownership, cancellation, and permission, map, mod, and source-field revocation. The separate App lifecycle consumer checks a queued 60-tile route and one-time label publication. Its headless fixture disables `WorldMapVisited` because it has no GL context. These checks do not qualify native rendering or game latency.

The same combined native run checks explored-only road and route visibility with isolated native `WorldMapVisited` flags. A separate exact-rational oracle checks 10,402 directional segments in Lua 5.1 and the pinned Kahlua engine. Its existing 60-second Lua and 180-second native-wrapper limits fit inside the combined verifier's 300-second limit. These are coverage and ownership contracts. They do not establish rendered-client behavior. Overlay publication omits whole unproved lines after its shared 512-cell budget and sets `map.partial`.

The combined native run also checks the reviewed horizontal distance convention, production cluster zoom against the native renderer, and native guidance cue provenance and zero-handle behavior. Each preference runner has a 240-second outer limit. The distance runner has at most 180 seconds of bounded native subprocesses. These checks do not qualify rendered preference changes or audible game output.

To reproduce one native contract, run the narrower entry point.

```sh
python3 tests/native/run.py --game /path/to/ProjectZomboid/projectzomboid --evidence /path/outside/repository/native-transfer tests/native/transfer-contract.lua
```

For the larger capacity contract, give the native runner an explicit heap and per-check timeout.

```sh
python3 tests/native/run.py --game /path/to/ProjectZomboid/projectzomboid --evidence /path/outside/repository/native-capacity --timeout 600 --heap 768m tests/native/storage-capacity-contract.lua
```

The payload has an independently specified size and content. A successful round trip does not qualify every payload up to the configured 64 MiB private limit or establish gameplay frame-time performance. Public cached payloads retain their 8 MiB limit. Preserve the command, heap, timeout, source hashes, and output with a capacity result.

For bounded native game-loop capture, use the separate [QA performance observer](https://github.com/DevGuyRash/KnoxAtlas/blob/e16631edea71028ea80877aac5e4856a5b87fcd1/tests/native/game-performance.md). Synthetic calibration, matched gameplay CPU, GPU presentation, and individual Atlas jobs remain separate evidence.

## Check the bundled base-game snapshot

Run the exporter fixtures independently when changing the literal parser or normalization.

```sh
python3 tests/domain/vanilla_sources.py
```

To check exact regeneration against the licensed pinned installation, supply its game directory.

```sh
python3 tests/domain/vanilla_sources.py --game /path/to/ProjectZomboid/projectzomboid
```

The parser does not execute the game files. It checks the expected native JAR hash before it accepts that installation. Compare the resulting ten segment files and provenance with the packaged files. Keep local game paths and inputs outside Git. This is a developer check. A player needs only the installed mod.

## Exercise an isolated game session

Use Linux, Python 3.10 or later, a legally installed stock runtime, and a frozen Workshop archive. Install the developer tools `Xvfb`, `xauth`, `xdotool`, and ImageMagick's `import` and `identify`. The optional portable fake-process driver checks also use a C compiler through `cc`. These tools are test infrastructure. Players need only the installed mod. Leave personal game sessions untouched.

Choose fresh disposable paths beneath a child of `~/.../app-verification/KnoxAtlas/`. Set `GAME` to the directory containing `projectzomboid.jar` and `jre64/bin/java`. Set `ARCHIVE` and `ARCHIVE_SHA` to the exact built archive and its independently recorded SHA-256. Keep these local paths outside Git.

To keep disposable game caches, JVM homes, temporary files, and evidence on another disk, initialize a dedicated root with `python3 tools/probe.py init-root --root /path/on/other/disk/app-verification/KnoxAtlas`. Create the parent directory first. The command accepts a nonexistent root or an owned empty directory with mode `0700`. It refuses nonempty unregistered directories and symbolic links. Repeating initialization of a valid registered root returns the same identity without changing it. Keep the generated `.knoxatlas-root.json` file in place with mode `0600` and one hard link.

Set `STATE` to a fresh strict child of that root and keep every explicit cache and evidence destination beneath the same root. The probe, foreground driver, normal input commands, and closed readback share the root checks. Each staged manifest pins the root directory identity, marker file identity, and initialization nonce. Copying a marker or moving a staged root does not transfer ownership. Existing disposable home paths continue to work without initialization. No command changes the parent process's `HOME` or registers a personal game cache.

The VM controller and the separate native performance helpers retain their existing home-only path rules. External-root support here covers the stock probe, foreground driver, readback, and scenario runner.

```sh
STATE="$HOME/.local/state/app-verification/KnoxAtlas/fresh-sp"
CACHE="$STATE/client"
EVIDENCE="$STATE/evidence"
python3 tests/live/driver.py stage --state "$STATE" --game "$GAME" --cache "$CACHE" --archive "$ARCHIVE" --archive-sha256 "$ARCHIVE_SHA" --evidence "$EVIDENCE"
python3 tests/live/readback.py capture --state "$STATE" --label before-launch
python3 tests/live/driver.py launch --state "$STATE" --optional-seconds 1800 --quit-seconds 2700 --cleanup-seconds 3000
```

The final command owns and reaps the stock Java process and a fresh private Xvfb display. Keep it running while issuing input commands from another terminal. It writes fixed wall-clock and monotonic deadlines once. Further commands cannot extend them. The ordinary lane selects only KnoxAtlas. Add `--observer` to `stage` only for an instrumented diagnostic run. A benchmark from that lane does not qualify ordinary execution.

Staging creates separate `client-home`, `client-tmp`, `server-home`, and `server-tmp` directories directly beneath `STATE`, each owned by the current user with mode `0700`. Java receives the role's directories through explicit `-Duser.home` and `-Djava.io.tmpdir` properties and matching `HOME` and `TMPDIR` variables. Launch refuses missing, linked, exposed, or differently owned directories. Create a fresh stage when updating the pinned launcher source.

Use the normal UI to create a new disposable world. Capture the screen, inspect the image, and supply window-relative coordinates for the actual visible controls. The driver binds both PID and exact title, the private authority, full window geometry, source hashes, and installed bytes before input. It captures an immutable preframe before each new action. It takes no capture between held input and its matching release.

```sh
python3 tests/live/driver.py doctor --state "$STATE"
python3 tests/live/driver.py shot --state "$STATE" --value initial.png
python3 tests/live/driver.py click --state "$STATE" --xy "$X" "$Y"
python3 tests/live/driver.py key --state "$STATE" --value ctrl+F7
python3 tests/live/driver.py drag --state "$STATE" --xy "$X1" "$Y1" "$X2" "$Y2"
python3 tests/live/driver.py type --state "$STATE" --value 'independently chosen test query'
```

Captures and `actions.jsonl` live in `EVIDENCE`. After an interrupted input, use `release --state "$STATE"` before another capture or action. A matching release bypasses only the optional-work cutoff. Process, display, source, and normal Quit guards still apply. `control --value NAME` requires the explicit observer lane and sends a real click to the named control. It does not assert the control's effect.

Before the optional cutoff, navigate through the actual UI to the native Quit control. Send its final input with `quitclick` or `quitkey`. Use the coordinates or keyboard sequence observed for that screen. Wait for the foreground launcher to return, then finish the closed readback.

```sh
python3 tests/live/driver.py quitclick --state "$STATE" --xy "$QUIT_X" "$QUIT_Y"
python3 tests/live/driver.py finish --state "$STATE"
python3 tests/live/readback.py capture --state "$STATE" --label after-quit
```

`finish` requires exit code zero, a matching normal Quit input before the deadline, reaped children, absent authority and display socket, unchanged installed files, and an independent closed readback. Signal cleanup after a deadline does not pass normal closure. SIGTERM, SIGHUP, and SIGINT request a failed owner outcome and run the same cleanup. Every cleanup wait uses the remaining original epoch and monotonic cleanup deadlines. Cleanup attempts the game, display, and authority independently and records cleanup errors in `result.json`. An exhausted cleanup budget can leave a resource pending and cannot pass `finish`. A cache admission lease covers the foreground owner, while the separate input lock remains available after ownership is recorded. A second launcher refuses before starting another display or game for that cache. A readback made before launch is distinct from a closed readback after the game writes. Live readbacks are explicitly non-atomic and cannot support the closed semantic comparison.

Write an independent expected JSON array outside Git. Each assertion names a partition key from the readback, a JSON path expressed as an array, and its source. Use `value` for an independently chosen expected value. Use `retain=true` to compare the original baseline value. For example, an assertion on a settings payload has `{"key":"SCOPE_SHA256/settings","path":["values","SETTING_NAME"],"source":"recorded normal-UI setting change","value":true}`. Use the actual scope, setting, and independently recorded expected value.

```sh
python3 tests/live/readback.py compare --baseline "$EVIDENCE/before-launch.readback.json" --observed "$EVIDENCE/after-quit.readback.json" --expected "$EXPECTED_JSON" --output "$EVIDENCE/comparison.json"
python3 tests/live/driver.py launch --state "$STATE" --optional-seconds 600 --quit-seconds 900 --cleanup-seconds 1200
```

The second launch reopens the same stopped disposable cache. Verify restoration through the actual UI, Quit normally again, and compare the new closed readback with the original independently retained baseline. To start from a previous stopped disposable cache, pass `--clone-cache "$STOPPED_CACHE"` to a fresh `stage`. The source must contain the probe's ownership record and have no active process. Cloning holds the source's cache launch lease through ownership validation and copying. The source must neither contain nor sit inside any destination, including `STATE`. Personal caches, symbolic links, nonempty destinations, and a historical private path are not accepted substitutes. To change the frozen archive after a completed run, use `install --state "$STATE" --archive "$NEXT_ARCHIVE" --archive-sha256 "$NEXT_SHA"` after `finish`. Installation holds every affected cache's launch lease through validation, replacement, and rollback. Occupied leases refuse immediately. It preserves the native cache and prior evidence. Each completed install history has a unique immutable snapshot, including repeated archive sequences. The installer reserves that snapshot before staging, checks every role destination first, and rolls back partial staging or replacement failures.

For dedicated multiplayer, stage with `--server-opt-in`. Start the loopback server with `python3 tools/probe.py launch-server --state "$STATE" --foreground --seconds 3000`. Stage a second ordinary client under a separate state, cache, and evidence directory. Launch each client with its own driver command. Wait for actual server readiness, then connect disposable accounts through the game's Multiplayer screen using the staged loopback ports. Keep subject, peer, and server observations separate. Test the hosted-client path separately. This parameterized launcher and reader do not implement T01 through T22 or establish any scenario pass. Supply the actual observations to the existing [completion receipt validator](completion-evidence.md).

Archive preflight accepts at most 64 MiB of compressed input, 16,384 ZIP members, 16 MiB per expanded member, and 128 MiB of declared or actually read expanded data. It hashes and reads in bounded chunks. It rejects unsafe paths, duplicate normalized paths, file and ancestor conflicts, encrypted selected members, and selected Unix member types other than regular files or directories before creating private state. The private reader supports version 1 with an integer format version. Private payload envelopes must omit `encoding`, including JSON null or Boolean values. Native tombstones return before the encoding check and remain readable.

Run `python3 tests/live/check_boundaries.py` for pure filesystem, archive, envelope, lease, and cleanup-clock controls. It starts no external command and observes no process. Run `python3 tests/live/check_harness.py --isolated-fake-process-window` only when no real-game test, benchmark, or process census shares the window. The check compiles a small fake executable, launches it under the stock Java path name, and supplies fake X tools. It never starts a JVM, X server, or game. It remains separate from `tests/check.py` because the fake stock-path names can interfere with process ownership detectors. Its pass establishes driver behavior against fake dependencies only.

The optional VirtualGL lane accepts `stage --support "$VIRTUALGL_LIBRARY_DIRECTORY" --vgl-display "$RENDER_DISPLAY"`. The directory must contain the system `libdlfaker.so` and `libvglfaker.so`. Their exact bytes are pinned and only this explicit lane sets their preload. It requires a separately configured and permitted render display. The ordinary Xvfb lane does not claim GPU acceleration, and portable fake-process checks do not qualify either rendering backend. The [existing controller instructions](https://github.com/DevGuyRash/KnoxAtlas/blob/e16631edea71028ea80877aac5e4856a5b87fcd1/tests/live/controller.md) and [private VM instructions](https://github.com/DevGuyRash/KnoxAtlas/blob/e16631edea71028ea80877aac5e4856a5b87fcd1/tests/live/vm_controller.md) remain separate optional input lanes.

Exercise controls through the real UI. Check native-map restoration, search and selection, private waypoints, settings, source toggles, route editing and library operations, and legitimate inventory inspection. Use **Copy JSON**, paste into the real import field, and repeat an identical export. Reconnect and restart before claiming persistence. In singleplayer, test search while the native map pauses the game. Record session time separately from active simulation time, source descriptor readiness separately from a rendered search result, and native acquisition separately from searchable publication. Repeat the existing-waypoint edit dialog with a stored note, tags, and folder to verify prefilled fields on the actual interface. Request Calculate and Start while the graph is pending, then check the visible outcome after publication. Exercise cancellation, changed route inputs, and graph failure separately. Drive actual routes before claiming maneuver, arrival, towing, ETA, or fuel behavior. Installed-engine fixtures for these queued requests do not establish a gameplay pass. Repeat the relevant scenarios in singleplayer, hosted multiplayer, and supported platforms. Use the detailed T01 through T22 scenarios in [PRD.md](../PRD.md) and apply only the changes in [approved scope](approved-scope.md).

Test the bundled base-game source with optional external providers disabled, then disabled on its own, and with each external source enabled. Confirm that its installed files load without a duplicated public-cache payload. Check possible-location results against matching native room metadata, unmatched room types, and the unlocated `all` fallback. Preserve unknown compatibility and condition labels. Do not count a room association as evidence that a container or an item exists there.

For memory, establish a current-session inspection through the native container control before transferring items. Record the visible direct-item count, confirmed action deltas, identity quality, origin, and synchronization label. In the inspected native multiplayer path, a stable inventory is not a verified completion marker. Check the latest persisted generation after reconnect separately from same-session writes. Strict learning must abstain when its identity, synchronization, or contamination conditions are unsatisfied.

The installed native streets have unknown grade. Do not silently manufacture a floor or count an empty default graph as a successful route. Test explicit inference separately from a pack with verified geometry. Record unsupported and conflict states as observed outcomes.

The development observer exports a bounded JSONL prefix, with at most 10,000 records and 5,000 relations from a partition. Its header records declared counts, captured counts, and `prefixOnly=true`. Wait for its completion status before using the capture. A prefix is not a complete raw catalog. Exclude observer-export work from timed search samples. The previous whole-partition export exhausted the test session's heap, so that capture cannot establish production memory use or accepted latency.

## Preserve original capability experiments

The default `--subject probe` stages the small independent-activation probe. Without `--server-opt-in`, the dedicated server has empty mod lists and integrity checks enabled. That experiment failed independent multiplayer activation in the tested build. Server-selected Atlas loading is a different scenario and cannot replace that result. See [runtime feasibility](runtime-feasibility.md).

General native HTTPS transport also remains unavailable. Do not count local snapshot refresh as a successful HTTP test. Source rights, lineage, and applicability need their own evidence even when JSON parses successfully.

## Inspect and stop owned processes

```sh
python3 tools/probe.py status --state ~/.local/state/app-verification/KnoxAtlas/atlas-check
python3 tools/probe.py stop --state ~/.local/state/app-verification/KnoxAtlas/atlas-check
```

The stop command checks process identity, launch time, role, main class, and the exact disposable cache argument before signaling. It refuses mismatched records. Wait for owned processes to exit and stop the isolated display. Preserve redacted logs, screenshots, hashes, settings, and outcome summaries outside Git. Remove generated test credentials and disposable worlds when the investigation no longer needs them.

## Run finite scenario workflows

The [finite scenario runner](https://github.com/DevGuyRash/KnoxAtlas/blob/prd-completion/tests/live/README.md) composes the existing foreground driver, normal input journals, native Quit, and independent closed readback for bounded T01, T14, and T18 workflows. It admits the staged manifest and the same-root scenario evidence destination before creating evidence or changing permissions. Invalid ownership produces no receipt. After admission, it emits incomplete completion receipts for supported workflows and their failures. MP remains blocked. T14 emits no memory requirement satisfaction without independent native container and synchronization evidence. Real game verification remains required.

Use `--menu-readiness "$PLAN"` to require declared menu regions before the existing Load and Play clicks in each initial journal. Without this option, the receipt records `menuReadiness.status` as `not_requested`. Existing window and geometry admission does not establish that menu controls accept input. A requested plan fails closed if any gate is missing, duplicated, out of range, unexecuted, or bound to different journal or reference bytes.

The plan is a JSON object with `schema` equal to `1` and an `entries` array. Each entry contains the following fields.

| Field | Value |
| --- | --- |
| `journal` | `enter` or `reopen-enter`, matching an executed initial journal. |
| `journal_sha256` | SHA-256 of the original complete journal file. |
| `action` | Zero-based index of an existing `click` action. |
| `preframe_sha256` | The action row's original `preframe_sha256`. The reference image comes from that row's `preframe` path. |
| `regions` | An object mapping `load` to its rectangle, or mapping both `saved-game` and `play` to their rectangles. Rectangles are `[x, y, width, height]` in the recorded window. |

Each executed initial journal requires exactly one `load` entry and one later entry containing both `saved-game` and `play`. The control rectangle must contain the original click. The original PNG must have the journal's recorded complete dimensions. For the reviewed 1280 by 720 recording, the rectangles are `[80, 264, 74, 34]` for Load, `[535, 8, 210, 28]` for Select Saved Game, and `[1207, 688, 44, 20]` for Play. These coordinates apply only to that recording. Keep actual game screenshots and plans outside Git.

The driver retains its ownership, launch identity, geometry, focus, and input-lock checks. Under the same input lock, it requires consecutive matches spanning at least 500 milliseconds and then a fresh matching original preframe before sending the original input. A mismatch resets the interval. Waiting uses the existing optional-work and scenario-work deadlines. It adds no click or retry and preserves the journal's original action values, coordinates, and delay rows. Each later delay starts after the preceding action completes, so waiting cannot rush later rows. The Play gate observes the saved-game header and Play glyph together, checking the actual effect of Load before Play.

The absolute grayscale matcher requires glyph-mask intersection over union of at least `0.85`, reference-core luminance of at least `0.80`, and core-minus-background contrast of at least `0.50`. The mask includes reference pixels at least `179`, the core includes reference pixels at least `230`, and the reference background includes pixels at most `60`. ImageMagick supplies grayscale pixels. No OCR or extra image dependency is required. Reports retain the source bindings, policy, launch identity, stability observations, scores, and admitted frame. Receipts copy those reports and their admitted or final observed frames, including refusals.

Matching establishes agreement with the declared regions. It does not prove internal render progress or detect every unseen modal. Visible disabled controls behind a modal remain unqualified. The retained genuine corpus separated the reviewed Load, saved-game header, and Play samples, but does not establish universal control readiness. Native observer freshness remains a separate requirement.

To inspect one frame without a game or display, run the matcher CLI. It returns `0` for a match and `2` for a mismatch. Invalid references or plans fail before scoring.

```sh
python3 tests/live/menu_readiness.py --plan "$PLAN" --journal "$INPUTS/reopen-enter.jsonl" --journal-name reopen-enter --action 1 --frame "$FRAME"
```
