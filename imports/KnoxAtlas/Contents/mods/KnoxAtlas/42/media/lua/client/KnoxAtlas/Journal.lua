-- The journal: what changed in containers between visits, what could not be seen, and reminders
-- the player set. Private to the player and kept with the world; nothing here touches the game world.
--
-- Entries are of three kinds, kept apart because they mean different things:
--   change     { at, since, key, x, y, z, name, added, removed }: the net difference between two
--              visits. Something happened between `since` (the visit before) and `at` (the visit
--              that found it), in world hours, never at one moment that is known. Changes the
--              player made themselves are not changes here: they move the baseline (Memory.observe).
--   transform  the same, for what looks like the game turning something into something else
--              (consistent with its own rule; a swap by hand would look the same: said as "look like")
--              (`became` = { ["from>to"] = count }), which is neither added nor removed loot.
--   gap        { at, since, why, key?, x?, y?, z?, name? }: a span in which this client could not
--              see, so that nothing is known about it either way. `why` is "away" (the world went on
--              while this client was not in it), "unrecorded" (the game ended without a save, or ran
--              without the mod), "unsynced" (a container's contents never arrived) or "world" (the
--              world was generated differently, so the old baseline no longer applies).
-- In multiplayer a change and a transform also say what this client saw of other players between the
-- two visits (`others`, from Others.near): "seen" (one was in or near the building: possibly theirs),
-- "unseen" (none seen, which does not rule one out) or "lost" (what was seen then was let go). Single
-- player entries have none.
-- Entries older than the retention the player chose, and past the most kept, are let go, oldest first.
local Util = require "KnoxAtlas/Util"
local Journal = { entries = {}, reminders = {}, dirty = false, nextId = 1, version = 0 }

Journal.MOST = 500 -- entries kept at most
Journal.REMINDERS = 100
-- What a multiplayer entry can say of other players (see above).
Journal.OTHERS = { seen = true, unseen = true, lost = true }

local function count(t)
    local n = 0
    for _, v in pairs(t or {}) do n = n + v end
    return n
end

