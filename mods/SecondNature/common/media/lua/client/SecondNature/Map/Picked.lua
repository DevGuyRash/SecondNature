-- Results the player has ticked, kept across searches until they are cleared. Each is a
-- small record that can be saved, so a collection can be opened in a later session; what
-- it points at is checked again then (Select.resolve):
--   { key, kind, title, x?, y?, id? }
-- kind = item | place | street | saved | vehicle | route | building | room | container | fixture
local Num = require "SecondNature/Core/Lang/Num"
local Tables = require "SecondNature/Core/Lang/Tables"
local Clock = require "SecondNature/Core/Runtime/Clock"
local Log = require "SecondNature/Core/Runtime/Log"
local log = Log.module("map")
local Picked = { list = {}, byKey = {}, version = 0, snapshot = nil, clears = 0, cleared = nil }

-- The record for a search result.
function Picked.entry(result)
    local kind = result.kind
    local e = { kind = kind, title = result.title, x = result.x and Num.round(result.x), y = result.y and Num.round(result.y) }
    -- An item by its ID, which does not change with the language as its name does.
    if kind == "item" then e.id = result.group.types[1]
    elseif kind == "place" then e.id = result.room
    elseif kind == "street" then e.id = result.title
    elseif kind == "saved" then e.id = result.place.id
    elseif kind == "vehicle" then e.id = result.vehicle.key
    elseif kind == "route" then e.id = result.route.name
    elseif kind == "building" then e.id = result.building.id
    elseif kind == "room" then e.id = result.building.id .. "/" .. result.room
    elseif kind == "container" then e.id = result.record.key
    elseif kind == "fixture" then e.id = result.room .. "/" .. result.container
    elseif kind == "listed" then e.id = result.listed.key
    else return nil -- a setting, a saved search or a collection is not a thing to pick
    end
    e.key = kind .. ":" .. tostring(e.id)
    return e
end

function Picked.has(key) return Picked.byKey[key] ~= nil end
function Picked.count() return #Picked.list end

local function changed(what, n)
    Picked.version = Picked.version + 1
    log:event("picked." .. what, { count = n, total = #Picked.list })
    if Picked.onChange then Picked.onChange() end
end

local function put(e)
    if Picked.byKey[e.key] then return false end
    Picked.list[#Picked.list + 1] = e
    Picked.byKey[e.key] = e
    return true
end

function Picked.toggle(e)
    if Picked.byKey[e.key] then
        Picked.remove(e.key)
        return false
    end
    put(e)
    -- Picked by hand, the picks are no longer exactly what one search gave.
    Picked.snapshot = nil
    changed("added", 1)
    return true
end

function Picked.remove(key)
    local e = Picked.byKey[key]
    if not e then return false end
    Picked.byKey[key] = nil
    table.remove(Picked.list, Tables.indexOf(Picked.list, e))
    Picked.snapshot = nil
    changed("removed", 1)
    return true
end

-- Many at once. `snapshot` ({ query, total }) records the search they came from while
-- the picks are exactly its results; any other change forgets it.
function Picked.addAll(entries, snapshot)
    local empty, n = #Picked.list == 0, 0
    for _, e in ipairs(entries) do if put(e) then n = n + 1 end end
    Picked.snapshot = empty and snapshot or nil
    changed("added", n)
    return n
end

-- Clearing keeps the list once, so it can be brought back.
function Picked.clear()
    local n = #Picked.list
    if n > 0 then Picked.cleared = { list = Picked.list, snapshot = Picked.snapshot, at = Clock.wallMs() } end
    Picked.list, Picked.byKey, Picked.snapshot = {}, {}, nil
    Picked.clears = Picked.clears + 1
    changed("cleared", n)
end

function Picked.bringBack()
    local was = Picked.cleared
    if not was then return 0 end
    Picked.cleared = nil
    local n = 0
    for _, e in ipairs(was.list) do if put(e) then n = n + 1 end end
    Picked.snapshot = #Picked.list == n and was.snapshot or nil
    changed("restored", n)
    return n
end

-- Of the picked ones, how many are not among `results` (left out by the search now shown).
function Picked.hiddenBy(results)
    local shown = {}
    for _, r in ipairs(results or {}) do local e = Picked.entry(r) if e then shown[e.key] = true end end
    local n = 0
    for _, e in ipairs(Picked.list) do if not shown[e.key] then n = n + 1 end end
    return n
end

-- A saved place renamed or moved (`field` "name", "x" or "y" set to `value`): the picks of it, by its id and the name and
-- position they carry (`title`, `x`, `y`, the place's before the change), and those cleared and kept to bring back, say it as
-- it is now. Returns how many changed.
function Picked.followPlace(id, title, x, y, field, value)
    local n = 0
    local function follow(list)
        for _, e in ipairs(list or {}) do
            if e.kind == "saved" and e.id == id and e.title == title and e.x == x and e.y == y then
                e[field == "name" and "title" or field] = value
                n = n + 1
            end
        end
    end
    follow(Picked.list)
    follow(Picked.cleared and Picked.cleared.list)
    if n > 0 then Picked.version = Picked.version + 1 end
    return n
end

-- A copy of the list, for saving.
function Picked.copy()
    local out = {}
    for i, e in ipairs(Picked.list) do
        local c = {}
        for k, v in pairs(e) do c[k] = v end
        out[i] = c
    end
    return out
end

return Picked
