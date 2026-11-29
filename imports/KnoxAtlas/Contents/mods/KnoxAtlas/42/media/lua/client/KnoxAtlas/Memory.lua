-- What the player has actually seen inside containers.
--
-- A container counts as seen while its contents are on screen in the loot
-- window, or when the player moves something in or out of it. The last contents
-- seen are the baseline; the next time it is opened, differences are recorded as
-- a change that happened in between. Only the latest change is kept.
local Store = require "KnoxAtlas/Store"
local Log = require "KnoxAtlas/Log"
local Util = require "KnoxAtlas/Util"
local Memory = { cells = {}, buildings = {}, buildingList = {}, vehicles = {}, dirtyCells = {}, dirty = false, byItem = {}, version = 0, total = 0,
    -- Basements under each building, by id; what the map is, not what was seen, so reset() leaves it.
    under = {} }

local CELL = 300

-- The most vehicles remembered that are not the player's.
Memory.OTHERS = 150

-- About the most containers remembered (a few more until they are next tidied). Past it, those looked into longest ago are let go,
-- except the player's own and those left out of search. Buildings stay entered.
Memory.LIMIT = 6000

local function cellOf(x, y) return tostring(math.floor(x / CELL)) .. "_" .. tostring(math.floor(y / CELL)) end

function Memory.reset()
    Memory.cells, Memory.buildings, Memory.vehicles, Memory.dirtyCells, Memory.byItem = {}, {}, {}, {}, {}
    Memory.dirty, Memory.version, Memory.total, Memory.cellNames = false, 0, 0, {}
    Memory.buildingList = {}
    Memory.carried, Memory.carriedOrder = {}, {}
    Memory.held = {}
end

-- A journal entry or a revisit count was made from a container's new baseline (Watch.see). Each one
-- gets the next number, and its cell remembers the last, so that the periodic save never writes that
-- baseline before the journal and revisits holding what was made from it are on disk (Memory.saveJob).
-- Only goes up, reset or not.
Memory.derivedSerial, Memory.held = 0, {}
function Memory.derived(record)
    Memory.derivedSerial = Memory.derivedSerial + 1
    Memory.held[cellOf(record.x, record.y)] = Memory.derivedSerial
    return Memory.derivedSerial
end

local function index(record, on)
    if record.ignored or record.gone then on = false end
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

-- The net difference, with what looks like the game turning something into something else
-- taken out of it. Between two visits only counts are seen, so a type that went and the type
-- it becomes that arrived may also be one taken and one put there: it is a likely
-- transformation, said so ("look like"), never an observed one.
-- `becomes` is { [type] = type it becomes } as the game declared it when the container was last
-- seen (Watch.describe: a food's ReplaceOnRotten, which Food.updateRotting in 42.22.2 acts on:
-- ice cream melts). Where a type that went and the type it becomes arrived are both there, up to
-- the smaller of the two counts is a transformation, not a removal and an addition. Returns
-- added, removed and became, `became` as { ["from>to"] = count }.
function Memory.settle(before, after, becomes)
    local added, removed = Memory.diff(before, after)
    local became = {}
    for _, from in ipairs(Util.sortedKeys(becomes or {})) do
        local to = becomes[from]
        local r, a = removed[from], type(to) == "string" and added[to]
        if r and a and from ~= to and not string.find(from .. to, ">", 1, true) then
            local n = math.min(r, a)
            became[from .. ">" .. to] = n
            removed[from] = r > n and r - n or nil
            added[to] = a > n and a - n or nil
        end
    end
    return added, removed, became
end

