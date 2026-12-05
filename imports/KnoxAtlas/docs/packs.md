# Snapshot packs

A snapshot pack is a separate mod, usually from the Steam Workshop, that gives KnoxAtlas places other people have listed. It holds data and nothing else: KnoxAtlas reads it as text and never runs anything in it. The player chooses which packs to use, which comes first for each field, and can turn any of them off. Their own saved places are never changed by a pack.

## Layout

A pack is an ordinary Build 42 mod with one extra file:

```
MyPack/
  42/
    mod.info
    media/knoxatlas/pack.txt
  common/
```

KnoxAtlas looks for `media/knoxatlas/pack.txt` in every active mod when a world loads, and again when the player picks **Read every pack again** in a source's menu.

## pack.txt

JSON lines: a manifest, one line for each place, then an end line with the number of places. A file without the end line, or with a different number, is not used at all, so a pack cut short is never taken for a smaller one.

```
{"pack":1,"providerId":"alpha","name":"Alpha Atlas","lineageId":"alpha-survey","version":2,"license":"CC-BY-4.0","attribution":"Surveyed by the Alpha team","domains":["places"],"builds":["42"],"maps":["Muldraugh, KY"],"updated":"2026-11-20"}
{"id":"a1","name":"Lookout Tree","x":10850,"y":10150,"z":0,"cat":"landmark","key":"lookout-1"}
{"end":1}
```

Manifest fields, all required unless marked:

- `pack`: the format, 1.
- `providerId`: a stable name for whoever made the data: letters, digits, `_`, `-` and `.`, at most 64 characters. Two packs with the same provider are not both used.
- `name` (optional): what the player sees; the provider id if left out.
- `lineageId`: where the data came from. Packs copied from the same upstream share it, and KnoxAtlas then counts them as one source when saying how many agree.
- `version`: a whole number that goes up with every release. A pack older than the copy already kept is not used in its place.
- `license` and `attribution`: shown to the player in the source's menu.
- `domains`: what the pack holds. This version reads `places`; others are named to the player as not read.
- `builds`: game versions the data is for, such as `"42"` or `"42.22"`. A pack for another build is not used.
- `maps`: the maps it is for, as the game names them (`"Muldraugh, KY"`), or `"*"` for any. A pack for maps that are not loaded is not used.
- `updated` (optional): the date of the data, written `2026-11-20` (year, month, day; an ISO date-time such as `2026-11-20T08:00:00Z` is also read, by its date: the time and zone are ignored). It gives a listed place its age ("data 9 d old"), counted in whole days from the midnight (UTC) that starts the date, so it is right to within a day. Left out, not a real calendar day, or after today, the age is said not to be known, with which of the three in Why this result. Where several sources list a place, the row shows the oldest of their dates, and not known if any of them gives none that can be read; Why this result gives each source's.
- `schema` (optional): the version of the records and fields, a whole number. Left out, it is 1. This version reads schema 1; a pack in a newer one is not used (the kept copy of an older version is, marked stale) and the source says why.
- `access` (optional, at most 160 characters): on what basis the data may be used, such as "own survey" or "published by its owner under the licence above". Without it the source waits for the player to allow it from its menu; it is not used until then.
- `retention` (optional): how many days, from 0 to 3650, a copy may be kept after the pack was last read. 0 means no copy at all. Left out, KnoxAtlas keeps one for 90 days.

Place fields:

- `id`: unique within the pack.
- `name`: at most 80 characters.
- `x`, `y`: whole square coordinates.
- `z` (optional): the floor. Leaving it out means the floor is not known, which is shown as such, not as the ground floor.
- `cat` (optional): a category word.
- `key` (optional): an identifier shared with other packs for the same place. Places with the same key are shown as one; for each field the provider the player put first gives the value, and the others' different values are shown as disagreements.

Limits: at most 20000 places and 2000 characters a line; a key may be shared by at most 16 places across packs, and only once within a pack. Nothing but blank lines may follow the end line. Control characters in text are replaced by spaces.

## What happens when a pack is bad

The last good copy of each pack is kept with the world, and written again whenever a pack read well differs from it. When a pack cannot be read, is cut short, has a bad line, or is empty, the kept copy is used and the source is marked as stale with the reason and the line. A pack whose manifest is broken is still matched to its kept copy by the mod it came in. A newer pack made for another build or map leaves the kept copy in use. A kept copy that could only be pieced together is not used. A pack that was never read well has nothing to fall back on and is marked as not read. A pack that is no longer installed gives nothing, but its kept copy stays in case it comes back. Every source that is not giving what it has is counted under search results for listed places.

## The ledger of a source

Every source has a ledger entry kept with the world, shown in its menu: the mod it came from (and its Workshop item), when it was first seen and its pack last read, the access basis the provider states or that the player allowed, the schema, and what is kept and for how long. A source is used only if its schema is one this version reads and the provider states an access basis or the player has allowed it; attribution and licence are required of every manifest. A source that was in use before the ledger existed counts as allowed, which the ledger says.

Retention is enforced. A provider that allows no copy has none written, and one that exists is not used and is emptied. Once a pack has not been read for longer than its retention (the clock starts when a copy kept before the ledger is first seen), its kept copy is emptied the next time packs are read and the source says so; the source, its ledger and the player's choices stay. **Forget what is kept** lets a copy go at once, for a source whose pack is gone, not allowed or in a schema this version cannot read.

## Exploration

Listed places where the player has not been are not shown in search unless the whole map is shown (the full atlas setting); they are counted as hidden, like other results.

## What this does not do

Packs arrive through the Workshop; KnoxAtlas does not fetch anything over the network, so there are no refresh intervals, rate limits or HTTP validators. Only places are read in this version. No real pack ships with KnoxAtlas, so the PRD's target of three independent providers is not met.