-- `days` is how long to keep entries; nil keeps them until there are too many.
function Journal.prune(now, days)
    local keep = {}
    for _, e in ipairs(Journal.entries) do
        if not days or now - e.at <= days * 24 then keep[#keep + 1] = e end
    end
    while #keep > Journal.MOST do table.remove(keep, 1) end
    if #keep ~= #Journal.entries then
        Journal.entries = keep
        Journal.dirty = true
        Journal.version = Journal.version + 1
    end
end

local function push(e, now, days)
    Journal.entries[#Journal.entries + 1] = e
    Journal.dirty = true
    Journal.version = Journal.version + 1
    Journal.prune(now or e.at, days)
    return e
end

-- A change found on a visit. `record` is the container as now seen, `change` what
-- Memory.observe found (added, removed, became, since, at). What the game turned into something
-- else by itself is a transform entry of its own; a change with nothing else in it is only that.
function Journal.add(record, change, now, days)
    -- Most containers have no name of their own: their kind stands in.
    local name = record.name or record.type or "?"
    local became = change.became or {}
    local only = Util.isEmpty(change.added or {}) and Util.isEmpty(change.removed or {}) and not Util.isEmpty(became)
    local first = nil
    local others = Journal.OTHERS[change.others] and change.others or nil
    if not only then
        first = push({ kind = "change", at = change.at, since = change.since, key = record.key, x = record.x, y = record.y, z = record.z, name = name,
            added = change.added, removed = change.removed, gained = count(change.added), lost = count(change.removed), others = others }, now, days)
    end
    if not Util.isEmpty(became) then
        local e = push({ kind = "transform", at = change.at, since = change.since, key = record.key, x = record.x, y = record.y, z = record.z, name = name,
            became = became, turned = count(became), others = others }, now, days)
        first = first or e
    end
    return first
end

Journal.WHY = { away = true, unrecorded = true, unsynced = true, world = true }
-- Less than this many world hours is not worth saying a session left a gap.
Journal.GAP_HOURS = 1

-- A span in which nothing could be seen: `since` to `at`, in world hours. `info` is { why, since,
-- at } and may say where (key, x, y, z, name). The same span of the same container is kept once.
function Journal.gap(info, now, days)
    if not Journal.WHY[info.why] or not Util.num(info.since) or not Util.num(info.at) or info.since > info.at then return nil end
    for i = #Journal.entries, math.max(1, #Journal.entries - 20), -1 do
        local e = Journal.entries[i]
        if e.kind == "gap" and e.why == info.why and e.key == info.key and e.since == info.since then
            -- Still not seen: the span goes on to now.
            if info.at > e.at then
                e.at = info.at
                Journal.dirty = true
                Journal.version = Journal.version + 1
            end
            return e
        end
    end
    return push({ kind = "gap", at = info.at, since = info.since, why = info.why, key = info.key, x = info.x, y = info.y, z = info.z, name = info.name }, now, days)
end

-- A session starts: the world age this client last stamped on the world's record, and now.
-- Whatever lies between was not seen by this client, whichever way the game was left.
function Journal.session(last, now, multiplayer)
    if not Util.num(last) or not Util.num(now) or now - last <= Journal.GAP_HOURS then return nil end
    return Journal.gap({ why = multiplayer and "away" or "unrecorded", since = last, at = now }, now, nil)
end

-- Gaps of the whole world overlapping the span of a change, so that an interval can say it
-- holds time nobody saw.
function Journal.gapsWithin(since, at)
    local out = {}
    for _, e in ipairs(Journal.entries) do
        if e.kind == "gap" and e.since < at and e.at > since and not e.key then out[#out + 1] = e end
    end
    return out
end

-- The most recent first, at most `n`.
function Journal.recent(n)
    local out = {}
    for i = #Journal.entries, math.max(1, #Journal.entries - (n or 20) + 1), -1 do out[#out + 1] = Journal.entries[i] end
    return out
end

-- A reminder at a place, due at a world hour. Refused past the most kept.
function Journal.remind(name, x, y, due, text)
    if #Journal.reminders >= Journal.REMINDERS then return nil, "too many" end
    local r = { id = Journal.nextId, name = name, x = math.floor(x), y = math.floor(y), due = due, text = text }
    Journal.nextId = Journal.nextId + 1
    Journal.reminders[#Journal.reminders + 1] = r
    Journal.dirty = true
    Journal.version = Journal.version + 1
    return r
end

function Journal.dismiss(r)
    for i, other in ipairs(Journal.reminders) do
        if other == r then
            table.remove(Journal.reminders, i)
            Journal.dirty = true
            Journal.version = Journal.version + 1
            return true
        end
    end
    return false
end

-- Reminders that have come due and not been told yet; each is told once.
function Journal.due(now)
    local out = {}
    for _, r in ipairs(Journal.reminders) do
        if r.due <= now and not r.told then
            r.told = true
            Journal.dirty = true
            out[#out + 1] = r
        end
    end
    if #out > 0 then Journal.version = Journal.version + 1 end
    return out
end

local function num(v) return Util.num(v) end
local function items(v)
    if type(v) ~= "table" then return nil end
    for k, n in pairs(v) do if type(k) ~= "string" or not num(n) or n < 0 then return nil end end
    return v
end

-- An entry from a saved row, or nil when the row makes no sense.
local function entryOf(row)
    -- What it says of other players is one the journal knows, or none: anything else is not read
    -- (it is set aside), never dropped to say nothing.
    if row.others ~= nil and not Journal.OTHERS[row.others] then return nil end
    if num(row.at) and num(row.since) and row.since <= row.at and type(row.key) == "string" and num(row.x) and num(row.y) then
        local name = type(row.name) == "string" and row.name or "?"
        if row.t == "change" and items(row.added) and items(row.removed) then
            return { kind = "change", at = row.at, since = row.since, key = row.key, x = row.x, y = row.y, z = row.z, name = name,
                added = row.added, removed = row.removed, gained = count(row.added), lost = count(row.removed), others = row.others }
        end
        if row.t == "transform" and items(row.became) then
            return { kind = "transform", at = row.at, since = row.since, key = row.key, x = row.x, y = row.y, z = row.z, name = name, became = row.became, turned = count(row.became),
                others = row.others }
        end
    end
    if row.t == "gap" and num(row.at) and num(row.since) and row.since <= row.at and Journal.WHY[row.why] then
        -- Where it was, when it was about one container; a span of the whole world has no place. A row
        -- that names a container without its position is not read, not widened to the whole world.
        local here = row.key ~= nil
        if here and not (type(row.key) == "string" and num(row.x) and num(row.y)) then return nil end
        return { kind = "gap", at = row.at, since = row.since, why = row.why, key = here and row.key or nil, x = here and row.x or nil, y = here and row.y or nil,
            z = here and num(row.z) and row.z or nil, name = here and type(row.name) == "string" and row.name or nil }
    end
    return nil
end

-- Rows to keep with the world, and back.
function Journal.rows()
    local rows = {}
    for _, e in ipairs(Journal.entries) do
        rows[#rows + 1] = { t = e.kind or "change", at = e.at, since = e.since, key = e.key, x = e.x, y = e.y, z = e.z, name = e.name, added = e.added, removed = e.removed, became = e.became, why = e.why, others = e.others }
    end
    for _, r in ipairs(Journal.reminders) do rows[#rows + 1] = { t = "remind", id = r.id, name = r.name, x = r.x, y = r.y, due = r.due, text = r.text, told = r.told } end
    return rows
end

local function reminderOf(row)
    return row.t == "remind" and num(row.id) and num(row.x) and num(row.y) and num(row.due) and type(row.name) == "string"
end

-- For Store.load: a row that makes no sense is set aside, not dropped.
function Journal.accept(row)
    if entryOf(row) or reminderOf(row) then return row end
    return nil
end

function Journal.load(rows)
    Journal.entries, Journal.reminders, Journal.nextId = {}, {}, 1
    for _, row in ipairs(rows or {}) do
        local e = entryOf(row)
        if e then
            Journal.entries[#Journal.entries + 1] = e
        elseif reminderOf(row) then
            Journal.reminders[#Journal.reminders + 1] = { id = row.id, name = row.name, x = row.x, y = row.y, due = row.due, text = type(row.text) == "string" and row.text or nil, told = row.told == true or nil }
            if row.id >= Journal.nextId then Journal.nextId = row.id + 1 end
        end
    end
    -- Stable, so a change and a transformation found on one visit keep their order.
    Util.sortBy(Journal.entries, function(e) return e.at end)
    Journal.dirty = false
    Journal.version = Journal.version + 1
end

function Journal.reset()
    Journal.entries, Journal.reminders, Journal.nextId, Journal.dirty = {}, {}, 1, false
    Journal.version = Journal.version + 1
end

return Journal