-- seen = { key, x, y, z, type, name, room, building, items, count, at, looted, playerMade, becomes }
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
    -- Something stands where a container that was seen to be gone stood. It is not that one (a moved one
    -- comes through Memory.lower, which knows it for certain): the record is set aside with the player's
    -- notes on it, and this one starts with nothing it did not see itself.
    local replaced = false
    if old and old.gone then
        Memory.retire(old)
        old, replaced = nil, true
    end
    -- Seen under another world generation (Revisit.noteWorld): what it held then says nothing about
    -- what a differently generated world put there, so it is not a baseline to compare with.
    local rebased = old ~= nil and (old.epoch or 0) ~= (seen.epoch or 0)
    if old then
        local added, removed, became = Memory.settle(old.items, seen.items, old.becomes)
        local differs = not (Util.isEmpty(added) and Util.isEmpty(removed) and Util.isEmpty(became))
        if rebased then
            seen.change = nil
        elseif fresh and differs then
            change = { at = seen.at, since = old.at, added = added, removed = removed, became = not Util.isEmpty(became) and became or nil }
            seen.change = change
        else
            seen.change = old.change
        end
        seen.mine, seen.ignored, seen.note = old.mine, old.ignored, old.note
        -- Put there by a player, once known, stays known: the next look at it is as likely to say so as not.
        seen.playerMade = seen.playerMade or old.playerMade
        seen.first = old.first
        index(old, false)
    else
        seen.first = seen.at
        Memory.total = Memory.total + 1
        Memory.countSeen(seen.building, 1)
        -- It may be one that was let go; counting it twice would finish a building early.
        local state = not replaced and seen.building and Memory.buildings[seen.building]
        if state and state.forgotten then state.forgotten = state.forgotten > 1 and state.forgotten - 1 or nil end
    end
    cell[seen.key] = seen
    index(seen, true)
    touch(seen)
    return seen, change, old, rebased
end

function Memory.setFlag(record, flag, value)
    index(record, false)
    record[flag] = value or nil
    index(record, true)
    touch(record)
    Log.step("memory flag", { key = record.key, flag = flag, value = value and true or false })
end

-- `tidy` is for making room: the building it was in still counts it as looked into.
function Memory.forget(record, tidy)
    local cell = Memory.cells[cellOf(record.x, record.y)]
    if not cell or not cell[record.key] then return false end
    index(record, false)
    cell[record.key] = nil
    Memory.total = Memory.total - 1
    if not record.gone then
        Memory.countSeen(record.building, -1)
        local state = tidy and record.building and Memory.buildings[record.building]
        if state then state.forgotten = (state.forgotten or 0) + 1 end
    end
    touch(record)
    if not tidy then Log.step("memory forgotten", { key = record.key }) end
    return true
end

-- The container is no longer there (moved, broken, replaced). Its contents are kept
-- but no longer offered, and it no longer counts towards its building.
function Memory.setGone(record)
    if record.gone then return end
    index(record, false)
    record.gone = true
    Memory.countSeen(record.building, -1)
    touch(record)
    Log.debug("seen", { why = "no longer there", key = record.key })
end

-- The record's slot (its key) is wanted by something else: the record stays, gone, under a key of its
-- own ("<key>~1"), so that nothing standing in the slot now can inherit what it says. Returns false
-- when the record is not what is in its slot.
function Memory.retire(record)
    local cell = Memory.cells[cellOf(record.x, record.y)]
    if not cell or cell[record.key] ~= record then return false end
    Memory.setGone(record)
    local base, n = record.key, 1
    while cell[base .. "~" .. tostring(n)] do n = n + 1 end
    cell[base] = nil
    record.key = base .. "~" .. tostring(n)
    cell[record.key] = record
    touch(record)
    Log.debug("seen", { why = "set aside, something else stands there", key = base, now = record.key })
    return true
end

