# 3. The former mods' names are dropped, and nothing is imported from them

- Status: accepted
- Date: 2026-12-05

## Context

The first plan for the merge carried every player's saved data and settings over from the four former mods. The author changed this the same day: "we really want to build this migration in a way that is timeless. There will be no previous users." They also asked that work should never have to start from a former mod's name: "The old names are being dropped entirely."

## Decision

The former mods' names appear nowhere in the repository except where they are history: the [release notes](../releases/index.md), the [research](../research/index.md) and git. Second Nature reads no file, key, option or path of the former mods: what it keeps is created by Second Nature, at the current version of its shape ([saved data](../data/index.md)). The former repositories' histories are imported into git so that no work is lost, and none of their code is built, shipped or tested.

## Consequences

- `tools/verify.py` fails if a former name appears in any tracked file outside the release notes, the research and its own list of the names.
- Issues, branches, commits, docs and code name the module or core service a change belongs to, never a former mod.
- A player who still has a former mod enabled loses nothing to a path collision: every Second Nature Lua path starts with `SecondNature/`, and the matching module stays off and says so once ([architecture](../architecture/index.md#folder-layout)).
