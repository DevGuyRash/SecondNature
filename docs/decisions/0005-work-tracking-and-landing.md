# 5. Planned work lives in issues, and lands in small reviewed slices

- Status: accepted
- Date: 2026-12-05, reviewers changed 2026-12-11

## Context

The four former mods kept plans, known gaps and to-do lists inside their docs, where they went stale. The merge is worked on by several people and agents at once, so work has to be easy to find, small enough to review, and impossible to release by accident. The author asked: "Let's not over engineers and have endless review rounds please" and "no actual release until I sign off on it though".

## Decision

- Planned work and known bugs are [GitHub issues](https://github.com/DevGuyRash/SecondNature/issues) labelled by module (`module: core`, `module: autopilot`, `module: logistics`, `module: defense`, `module: map`). The docs describe what is, not what is planned.
- Each change is a small slice on its own branch, cut from `origin/main` in its own worktree, and merged by squash once its checks pass.
- Each slice gets one review round, run in parallel by two reviewers: Sonnet 5.5 at high effort and GPT 6.3 Astra at medium effort. Only real, player-facing defects are fixed after it.
- The full verify ([testing](../testing/index.md)) passes after the last change, and changes a player can see or feel are also checked in the real game.
- Slices do not bump the version or write release notes. A release follows [releasing](../releasing/index.md), and no tag, GitHub release or Workshop upload happens until the author signs off.

## Consequences

- When several agents work at once, each owns its own branch and worktree and never edits another's. Work that touches the same files is done one after another.
- A slice that finds work outside its scope files an issue or reports it instead of doing it.
