# KnoxAtlas qualification status

KnoxAtlas is a standalone client-only development build with a playable native interface. Linux gameplay checks cover Project Zomboid 42.21 through multiplayer iteration 14 and singleplayer iteration 12 on 2026-11-09. The complete product specification remains unqualified for release. The passes below apply to the named workflows and environments.

The user's [approved scope](approved-scope.md) allows normal multiplayer server activation and local Workshop snapshots. The original [PRD](../PRD.md) remains unchanged. Its absent-server activation experiment failed, and general native HTTPS remained unavailable. The approved replacements do not change those historical outcomes. Executable code lives only in client Lua. The shared directory contains translation data. KnoxAtlas has no LuaBuddy dependency.

## Tested environment and evidence

Gameplay used Linux, Project Zomboid 42.21.0, native revision `4a0e9546ec`, Steam build ID `25485521`, and the game's Java 25.0.1 runtime. The installed game JAR SHA-256 was `e1a69eb743ede60b213a0fe7f8b83d4fcab773036d256cc4543a336f3b058a33`.

Multiplayer used an ordinary non-host account and a disposable loopback dedicated server with normal Atlas activation and integrity checks enabled. Singleplayer used a separate disposable world without a server process. Both used isolated displays, separate caches, `-nosteam`, the stock runtime, and the native mod layout. These checks do not establish Steam-authenticated multiplayer, hosted multiplayer, a second client, or fresh Workshop subscription delivery. The user's running game remained untouched. The owned game, server, and display processes stopped after native Quit and server save. Test credentials were removed. Retained disposable caches and external evidence support the unfinished release qualification.

Evidence remains outside Git under the local `app-verification/KnoxAtlas` directory. Multiplayer reports and captures reside in `2026-11-09-native-runtime`. Singleplayer evidence resides in `solo-12/ui-qa-solo12.json`. The integrated automated report resides in `integrated14/report.json`. Raw logs, world identities, private records, personal paths, and downloaded dependencies remain outside the repository.

| Tested package | Archive SHA-256 | Evidence scope |
| --- | --- | --- |
| Singleplayer iteration 12 | `ab5080e296c875e51b11f1a78db59e33906636eb5dfad89c773dc55360aa9b8e` | `solo-12/ui-qa-solo12.json`. All 34 Lua files and 61 installed runtime files matched the 76-file archive after normal exit. |
| Multiplayer iteration 13 | `4ca035d6531b8fce2540f14448ab1c980ed4f69574ca5209694e5781dda8b031` | `2026-11-09-native-runtime/ui-qa-13.json`. All 61 installed runtime files matched the frozen archive. |
| Multiplayer iteration 14 | `e610d8a28136b3a358ce37827b8a3c1c285d690610ac433eab622623db940872` | `2026-11-09-native-runtime/ui-qa-14.json`. Native form controls, real walking, ordinary library Load and Apply, two Quit and reconnect cycles, and checksummed persisted readbacks. |
| Integrated iteration 14 | `7f18e1a384efb378818f6394b288b708e3d7d8ca46a7ca50dbe8d37a66d9f3b4` | `integrated14/report.json`. All 32 checks passed, with no source-stability differences during the run. Gameplay is separately recorded as `not_run` in this automated report. |

The native iteration 14 archive has 34 Lua files, 61 runtime files, and 76 archive entries. The observer Lua SHA-256 is `fb68abb6a6cff0ca9e2d711671da794871c19ae66aed3ffd3cc10f277cfd12b0`, unchanged from the singleplayer iteration 12 observer. Required empty asset directories were added only to the observer fixture. The observer remains outside the release package. The integrated and native archive hashes identify separate snapshots, including their documentation and audit contents. Neither hash identifies a future archive rebuilt after documentation changes.

Singleplayer iteration 12 used a clone of the stopped disposable Solo10 world, at 1920 by 1080 with Mesa llvmpipe on an isolated Xvfb display. Its timings are single-run observations. They do not establish a fresh corpus, reference-hardware performance, p95, frame pacing, or minimum FPS.

## Current native workflow results

