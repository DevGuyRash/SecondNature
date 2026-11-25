-- What the player has actually seen inside containers.
--
-- A container counts as seen while its contents are on screen in the loot
-- window, or when the player moves something in or out of it. The last contents
-- seen are the baseline; the next time it is opened, differences are recorded as
-- a change that happened in between.
local Store = require "KnoxAtlas/Store"
local Log = require "KnoxAtlas/Log"
local Util = require "KnoxAtlas/Util"
local Memory = { cells = {}, buildings = {}, vehicles = {}, dirtyCells = {}, dirty = false, byItem = {}, version = 0, total = 0 }

local CELL = 300

local function cellOf(x, y) return tostring(math.floor(x / CELL)) .. "_" .. tostring(math.floor(y / CELL)) end

function Memory.reset()
    Memory.cells, Memory.buildings, Memory.vehicles, Memory.dirtyCells, Memory.byItem = {}, {}, {}, {}, {}
    Memory.dirty, Memory.version, Memory.total, Memory.cellNames = false, 0, 0, {}
end

local function index(record, on)
    if record.ignored then on = false end
    for item in pairs(record.items) do
        local set = Memory.byItem[item]
        if on then
            if not set then set = {} Memory.byItem[item] = set end
            set[record.key] = record
        elseif set then
            set[record.key] = nil
        end
    end
end

local function touch(record)
    Memory.dirtyCells[cellOf(record.x, record.y)] = true
    Memory.version = Memory.version + 1
end

function Memory.find(key, x, y)
    local cell = Memory.cells[cellOf(x, y)]
    return cell and cell[key]
end

-- Differences between two { [type] = count } tables.
function Memory.diff(before, after)
    local added, removed = {}, {}
    for item, n in pairs(after) do
        local d = n - (before[item] or 0)
        if d > 0 then added[item] = d end
    end
    for item, n in pairs(before) do
        local d = n - (after[item] or 0)
        if d > 0 then removed[item] = d end
    end
    return added, removed
end

-- seen = { key, x, y, z, type, name, room, building, items, count, at, looted, playerMade }
-- `fresh` is true when this starts a new visit rather than refreshing the one
-- already on screen, which is when a difference means something happened meanwhile.
function Memory.observe(seen, fresh)
    local cellKey = cellOf(seen.x, seen.y)
    local cell = Memory.cells[cellKey]
    if not cell then
        cell = {}
        Memory.cells[cellKey] = cell
        Memory.cellNames[cellKey] = true
        Memory.dirty = true
    end
    local old = cell[seen.key]
    local change = nil
    if old then
        local added, removed = Memory.diff(old.items, seen.items)
        local differs = not (Util.isEmpty(added) and Util.isEmpty(removed))
        if fresh and differs then
            change = { at = seen.at, since = old.at, added = added, removed = removed }
            seen.change = change
        else
            seen.change = old.change
        end
        seen.mine, seen.ignored, seen.note = old.mine, old.ignored, old.note
        seen.first = old.first
        index(old, false)
    else
        seen.first = seen.at
        Memory.total = Memory.total + 1
        Memory.countSeen(seen.building, 1)
    end
    cell[seen.key] = seen
    index(seen, true)
    touch(seen)
    return seen, change, old
end

function Memory.setFlag(record, flag, value)
    index(record, false)
    record[flag] = value or nil
    index(record, true)
    touch(record)
    Log.step("memory flag", { key = record.key, flag = flag, value = value and true or false })
end

function Memory.forget(record)
    local cell = Memory.cells[cellOf(record.x, record.y)]
    if not cell or not cell[record.key] then return false end
    index(record, false)
    cell[record.key] = nil
    Memory.total = Memory.total - 1
    Memory.countSeen(record.building, -1)
    touch(record)
    Log.step("memory forgotten", { key = record.key })
    return true
end

