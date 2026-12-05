# Approved implementation scope

The original Atlas.txt is preserved verbatim in PRD.md. This addendum records the user's subsequent decisions. These later instructions govern where they differ from that original document.

The user selected, “Keep it standalone through Workshop, allow normal server activation for multiplayer, and deliver external data through Workshop snapshot packs.” General live HTTPS refresh is therefore replaced by validated local snapshot-pack refresh and ordinary Steam Workshop updates. Independent activation on a server that omits Atlas is not a native release promise.

The user then said, “No Claude for now”. GPT poteto agents may write and review the frontend for this build. Claude authentication is not a blocker under this instruction.

The latest instruction is, “Servers can opt in as needed but it should be built client only and we can inject with luabuddy later. The idea though isn’t to need it”. Production code belongs exclusively in client Lua. Normal server activation is supported through mod metadata and native loading. KnoxAtlas neither depends on nor calls LuaBuddy. Future injection is external to this mod and does not justify a loader-specific implementation or custom installation step.

All remaining product behavior, evidence distinctions, private persistence, routing intent, input accessibility, performance goals, provenance rules, and real-game verification requirements remain governed by PRD.md. An unimplemented feature remains incomplete. The runtime probe's failure evidence remains valid for its original absent-server activation experiment, rather than being relabeled as a pass after the scope change.

The user subsequently said, “also note that 42.22.2 stable released today so ensure compatibility”. Project Zomboid 42.22.2 Stable is now the compatibility target. Earlier 42.21 evidence remains historical and does not establish support for the new build. The bundled data must identify its actual input version, and current compatibility claims require the updated installed-engine and native gameplay checks.
