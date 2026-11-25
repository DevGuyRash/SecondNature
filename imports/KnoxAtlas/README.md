# KnoxAtlas

KnoxAtlas adds search, route planning, navigation, and private exploration memory to Project Zomboid's native map. It is a standalone client Lua mod targeting 42.22.2 Stable. Players use the game's normal mod system. There is no LuaBuddy dependency, Java agent, companion service, or required navigation or tracking mod.

The package is a development build with incomplete release qualification. The [changelog](CHANGELOG.md) records its current development scope. The original specification is preserved unchanged in [PRD.md](PRD.md). The user's later [approved scope](docs/approved-scope.md) permits ordinary multiplayer server activation and passive Workshop snapshot packs. Executable production Lua lives only in the client directory. The shared directory contains translations.

## Use the atlas

Open the native map and choose **Atlas**, or press **Ctrl+F7**. Explore, Plan, Navigate, and Memory share the workspace. Read the [player guide](docs/using-knoxatlas.md) for selection, route edits, saved plans, observations, source choices, and private profiles.

Multiplayer servers enable the `KnoxAtlas` mod ID through normal server configuration. The package has no executable server Lua. A client selection alone did not survive the tested join lifecycle when the server omitted the mod. Server opt-in uses native metadata activation.

The repository contains the Workshop upload layout and a reproducible archive builder. The upload layout targets an existing private Workshop item. The recorded upload attempt did not complete. Steam upload verification and a fresh subscription remain release checks; building or validating the archive does not perform either.

## Evidence and private state

Search distinguishes game definitions, native placement, conditional possible sources, references, private annotations, and past observations. Unknown properties stay unknown. A possible source or an old inspection does not establish current inventory. Selected identities survive filtering and compatible source refresh. Counts describe the full selected set while detail actions prepare bounded batches.

Route plans retain ordered stops, approach review, explicit road intervals and direction, hard restrictions, scoped previews, undo, and named library revisions. Plan intent, disposable calculations, and trip progress are separate. Show does not start guidance. Arrival does not mark an objective collected. Unsupported or inferred road attributes remain visible.

Memory accepts deliberate inspections and confirmed native transfers. Composed identity, unknown origin, multiplayer synchronization limits, contamination, and rule changes constrain learning. Strict refill inference can abstain while useful remembered contents and private notes remain available. Predictions retain their meaning and history separately from current observations.

Private plans, preferences, annotations, observations, and learning use scoped native files outside the subscription directory. Segmented recovery generations protect ordinary writes. Public cache purge and private profile deletion are separate. Exports are explicit and reviewable. No observations or telemetry are uploaded by default.

## Local and external data

The bundled base-game snapshot contains 2,452 records and 40,592 possible-source relations extracted from the pinned 42.22.2 installation. It records distribution facts, weights, literal conditions, input hashes, and gaps. A fixed generated Lua cache supplies the shipped data without parsing the complete JSON dataset at startup. External packs remain passive data. Players do not run an exporter.

Three optional independent external source families ship with provenance and rights records. KnoxToolkit supplies 151 references, PZwiki supplies eight reviewed annotations, and PKSZ-TH supplies 794 historical quest-reference records. Historical references have unknown current applicability. They are not live quest state, certified current placement, or a dependency on the referenced quest mod. See the [source access ledger](docs/provider-access-ledger.md) and [rights notices](NOTICE.md).

Refresh reads installed snapshots locally. Workshop updates distribute replacement files. General runtime HTTPS is unavailable in the tested native environment. Source domain, region, and field preferences control mixing. Native definitions and placement retain authority. Removing one source removes its contribution and leaves private records independent.

## Verification and release status

The [qualification report](docs/qualification.md) separates portable checks, installed-engine contracts, actual gameplay, and unfinished release gates. Tests identify their package and engine hashes. A passing fixture does not certify real driving, multiplayer inventory synchronization, physical controller compatibility, calibration, or frame-time budgets.

Current work includes full native catalog capacity and scheduling, compact graph validation, wider singleplayer and multiplayer journeys, every setting's downstream effects, held-out travel and revisit outcomes, and paired performance and soak measurements. Hosted sessions, supported-platform qualification, and Steam subscription delivery also require their own evidence. The project does not claim that the entire PRD has passed.

## Build and verify

Developer checks require Python 3.10 or later and Lua 5.1. Players need neither tool.

```sh
python3 tools/verify.py
python3 tools/verify.py --game /path/to/ProjectZomboid/projectzomboid
python3 tools/build.py --output dist/KnoxAtlas.zip
```

The verifier builds the entire Workshop-layout artifact before running checks. It records immutable inputs, archive contents, expected and actual outcomes, and source stability. The optional game path runs the unmodified game's Kahlua engine and native package validator. It does not launch gameplay or authenticate Steam. See [verification instructions](docs/verification.md) for owned disposable gameplay sessions and [settings acceptance](docs/settings-verification.md) for the six per-option facets.

The [architecture](docs/architecture.md), [planning policies](docs/planning-policies.md), [snapshot contract](docs/snapshot-schema.md), and [native observation limits](docs/native-rules.md) describe the implementation boundaries. [Runtime feasibility findings](docs/runtime-feasibility.md) retain the original capability experiments.
