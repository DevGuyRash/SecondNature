-- World/Memory: what is known about containers, and where that came from.
--
-- Every record carries its provenance, and each consumer takes the ones it trusts:
--   seen  the character looked inside (this file: the records below, with what the container held)
--   user  the player set it: labels, names, remembered bins (Memory/User, saved per person)
--   hint  a module's inference for this session: reusable fixtures and shelves, empty verdicts (Memory/Hints, never saved)
-- A seen record has no `prov` field (the cost of one more string in 6,000 records is real: docs/developing.md, Memory
-- budget); `Memory.provenance(record)` gives it for any record. Map saves and searches seen records only; Autopilot's
-- supply trips also take hints; Logistics' labels are user records.
--
-- A container counts as seen while its contents are on screen in the loot
-- window, or when the player moves something in or out of it. The last contents
-- seen are the baseline; the next time it is opened, differences are recorded as
-- a change that happened in between. Only the latest change is kept.
local Rows = require "SecondNature/Core/Data/Rows"
local Json = require "SecondNature/Core/Lang/Json"
local Log = require "SecondNature/Core/Runtime/Log"
local log = Log.module("core")
local Counts = require "SecondNature/Core/Lang/Counts"
local Geom = require "SecondNature/Core/Lang/Geom"
local Num = require "SecondNature/Core/Lang/Num"
local Sort = require "SecondNature/Core/Lang/Sort"
local Tables = require "SecondNature/Core/Lang/Tables"
local Work = require "SecondNature/Core/Runtime/Work"
-- The rows are kept where they have always been, in the `map` folder of the world's data.
local Files = Rows.at("map")
local Memory = { cells = {}, buildings = {}, buildingList = {}, vehicles = {}, dirtyCells = {}, dirty = false, byItem = {}, itemTotals = {}, itemNewest = {}, itemNewestStale = {}, version = 0, total = 0,
    -- Basements under each building, by id; what the map is, not what was seen, so reset() leaves it.
    under = {} }
-- Counts the resets (and so the loads): a save round that began before one is over (see Memory.saveJob).
Memory.epoch = 0

local CELL = 300

Memory.SEEN, Memory.USER, Memory.HINT = "seen", "user", "hint"
local SEEN_ONLY = { seen = true }

-- Where a record came from: "seen" unless it says otherwise.
function Memory.provenance(record) return record.prov or Memory.SEEN end

-- Whether a consumer that takes the provenances of `accept` ({ seen = true, hint = true }; nil takes seen only) takes this record.
function Memory.accepts(record, accept) return (accept or SEEN_ONLY)[record.prov or Memory.SEEN] == true end

-- The most vehicles remembered that are not the player's.
Memory.OTHERS = 150

-- About the most containers remembered (a few more until they are next tidied). Past it, those looked into longest ago are let go,
-- except the player's own and those left out of search. Buildings stay entered.
Memory.LIMIT = 6000

local function cellOf(x, y) return tostring(math.floor(x / CELL)) .. "_" .. tostring(math.floor(y / CELL)) end

function Memory.reset()
    Memory.cells, Memory.buildings, Memory.vehicles, Memory.dirtyCells, Memory.byItem = {}, {}, {}, {}, {}
    Memory.itemTotals, Memory.itemNewest, Memory.itemNewestStale = {}, {}, {}
    Memory.dirty, Memory.version, Memory.total, Memory.cellNames = false, 0, 0, {}
    Memory.buildingList = {}
    Memory.carried, Memory.carriedOrder = {}, {}
    Memory.gen, Memory.freezing = {}, nil
    Memory.epoch = Memory.epoch + 1
end

-- A save round writes the memory as it was when the round took the rows of the files made from it, the cut (see
-- Memory.cutBegin). The memory is written as parts, each a file of rows kept by a key: a cell's containers
-- ("seen-<cell>", by key), the buildings' states ("buildings", by id), the vehicles ("vehicles", by key) and the names
-- of the cells ("cells"). A part is turned into the lines it would be saved as, a few rows at a time, when the round
-- gets to it, and written at once, so only one part is text at a time. Before anything in a part that has not been cut yet
-- is changed (looked at, let go of, set aside, flagged, counted...) the row it is about is copied (a copy, not text: the
-- copy is made in a few table fields, however many rows a call changes), so that the cut cannot change afterwards.
-- Every change of a part says so (Memory.gen), which is how a round knows what to leave marked for the next.
local stored
local function cellPart(cellKey) return "seen-" .. cellKey end
local function liveTable(part)
    if part == "buildings" then return Memory.buildings end
    if part == "vehicles" then return Memory.vehicles end
    if part == "cells" then return Memory.cellNames end
    return Memory.cells[string.sub(part, 6)] or {}
end
local function rowOf(part, key, value)
    if part == "cells" then return { cell = key } end
    return value
end
-- What a row is written as (before Json turns it into text), and its line.
local function lineValue(part, row)
    if string.sub(part, 1, 5) == "seen-" then return stored(row) end
    return row
end
local function line(part, row) return Json.encode(lineValue(part, row)) end
local function shallow(t)
    local c = {}
    for k, v in pairs(t) do c[k] = v end
    return c
end
-- A row as it is now, to be turned into its line later: the row's own fields, and for a vehicle the cargo map and
-- the records in it (the only tables inside a row that are changed in place; items and the rest are put in place whole).
local function copyOf(part, row)
    local c = shallow(row)
    if part == "vehicles" and row.cargo then
        c.cargo = {}
        for id, record in pairs(row.cargo) do c.cargo[id] = shallow(record) end
    end
    return c
end
local function mutate(part, key)
    Memory.gen[part] = (Memory.gen[part] or 0) + 1
    local f = Memory.freezing
    if not f or not f.pending[part] then return end
    local kept = f.kept[part]
    if not kept then
        kept = {}
        f.kept[part] = kept
    end
    -- What the row was first: a copy of it, or false when there was none.
    if kept[key] == nil then
        local value = liveTable(part)[key]
        kept[key] = value ~= nil and copyOf(part, rowOf(part, key, value)) or false
    end