| Workflow | Observed result | Evidence and limit |
| --- | --- | --- |
| Activation | Atlas opened through normal multiplayer server opt-in and singleplayer mod activation. | `ui-qa-7.json`, `ui-qa-solo7.json`, and later runs. Singleplayer used no server or Java agent. Multiplayer requires the approved normal activation path. |
| Native map coexistence | Streets, buildings, and the character marker rendered beneath Atlas. MapSymbols and Mapkey remained accessible with Atlas on and off. A native pen note created in iteration 8 restored after reconnect in iteration 10. | `ui-qa-8.json`, `ui-qa-10.json`, `qa10-native-note-disk-proof.json`. The saved native symbols file contains the exact note. Full native-map and minimap parity remain open. |
| Partial catalog search | Exact Hammer searches and `kind=item AND TEXT("Hammer")` returned useful item and recipe results in earlier runs. AmbulanceDriverOutfit displayed with built-in distribution provenance during pending native indexing in iterations 12 and 13. | `ui-qa-7.json`, `solo-12/ui-qa-solo12.json`, `ui-qa-13.json`. Partial results do not establish complete item or world publication. |
| Malformed query recovery | Invalid `(` and `name MATCHES /[z-a]/` retained the last valid results. Valid input recovered without new parser stacks in iterations 11 and 12. | `ui-qa-11.json`, `solo-12/ui-qa-solo12.json`. Earlier startup and observer errors prevent a blanket zero-native-errors claim. |
| Selection and inspection | Two checkboxes selected two rows. Inspection preserved selection. Show on map preserved selection and the draft without starting navigation. | `qa4-selection-inspect.png`, `qa5-show-on-map.png`. Other selection paths remain open. |
| Waypoint lifecycle | Native creation, private search, same-ID rename and move, confirmed deletion, and inspector clearing passed during pending indexing. | `ui-qa-11.json`, `solo-12/ui-qa-solo12.json`, and `ui-qa-13.json`. Search refresh is asynchronous. |
| Authored waypoint metadata | Iteration 13's real Edit form retained note, tags, folder, coordinates, and hidden state. A name-only edit preserved those fields. Hidden remained searchable while absent from markers. Restoring Visible returned its marker. | `ui-qa-13.json`. This requalifies the Note prefill defect from iteration 12 for the tested dialog and fields. |
| Invalid waypoint feedback | Iteration 14 displayed an amber inline error for floor 100. The form retained entered fields and the error through normal view updates. Correcting to floor 0 saved the note. The temporary record was deleted, and a new form was clean. | Native iteration 14 form captures and readbacks. This replaces iteration 13's rejection-without-visible-error result. |
| Optional sources | Toolkit-only loaded 151 records, Wiki-only loaded eight, and both loaded together. Selected Wiki controls also passed. | `ui-qa-4.json`, `ui-qa-6.json`. Full domain, precedence, migration, and policy combinations remain open. |
| Public source purge and refresh | Iteration 13 purge removed the selected public Ambulance row and its inspector while retaining a searchable private waypoint. Check installed restored the base source and result. Other source policies remained unchanged. | `ui-qa-13.json`. This checks one source lifecycle, rather than all policy semantics. |
| Route library | Save, duplicate, Save as, load preview, and dirty-draft choices were exercised. Iteration 11 deleted a temporary saved copy and loaded the original two-stop plan. Iteration 14 used normal Load and Apply to clear execution, which remained absent across two reconnects. | `ui-qa-7.json`, `ui-qa-8.json`, `ui-qa-11.json`, and native iteration 14 persisted proof. Complete library and resume scenarios remain open. |
| Native clipboard | Copy JSON wrote valid JSON to the OS clipboard. Native paste populated Import. Validate and Apply created the expected unsaved two-stop draft without navigation. Repeated export copied the same payload. | `ui-qa-8.json`, `qa8-native-clipboard-export.json`, `qa8-unchanged-export-proof.json`. Other import and export variants remain open. |
| Profile isolation | Switching profiles through Settings produced an empty separate profile, then restored the original library and memory. | `ui-qa-5.json`. This is a bounded profile check. |
| Multiplayer own transfers | Native drag, Take All, and Grab produced four confirmed transfer actions across two cupboards, with matching deltas. Iteration 14 retained all four action IDs and both container journal records exactly through two reconnects. | `ui-qa-7.json` and native iteration 14 comparisons. One retained container journal is empty and the other has two entries. Multiplayer synchronization remains stabilized, identity composed, and origin unknown. |
| Repeated empty inspection | Two cupboard reselect and stabilization cycles kept the count at zero and confirmed action count at two. They created no prospective learning outcome. | `qa7-repeated-noop-observer.json`. This is a limited no-op inspection check. |
| Singleplayer transfers | Take All and Put in Container changed Sugar Cubes from one to zero and back to one, with two own-action journal deltas. | `ui-qa-solo7.json`. Local synchronization was verified, identity composed, and origin unknown. |
| Singleplayer Quit and Continue | Iteration 12 restored the same private scope, exact old waypoint IDs and coordinates, the new persistent waypoint, the Sugar Cubes baseline of one, and both transfer journals. | `solo-12/ui-qa-solo12.json`, `solo-12/baseline-comparison.json`. This is normal-exit durability at the tested display size. |
| Paused singleplayer work | Native extraction jobs and search advanced while `gameHours` and `activeSeconds` remained exact between captures at 13.124 and 286.620 session seconds. Private edits and Quit and Continue worked. | `solo-12/ui-qa-solo12.json`. This establishes paused background progress, rather than extraction completion or a frame-budget pass. |
| Walking visits | Real walking produced searchable new 10-tile visited cells without container inspection. A singleplayer crossing used closed inventory panes. Iteration 14 preserved two new multiplayer visit IDs and their original first timestamps across two reconnects. | `solo-12/ui-qa-solo12.json`, `ui-qa-13.json`, and native iteration 14 checksummed readbacks. No inventory observation was fabricated. |
| Synchronized rules | The multiplayer client observed threshold 7, interval 13 game hours, visit restriction 17 game hours, and construction and safehouse restrictions false. | `qa4-final-observer.json`. These properties do not establish current container eligibility or natural refill. |

