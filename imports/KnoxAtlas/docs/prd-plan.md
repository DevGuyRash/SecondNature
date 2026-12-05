# Building the rest of the PRD

The order follows the PRD's own stages (section 20). Each step lands as its own change, tested in the game, before the next starts. Requirement IDs are from PRD section 21. Optimisation comes again once everything is in.

The status after 2.1.0, from an independent review of all 114 requirements: 18 met, 58 partly, 28 not built, 4 changed by the user, 6 built but without the evidence asked for. After 2.2.0, see docs/traceability.md (written by tools/trace.py).

## Stage B: the local atlas and its interface

1. **Queries.** *Done (PR 30); room, area and trip scopes, recipes, aliases, facets for evidence, freshness, state, region and floor, and a reason for every condition added after it, with unit tests; not yet checked in the game.* One typed query model behind the search field and a visual builder: facets with counts, ANY/ALL/NOT, match scope (container, building, area), unknown values that are neither zero nor false, item IDs and aliases, an explanation for every result. QRY-01 to QRY-04, QRY-06, QRY-08.
2. **Selection and batches.** *Done (PR 31).* Checkboxes, a selection tray that survives filtering, "this page" versus "all matching" with a stable snapshot; show, save as collection, tag, compare, add to route, create route. Saved searches. QRY-07, QRY-09, QRY-10, UX-08.
3. **Places and collections.** *Done (PR 32).* Notes, tags, folders, floors, visibility, import and export of saved places and collections. UX-07.
4. **Workspace and settings.** *Done (PRs 34, 35); Navigate is a tab of the same panel; settings profiles and a session layer in 2.5.0.* Explore, Plan, Navigate and Memory as views of one state; settings with reset, scope and profiles; contrast and scale; full map reveal as a reversible layer. UX-02, UX-03, UX-05, UX-06.
5. **Snapshot packs.** *Done (PRs 36, 38); no real pack ships, so the three-provider target is blocked.* The provider registry and Workshop snapshot packs the user chose, with provenance, licences, per-field precedence, lineage and atomic refresh from a newer pack. SRC-01 to SRC-06, SRC-09, DAT-09.

## Stage C: routing and driving

6. **Route model.** *Done (PRs 37, 43).* Locks, dependencies, optional stops, approach points and floors, return trips; stops, legs and road constraints as separate things. NAV-06, NAV-09, NAV-15.
7. **Road constraints.** *Done (PRs 39, 43); part-intervals for must-use are in (this branch); turn costs are not built, see docs/developing.md.* Directed intervals with must-use, prefer and avoid; conflicts with hard rules shown and resolved by the player; turn-aware search. NAV-01, NAV-02, NAV-16, NAV-19.
8. **Objectives and avoidance.** *Done (PR 40); surfaces are not in the map data.* Fuel and balanced objectives, surfaces, regions and no-go areas as preferences or prohibitions. NAV-03 to NAV-05.
9. **Scoped recalculation and previews.** *Done (PRs 41, 44, and this branch): every edit that moves the road or the order is previewed; this leg, from here on, the way in to a stop and best remaining via a road; not the PRD's approach to a road entry.* Approach only, this leg, from here on, best remaining; preview, apply, undo and redo on revisions. NAV-17, NAV-22, NAV-23.
10. **Route library and trips.** *Done (PRs 42, 48).* Templates separate from trips in progress; resume, start new, start from a stop; save as, duplicate, tags, search, import and export. NAV-18, NAV-20, NAV-21.
11. **Guidance.** *Done (PR 44) except heading-up, which the game map cannot do; not checked in a real drive.* Follow, browse and recenter, heading-up, auto-zoom; the two time estimates; corridor and detour queries. NAV-11, NAV-12, TEL-03, QRY-11.

## Stage D: memory, inference and vehicles

12. **Memory.** *Journal and reminders done (PR 45); basements, transformations and synchronisation gaps added after, not checked in the game.* A journal of changes, notes, bookmarks, reminders, retention choices, container identity across replacement. MEM-01 to MEM-08.
13. **Restock inference.** *Revisit model with its gate done (PRs 46, 48); pooling across room kinds, world and rules generations and the version table of the restock mechanics added after, not checked in the game; no mechanics hypotheses.* Hypotheses, revisit predictions and calibration, held back as words until the evidence passes the PRD's gate. RSP-04 to RSP-12.
14. **Vehicles and travel.** *Done (PRs 47, 48); trips, not legs, are the samples of the time interval; not checked in a real drive.* Condition, load and tow; fuel contamination; bounded statistics and calibrated uncertainty; anomaly proposals. TEL-01 to TEL-08.

## Stage E: qualification

15. **Evidence.** *docs/traceability.md (checked in CI) and docs/capabilities.json; no oracle-separated live suites, soak or scale runs, and no dedicated server run in this pass.* Capability records (G1 to G7), the traceability report, oracle-separated live suites, soak and scale runs, privacy and export review. DEP-03, DEP-05, DEP-06, REL-01 to REL-05, SYS-05 to SYS-09.
