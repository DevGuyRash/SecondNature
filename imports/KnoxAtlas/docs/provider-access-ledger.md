# Provider access ledger

This ledger supports the user's instruction, "Build the ENTIRE thing", under the approved [Workshop snapshot scope](approved-scope.md). External reuse grants and access evidence were checked on 2026-11-08. The base-game permission basis was checked against the official terms and modding policy on 2026-11-09. Listing a dataset here does not establish a completed gameplay integration.

Two external source families have usable published reuse grants. The target of three genuinely independent permissioned external adapters remains incomplete. The package contains 151 KnoxToolkit records, eight reviewed PZwiki text annotations, and a separate base-game-derived snapshot. The base-game data shares game lineage with local definitions and does not supply a third independent external publisher. See the [rights notices](../NOTICE.md) and [current qualification record](qualification.md). Canonical JSON, GeoJSON, and wiki JSON are formats, not independent sources.

## Bundled base-game facts

The permission basis for this snapshot is section 2.1 of the [Project Zomboid terms](https://projectzomboid.com/blog/support/terms-conditions/), which permits modification and distribution of base contents subject to its restrictions. The project uses that grant for a noncommercial game mod. The [modding policy](https://projectzomboid.com/blog/modding-policy/) still requires permission for other authors' material. These terms do not grant rights over another mod's data.

The developer tool `tools/export_vanilla_sources.py` parses bounded literal tables from a pinned local 42.22.2 installation without executing Lua. It validates item IDs against native script declarations and preserves repeated native entries separately. It does not copy Lua functions, artwork, images, map tiles, or third-party mod material. Players receive the normalized files through the Workshop-layout package and do not run this tool.

The snapshot's identity is provider `pz_base_42_21`, lineage `theindiestone:projectzomboid:42.22.2`, and dataset version `42.22.2-55365a5285f93e12`. The provider ID is an opaque compatibility key retained to preserve saved source preferences and strong IDs. The source JAR hash is `3c4a7c5f149d784758c6fb5f8fa85f3a21d572e38bc081400e89035f8120d287`, with Steam build `26486631`. The ten `vanilla-sources-*.json` files total 20,576,699 bytes. They contain 1,937 distribution records, 515 room-class records, and 40,592 possible-source relations. [The packaged provenance](../Contents/mods/KnoxAtlas/42/media/knoxatlas/vanilla-provenance.json) records relative input paths, hashes, coverage, transformations, and segment hashes. [The packaged notice](../Contents/mods/KnoxAtlas/42/media/knoxatlas/vanilla-NOTICE.txt) records attribution and the permission basis.

The coverage is partial. It reports 332 unresolved item references, 18 unresolved procedural references, 247 unresolved table references, and one unpaired array, totaling 598 unsupported facts. Native weights and rolls are recorded facts, not computed loot probabilities. The tool does not execute dynamic code, callbacks, or runtime merges. Server overrides, conditional eligibility, world placement, and current contents remain unknown. A build declaration of 42.22.2 identifies the input, while `compatibility.verified=false` preserves unverified runtime applicability.

Current client source enables the bundled base-game snapshot independently of optional external-provider settings. The installed files are its offline copy, so the client does not serialize the 20.6 MB dataset into an 8 MiB public-cache payload. Generic room-class binding can connect compatible claims to matching active native room metadata, preserving provider ownership and provenance. The `all` room fallback remains unlocated. Binding does not establish a physical container, spawn eligibility, or an observed item. Both the 42.22.2 converted-save singleplayer and fresh ordinary multiplayer checks, plus historical 42.21 singleplayer iteration 12, displayed an actual AmbulanceDriverOutfit distribution result with this provider's provenance while native indexing remained pending. Source readiness and that searchable result are distinct observations. Complete native item publication, applied source-policy semantics, and conditional possible-location queries remain unqualified in gameplay.

## Obtainable source families

| Source | Published grant | Access evidence | Coverage and lineage | Current status |
| --- | --- | --- | --- | --- |
| KnoxToolkit | Its [reuse notice](https://knoxtoolkit.com/sources/) permits download and reuse of four named JSON files with a link credit. The grant covers its compilation and original descriptions. | All four named endpoints returned HTTP 200 and parsed as JSON without authentication. | Traits, occupations, and skills. Values derive from game files and some PZwiki facts. Original descriptions belong to KnoxToolkit. | Bundled attributed snapshot with 151 records. Runtime build applicability remains unknown. |
| PZwiki | Its [copyright policy](https://pzwiki.net/wiki/PZwiki:Copyrights) licenses wiki content under [CC BY-NC-SA 3.0](https://creativecommons.org/licenses/by-nc-sa/3.0/), with exclusions for developer-owned images, art, and lore and any separately stated terms. | The actual read-only MediaWiki endpoint returned HTTP 200 for revision metadata and one wikitext page. No credentials were required. | Wiki-authored text, names, aliases, and annotations. Each selected record needs its own page revision and applicability. | Bundled selection of eight reviewed text annotations with revision attribution and share-alike notices. Runtime build applicability remains unknown. Full-page ingestion and all-asset reuse are not established. |

KnoxToolkit and PZwiki have distinct publishers, but KnoxToolkit explicitly derives some facts from PZwiki. Those fields retain PZwiki lineage and cannot establish independent corroboration. Game-derived numbers retain game lineage. The KnoxToolkit grant permits its authored descriptions and compilation, rather than turning every value into independent evidence. The [KnoxToolkit source page](https://knoxtoolkit.com/sources/) identifies these dependencies.

### KnoxToolkit access record

The [owner-published endpoint list](https://knoxtoolkit.com/llms.txt) agrees with the reuse notice. The following are live response measurements from this check. JSON bodies were read into memory after the reuse grant was found and were not saved to the repository.

| Endpoint | Bytes | Records | SHA-256 |
| --- | --- | --- | --- |
| [meta.json](https://knoxtoolkit.com/data/meta.json) | 221 | Metadata only | `532560579890693ca0b8acd8d2229e4bf0211952b66a8027466be31ed8642d66` |
| [traits.json](https://knoxtoolkit.com/data/traits.json) | 24,538 | 91 | `8a27fded76f9be0062d5706fb5fd54be11068148cda0ffcc35d0a34cb03d04e1` |
| [occupations.json](https://knoxtoolkit.com/data/occupations.json) | 3,794 | 25 | `b2350a4b5f891dc549677efbe1f9a4ee1e138dab03b37d2b819f213c390da26e` |
| [skills.json](https://knoxtoolkit.com/data/skills.json) | 6,173 | 35 | `c8a54f4c221a5cf39bef536734b88f2d5c290c90076b380962ca3162cbcd9e51` |

The three record files contain `source`, `license`, and `data`. Their license field says `facts; credit knoxtoolkit.com`. Metadata reports script build `42.18`, code build `42.20.2`, and build date `2026-10-23`. Its `trait_definitions` count is 97, while the downloadable traits table contains 91 records. The metadata count therefore cannot stand in for the exported table count.

These endpoints supply no coordinate system or floor geometry. The named grant does not include a town or POI feed, images, or the whole website. No expiry or retention limit appears in the reuse notice. No numerical rate limit, schema version, update SLA, or bulk-service contract was established. Static pack publication can use the named files and record their hashes and declared builds. Runtime refresh remains a local reread under the approved scope.

### PZwiki access record

Direct HTTPS reads of the policy page and `https://pzwiki.net/w/api.php` succeeded with an identifying `User-Agent` of `KnoxAtlas-provider-license-check/1.0`. The browser search tool reported restricted URLs. A later request using Python's default user agent received HTTP 403. Access evidence is limited to the successful identified requests and does not promise universal anonymous access or justify attempts to bypass a denial.

The policy page identifies revision `1156861`, last edited `2025-09-25T12:00`. The `siteinfo` query returned empty `rightsinfo.url` and `rightsinfo.text`, so that API field does not supply the license evidence. The published policy supplies it.

| Read-only query | Observed result |
| --- | --- |
| [Muldraugh revision metadata](https://pzwiki.net/w/api.php?action=query&prop=revisions&rvprop=ids%7Ctimestamp&titles=Muldraugh&format=json&formatversion=2) | HTTP 200. Page ID `3362`. Revision `1640083`. Timestamp `2026-10-16T04:07:14Z`. |
| [Hammer revision and content](https://pzwiki.net/w/api.php?action=query&prop=revisions&rvprop=ids%7Ctimestamp%7Ccontent&rvslots=main&titles=Hammer&format=json&formatversion=2) | HTTP 200. Page ID `124827`. Revision `690535`. Timestamp `2024-12-18T16:35:44Z`. Main slot reports `wikitext` and `text/x-wiki`, with 25 content characters. |

These probes establish a real accessible endpoint, rather than inferring access from generic MediaWiki documentation. They do not certify a current gameplay dataset, numerical rate limits, full-wiki coverage, or stable availability. A snapshot must preserve article identity, revision, original URL, license, attribution, and its own transformations. It must exclude developer-owned images, art, and lore and any record with incompatible terms. It must treat wiki-derived facts copied through another website as the same upstream lineage. No numerical request quota or retention expiry was established in the inspected policy.

## Sources that remain blocked or do not add independence

| Candidate | Primary evidence | Decision and missing condition |
| --- | --- | --- |
| Official map and PZmap | [map.projectzomboid.com](https://map.projectzomboid.com/) redirects to [pzmap.org](https://pzmap.org/). The destination separates its MIT software from copyrighted textures and says mod maps use assumed permission. | One source family. The software license does not establish redistribution rights for the hosted annotation database, renders, or every mod map. A specific reusable dataset grant and its lineage remain necessary. |
| userbig/pzmap | Its [README](https://github.com/userbig/pzmap) explicitly separates MIT code from game-derived data and tiles owned by The Indie Stone. | The code grant cannot certify the hosted dataset. Its game extraction does not create independent game evidence. |
| FanMap42 and hcbt/zmap POIs | [FanMap42](https://fanmap42.com/) credits PZwiki volunteers. The [zmap attribution record](https://raw.githubusercontent.com/hcbt/zmap/master/data/ATTRIBUTION.md) says its POIs come from the official map and PZwiki. | Mirrors of the PZwiki annotation family do not add sources. The mirror's licensing interpretation does not replace the original license or prove rights over game assets. |
| PinDrop | Its [terms](https://pindrop.gg/terms), updated 2026-05-07, prohibit systematic database compilation without written permission and restrict automated gathering. | Disabled. Written authorization for a specified export and snapshot redistribution is missing. No dataset request or harvest occurred. |
| Location Identifier Framework | The [repository](https://github.com/Arendameth/Location-Identifier-Framework) and [license](https://raw.githubusercontent.com/Arendameth/Location-Identifier-Framework/main/LICENSE) say MIT. Its [Workshop description](https://steamcommunity.com/sharedfiles/filedetails/?id=3473144811) credits Braven's Where Am I data and states that extensions require express permission. | Blocked on underlying data rights. The original data owner's grant must cover redistribution by another publisher. The repository license alone does not resolve the conflicting attribution and Workshop notice. |
| VainAsher knowledge base | Its [README](https://raw.githubusercontent.com/VainAsher/project-zomboid-kb/main/README.md) separates MIT software from reserved content. Its [content license](https://raw.githubusercontent.com/VainAsher/project-zomboid-kb/main/LICENSE-CONTENT.md) reserves content rights. | No grant for repackaging the knowledge-base content was established. Its scripts cannot supply a content license. |
| pzfans | Its [about page](https://pzfans.com/about/) separates upstream MIT conversion tools from its site-specific content and copyrighted game assets. | No structured dataset redistribution grant was established. Shared conversion tooling does not establish independence or content rights. |

### Location Identifier Framework provenance check

The inspected repository revision is `6b312fb7377ef6598d72f1f948ce2edb5323e049`. Its Build 42 [location table](https://github.com/Arendameth/Location-Identifier-Framework/blob/6b312fb7377ef6598d72f1f948ce2edb5323e049/Location%20Identifier%20Framework/Contents/mods/Location%20Identifier%20Framework/42.0/media/lua/client/LIF_Locations.lua) starts by assigning original data authorship and rights to Braven. The owner's Workshop description says Braven permitted that project to build upon the data, while requiring express permission for extensions. No onward redistribution grant from Braven was found. Inspection stopped without packaging the table or executing its Lua.

The [upstream README](https://raw.githubusercontent.com/Arendameth/Location-Identifier-Framework/main/README.md) also warns that Build 41 and Build 42 share location data and require coordinate corrections. Even an eventual rights grant would not certify build applicability or boundary accuracy.

## Release accounting

`SRC-02` remains incomplete. The package has two external publisher families with identified usable grants and a separate game-derived snapshot. There is no verified third independent external dataset. `SRC-03` still requires each enabled pack's applicability, attribution, retention, and schema records. The missing third source requires suitable data and redistribution rights. PRD.md explicitly permits retaining this target as blocked when permissions or transport prevent it. Another mirror, format, or game extraction does not satisfy it.

The official base-content grant supplies the stated basis for the local game snapshot. It does not supply another provider's compilation rights or another mod author's content rights. Approval to distribute snapshots does not replace those grants.

## Separate finding outside this assignment

An existing unrelated desktop application also uses the name [Knox Atlas](https://github.com/TheMysticTurtle/Knox-Atlas). Its README identifies PolyForm Strict terms and requires written permission for redistribution. This investigation did not copy its code, assets, or data and makes no trademark determination. Product naming review lies outside the provider-access assignment.
