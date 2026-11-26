-- The journal: what changed in containers between visits, and reminders the player set.
-- Private to the player and kept with the world; nothing here touches the game world.
--
-- A change is { at, since, key, x, y, z, name, added, removed }: something happened
-- between `since` (the visit before) and `at` (the visit that found it), in world hours,
-- never at one moment that is known. Changes the player made themselves are not changes
-- here: they move the baseline (Memory.observe). Entries older than the retention the
-- player chose, and past the most kept, are let go, oldest first.
local Journal = { entries = {}, reminders = {}, dirty = false, nextId = 1, version = 0 }

Journal.MOST = 500 -- entries kept at most
Journal.REMINDERS = 100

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

-- A change found on a visit. `record` is the container as now seen, `change` what
-- Memory.observe found (added, removed, since, at).
function Journal.add(record, change, now, days)
    -- Most containers have no name of their own: their kind stands in.
    local e = { at = change.at, since = change.since, key = record.key, x = record.x, y = record.y, z = record.z, name = record.name or record.type or "?",
        added = change.added, removed = change.removed, gained = count(change.added), lost = count(change.removed) }
    Journal.entries[#Journal.entries + 1] = e
    Journal.dirty = true
    Journal.version = Journal.version + 1
    Journal.prune(now or e.at, days)
    return e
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

-- Rows to keep with the world, and back.
function Journal.rows()
    local rows = {}
    for _, e in ipairs(Journal.entries) do rows[#rows + 1] = { t = "change", at = e.at, since = e.since, key = e.key, x = e.x, y = e.y, z = e.z, name = e.name, added = e.added, removed = e.removed } end
    for _, r in ipairs(Journal.reminders) do rows[#rows + 1] = { t = "remind", id = r.id, name = r.name, x = r.x, y = r.y, due = r.due, text = r.text, told = r.told } end
    return rows
end

local Util = require "KnoxAtlas/Util"
local function num(v) return Util.num(v) end
local function items(v)
    if type(v) ~= "table" then return nil end
    for k, n in pairs(v) do if type(k) ~= "string" or not num(n) or n < 0 then return nil end end
    return v
end

-- For Store.load: a row that makes no sense is set aside, not dropped.
function Journal.accept(row)
    if row.t == "change" and num(row.at) and num(row.since) and row.since <= row.at and type(row.key) == "string" and num(row.x) and num(row.y) and items(row.added) and items(row.removed) then return row end
    if row.t == "remind" and num(row.id) and num(row.x) and num(row.y) and num(row.due) and type(row.name) == "string" then return row end
    return nil
end

function Journal.load(rows)
    Journal.entries, Journal.reminders, Journal.nextId = {}, {}, 1
    for _, row in ipairs(rows or {}) do
        if row.t == "change" and num(row.at) and num(row.since) and row.since <= row.at and type(row.key) == "string" and num(row.x) and num(row.y) and items(row.added) and items(row.removed) then
            Journal.entries[#Journal.entries + 1] = { at = row.at, since = row.since, key = row.key, x = row.x, y = row.y, z = row.z, name = type(row.name) == "string" and row.name or "?",
                added = row.added, removed = row.removed, gained = count(row.added), lost = count(row.removed) }
        elseif row.t == "remind" and num(row.id) and num(row.x) and num(row.y) and num(row.due) and type(row.name) == "string" then
            Journal.reminders[#Journal.reminders + 1] = { id = row.id, name = row.name, x = row.x, y = row.y, due = row.due, text = type(row.text) == "string" and row.text or nil, told = row.told == true or nil }
            if row.id >= Journal.nextId then Journal.nextId = row.id + 1 end
        end
    end
    table.sort(Journal.entries, function(a, b) return a.at < b.at end)
    Journal.dirty = false
    Journal.version = Journal.version + 1
end

function Journal.reset()
    Journal.entries, Journal.reminders, Journal.nextId, Journal.dirty = {}, {}, 1, false
    Journal.version = Journal.version + 1
end

return Journal