-- Records holding any of these item types, nearest first.
function Memory.holding(types, x, y)
    local seen, rows = {}, {}
    for _, item in ipairs(types) do
        for key, record in pairs(Memory.byItem[item] or {}) do
            local row = seen[key]
            if not row then
                row = { record = record, count = 0, d = Util.dist(x, y, record.x, record.y) }
                seen[key] = row
                rows[#rows + 1] = row
            end
            row.count = row.count + record.items[item]
        end
    end
    Util.sortBy(rows, function(r) return r.d end)
    return rows
end

function Memory.inBuilding(b)
    local rows = {}
    for cx = math.floor(b.x / CELL), math.floor(b.x2 / CELL) do
        for cy = math.floor(b.y / CELL), math.floor(b.y2 / CELL) do
            for _, record in pairs(Memory.cells[tostring(cx) .. "_" .. tostring(cy)] or {}) do
                if record.building == b.id then rows[#rows + 1] = record end
            end
        end
    end
    Util.sortBy(rows, function(r) return r.key end)
    return rows
end

-- Building state: entered, how many containers it is known to have, done mark.
function Memory.building(id, create)
    local state = Memory.buildings[id]
    if not state and create then
        state = { id = id }
        Memory.buildings[id] = state
    end
    return state
end

function Memory.markBuilding(id, field, value)
    local state = Memory.building(id, true)
    if state[field] == value then return state end
    state[field] = value
    Memory.dirty = true
    Memory.version = Memory.version + 1
    return state
end

-- How many of a building's containers have been looked into. Recounted on load,
-- so it can never drift from the records themselves.
function Memory.countSeen(id, delta)
    if not id then return end
    local state = Memory.building(id, true)
    state.seen = math.max((state.seen or 0) + delta, 0)
    Memory.dirty = true
    Memory.version = Memory.version + 1
end

-- nil, "entered", "partial" or "done"
function Memory.progress(b)
    local state = Memory.buildings[b.id]
    if not state then return nil end
    if state.done then return "done" end
    if state.seen and state.known and state.known > 0 and state.seen >= state.known then return "done" end
    if (state.seen or 0) > 0 then return "partial" end
    return state.entered and "entered" or nil
end

-- v.own marks a vehicle the player drove or asked to keep; others are only known
-- because something inside them was seen.
function Memory.rememberVehicle(v)
    local old = Memory.vehicles[v.key]
    Memory.vehicles[v.key] = v
    if old then
        v.name = old.name or v.name
        v.own = v.own or old.own
        v.cargo = old.cargo
        for _, record in pairs(v.cargo or {}) do record.x, record.y = v.x, v.y end
    end
    Memory.dirty = true
    Memory.version = Memory.version + 1
    return v
end

-- What was seen in one part of a vehicle (trunk, glove box, seat).
function Memory.observeCargo(v, part, seen)
    v.cargo = v.cargo or {}
    local old = v.cargo[part]
    if old then index(old, false) end
    seen.first = old and old.first or seen.at
    v.cargo[part] = seen
    index(seen, true)
    Memory.dirty = true
    Memory.version = Memory.version + 1
    return seen
end

function Memory.forgetVehicle(key)
    local v = Memory.vehicles[key]
    for _, record in pairs(v and v.cargo or {}) do index(record, false) end
    Memory.vehicles[key] = nil
    Memory.dirty = true
    Memory.version = Memory.version + 1
end

function Memory.load()
    Memory.reset()
    for _, row in ipairs(Store.load("buildings") or {}) do
        if row.id then
            row.seen = 0
            Memory.buildings[row.id] = row
        end
    end
    for _, row in ipairs(Store.load("vehicles") or {}) do
        if row.key then
            Memory.vehicles[row.key] = row
            for _, record in pairs(row.cargo or {}) do index(record, true) end
        end
    end
    for _, row in ipairs(Store.load("cells") or {}) do
        local cell = {}
        Memory.cells[row.cell] = cell
        Memory.cellNames[row.cell] = true
        for _, record in ipairs(Store.load("seen-" .. row.cell) or {}) do
            if record.key and record.items then
                cell[record.key] = record
                Memory.total = Memory.total + 1
                Memory.countSeen(record.building, 1)
                index(record, true)
            end
        end
    end
    Memory.dirty = false
end

-- Anything that could not be written stays marked, so the next save tries again.
function Memory.save()
    local written, left = 0, {}
    for cellKey in pairs(Memory.dirtyCells) do
        local rows = {}
        for _, record in pairs(Memory.cells[cellKey] or {}) do rows[#rows + 1] = record end
        Util.sortBy(rows, function(r) return r.key end)
        if Store.save("seen-" .. cellKey, rows) then written = written + 1 else left[cellKey] = true end
    end
    Memory.dirtyCells = left
    if Memory.dirty then
        local cells, buildings, vehicles = {}, {}, {}
        for _, key in ipairs(Util.sortedKeys(Memory.cellNames)) do cells[#cells + 1] = { cell = key } end
        for _, key in ipairs(Util.sortedKeys(Memory.buildings)) do buildings[#buildings + 1] = Memory.buildings[key] end
        for _, key in ipairs(Util.sortedKeys(Memory.vehicles)) do vehicles[#vehicles + 1] = Memory.vehicles[key] end
        local ok = Store.save("cells", cells)
        ok = Store.save("buildings", buildings) and ok
        ok = Store.save("vehicles", vehicles) and ok
        Memory.dirty = not ok
    end
    return written
end

return Memory