## Inferred routing and driving

Multiplayer iteration 13 requested Start new trip through the native interface. The request promoted pending street work and then graph work to priority 2. Repeated same-input requests advanced the existing graph job rather than restarting it. A two-leg route of 60.447265625 tiles became feasible at the default 1 ms and 1,000-operation settings. These are observed workflow results, rather than an accepted completion-time budget.

The initial explored-map fixture had no routable graph. The run explicitly enabled full map knowledge for the session and geometric inferred connectivity. These choices exposed usable geometry, but neither choice certifies physical road connectivity. Native matches remained estimated with an `uncertain_map_match` warning.

Ordinary reverse, forward, steering, brake, and dashboard engine-stop controls moved the car and changed the guidance distances. The HUD displayed Reversing during reverse. Body-panel damage from low-speed fence contacts left guidance active while the engine remained at condition 100. Later contacts reduced the engine to 85. This qualifies the tested body-wear case, rather than every handling, trailer, or vehicle-context change.

The configured 12-tile arrival radius recorded the first stop as arrived, and the HUD displayed 1/2 arrived. Its arrival record had `objectiveComplete=false`, and acquisition objectives remained empty. A fence ended the second-leg attempt about 17 tiles short. Complete traversal, collision-free routing, missed-turn recovery, every maneuver, and second-stop arrival remain unqualified.

Native fuel units `l` and capacity 59 were readable. Multiplayer fuel synchronization remained unverified, modeled driving time remained unavailable, and strict travel and fuel learning abstained. Actual inferred driving does not establish a valid training sample, calibrated ETA, or fuel accuracy.

## Exit repair and reconnect durability

Iteration 13 exposed two real failures. Ten live visits became six after ordinary Quit and reconnect. Independently decoded memory generation 238 held revision 418 and five visits, while the live pre-quit state had revision 450 and ten visits. Reconnect recorded the current cell again. Separately, library Load cleared execution in the running app, but the previous trip returned paused after reconnect. Four confirmed transfer actions and retained container journals, original waypoints, and named plans survived. The failed run did not recover its lost visits.