-- Furniture the player picked up and is carrying. The game empties a container before it can be picked
-- up (IsoObject:isObjectNoContainerOrEmpty also wants it explored) and a placed one starts empty, so what
-- a piece of furniture keeps across a move is who it is, not what was in it: first seen, the player's
-- marks and notes. Only the same item put down again is the same piece: the key is the item itself (the
-- game's Moveable), kept for this session only, and only the latest Memory.CARRIED pieces.
Memory.CARRIED = 40
Memory.carried, Memory.carriedOrder = {}, {}

-- `parts` is { { type = container type, record = what is remembered of it or nil }, ... } for each
-- container of the piece, in the piece's order. Each record is set gone: it is not where it was.
function Memory.lift(token, parts)
    if token == nil then return false end
    local any = false
    for _, part in ipairs(parts) do
        if part.record then
            any = true
            Memory.setGone(part.record)
        end
    end
    if not any then return false end
    if not Memory.carried[token] then Memory.carriedOrder[#Memory.carriedOrder + 1] = token end
    Memory.carried[token] = parts
    while #Memory.carriedOrder > Memory.CARRIED do
        Memory.carried[Memory.carriedOrder[1]] = nil
        table.remove(Memory.carriedOrder, 1)
    end
    return true
end

-- Two carried pieces trade what they carry: the game put down `placed` where `lifted` was taken
-- up (a rotation picks a piece up and puts down the first like it in the inventory).
function Memory.swapCarried(lifted, placed)
    if lifted == nil or placed == nil or lifted == placed then return end
    local a, b = Memory.carried[lifted], Memory.carried[placed]
    Memory.carried[lifted], Memory.carried[placed] = b, a
    for i, t in ipairs(Memory.carriedOrder) do
        if t == lifted and b == nil then Memory.carriedOrder[i] = placed
        elseif t == placed and a == nil then Memory.carriedOrder[i] = lifted end
    end
end

-- A piece put down. `seens` is what is now seen in each of its containers, in its order (the table
-- Memory.observe takes); they are the containers of a player, whatever they held. Where `token` is a
-- piece lifted before and its containers pair up with the ones lifted (the same number of each type,
-- paired in order), each takes its history; any other is new, and a record that held the slot is set
-- aside rather than inherited. Returns the records, in the order of `seens`.
function Memory.lower(token, seens)
    local parts = token ~= nil and Memory.carried[token] or nil
    if parts then
        Memory.carried[token] = nil
        for i, t in ipairs(Memory.carriedOrder) do
            if t == token then table.remove(Memory.carriedOrder, i) break end
        end
    end
    local was, now = {}, {}
    for _, part in ipairs(parts or {}) do was[part.type] = was[part.type] or {} table.insert(was[part.type], part) end
    for _, seen in ipairs(seens) do now[seen.type] = (now[seen.type] or 0) + 1 end
    local nth, out = {}, {}
    for i, seen in ipairs(seens) do
        nth[seen.type] = (nth[seen.type] or 0) + 1
        local list = was[seen.type]
        local part = list and #list == now[seen.type] and list[nth[seen.type]] or nil
        local old = part and part.record or nil
        seen.playerMade = true
        if old then
            seen.mine, seen.ignored, seen.note = old.mine, old.ignored, old.note
            -- Its record goes with it: only if it is still what its slot holds.
            if Memory.find(old.key, old.x, old.y) == old then Memory.forget(old, true) end
        end
        local held = Memory.find(seen.key, seen.x, seen.y)
        if held then Memory.retire(held) end
        local record = Memory.observe(seen, true)
        if old then record.first = old.first end
        out[i] = record
    end
    return out
end

-- The nearest records holding any of these item types, and how many there are in all.
function Memory.holding(types, x, y, limit)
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
    local best = {}
    limit = limit or 60
    for _, row in ipairs(rows) do
        local n = #best
        if n < limit or row.d < best[n].d then
            local at = n < limit and n + 1 or n
            while at > 1 and best[at - 1].d > row.d do
                best[at] = best[at - 1]
                at = at - 1
            end
            best[at] = row
        end
    end
    return best, #rows
end

function Memory.inBuilding(b)
    local rows = {}
    for cx = math.floor(b.x / CELL), math.floor(b.x2 / CELL) do
        for cy = math.floor(b.y / CELL), math.floor(b.y2 / CELL) do
            for _, record in pairs(Memory.cells[tostring(cx) .. "_" .. tostring(cy)] or {}) do
                if record.building == b.id and not record.gone then rows[#rows + 1] = record end
            end
        end
    end
    Util.sortBy(rows, function(r) return r.key end)
    return rows
end

-- Building state: entered; known = containers counted in it, whole = the count was made
-- with the whole building loaded; done = marked by the player.
function Memory.building(id, create)
    local state = Memory.buildings[id]
    if not state and create then
        state = { id = id }
        Memory.buildings[id] = state
        Memory.buildingList[#Memory.buildingList + 1] = id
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

-- How many of a building's containers have been looked into, including those no longer
-- remembered one by one.
function Memory.looked(state) return state and (state.seen or 0) + (state.forgotten or 0) or 0 end

-- What is known of a building's containers, and what is left unknown. Besides the count of
-- the building itself: the basements under it (Memory.under, from World.linker), each
-- counted or not, and rooms below ground in its own definition that were not loaded when it
-- was counted (state.below). Returns { known, looked, complete, missing }: `known` and
-- `looked` are at least these many whenever `complete` is false, and `missing` is how many
-- below-ground parts were never counted. A basement nobody entered is a part never counted,
-- not an empty one; one counted whole with nothing in it is counted. Until the basements have
-- been linked to their buildings (Memory.underKnown) nothing is complete.
local EMPTY = {}
Memory.underKnown = true

-- known, looked, missing, complete, and whether every part was looked into by its own count (one
-- part's extra looks never stand in for another's missing ones).
local function counted(id)
    local state = Memory.buildings[id]
    local known, looked = (state and state.known) or 0, Memory.looked(state)
    local every = looked >= known
    local missing = (state and state.below) and 1 or 0
    for _, under in ipairs(Memory.under[id] or EMPTY) do
        local bs = Memory.buildings[under]
        if bs then
            local k, l = bs.known or 0, Memory.looked(bs)
            known, looked = known + k, looked + l
            if l < k then every = false end
        end
        if not (bs and bs.whole and bs.known ~= nil) then missing = missing + 1 end
    end
    return known, looked, missing, state ~= nil and state.whole == true and missing == 0 and Memory.underKnown ~= false, every
end

function Memory.totals(id)
    local known, looked, missing, complete = counted(id)
    return { known = known, looked = looked, missing = missing, complete = complete }
end

-- Every container counted was looked into, and the count is of everything there is.
local function searched(id)
    local known, looked, _, complete, every = counted(id)
    return complete and every and known > 0 and looked >= known
end

-- Done, by the player's word or by the count.
function Memory.isSearched(id)
    local state = Memory.buildings[id]
    return state ~= nil and (state.done == true or searched(id))
end

-- nil, "entered", "partial", "done" (every container counted has been looked into) or
-- "marked" (the player said so). A count made while part of the building was not
-- loaded, or without the basements under it, can never make it done.
function Memory.progress(b)
    local state = Memory.buildings[b.id]
    if not state then return nil end
    if state.done then return "marked" end
    local known, looked, _, complete, every = counted(b.id)
    if complete and every and known > 0 and looked >= known then return "done" end
    if looked > 0 then return "partial" end
    return state.entered and "entered" or nil
end

-- Done, whichever way.
function Memory.finished(b)
    local progress = Memory.progress(b)
    return progress == "done" or progress == "marked"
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

-- Item lists are stored as one string ("Base.Axe=1|Base.Nails=20"), which is several
-- times faster to read back than a JSON object. Anything unusual stays an object.
local function pack(items)
    local out = {}
    for item, n in pairs(items) do
        if string.find(item, "[=|]") or n ~= math.floor(n) then return nil end
        out[#out + 1] = item .. "=" .. tostring(math.floor(n))
    end
    if #out == 0 then return nil end
    table.sort(out)
    return table.concat(out, "|")
end

-- One copy of every name in memory, not one per container that holds the item.
local names = {}
local function intern(s)
    local known = names[s]
    if known then return known end
    names[s] = s
    return s
end

local function stored(record)
    local packed = pack(record.items)
    if not packed then return record end
    local row = {}
    for k, v in pairs(record) do if k ~= "items" then row[k] = v end end
    row.held = packed
    return row
end

local function restored(row)
    if type(row.key) ~= "string" or type(row.x) ~= "number" or type(row.y) ~= "number" or type(row.type) ~= "string" then return nil end
    if type(row.held) == "string" then
        row.items = {}
        for item, n in string.gmatch(row.held, "([^=|]+)=(%d+)") do row.items[intern(item)] = tonumber(n) end
        row.held = nil
    elseif type(row.items) == "table" then
        local items = {}
        for item, n in pairs(row.items) do if type(n) == "number" then items[intern(tostring(item))] = n end end
        row.items = items
    end
    if type(row.items) ~= "table" then return nil end
    if row.rid ~= nil and type(row.rid) ~= "string" then row.rid = nil end
    for _, field in ipairs({ "type", "room", "building", "rid" }) do if row[field] then row[field] = intern(row[field]) end end
    if type(row.count) ~= "number" then
        row.count = 0
        for _, n in pairs(row.items) do row.count = row.count + n end
    end
    if type(row.at) ~= "number" then row.at = 0 end
    if row.playerMade ~= nil and row.playerMade ~= true then row.playerMade = nil end
    if row.epoch ~= nil and not Util.whole(row.epoch, 0, 1e6) then row.epoch = nil end
    if row.rs ~= nil and not Util.whole(row.rs, 0, 1e6) then row.rs = nil end
    -- Only a table of type names to type names; anything else is not what the game declared.
    if row.becomes ~= nil then
        local becomes = nil
        if type(row.becomes) == "table" then
            for from, to in pairs(row.becomes) do
                if type(from) == "string" and type(to) == "string" then
                    becomes = becomes or {}
                    becomes[intern(from)] = intern(to)
                end
            end
        end
        row.becomes = becomes
    end
    return row
end

local ACCEPT = {
    -- A building row whose count below ground makes no sense keeps the rest (entered, done):
    -- only that field goes, and a building with no count below is not known to be whole.
    buildings = function(row)
        if type(row.id) ~= "string" then return nil end
        if row.below ~= nil and not Util.whole(row.below, 0, 1e6) then row.below, row.whole = nil, nil end
        return row
    end,
    cells = function(row) return type(row.cell) == "string" and row or nil end,
    vehicles = function(row)
        if type(row.key) ~= "string" or type(row.x) ~= "number" or type(row.y) ~= "number" or (row.cargo ~= nil and type(row.cargo) ~= "table") then return nil end
        return row
    end,
}

-- Reads everything back as a job.
function Memory.loadJob()
    Memory.reset()
    local order = { "buildings", "vehicles", "cells" }
    local i, step, out, waiting = 1, nil, nil, nil
    local seenCells, c = {}, 1
    local rows, r, cell = nil, 1, nil
    -- Without the list of cells every place one could be has to be tried.
    local probe = nil

    local taking, t = nil, 1
    local function take(name, loaded)
        for _ = 1, 50 do
            local row = loaded[t]
            if not row then return true end
            t = t + 1
            if name == "buildings" and row.id then
                row.seen = 0
                Memory.buildings[row.id] = row
                Memory.buildingList[#Memory.buildingList + 1] = row.id
            elseif name == "vehicles" and row.key then
                Memory.vehicles[row.key] = row
                local cargo = {}
                for part, record in pairs(row.cargo or {}) do
                    record = type(record) == "table" and restored(record) or nil
                    if record then
                        cargo[part] = record
                        index(record, true)
                    end
                end
                row.cargo = row.cargo and cargo
            elseif name == "cells" and row.cell then
                seenCells[#seenCells + 1] = row.cell
            end
        end
        return false
    end

    return function()
        if taking then
            if take(order[i], taking) then
                if order[i] == "cells" and out.damaged then probe = 0 end
                taking, i = nil, i + 1
            end
            return false
        end
        if i <= #order then
            if not step then step, out = Store.loadJob(order[i], ACCEPT[order[i]]) end
            if step() then taking, t, step = out.rows or {}, 1, nil end
            return false
        end
        if probe then
            if probe >= 80 * 80 then probe = nil return false end
            local key = tostring(probe % 80) .. "_" .. tostring(math.floor(probe / 80))
            probe = probe + 1
            if Util.indexOf(seenCells, key) == nil and Store.exists("seen-" .. key) then seenCells[#seenCells + 1] = key end
            return false
        end
        if rows then
            local row = rows[r]
            if not row then
                rows = nil
                return false
            end
            r = r + 1
            if not cell[row.key] then Memory.total = Memory.total + 1 end
            cell[row.key] = row
            if not row.gone then Memory.countSeen(row.building, 1) end
            index(row, true)
            return false
        end
        if step then
            if step() then
                rows, r, step = out.rows or {}, 1, nil
            end
            return false
        end
        local key = seenCells[c]
        if not key then
            Memory.dirty = false
            names = {}
            return true
        end
        c = c + 1
        cell = {}
        Memory.cells[key] = cell
        Memory.cellNames[key] = true
        step, out = Store.loadJob("seen-" .. key, restored)
        return false
    end
end

function Memory.load()
    local step = Memory.loadJob()
    while not step() do end
end

-- Writes whatever changed, as a job: step, and a table that then holds how many cells
-- were `written`. Anything that could not be written stays marked for the next save.
-- `upTo` is the last Memory.derived number whose journal entry or revisit count is on disk: a cell
-- with a later one is not written this time (counted as `held`) and stays marked, since its baseline
-- would be newer than the journal and revisits made from it. nil writes every cell (the full save,
-- which writes the journal and revisits first, in one go).
function Memory.saveJob(upTo)
    local result = { written = 0, held = 0 }
    local cells, c = {}, 1
    for key in pairs(Memory.dirtyCells) do cells[#cells + 1] = key end
    local rest = Memory.dirty
    local files, f, step, out, current = nil, 1, nil, nil, nil
    -- For a save that is stopped halfway: marks what it had taken on again.
    result.abandon = function()
        if step then out.stop() end
        if step and current then Memory.dirtyCells[current] = true end
        if files and (step or files[f]) then Memory.dirty = true end
    end
    return function()
        if step then
            if step() then
                step = nil
                if current then
                    if out.ok then result.written = result.written + 1 else Memory.dirtyCells[current] = true end
                elseif not out.ok then Memory.dirty = true end
            end
            return false
        end
        current = cells[c]
        if current then
            c = c + 1
            local held = Memory.held[current]
            if held and upTo and held > upTo then
                result.held = result.held + 1
                current = nil
                return false
            end
            if held and (not upTo or held <= upTo) then Memory.held[current] = nil end
            -- Cleared first: a change made while this is being written marks it again.
            Memory.dirtyCells[current] = nil
            local rows = {}
            for _, record in pairs(Memory.cells[current] or {}) do rows[#rows + 1] = record end
            step, out = Store.saveJob("seen-" .. current, rows, stored)
            return false
        end
        if not rest then return true end
        if not files then
            Memory.dirty = false
            local names2, buildings, vehicles = {}, {}, {}
            for key in pairs(Memory.cellNames) do names2[#names2 + 1] = { cell = key } end
            for _, state in pairs(Memory.buildings) do buildings[#buildings + 1] = state end
            for _, v in pairs(Memory.vehicles) do vehicles[#vehicles + 1] = v end
            files = { { "cells", names2 }, { "buildings", buildings }, { "vehicles", vehicles } }
        end
        local file = files[f]
        if not file then return true end
        f = f + 1
        step, out = Store.saveJob(file[1], file[2])
        return false
    end, result
end

function Memory.save()
    local step, result = Memory.saveJob()
    local ok, why = pcall(function() while not step() do end end)
    if not ok then
        result.abandon()
        error(why, 0)
    end
    return result.written
end

-- Lets go of the containers looked into longest ago, as a job. Days are counted first,
-- so nothing has to be sorted; within the last day to go, any of them may.
function Memory.tidyJob()
    local excess = Memory.total - Memory.LIMIT
    local keys, k, days, oldest, newest = {}, 1, {}, nil, nil
    for key in pairs(Memory.cells) do keys[#keys + 1] = key end
    local cutoff, spare, dropped = nil, 0, 0
    local function loose(record) return not (record.mine or record.ignored) end
    local others, o = nil, 1
    return function()
        -- Vehicles that are not the player's first: there are never many.
        if not others then
            others = {}
            for _, v in pairs(Memory.vehicles) do if not v.own then others[#others + 1] = v end end
            Util.sortBy(others, function(v) return -(tonumber(v.at) or 0) end)
            o = Memory.OTHERS + 1
            return false
        end
        if others[o] then
            Memory.forgetVehicle(others[o].key)
            o = o + 1
            return false
        end
        if excess <= 0 then return true end
        local key = keys[k]
        if cutoff == nil then
            if key then
                k = k + 1
                for _, record in pairs(Memory.cells[key] or {}) do
                    if loose(record) then
                        local day = math.floor(record.at / 24)
                        days[day] = (days[day] or 0) + 1
                        if not oldest or day < oldest then oldest = day end
                        if not newest or day > newest then newest = day end
                    end
                end
                return false
            end
            if not oldest then return true end
            local n = 0
            for day = oldest, newest do
                local here = days[day] or 0
                if n + here >= excess or day == newest then
                    -- `spare` is how many of that day have to go as well.
                    cutoff, spare = day, math.min(excess - n, here)
                    break
                end
                n = n + here
            end
            k = 1
            return false
        end
        if not key then
            Log.info("memory", { what = "let go of the oldest", containers = dropped, left = Memory.total })
            return true
        end
        k = k + 1
        local drop = {}
        for _, record in pairs(Memory.cells[key] or {}) do
            if loose(record) then
                local day = math.floor(record.at / 24)
                if day < cutoff then drop[#drop + 1] = record
                elseif day == cutoff and spare > 0 then
                    spare = spare - 1
                    drop[#drop + 1] = record
                end
            end
        end
        for _, record in ipairs(drop) do Memory.forget(record, true) end
        dropped = dropped + #drop
        return false
    end
end

return Memory
