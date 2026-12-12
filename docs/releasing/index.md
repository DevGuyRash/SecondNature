# Releasing

Second Nature has one version, one GitHub release per version and one Workshop item, [3847462147](https://steamcommunity.com/sharedfiles/filedetails/?id=3847462147).

No tag, GitHub release or Workshop upload happens until the author has signed off on that release ([decision 5](../decisions/0005-work-tracking-and-landing.md)).

1. Bump `modversion` in `mods/SecondNature/42/mod.info` and write the player-facing notes in `docs/releases/release-<version>.md`.
2. Land the change on `main` through a pull request whose checks pass, after the full local verify with the game (see [testing](../testing/index.md)).
3. Publish a GitHub release tagged `v<version>` at that pull request's merge commit (`gh pr view <n> --json mergeCommit`), never at a local ref.
4. Wait for the **Build release assets** workflow to attach the checked package.
5. Upload to the Workshop with the shared publisher, as described in [Workshop publishing](workshop.md). The Workshop description, `workshop/description.txt`, must stay at or under 8000 bytes.

Earlier release notes are in [releases](../releases/index.md).