Iteration 14 marks intentional execution clears and pauses dirty. It drains pending writes at the verified native `OnPostSave` boundary before Lua reset. A narrow stock disconnect-UI callback also drains after native event callbacks are cleared. Installed-engine fixtures cover no-tick exit, duplicate shutdown, callback reset, in-flight writes, and execution clear paths.

The native iteration 14 recheck used real walking and normal library Load and Apply. Before the first ordinary Quit, the raw state held revision 431, eight visits, no execution, and a pending memory write. No forced save wait preceded Quit. Persisted memory generation 240 held revision 431 and retained both new visit IDs with their original timestamps. Execution generation 78 contained no execution.

The first reconnect read memory generation 240 with raw revision 433, all eight visits, and no execution. A second ordinary Quit and reconnect read generation 242 with revision 438, all eight visits, and no execution. The final persisted memory generation was 243 at revision 438, and execution remained absent in generation 78. Independent `qa14-check.py` validation passed all copied segments, checksums, new-visit timestamps, reconnect states, transfer action IDs, container journals, three markers, four library routes, and settings comparisons. Baselines also remained exact.

The native map later refused to open with its TooDark guard. The pre-quit and reconnect Memory readbacks did not render. The reconnect durability result rests on raw app observations and independently decoded native persisted files retained under `qa14-persisted-after-quit`. It does not claim that all restored Memory rows were visibly queried after reconnect. The repair is prospective and does not reconstruct the visits already lost in iteration 13. Unexpected network-loss behavior remains unqualified in the real UI. Its disconnect callback has fixture coverage only.

## Source completeness and native limits

