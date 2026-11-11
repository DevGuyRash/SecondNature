# KnoxAtlas rights and offline snapshot notices

Original KnoxAtlas source code remains the user's copyright. No general software license has been selected by this change. The third-party content grants below apply to their identified data files and do not license the original application code. Project Zomboid and its game data belong to The Indie Stone. This project does not claim endorsement by The Indie Stone, Knox Toolkit, PZwiki, tanpOpO, PKSZ, or their contributors.

## Knox Toolkit reference annotations

`Contents/mods/KnoxAtlas/42/media/knoxatlas/toolkit.json` contains 151 reference records converted from the four expressly reusable JSON endpoints at [Knox Toolkit](https://knoxtoolkit.com). They contain 91 traits, 25 occupations, and 35 skills. The metadata file is provenance, not another record table. The publisher reports game script build 42.18, code build 42.20.2, and compilation date 2026-10-23. Its metadata count of 97 trait definitions differs from the 91 exported trait records. The snapshot preserves the actual export count.

The [Knox Toolkit reuse notice](https://knoxtoolkit.com/sources/) grants download and reuse of `data/traits.json`, `data/occupations.json`, `data/skills.json`, and `data/meta.json` with a link credit to Knox Toolkit. That grant covers its compilation and original effect descriptions. The accompanying [Knox Toolkit license notice](Contents/mods/KnoxAtlas/42/media/knoxatlas/licenses/KnoxToolkit.txt) records the grant. The original JSON license field reads `facts; credit knoxtoolkit.com`.

The conversion preserves the permitted facts and original effect descriptions in data-only reference records. It adds namespaced IDs, source build fields, a reference category, and unknown-applicability labels. It removes HTML where present. Occupation and skill descriptions identify the reference category. No icons, maps, rendered pages, game code, or website code are included. The grant does not include the publisher's town or vehicle pages.

Knox Toolkit identifies game files and some PZwiki facts as its upstream sources. These facts retain that shared lineage. The snapshot does not treat Knox Toolkit and PZwiki as independent corroboration of a shared fact.

## PZwiki reviewed gameplay annotations

`Contents/mods/KnoxAtlas/42/media/knoxatlas/pzwiki.json` contains selected gameplay paragraphs from eight reviewed PZwiki article revisions. Copyright belongs to the PZwiki contributors. Under [PZwiki's copyright policy](https://pzwiki.net/wiki/PZwiki:Copyrights), this wiki-authored content is available under [Creative Commons Attribution-NonCommercial-ShareAlike 3.0 Unported](https://creativecommons.org/licenses/by-nc-sa/3.0/). Developer-owned images, art, and lore are excluded by that policy. None of those excluded materials are included in this snapshot.

The adaptation consists of selecting gameplay paragraphs and converting them to plaintext. It removes images, links, markup, templates, developer quotations, infoboxes, tables, and story sections. The Muldraugh annotation retains only its first sentence. These adapted annotations, including the selection and plaintext conversion, remain under CC BY-NC-SA 3.0. Preserve the article attribution, revision links, license notice, and description of changes when redistributing them. Commercial use of this licensed content is not permitted. The [full legal code](Contents/mods/KnoxAtlas/42/media/knoxatlas/licenses/CC-BY-NC-SA-3.0.txt) accompanies the pack. The license supplies no warranties.

The dataset preserves each article's title, page ID, revision timestamp, revision URL, history URL, reported article build, source-content hash, attribution, and license. The article history identifies the contributors. The following revisions are pinned for repeatable development refresh.

| Article and attribution | Revision | Revision timestamp in UTC | Article's reported build |
| --- | --- | --- | --- |
| [Claw Hammer, PZwiki contributors](https://pzwiki.net/w/index.php?oldid=1536499) | 1536499 | 2026-10-06T11:16:20Z | 42.10.0 |
| [Carpentry, PZwiki contributors](https://pzwiki.net/w/index.php?oldid=1638547) | 1638547 | 2026-10-16T03:37:29Z | 42.18.0 |
| [Muldraugh, PZwiki contributors](https://pzwiki.net/w/index.php?oldid=1640083) | 1640083 | 2026-10-16T04:07:14Z | 42.0.2 |
| [Fuel, PZwiki contributors](https://pzwiki.net/w/index.php?oldid=1639203) | 1639203 | 2026-10-16T03:50:21Z | 42.16.0 |
| [Mechanics, PZwiki contributors](https://pzwiki.net/w/index.php?oldid=1687041) | 1687041 | 2026-11-05T22:35:45Z | 42.18.0 |
| [Vehicle, PZwiki contributors](https://pzwiki.net/w/index.php?oldid=2020265) | 2020265 | 2026-11-06T10:19:00Z | 42.16.0 |
| [Rosewood, PZwiki contributors](https://pzwiki.net/w/index.php?oldid=1640553) | 1640553 | 2026-10-16T04:15:55Z | 42.20.2 |
| [Louisville, PZwiki contributors](https://pzwiki.net/w/index.php?oldid=1549701) | 1549701 | 2026-10-06T12:30:54Z | 42.11.0 |

The Vehicle annotation includes the reviewed refueling paragraph. The Fuel annotation describes combustible items for heat sources. No annotation claims to identify an available fuel supply in a current world.

## PKSZ historical community hints

`Contents/mods/KnoxAtlas/42/media/knoxatlas/pkszth.json` adapts the vanilla coordinate sample published by [pkszZomboid/PKSZ](https://github.com/pkszZomboid/pkszTH). The [publisher's pinned README](https://github.com/pkszZomboid/pkszTH/blob/447ad503968d05c4ba0c3b8c7e86509aa495c355/README.md) credits "Treasure hunt event c 2024 by tanpOpO" and licenses the work under [Creative Commons Attribution-NonCommercial-ShareAlike 4.0 International](https://creativecommons.org/licenses/by-nc-sa/4.0/). The adapted reference dataset and its adaptation remain under CC BY-NC-SA 4.0. This data license does not license original KnoxAtlas application code. The [full legal code](Contents/mods/KnoxAtlas/42/media/knoxatlas/licenses/CC-BY-NC-SA-4.0.txt), [retained publisher notice](Contents/mods/KnoxAtlas/42/media/knoxatlas/licenses/PKSZ-publisher-README.txt), and [adaptation notice](Contents/mods/KnoxAtlas/42/media/knoxatlas/pkszth-NOTICE.txt) accompany the pack. Preserve attribution, license links, and change notices. Noncommercial reuse is required, and the license supplies no warranties.

The adaptation parses the publisher's six-field CSV into reference-only JSON. It groups 810 usable rows into 794 exact coordinate records and retains all hints, categories, event parameters, source lines, and source hashes. It excludes the explicit coordinate-failure sentinel. Nine rows with a missing floor retain an unknown floor. Source coordinates remain `publishedCoordinate` properties with map identity `publisher_reference_unvalidated`. No record or claim supplies a `point` or a navigable destination. Every record identifies the immutable [coordinate revision](https://github.com/pkszZomboid/pkszTH/blob/447ad503968d05c4ba0c3b8c7e86509aa495c355/sumpleEvent/vanilla/vanilla_cordinates.txt).

The 2024 community hints are independent authored annotations, with one shared tanpOpO/PKSZ lineage. Different categories and duplicate rows do not provide independent corroboration. Current game build, active map layout, floor accuracy, loot, zombies, inventory, and event conditions remain unknown. This optional pack includes no upstream mod code, quests, event execution, images, assets, or server dependency. The original mod need not be installed or enabled.

## Vanilla game-derived source facts

The vanilla-sources JSON files contain an original normalized index derived from the reviewed vanilla 42.22.2 declarative distribution tables. They retain canonical item identifiers, room and container classes, native entry weights, and literal conditions. They contain no Lua source, executable functions, art, images, live inventories, or predetermined world coordinates. Game content remains The Indie Stone's property. This is an unofficial, noncommercial fan mod.

The redistribution basis is the express game-content permission in section 2.1 of [The Indie Stone terms](https://projectzomboid.com/blog/support/terms-conditions/), subject to those terms and the [modding policy](https://projectzomboid.com/blog/modding-policy/). That permission is the basis for this particular metadata adaptation. It is not a general software licence or permission to copy other modders' work. Thanks to The Indie Stone for creating Project Zomboid. Preserve this credit, the source provenance, and the noncommercial distribution conditions.

`vanilla-provenance.json` records the exact game JAR and input file hashes, parser version, counts, unresolved entries, and conditions the parser did not evaluate. The provider is a local game-derived fallback. It does not count as an independent external source. Native definitions remain authoritative for active entities. Server changes, conditional eligibility, container presence, and current contents remain unknown. The generated dataset can be reproduced with `tools/export_vanilla_sources.py` by a developer who owns the matching game. Players read the included Workshop data and run no exporter or server scripts.

## Applicability, access, and source accounting

The three external reference packs contain annotations with unknown applicability. Their manifests set `compatibility.verified` to `false`, with empty compatible-build and map lists. An upstream build label or recent revision date does not establish compatibility with the player's installed game. Toolkit and PZwiki supply no coordinates or floors. PKSZ retains historical coordinate metadata without current-map points. None supplies current loot, discovered-world observations, or navigable destinations.

There are three external publishers in this pack. JSON, canonical reference records, and wiki export records are formats, not additional providers. PKSZ supplies a hand-authored community compilation independent of the game-extraction and wiki families. PinDrop has no approved database redistribution grant. Hosted map datasets, Location Identifier Framework's underlying location data, and reserved knowledge-base content are not bundled. See the [provider access ledger](docs/provider-access-ledger.md) for the inspected rights evidence and remaining conditions. No access or reuse grant for those blocked datasets is implied by the included packs.

The game reads these bundled files locally when the player enables the respective provider. Refresh in the game rereads installed snapshots. Steam Workshop updates can replace those files. The developer-only `tools/fetch_snapshots.py` and `tools/fetch_community_snapshot.py` use fixed sets of identified, read-only HTTPS requests. They do not run inside the game, follow redirects, crawl links, download images, harvest the wiki, or request restricted datasets. A refresh refuses changed license markers, unknown wiki revisions or selectors, and changed pinned community input hashes. Updating a reviewed selection requires a content and rights review.

`provenance.json` records the URLs, raw response SHA-256 hashes, byte counts, reviewed revision metadata, and actual Toolkit table counts. `pkszth-provenance.json` records the community source's immutable commit, input hashes, row coverage, changes, and unknown applicability. `hashes.json` records SHA-256 hashes and byte counts for the external reference files. The vanilla provenance records its own segment hashes. No downloaded raw HTML, full wiki articles, personal game files, credentials, or private filesystem paths are packaged.

The built-in client-code cache is generated from the same vanilla JSON and manifest. Its literal modules contain no copied game routines. They preserve the same normalized facts, unknown applicability, and source ownership. The JSON, provenance, generator, and validation remain available; external source packs are still passive JSON. These generated game-derived facts retain the same TIS ownership and noncommercial distribution basis.