end
Memory.gen = {}

-- The key of a container --------------------------------------------------------------------------------------------------
-- A remembered container is found again by where it is and which of its type it is: "x,y,z:type:n" (n counts the containers of
-- that type on the square in the order of their objects), a car's storage by "v<key id>:<part id>". Only what stays put has one:
-- not a container in an item, a corpse, a character, the floor, or one with no square. This is the grammar the saved records
-- carry (a saved record has no sprite to say more), so it is kept; Items/ContainerKey names a container by its sprite as well,
-- and a record's container is found again with `Memory.containerOf`.
local function fixture(container)
    local parent = container:getParent()
    if not parent or container:getType() == "floor" then return nil, "no fixed parent" end
    if container:getContainingItem() then return nil, "inside an item" end
    if instanceof(parent, "IsoDeadBody") then return nil, "corpse" end
    if instanceof(parent, "IsoPlayer") or instanceof(parent, "IsoGameCharacter") then return nil, "character" end
    local sq = parent:getSquare()
    if not sq then return nil, "no square" end
    return parent, nil, sq
end

-- key, or nil and why; then the square and the object it stands in.
function Memory.keyOf(container)
    local part = container:getVehiclePart()
    if part then
        local vehicle = part:getVehicle()
        if not vehicle or container:getContainingItem() then return nil, "not cargo" end
        return "v" .. tostring(vehicle:getKeyId()) .. ":" .. part:getId()
    end
    local parent, why, sq = fixture(container)
    if not parent then return nil, why end
    local ctype, nth, objects = container:getType(), 0, sq:getObjects()
    for i = 0, objects:size() - 1 do
        local o = objects:get(i)
        for c = 0, o:getContainerCount() - 1 do
            local other = o:getContainerByIndex(c)
            if other == container then
                return tostring(sq:getX()) .. "," .. tostring(sq:getY()) .. "," .. tostring(sq:getZ()) .. ":" .. ctype .. ":" .. tostring(nth), nil, sq, parent
            end
            if other:getType() == ctype then nth = nth + 1 end
        end
    end
    return nil, "not on its square"
end

-- The container a record names, now, or nil and why ("unloaded" while its square is not in the world, "missing" when it is and
-- nothing there matches): what a module that found a record holding what it wants walks to. A car's storage is not found this way.
function Memory.containerOf(record)
    local x, y, z, ctype, nth = tostring(record.key):match("^(-?%d+),(-?%d+),(-?%d+):(.+):(%d+)$")
    if not x then return nil, "missing" end
    local cell = getCell and getCell()
    local sq = cell and cell:getGridSquare(tonumber(x), tonumber(y), tonumber(z))
    if not sq then return nil, "unloaded" end
    local seen, objects = 0, sq:getObjects()
    for i = 0, objects:size() - 1 do
        local o = objects:get(i)
        for c = 0, o:getContainerCount() - 1 do
            local other = o:getContainerByIndex(c)
            if other:getType() == ctype then
                if seen == tonumber(nth) then return other end
                seen = seen + 1
            end
        end
    end
    return nil, "missing"
end

-- What a container holds, kept as one string when it can be: "|Base.Axe=1|Base.Nails=20|" in `held` (the names in order, a bar
-- either side so that an item is found by its name and an equals sign), not a table of the items (which cost a table and a field
-- each in the game, about a quarter of all a remembered container costs: docs/developing.md, Memory budget). A table is the one
-- place something unusual stays: a name with a bar or an equals sign in it, a count that is not a whole number. The file's rows
-- are written and read as before ("Base.Axe=1|Base.Nails=20", the bars of this left off: stored, restored).
-- Memory.itemsOf is the table for the question that needs the whole, made to be thrown away; Memory.countOf and
-- Memory.itemCount answer from the string.
local NAMES = "|([^|=]+)="
function Memory.itemsOf(record)
    local held = record.held
    if not held then return record.items end
    return Counts.unpackCounts(held)
end
-- How many of an item (0 if none).
function Memory.countOf(record, item)
    local held = record.held
    if not held then return record.items[item] or 0 end
    return Counts.packedCount(held, item)
end
-- The count of one item in many records: made once for the item, it finds the count with one pattern match and one tonumber where
-- Memory.countOf builds a needle and does a find, a match and a tonumber each time. A reader that asks of every record holding an
-- item (a search, a card, the nearest holding) makes it once per item type.
function Memory.counter(item)
    -- Every punctuation mark of the name taken literally (a "." or a "-" in a type is a character, not a pattern).
    local pattern = "|" .. (string.gsub(item, "%p", function(c) return "%" .. c end)) .. "=(%d+)"
    return function(record)
        local held = record.held
        if not held then return record.items[item] or 0 end
        return tonumber(string.match(held, pattern)) or 0
    end
end
-- How many kinds of item.
function Memory.itemCount(record)
    local held = record.held
    if held then return Counts.packedSize(held) end
    local n = 0
    for _ in pairs(record.items or {}) do n = n + 1 end
    return n
end
-- What a record keeps of its last change (`change`: { at, since, added, removed, became, others }) and of what the game says some of its
-- food turns into (`becomes`): the maps in them as strings of the same kind as `held`, where they can be, since a table for each cost a table
-- and a field for each entry in the game too. A map that cannot be kept in one stays a table, so each of them may be either:
-- Memory.changeOf and Memory.becomesOf are the tables, made for the question that needs them.
local CHANGE_MAPS = { "added", "removed", "became" }
local function packChange(change)
    local any = false
    for _, f in ipairs(CHANGE_MAPS) do if type(change[f]) == "table" then any = true end end
    if not any then return change end
    local out = {}
    for k, v in pairs(change) do out[k] = v end
    for _, f in ipairs(CHANGE_MAPS) do
        if type(change[f]) == "table" then out[f] = Counts.packCounts(change[f]) or change[f] end
    end
    return out