The bundled base-game snapshot contains 2,452 records and 40,592 possible-source relations across ten JSON files totaling 20,576,699 bytes. Literal parsing, exact regeneration, pack ingestion, and room-class binding have fixture coverage. The [fixed built-in cache contract](architecture.md#fixed-built-in-data-cache) requires exact dataset and manifest identity. External providers remain passive JSON.

Singleplayer iteration 12 first observed source readiness at 13.124 session seconds and an actual AmbulanceDriverOutfit distribution row by 33.249 seconds. Multiplayer iteration 13 observed the row by 28.886 active seconds during pending native indexing. The inspector retained source path, lineage, unknown applicability, snapshot certainty, and partial-coverage gaps. Capture times bound observation rather than exact transition times.

The actual singleplayer SugarCubes item query returned zero at 286.620 session seconds despite acquisition of 5,333 native item and vehicle records before recipes. Earlier bounded extraction reached a 60,000-record cap with partial distributions and relations and unavailable zones. Complete native item and world publication, conditional possible-location queries, and live room-class binding remain unqualified. The base snapshot declares 598 unsupported facts, unknown server overrides and dynamic conditions, and unverified runtime applicability. The `all` fallback remains unlocated.

The two external source families contain 151 KnoxToolkit references and eight reviewed PZwiki annotations. The game-derived base snapshot is not a third independent external publisher. The PRD's third independent source remains incomplete pending suitable data and redistribution rights. See [source access evidence](provider-access-ledger.md).

The inspected native path supplies no persistent container generation, verified initial multiplayer inventory-completion marker, or durable proof of natural fixture origin. Atlas therefore retains composed identity, stabilized multiplayer samples, and unknown origin. Strict revisit learning cannot train from the ordinary native path. Algorithm fixtures prove conditional math and abstention behavior, rather than a native refill forecast. See [native rules and observation limits](native-rules.md).

The native street reader acquired 1,098 records with x and y geometry and unknown grade. The default graph produced no certified edges from those streets. Strict validated map matching and travel-model training remain unavailable for this input. Explicit inference and compatible verified geometry are separate opt-in inputs. Limited inferred driving above does not close that native-data gap.

One singleplayer iteration 12 query event recorded a useful result after 121 ms, rendering after 126 ms, and completion after 308 ms. This was one event from a cloned cache. There were no repeated trials, spread, paired baseline, identified limiter, or reference-hardware qualification. It establishes neither p95 nor the 150 ms target, a speedup, frame pacing, or minimum FPS.

## Historical failures and bounded repairs

| Earlier outcome | Later evidence | Remaining limit |
| --- | --- | --- |
| Iteration 5 memory size failure and iteration 6 missing confirmed journal | Iteration 7 demonstrated segmented persistence and confirmed actions. Iteration 14 preserved the tested actions and journals through two reconnects. | Crash, disk exhaustion, migrations, and every payload size remain open. |
| Iteration 8 stale Reversing text and distance after pause | Iteration 10 restored correct paused guidance. Iteration 13 demonstrated active inferred guidance and body-wear tolerance. | Full context-change and route-resume matrix remains open. |
| Iteration 10 caught `Query.fail` stack | Iterations 11 and 12 preserved results and recovered from the tested malformed inputs without new parser stacks. | All adversarial inputs and localized interaction remain open. |
| Iteration 11 stale waypoint inspector, then iteration 12 empty Note edit field | Iteration 12 cleared the inspector after deletion. Iteration 13 preserved authored fields through a name-only edit. | Every dialog, input device, and display variant remains open. |
| Iteration 13 rejected floor 100 without visible feedback | Iteration 14 displayed and retained inline feedback, preserved fields, and saved a corrected record. | Full validation and accessibility matrix remains open. |
| Iteration 13 recent-visit loss and stopped trip returning | Iteration 14 checksummed native files and two ordinary reconnects retained the tested visits and cleared execution. | Old lost visits remain lost. Crash and network-loss recovery remain open. |
| Previous 16-bit PNG preview rejected as `PreviewFormat` | An 8-bit PNG exported from the original SVG passed the installed native validator, including integrated iteration 14. | Steam authentication, upload, publication, and fresh subscription remain open. |
| Earlier heap-failing observer raw export | Iteration 8 exported a bounded JSONL prefix of 10,000 records and 5,000 relations. All 15,000 rows parsed without new export-time app or scheduler errors. | The declared full corpus was 64,665 records and 350,000 relations. The prefix does not establish complete export. |

Private storage permits 64 MiB, 1,024 segments, and four million data nodes. A native-engine fixture round-tripped 9 MiB across 145 segments with simulated file I/O. Public caches retain separate 8 MiB and 128-segment limits. The live reconnect passes cover ordinary data, rather than every larger payload.

## Automated coverage and requirement map

`integrated14/report.json` records 32 passing checks, including the archive contract, launcher safety, portable domain suites, 123,120 independent regex-oracle comparisons, source regeneration, native storage and codec contracts, compiler bounds, the native Workshop package validator, and source stability. Installed-engine suites include 89 application workflow cases, 29 UI dataflow cases, six scheduler cases, and eight catalog-composition cases. Fixtures do not substitute for the separate gameplay observations.

The installed `SteamWorkshopItem` reader and `validateContents` check metadata, preview, version folders, mod IDs, and content types in a disposable local cache. This invokes no Steam API initialization, authentication, upload, publication, or subscription. The Workshop item ID remains blank and visibility private. Owner Steam deployment and a fresh subscription remain required release work.

The [verification instructions](verification.md) describe `python3 tools/verify.py` and its installed-engine `--game` option. These commands build and check an archive but do not launch gameplay. Each report records the tested source identity and archive hash.

| PRD scenarios | Existing coverage | Remaining qualification |
| --- | --- | --- |
| T01 installation and lifecycle | Native staging, package validation, singleplayer activation, dedicated opt-in, and ordinary reconnects. | Hosted multiplayer, Steam authentication, fresh subscription, second client, restart and update matrix. Original absent-server activation failed. |
| T02 native map parity | Reversible overlay fixtures and limited live native tools and notes. | Complete symbols, exploration, map tools, minimap, input, and display scaling. |
| T03 workspace and settings | UI dataflow, validation, scope, persistence, and selected real controls. | All controls, physical controller, scaling, focus, and accessibility. |
| T04 local extraction | Acquisition, relation, and room-binding fixtures with explicit gaps. Useful partial live results. | Complete publication, active-map and load-order coverage, new snapshots, and supported-build matrix. |
| T05 providers and lineage | Policy, provenance, relation, and literal-export fixtures. Two external source families and a game-derived snapshot. | Third independent permissioned external family and all real-source policy combinations. |
| T06 refresh and recovery | Refresh, cancellation, validation, storage, and one live purge and refresh cycle. | Package updates and offline recovery. Approved snapshots replace general live HTTPS. |
| T07 query semantics | Query, relation, candidate, index, and app fixtures. Live private edits, partial catalog search, and malformed-input recovery. | Complete universal catalog and conditional possible-location workflows. |
| T08 regex and localization | Bounded regex tests, independent byte-regex oracle, and native Unicode contracts. | Real localized names and input, adversarial interaction, and display. |
| T09 route UI | App and UI fixtures plus selected native library and draft controls. | Complete ordered-stop editing, locks, dependencies, and itinerary controls. |
| T10 graph correctness | Independent small-graph oracles and geometry fixtures. One completed inferred live graph. | Certified world connectivity, floors, restrictions, and complete actual traversal. |
| T11 constraints and optimization | Objectives, directed obligations, conflicts, and optimization fixtures. | Live restrictions, risk, closures, and route-order scenarios. |
| T12 driving and maneuvers | Navigation fixtures, native inferred guidance, and first-stop arrival without acquisition completion. | Complete journey, second arrival, missed turns, all context changes, timing, and replan. |
| T13 vehicle, ETA, and fuel | Tracking and context fixtures, native motion, body-wear tolerance, and fuel-unit metadata. | Complete vehicle identity, towing, fuel synchronization, and calibrated estimates. |
| T14 inspection truth | Memory and transfer contracts, live transfers, and retained action IDs and journals. | Completion and cancellation, interference, all container kinds, and initial multiplayer synchronization gap. |
| T15 interference and identity | Contamination, quarantine, scope, and identity fixtures. | Other-player changes, resets, moved objects, and ambiguous identities. Native persistent generation remains unavailable. |
| T16 rules and inference | Rule adapters, direct counts, conservative learning fixtures, and five live session properties. | Natural refill, custom rules, contaminated comparisons, and hidden current eligibility. |
| T17 uncertainty and calibration | Learning math, abstention, moments, and forecast fixtures. | Prospective held-out calibration. Strict native revisit training remains unavailable. |
| T18 durability and privacy | Recovery, import, scope, retention, capacity, and profile fixtures. Normal singleplayer exit and multiplayer two-reconnect passes. | Crash, disk exhaustion, migration, subscription replacement, and redacted exports. |
| T19 scale and soak | Cooperative jobs, cancellation, deadlines, allocation, and capacity contracts. | Accepted paired frame-tail, latency, memory, allocation, disk, and long-session budgets. |
| T20 packaging and exploration | Reproducible archives, native validator, tested package identities, and retained gameplay captures. | Authenticated upload, fresh subscription, final release evidence, and full cross-feature exploration. |
| T21 scoped road edits | Directed and retained-suffix oracles, previews, cancellation, and stale-job fixtures. | Actual road selection, every scope, controller equivalents, and missed required sections while driving. |
| T22 library and resume | Serialization, preview, draft, settings, rebinding, and trip fixtures. Native clipboard, selected library controls, paused restoration, and persistent execution clear. | Full resume matrix, changed origins, reversed routes, updates, and incompatible worlds. |

These mappings identify relevant evidence. They do not assert that every normative requirement in a scenario passed. PRD.md and the approved scope remain the completion authority.

## Release status

The full PRD remains incomplete. Principal gaps include complete native item and world publication, conditional location queries, all source-policy semantics, a third independent permissioned external source, certified physical route data, complete traversal, towing, calibrated ETA and fuel, and strict native refill training. Windows, other game builds, physical controller input, hosted multiplayer, real network-loss recovery, full native-map and minimap parity, held-out calibration, frame-tail soak, and accepted p95 measurements remain unqualified.

The latest bounded passes establish useful native behavior and prospective normal-exit repair. They do not establish every mod combination, cross-platform support, accepted reference-hardware performance, Steam subscription delivery, Workshop publication, or a complete release verdict.
