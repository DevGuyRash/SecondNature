-- The watch list: items the player asked to be told about when they see them ("tell me when I see a
-- sledgehammer"). Plain Lua, tested outside the game. It holds item IDs (the first ID of a name's group,
-- as Picked keeps an item: an ID does not change with the language) and nothing else; it reads nothing
-- from the game. What it is asked is only the contents of one container that the player is looking at,
-- once a visit (Watch.watchedHere), so between visits it costs nothing.
--
-- Kept with the world in a file of its own, a row an item (see Game.KEPT): `{ t = "item", id, at }`, at
-- the world's age in hours when it was added. At most MOST of them: past that, adding says so and keeps
-- what is there (an entry is the player's choice and is never let go to make room). A version before
-- this one does not know the file and leaves it alone.
local Watched = { list = {}, byId = {}, count = 0, dirty = false, version = 0 }

Watched.MOST = 50

local function changed()
    Watched.dirty = true
    Watched.version = Watched.version + 1
end

function Watched.has(id) return id ~= nil and Watched.byId[id] ~= nil end

-- An item ID as the game gives it (module.name); what is saved is checked with the same rule, so what is
-- added is never set aside as unreadable when the world is loaded again.
function Watched.valid(id)
    return type(id) == "string" and #id <= 100 and string.match(id, "^[%w_%-]+%.[%w_%-%.]+$") ~= nil
end

-- Puts an item on the list. Returns true, or false and why: "have" (already there), "full" (MOST), "bad".
function Watched.add(id, now)
    if not Watched.valid(id) then return false, "bad" end
    if Watched.byId[id] then return false, "have" end
    if Watched.count >= Watched.MOST then return false, "full" end
    local e = { id = id, at = type(now) == "number" and now or 0 }
    Watched.list[#Watched.list + 1] = e
    Watched.byId[id] = e
    Watched.count = Watched.count + 1
    changed()
    return true
end

-- Takes one off. Returns whether it was there.
function Watched.remove(id)
    local e = id ~= nil and Watched.byId[id]
    if not e then return false end
    for i, other in ipairs(Watched.list) do
        if other == e then table.remove(Watched.list, i) break end
    end
    Watched.byId[id] = nil
    Watched.count = Watched.count - 1
    changed()
    return true
end

-- The list, oldest first, as { id, at } (the entries themselves: not to be changed).
function Watched.entries() return Watched.list end

-- What on the list is in a container whose contents are `counts` (item ID to how many): a list of
-- { id, n } in the list's order, n counting every ID of the item's group (`typesOf(id)` gives the group's
-- IDs, or nil when the game does not know the item: then the ID itself). Looks at each entry once, so a
-- visit costs as many table reads as the list is long, never as many as the container holds.
function Watched.hits(counts, typesOf)
    local out = {}
    if Watched.count == 0 or type(counts) ~= "table" then return out end
    for _, e in ipairs(Watched.list) do
        local types = typesOf and typesOf(e.id) or nil
        local n = 0
        if types then
            for _, t in ipairs(types) do n = n + (counts[t] or 0) end
        else
            n = counts[e.id] or 0
        end
        if n > 0 then out[#out + 1] = { id = e.id, n = n } end
    end
    return out
end

-- The names of hits for a line: the first `limit` as "Name" or "Name x2", and how many were left out.
function Watched.names(hits, nameOf, limit)
    local out = {}
    for i = 1, math.min(#hits, limit) do
        local h = hits[i]
        out[i] = nameOf(h.id) .. (h.n > 1 and (" x" .. tostring(h.n)) or "")
    end
    return out, math.max(0, #hits - limit)
end

-- Kept with the world, a row to an item, oldest first.
function Watched.rows()
    local rows = {}
    for i, e in ipairs(Watched.list) do rows[i] = { t = "item", id = e.id, at = e.at } end
    return rows
end

-- A row is taken only whole: an ID in module.name form, and a time that is a number or none.
function Watched.accept(row)
    if type(row) ~= "table" or row.t ~= "item" or not Watched.valid(row.id) then return nil end
    if row.at ~= nil and (type(row.at) ~= "number" or row.at ~= row.at or row.at < 0 or row.at > 1e12) then return nil end
    return row
end

function Watched.load(rows)
    Watched.list, Watched.byId, Watched.count = {}, {}, 0
    for _, row in ipairs(rows or {}) do
        if Watched.accept(row) and not Watched.byId[row.id] then
            local e = { id = row.id, at = row.at or 0 }
            Watched.list[#Watched.list + 1] = e
            Watched.byId[row.id] = e
            Watched.count = Watched.count + 1
        end
    end
    Watched.dirty = false
    Watched.version = Watched.version + 1
end

function Watched.reset()
    Watched.list, Watched.byId, Watched.count, Watched.dirty = {}, {}, 0, false
    Watched.version = Watched.version + 1
end

return Watched