end
-- The change as a table of tables, as the file has it and as the readers were written for.
function Memory.changeOf(record)
    local change = record.change
    if type(change) ~= "table" then return change end
    local any = false
    for _, f in ipairs(CHANGE_MAPS) do if type(change[f]) == "string" then any = true end end
    if not any then return change end
    local out = {}
    for k, v in pairs(change) do out[k] = v end
    for _, f in ipairs(CHANGE_MAPS) do
        if type(change[f]) == "string" then out[f] = Counts.unpackCounts(change[f]) end
    end
    return out
end
-- { [type] = type it becomes } as "|from=to|from=to|", nil where a name has a bar or an equals sign in it.
local function packBecomes(becomes)
    local out = {}
    for from, to in pairs(becomes) do
        if type(from) ~= "string" or type(to) ~= "string" or string.find(from, "[=|]") or string.find(to, "[=|]") then return nil end
        out[#out + 1] = from .. "=" .. to
    end
    Sort.sort(out, Sort.lower, nil)
    return "|" .. table.concat(out, "|") .. "|"
end
function Memory.becomesOf(record)
    local becomes = record.becomes
    if type(becomes) ~= "string" then return becomes end
    local out = {}
    for from, to in string.gmatch(becomes, "|([^|=]+)=([^|=]+)") do out[from] = to end
    return out
end
-- The record's items, its change and its becomes as strings, in place of the tables, where they can be.
function Memory.compact(record)
    local items = record.items
    if type(items) == "table" then
        local packed = Counts.packCounts(items)
        if packed then record.held, record.items = packed, nil end
    end
    if type(record.change) == "table" then record.change = packChange(record.change) end
    if type(record.becomes) == "table" then record.becomes = packBecomes(record.becomes) or record.becomes end
end

-- The by-item index: for each item type, the records holding it by key (a table by key: an entry is O(1) to put in and to take out, which an
-- array in key order was not: one record seen again was 144,000 slots moved with 6,000 containers of a dozen shared items), and what is asked of it
-- most, kept as records come and go so that no reader walks the containers for it: how many of the item are in them all (`totals`) and the newest
-- look at one of them (`newest`, which is wrong high only after the record it was is let go: then `newestStale` says it is looked for again, when
-- asked, in the set). A record is in a set once, whatever the number of calls, and what leaves is taken out of the totals by what it held.
-- The record holding `item` under this key, or nil.
function Memory.holder(item, key)
    local set = Memory.byItem[item]
    return set and set[key] or nil
end

local function index(record, on)
    if record.ignored or record.gone then on = false end
    local key = record.key
    local function put(item, n)
        local set = Memory.byItem[item]
        local was = set and set[key]
        if on then
            if was == record then return end
            if not set then set = {} Memory.byItem[item] = set end
            -- Another record in the slot is let go of first (it was never expected to be there).
            if was then
                Memory.itemTotals[item] = (Memory.itemTotals[item] or 0) - Memory.countOf(was, item)
                if was.at >= (Memory.itemNewest[item] or -1) then Memory.itemNewestStale[item] = true end
            end
            set[key] = record
            Memory.itemTotals[item] = (Memory.itemTotals[item] or 0) + n
            -- A look as new as the newest known is the newest, whatever was let go before it: nothing is left to look for.
            local newest = Memory.itemNewest[item]
            if not newest or record.at >= newest then Memory.itemNewest[item], Memory.itemNewestStale[item] = record.at, nil end
        elseif was then
            set[key] = nil
            -- The record itself: the count the loop has just read from it, not found again (a refresh of an open crate took every kind out and back).
            Memory.itemTotals[item] = (Memory.itemTotals[item] or 0) - (was == record and n or Memory.countOf(was, item))
            if was.at >= (Memory.itemNewest[item] or -1) then Memory.itemNewestStale[item] = true end
        end
    end
    if record.held then
        for item, n in string.gmatch(record.held, "|([^|=]+)=(%d+)") do put(item, tonumber(n)) end
    else
        for item, n in pairs(record.items) do put(item, n) end
    end
end

-- How many of an item are in the remembered containers, and the newest look at one holding it (nil if none): from the index, with no
-- walk of the containers unless the newest was let go (then one walk of the item's records, once).
function Memory.seenOf(item)
    local count = Memory.itemTotals[item] or 0
    if Memory.itemNewestStale[item] then
        local newest = nil
        for _, record in pairs(Memory.byItem[item] or {}) do
            if not newest or record.at > newest then newest = record.at end
        end
        Memory.itemNewest[item], Memory.itemNewestStale[item] = newest, nil
    end
    return count, Memory.itemNewest[item]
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
    for _, from in ipairs(Tables.sortedKeys(becomes or {})) do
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
        mutate("cells", cellKey)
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
        local added, removed, became = Memory.settle(Memory.itemsOf(old), Memory.itemsOf(seen), Memory.becomesOf(old))
        local differs = not (Tables.isEmpty(added) and Tables.isEmpty(removed) and Tables.isEmpty(became))
        if rebased then
            seen.change = nil
        elseif fresh and differs then
            change = { at = seen.at, since = old.at, added = added, removed = removed, became = not Tables.isEmpty(became) and became or nil }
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
        if state and state.forgotten then
            mutate("buildings", seen.building)
            state.forgotten = state.forgotten > 1 and state.forgotten - 1 or nil
        end
    end
    mutate(cellPart(cellKey), seen.key)
    Memory.compact(seen)
    cell[seen.key] = seen
    index(seen, true)
    touch(seen)
    return seen, change, old, rebased
end

function Memory.setFlag(record, flag, value)
    mutate(cellPart(cellOf(record.x, record.y)), record.key)
    index(record, false)
    record[flag] = value or nil
    index(record, true)
    touch(record)
    log:event("memory.flag", { key = record.key, flag = flag, value = value and true or false })
end

-- `tidy` is for making room: the building it was in still counts it as looked into.
-- Only the record in its slot is let go: one standing there in its place (a row read from another cell's file, its coordinates
-- this cell's) is not what was asked about, and stays (Memory.retire holds to the same).
function Memory.forget(record, tidy)
    local cell = Memory.cells[cellOf(record.x, record.y)]
    if not cell or cell[record.key] ~= record then return false end
    mutate(cellPart(cellOf(record.x, record.y)), record.key)
    index(record, false)
    cell[record.key] = nil
    Memory.total = Memory.total - 1
    if not record.gone then
        Memory.countSeen(record.building, -1)
        local state = tidy and record.building and Memory.buildings[record.building]
        if state then
            mutate("buildings", record.building)
            state.forgotten = (state.forgotten or 0) + 1
        end
    end
    touch(record)
    if not tidy then log:event("memory.forgotten", { key = record.key }) end
    return true
end

-- The container is no longer there (moved, broken, replaced). Its contents are kept
-- but no longer offered, and it no longer counts towards its building.
function Memory.setGone(record)
    if record.gone then return end
    mutate(cellPart(cellOf(record.x, record.y)), record.key)
    index(record, false)
    record.gone = true
    Memory.countSeen(record.building, -1)
    touch(record)
    log:detail("seen", { why = "no longer there", key = record.key })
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
    local cellKey = cellOf(record.x, record.y)
    mutate(cellPart(cellKey), base)
    cell[base] = nil
    record.key = base .. "~" .. tostring(n)
    mutate(cellPart(cellKey), record.key)
    cell[record.key] = record
    touch(record)
    log:detail("seen", { why = "set aside, something else stands there", key = base, now = record.key })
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

-- The nearest remembered containers holding any of these item types, and how many there are in all, in steps: `step()` is true when
-- done, and `rows` ({ record, count, d }, nearest first, at most `limit`) and `total` are then there. Each type's holders are put in an array in
-- one step (Kahlua has no `next`), which is looked at `Memory.HOLDING_STEP` records a step (a distance each, no string work); what each of the
-- nearest holds is counted at the end, for those rows only. If a record comes or goes meanwhile (Memory.version) it starts again.
Memory.HOLDING_STEP = 100
-- `opts.accept` is the provenances taken (seen only, when it is not given), `opts.radius` the farthest a record may be and `opts.z` the
-- one floor it may be on.
function Memory.holdingJob(types, x, y, limit, opts)
    limit = limit or 60
    opts = opts or {}
    local accept, radius, floor = opts.accept, opts.radius, opts.z
    local job = { rows = nil, total = 0 }
    local ti, pool, at, seen, total, best, version
    local function restart() ti, pool, at, seen, total, best, version = 1, nil, 1, {}, 0, {}, Memory.version end
    restart()
    job.step = function()
        if job.rows then return true end
        if version ~= Memory.version then restart() end
        local item = types[ti]
        if item == nil then
            -- What each of the nearest holds, counted for them only.
            local counters = {}
            for _, row in ipairs(best) do
                for _, t in ipairs(types) do
                    local countOf = counters[t]
                    if not countOf then countOf = Memory.counter(t) counters[t] = countOf end
                    row.count = row.count + countOf(row.record)
                end
            end
            job.rows, job.total = best, total
            return true
        end
        -- Kahlua has no `next`: a table by key cannot be walked a part at a time, so a type's holders are put in an array in one step first (about 4
        -- instructions each, 24,035 for 6,000), which is walked a hundred at a time (a change meanwhile starts it again).
        if not pool then
            pool, at = {}, 1
            local n = 0
            for _, record in pairs(Memory.byItem[item] or {}) do
                n = n + 1
                pool[n] = record
            end
            return false
        end
        local last = math.min(#pool, at + Memory.HOLDING_STEP - 1)
        for i = at, last do
            local record = pool[i]
            local key = record.key
            local d = Geom.dist(x, y, record.x, record.y)
            if (#types == 1 or not seen[key]) and Memory.accepts(record, accept) and (not radius or d <= radius) and (not floor or record.z == floor) then
                if #types > 1 then seen[key] = true end
                total = total + 1
                local n = #best
                if n < limit or d < best[n].d then
                    -- Its place among the nearest so far, found by halving (a record at a time, the first sixty or so go in at once).
                    local lo, hi = 1, n + 1
                    while lo < hi do
                        local mid = math.floor((lo + hi) / 2)
                        if best[mid].d <= d then lo = mid + 1 else hi = mid end
                    end
                    table.insert(best, lo, { record = record, count = 0, d = d })
                    if n >= limit then table.remove(best) end
                end
            end
        end
        at = last + 1
        if at > #pool then ti, pool = ti + 1, nil end
        return false
    end
    return job
end

-- The same at once, for a caller that is not in a job (a test).
function Memory.holding(types, x, y, limit, opts)
    local job = Memory.holdingJob(types, x, y, limit, opts)
    while not job.step() do end
    return job.rows, job.total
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
    Sort.sortBy(rows, function(r) return r.key end)
    return rows
end

-- Building state: entered; known = containers counted in it, whole = the count was made
-- with the whole building loaded; done = marked by the player.
function Memory.building(id, create)
    local state = Memory.buildings[id]
    if not state and create then
        state = { id = id }
        mutate("buildings", id)
        Memory.buildings[id] = state
        Memory.buildingList[#Memory.buildingList + 1] = id
    end
    return state
end

function Memory.markBuilding(id, field, value)
    local state = Memory.building(id, true)
    if state[field] == value then return state end
    mutate("buildings", id)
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
    mutate("buildings", id)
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
    mutate("vehicles", v.key)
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
    mutate("vehicles", v.key)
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

-- The player gave a vehicle a name of their own.
function Memory.renameVehicle(v, name)
    mutate("vehicles", v.key)
    v.name = name
    Memory.dirty = true
    Memory.version = Memory.version + 1
end

function Memory.forgetVehicle(key)
    local v = Memory.vehicles[key]
    mutate("vehicles", key)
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
    Sort.sort(out, Sort.lower, nil)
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

stored = function(record)
    local held, change = record.held, record.change
    -- What is kept as a string is written as the tables the file has always had.
    local packedChange = type(change) == "table" and (type(change.added) == "string" or type(change.removed) == "string" or type(change.became) == "string")
    local packedBecomes = type(record.becomes) == "string"
    if not held and not packedChange and not packedBecomes then
        local packed = pack(record.items)
        if not packed then return record end
        local row = {}
        for k, v in pairs(record) do if k ~= "items" then row[k] = v end end
        row.held = packed
        return row
    end
    local row = {}
    for k, v in pairs(record) do row[k] = v end
    if held then
        if held == "" then row.held, row.items = nil, {} else row.held = string.sub(held, 2, -2) end
    else
        local packed = pack(record.items)
        if packed then row.items, row.held = nil, packed end
    end
    if packedChange then row.change = Memory.changeOf(record) end
    if packedBecomes then row.becomes = Memory.becomesOf(record) end
    return row
end

-- `cargo`: a record inside a vehicle's row, which is written as it is, so its items stay a table.
-- A row's `held` (the file's text of the items) is a string or it is not there: anything else is a row that makes no sense, which the
-- store keeps aside as it does an unreadable line (this was a cargo record with `held` true and a table of items, which made loading throw).
local function heldOk(row) return row.held == nil or type(row.held) == "string" end

local function restored(row, cargo)
    if not heldOk(row) then return nil end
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
    -- What the file holds was seen: a row that says otherwise (a hint is never saved, a user record has a file of its own) is not.
    row.prov = nil
    if row.epoch ~= nil and not Num.integer(row.epoch, 0, 1e6) then row.epoch = nil end
    if row.rs ~= nil and not Num.integer(row.rs, 0, 1e6) then row.rs = nil end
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
    -- Its items, change and becomes kept as strings (Memory.compact), but not in a vehicle's cargo, which is written as it is.
    if not cargo then Memory.compact(row) end
    return row
end

local ACCEPT = {
    -- A building row whose count below ground makes no sense keeps the rest (entered, done):
    -- only that field goes, and a building with no count below is not known to be whole.
    buildings = function(row)
        if type(row.id) ~= "string" then return nil end
        if row.below ~= nil and not Num.integer(row.below, 0, 1e6) then row.below, row.whole = nil, nil end
        return row
    end,
    cells = function(row) return type(row.cell) == "string" and row or nil end,
    vehicles = function(row)
        if type(row.key) ~= "string" or type(row.x) ~= "number" or type(row.y) ~= "number" or (row.cargo ~= nil and type(row.cargo) ~= "table") then return nil end
        -- A cargo record that makes no sense takes its vehicle's row aside with it, whole, so that nothing of it is lost.
        for _, record in pairs(row.cargo or {}) do
            if type(record) == "table" and not heldOk(record) then return nil end
        end
        return row
    end,
}

-- Reads everything back as a job.
function Memory.loadJob()
    Memory.reset()
    local order = { "buildings", "vehicles", "cells" }
    local i, step, out, waiting = 1, nil, nil, nil
    local seenCells, c = {}, 1
    local rows, r, cell, fileCell = nil, 1, nil, nil
    -- Rows read from a cell's file whose place is in another cell, filed where their place is once every cell is read.
    local misplaced = {}
    -- Without the list of cells every place one could be has to be tried.
    local probe = nil

    local taking, t = nil, 1
    local cellNamed = {}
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
                    record = type(record) == "table" and restored(record, true) or nil
                    if record then
                        cargo[part] = record
                        index(record, true)
                    end
                end
                row.cargo = row.cargo and cargo
            elseif name == "cells" and row.cell then
                -- A cell named twice is read once: read twice, its containers were counted twice (the total the tidy lets go by).
                if not cellNamed[row.cell] then
                    cellNamed[row.cell] = true
                    seenCells[#seenCells + 1] = row.cell
                end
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
            if not step then step, out = Files.loadJob(order[i], ACCEPT[order[i]]) end
            if step() then taking, t, step = out.rows or {}, 1, nil end
            return false
        end
        if probe then
            if probe >= 80 * 80 then probe = nil return false end
            local key = tostring(probe % 80) .. "_" .. tostring(math.floor(probe / 80))
            probe = probe + 1
            if not cellNamed[key] and Files.exists("seen-" .. key) then
                cellNamed[key] = true
                seenCells[#seenCells + 1] = key
            end
            return false
        end
        if rows then
            local row = rows[r]
            if not row then
                rows = nil
                return false
            end
            r = r + 1
            if cellOf(row.x, row.y) ~= fileCell then
                misplaced[#misplaced + 1] = { row = row, from = fileCell }
                return false
            end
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
            -- A row read from one cell's file whose place is in another (written so by hand, or by a fault): filed where its
            -- place is, so that it is found there and letting it go takes only it, and both cells written again at the next save.
            -- Where a container already stands in that place, the row is kept too, as no longer there, under a key of its own
            -- (as Memory.retire does): nothing is lost, and nothing stands in for what is there.
            for _, m in ipairs(misplaced) do
                local row, at = m.row, cellOf(m.row.x, m.row.y)
                local target = Memory.cells[at]
                if not target then
                    target = {}
                    Memory.cells[at], Memory.cellNames[at] = target, true
                end
                local was = row.key
                local standing = target[row.key]
                if standing then
                    -- The one looked into last stands in the place, unless the one there is the player's own or left out of search;
                    -- the other is kept beside it, as no longer there.
                    local n = 1
                    while target[was .. "~" .. tostring(n)] do n = n + 1 end
                    local aside = row
                    if not (standing.mine or standing.ignored) and (tonumber(row.at) or 0) > (tonumber(standing.at) or 0) then
                        aside = standing
                        index(standing, false)
                        if not standing.gone then Memory.countSeen(standing.building, -1) end
                        target[was] = nil
                    end
                    aside.key, aside.gone = was .. "~" .. tostring(n), true
                    if aside == standing then
                        target[aside.key] = aside
                        index(aside, true)
                    end
                end
                target[row.key] = row
                Memory.total = Memory.total + 1
                if not row.gone then Memory.countSeen(row.building, 1) end
                index(row, true)
                Memory.dirtyCells[at], Memory.dirtyCells[m.from], Memory.dirty = true, true, true
                log:warn("memory", { what = "a container's row was in another cell's file: filed where its place is", file = "seen-" .. m.from,
                    key = was, now = row.key, gone = row.gone or nil, at = { row.x, row.y } })
            end
            return true
        end
        c = c + 1
        cell, fileCell = {}, key
        Memory.cells[key] = cell
        Memory.cellNames[key] = true
        step, out = Files.loadJob("seen-" .. key, restored)
        return false
    end
end

function Memory.load()
    local step = Memory.loadJob()
    while not step() do end
end

-- What it costs to turn a row into its line, in units a step is budgeted in (measured: docs/developing.md): a container
-- by its items, a vehicle by the cargo it carries, the rest a few fields. Walking past a row, or ending a part, is one.
-- A map of items kept as the string it is stored in, or as a table: how many kinds.
local function mapKinds(v)
    if type(v) == "string" then return Counts.packedSize(v) end
    if type(v) ~= "table" then return 0 end
    local n = 0
    for _ in pairs(v) do n = n + 1 end
    return n
end
-- A container's row is its items and also the maps of its last change (what was added, removed and became) and of what
-- its food becomes, which are written as tables and cost to encode what their kinds do (lab batch 4: weighed by the items alone, a row
-- of every container just changed was dearer than it said, and the first round's steps took 16 ms).
function Memory.rowKinds(row)
    local n = Memory.itemCount(row)
    local change = row.change
    if type(change) == "table" then
        for _, f in ipairs(CHANGE_MAPS) do n = n + mapKinds(change[f]) end
    end
    return n + mapKinds(row.becomes)
end
local function weight(part, row)
    if part == "cells" then return 2 end
    if part == "buildings" then return 3 end
    if part == "vehicles" then
        local w = 4
        for _, record in pairs(row.cargo or {}) do w = w + 3 + Memory.itemCount(record) end
        return w
    end
    return 3 + Memory.rowKinds(row)
end

-- What is waiting to be written now, to be given to saveJob: the parts (every dirty cell, and the cells' names, the
-- buildings and the vehicles when those are) that the round will write, and the counts of their changes at this moment.
-- This moment is the cut: nothing is turned into text yet, but from here a row is copied before it changes
-- (Memory.mutate), so each part, when it is turned into its lines by saveJob, is as it is now, whatever is looked at, let
-- go of or counted meanwhile. So what is written of the memory is one cut with the rows of the files made from it: no
-- baseline newer than an entry they hold, none older than the one the newest of them was made from, the buildings'
-- counts and the vehicles as they were. `frozen` holds `names` in the order they are written and `gen`, and stop(), which
-- ends the cut (the round gave it up, or has written it).
function Memory.cutBegin()
    local frozen = { names = {}, gen = {} }
    local state = { pending = {}, kept = {} }
    local names = frozen.names
    -- The catalog of cells goes first, so that it never lags behind the cell files: a save stopped after a new cell's file
    -- was written finds the cell listed at the next load (a load reads only the cells the catalog names).
    if Memory.dirty then
        names[#names + 1] = "cells"
        names[#names + 1] = "buildings"
        names[#names + 1] = "vehicles"
    end
    local seen = {}
    for key in pairs(Memory.dirtyCells) do seen[#seen + 1] = cellPart(key) end
    Sort.sort(seen, Sort.lower, nil)
    for _, name in ipairs(seen) do names[#names + 1] = name end
    for _, name in ipairs(names) do
        state.pending[name] = true
        frozen.gen[name] = Memory.gen[name] or 0
    end
    Memory.freezing = state
    frozen.state = state
    frozen.stop = function() if Memory.freezing == state then Memory.freezing = nil end end
    return frozen
end

-- Cuts and writes the parts of `frozen` (Memory.cutBegin's, or made here: the memory saved all of it as it is, the full
-- save and the tests), as a job: step, and a table that then holds how many cells were `written`, the units of work done
-- (`work`) and its stop()-like abandon(). A part is turned into its lines Memory.FREEZE_STEP units a step, written, and let
-- go of before the next is begun. A part that could not be written stays marked for the next save, and so does one that
-- changed after the cut (its count of changes is not what the cut's was): the next round writes it as it is then. The
-- memory read again meanwhile (Memory.reset counts an epoch) ends it, and writes nothing more.
Memory.FREEZE_STEP = 60
-- A row dearer than this many units is turned into its line a piece at a time (Json.encoder: this many entries a step), not inside
-- one step: the first round of the memory writes every container, and a container with a few hundred kinds in its items and the
-- maps of its last change took one step to itself (16 ms in lab batch 4). A step also ends once it has had a millisecond (Work.slice).
Memory.ROW_SPLIT = 60
function Memory.saveJob(frozen)
    local result = { written = 0, work = 0, text = 0, textPeak = 0, failed = 0, blocked = 0, whole = false }
    frozen = frozen or Memory.cutBegin()
    local state, names = frozen.state, frozen.names
    local epoch = Memory.epoch
    local n = 1
    -- The part being cut: its lines so far, the rows already done, where the walk is, and the part's count of changes when
    -- it was begun.
    local lines, done, phase, iter, walk, ctl, gen = nil, nil, nil, nil, nil, nil, nil
    -- A row taken from the walk that waits for the next step is kept here and taken up from here, not asked of the walk
    -- again: the game's pairs (KahluaTableImpl.iterator, javap) hands out its keys in turn and ignores the key it is
    -- given, so asking again would go on to the next row and this one would never be written, with the round said whole.
    local heldKey, heldValue, held = nil, nil, false
    -- The part being written.
    local step, out, current = nil, nil, nil
    -- A row being turned into its line in pieces: its encoder and where its text is made.
    local piece = nil
    -- The parts that make up the rest (cells' names, buildings, vehicles) are clean when all of them were written, and
    -- none has changed since the cut.
    local rest, restOk = {}, {}
    -- The catalog could not be written: no cell file is written this round (a cell only a file knew of would be hidden at the
    -- next load); the cells stay marked for the next round.
    local catalogLost = false
    for _, name in ipairs(names) do if string.sub(name, 1, 5) ~= "seen-" then rest[#rest + 1] = name end end
    local function over()
        if step then out.stop() step = nil end
        frozen.stop()
    end
    result.abandon = over
    return function()
        if Memory.epoch ~= epoch then
            over()
            return true
        end
        if step then
            if step() then
                step = nil
                result.text = result.text - 1
                if current == "cells" and not out.ok then catalogLost = true end
                if out.ok then
                    if string.sub(current, 1, 5) == "seen-" then
                        result.written = result.written + 1
                        if (Memory.gen[current] or 0) == frozen.gen[current] then Memory.dirtyCells[string.sub(current, 6)] = nil end
                    else
                        restOk[current] = true
                        local all = true
                        for _, name in ipairs(rest) do
                            if not restOk[name] or (Memory.gen[name] or 0) ~= frozen.gen[name] then all = false end
                        end
                        if all then Memory.dirty = false end
                    end
                elseif out.readOnly or out.blocked then
                    -- Not written because it may not be (a newer version's file, or one that could not be put aside, which the
                    -- store has said): not a cut that did not reach the disk, so not a gap at every load. It stays marked.
                    result.blocked = result.blocked + 1
                else
                    -- Not on disk: what the part held before stays, and the memory is not whole this round.
                    result.failed = result.failed + 1
                end
            end
            return false
        end
        if piece then
            -- Up to ROW_SPLIT entries of the row's line, fewer once the step has had its time.
            local finished, did = piece.step(Memory.ROW_SPLIT, Work.slice(8))
            if finished then
                lines[#lines + 1] = piece.text()
                piece = nil
            end
            result.work = result.work + did
            return false
        end
        local budget = Memory.FREEZE_STEP
        local over = Work.slice(2)
        while budget > 0 and not over() do
            current = names[n]
            if not current then
                frozen.stop()
                -- Every part of the cut is on disk (the ledger says so once it is told: Rounds.finished).
                result.whole = result.failed == 0
                return true
            end
            local skipped = false
            if not lines and catalogLost and string.sub(current, 1, 5) == "seen-" then
                -- Left marked: nothing of it is cut or written.
                state.pending[current], state.kept[current] = nil, nil
                result.failed = result.failed + 1
                n, skipped = n + 1, true
                budget = budget - 1
            elseif not lines then
                lines, done, phase = {}, {}, "live"
                result.text = result.text + 1
                if result.text > result.textPeak then result.textPeak = result.text end
                gen = Memory.gen[current] or 0
                iter, walk, ctl = pairs(liveTable(current))
            end
            if skipped then
                -- (nothing: the next part)
            elseif phase == "live" then
                -- A table is not to be walked a piece at a time while it is added to: the walk begins again, and what it
                -- has done is not done twice.
                if (Memory.gen[current] or 0) ~= gen then
                    gen = Memory.gen[current] or 0
                    iter, walk, ctl = pairs(liveTable(current))
                    -- The walk begun again comes to the held row again (or finds it gone): nothing is held over it.
                    held = false
                end
                local key, value
                if held then key, value, held = heldKey, heldValue, false else key, value = iter(walk, ctl) end
                if key == nil then
                    -- From here nothing of the part is kept any more: what was changed is in `kept`, and the walk of it is
                    -- over a table that does not grow.
                    state.pending[current] = nil
                    phase = "kept"
                    iter, walk, ctl = pairs(state.kept[current] or {})
                    budget, result.work = budget - 1, result.work + 1
                else
                    local first = (state.kept[current] or {})[key]
                    local cost = 1
                    if not done[key] and first ~= false then cost = weight(current, rowOf(current, key, first or value)) end
                    -- A row dearer than what is left of the step waits for the next, unless it would wait for ever.
                    if cost > budget and budget < Memory.FREEZE_STEP then heldKey, heldValue, held = key, value, true return false end
                    ctl = key
                    -- A row that is split costs the step only the start of it (the rest is charged a piece at a time).
                    local spend = cost > Memory.ROW_SPLIT and 1 or cost
                    budget, result.work = budget - spend, result.work + spend
                    if not done[key] then
                        done[key] = true
                        local row = nil
                        if first == nil then row = rowOf(current, key, value) elseif first then row = rowOf(current, key, first) end
                        if row then
                            if cost > Memory.ROW_SPLIT then
                                -- Encoded over steps: from a copy of the row (a vehicle's cargo is changed in place meanwhile).
                                piece = {}
                                piece.step, piece.text = Json.encoder(lineValue(current, copyOf(current, row)))
                                return false
                            end
                            lines[#lines + 1] = line(current, row)
                        end
                    end
                end
            else
                local key, first
                if held then key, first, held = heldKey, heldValue, false else key, first = iter(walk, ctl) end
                if key == nil then
                    state.kept[current] = nil
                    step, out = Files.saveJob(current, lines, nil, true)
                    lines = nil
                    n = n + 1
                    budget, result.work = budget - 1, result.work + 1
                    return false
                end
                local cost = first and not done[key] and weight(current, rowOf(current, key, first)) or 1
                if cost > budget and budget < Memory.FREEZE_STEP then heldKey, heldValue, held = key, first, true return false end
                ctl = key
                local spend = cost > Memory.ROW_SPLIT and 1 or cost
                budget, result.work = budget - spend, result.work + spend
                if first and not done[key] then
                    local row = rowOf(current, key, first)
                    if cost > Memory.ROW_SPLIT then
                        piece = {}
                        piece.step, piece.text = Json.encoder(lineValue(current, copyOf(current, row)))
                        return false
                    end
                    lines[#lines + 1] = line(current, row)
                end
            end
        end
        return false
    end, result
end

function Memory.save(frozen)
    local step, result = Memory.saveJob(frozen)
    local ok, why = pcall(function() while not step() do end end)
    if not ok then
        result.abandon()
        error(why, 0)
    end
    return result.written, result.whole
end

-- Lets go of the containers looked into longest ago, as a job, and of vehicles not the player's beyond Memory.OTHERS.
-- The job runs over many frames, and the player may change things meanwhile: raise the limit, mark a container theirs,
-- look into a container or a trunk again, claim a vehicle. So what is counted at the start only says the order to let go in:
-- each one is looked at again as it is just before it goes (still in its place, still loose, not looked into since), and
-- nothing goes once no more are over the limit as it is then (Memory.LIMIT, Memory.OTHERS). What a run held back, and why,
-- is in its log line.
-- Containers: a step counts the loose ones of one map cell into lists by the day they were last looked into (nothing is
-- sorted but the days that hold any); then the oldest days go first, Memory.TIDY_DROP containers a step, on past any day
-- while more are over the limit. Within a day any of them may go first. A container that was the player's when its cell
-- was counted is not let go by that run.
Memory.TIDY_DROP = 12

-- Numbers in order, by merging runs that double in length (no recursion, n log n whatever the order they come in: the game's
-- table.sort is a quicksort on the first element, n squared on a list already in order, as the days of a table can come).
local function ascending(list)
    local n, width, from, to = #list, 1, list, {}
    while width < n do
        local i = 1
        while i <= n do
            local mid, last = math.min(i + width, n + 1), math.min(i + 2 * width, n + 1)
            local a, b, k = i, mid, i
            while a < mid and b < last do
                if from[a] <= from[b] then to[k] = from[a] a = a + 1 else to[k] = from[b] b = b + 1 end
                k = k + 1
            end
            while a < mid do to[k] = from[a] a, k = a + 1, k + 1 end
            while b < last do to[k] = from[b] b, k = b + 1, k + 1 end
            i = i + 2 * width
        end
        from, to = to, from
        width = width * 2
    end
    return from
end
Memory.ascending = ascending -- the tests read it

function Memory.tidyJob()
    local excess = Memory.total - Memory.LIMIT
    local keys, k = {}, 1
    for key in pairs(Memory.cells) do keys[#keys + 1] = key end
    local function loose(record) return not (record.mine or record.ignored) end
    local function over() return Memory.total - Memory.LIMIT > 0 end
    -- The containers counted, by day: the records and the hour each was last looked into when counted.
    local byDay, days = {}, nil
    local d, i = 1, 1
    local held = { containers = 0, vehicles = 0 }
    local dropped, vehiclesDropped = 0, 0
    local others, o = nil, 0
    -- How many vehicles are not the player's, as it is now.
    local function strangers()
        local n = 0
        for _, v in pairs(Memory.vehicles) do if not v.own then n = n + 1 end end
        return n
    end
    local function finish(why)
        -- A run that found nothing to do says nothing (the periodic check starts one at every save while vehicles are many).
        if dropped == 0 and vehiclesDropped == 0 and held.containers == 0 and held.vehicles == 0 and Memory.total <= Memory.LIMIT then return true end
        log:event("memory", { what = "let go of the oldest", containers = dropped, vehicles = vehiclesDropped, left = Memory.total,
            limit = Memory.LIMIT, still = Memory.total - Memory.LIMIT > 0 and Memory.total - Memory.LIMIT or nil, why = why,
            held = (held.containers > 0 or held.vehicles > 0) and held or nil })
        return true
    end
    return function()
        -- Vehicles that are not the player's first: there are never many. The oldest go first, one a step, each only while it
        -- is still not the player's and not seen since (seen again it is a new table, newer than the rest), and only while more
        -- than Memory.OTHERS are not the player's.
        if not others then
            others = {}
            for _, v in pairs(Memory.vehicles) do if not v.own then others[#others + 1] = { key = v.key, v = v, at = v.at } end end
            Sort.sortBy(others, function(e) return -(tonumber(e.at) or 0) end)
            o = #others
            return false
        end
        if o > 0 then
            if strangers() <= Memory.OTHERS then o = 0 return false end
            local e = others[o]
            o = o - 1
            local v = Memory.vehicles[e.key]
            if v == e.v and not v.own and v.at == e.at then
                Memory.forgetVehicle(e.key)
                vehiclesDropped = vehiclesDropped + 1
            else held.vehicles = held.vehicles + 1 end
            return false
        end
        if excess <= 0 then return finish("nothing over the limit when it began") end
        -- Counting, a cell a step.
        if not days then
            local key = keys[k]
            if key then
                k = k + 1
                for _, record in pairs(Memory.cells[key] or {}) do
                    -- (An hour that is not a number, or not a finite one, cannot be put on a day: that container is not let go.)
                    local at = record.at
                    if loose(record) and type(at) == "number" and at == at and at > -math.huge and at < math.huge then
                        local day = math.floor(record.at / 24)
                        local list = byDay[day]
                        if not list then list = {} byDay[day] = list end
                        list[#list + 1] = record
                    end
                end
                return false
            end
            -- The days that hold any, in order: walked from the oldest to the newest where they are close together (most worlds:
            -- a day for each the player has played), sorted only where they are spread out (a damaged hour far away).
            days = {}
            local low, high, n = nil, nil, 0
            for day in pairs(byDay) do
                n = n + 1
                if not low or day < low then low = day end
                if not high or day > high then high = day end
            end
            -- (Walked only while the days are whole numbers a step of 1 can reach: past 2^50 a day + 1 is the same day.)
            if n > 0 and high - low <= 4 * n and math.abs(low) < 2 ^ 50 and math.abs(high) < 2 ^ 50 then
                for day = low, high do if byDay[day] then days[#days + 1] = day end end
            else
                for day in pairs(byDay) do days[#days + 1] = day end
                days = ascending(days)
            end
            return false
        end
        -- Letting go, oldest days first.
        for _ = 1, Memory.TIDY_DROP do
            if not over() then return finish("no more over the limit") end
            local day = days[d]
            if not day then return finish("none left that may go") end
            local list = byDay[day]
            local record = list[i]
            if not record then
                d, i = d + 1, 1
            else
                i = i + 1
                -- Looked into again, it is another table (Memory.observe makes a new one), and Memory.forget lets go only of the
                -- one in its place: a container seen since it was counted is held back by that.
                if loose(record) and Memory.forget(record, true) then
                    dropped = dropped + 1
                else held.containers = held.containers + 1 end
            end
        end
        return false
    end
end

return Memory
