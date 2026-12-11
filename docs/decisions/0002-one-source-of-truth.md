# 2. One source of truth for every piece of logic

- Status: accepted
- Date: 2026-12-05

## Context

Merging four mods by moving their files into one place would have left each concern they shared written two, three or four times. The author asked for the opposite: "We deduplicate any logic", and later "SSOT applies to everything, not one slice" and "yeah we definitely want SSOT so deep refactorings are a go". An earlier slice had left two scans in place because merging them meant rewriting both without tests; that was the case this decision settles.

## Decision

Every piece of logic exists once. When two parts of the mod need the same thing, it lives in the core and both use it. A module keeps only what is truly its own: its ranking, its policy, its words and its UI content, passed to the core as options. Deduplication is never deferred to a follow-up or skipped because the rewrite is large: the behaviour that must not change is protected by tests written to the [testing rules](../testing/index.md#how-tests-are-written), with expected values taken from the game, measured facts or numbers worked out by hand, and then the deep refactoring is done.

## Consequences

- Rule 1 of [the architecture](../architecture/index.md#the-rules) states this, and the [core services](../core/index.md) page lists each shared service and where it came from.
- `tools/verify.py` (through its source checks) enforces part of it: no module requires another module, and selected helpers that live once in the client Lua (for example reading the clock, which only `Core/Runtime/Clock.lua` may do) are refused elsewhere. The rest is the rule itself, kept by review.
- A change that touches an area leaves no duplicated logic in that area. Anything left module-specific is reported with the reason it is not shared logic.
