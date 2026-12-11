-- What the player is looking at. The dock shows it and the map pins it. Answers take a
-- few frames; sel.ready and sel.version say when they have arrived.
-- A pin is { target, color (a palette colour { r, g, b, a }), label?, seen?, row? }. Whose position the answers are worked out
-- from is `Select.playerNum` (the player whose map or card asked; the route's follower, else the player at the controls, when
-- none is set). `Select.install()` puts the slots in that the game's index calls (nothing is put in at load).
local Safe = require "SecondNature/Core/Lang/Safe"
local Search = require "SecondNature/Map/Search"
local World = require "SecondNature/Core/World/Buildings"
local Loot = require "SecondNature/Map/Loot"
local Items = require "SecondNature/Map/Items"
local Game = require "SecondNature/Map/Game"
local Work = require "SecondNature/Core/Runtime/Work"
local Log = require "SecondNature/Core/Runtime/Log"
local log = Log.module("map")
local Targets = require "SecondNature/Map/UI/Targets"
local Theme = require "SecondNature/Core/UI/Theme"
local Words = require "SecondNature/Map/Words"
local Picked = require "SecondNature/Map/Picked"
local Places = require "SecondNature/Map/Places"
local Memory = require "SecondNature/Core/World/Memory"
local Geom = require "SecondNature/Core/Lang/Geom"
local Sort = require "SecondNature/Core/Lang/Sort"
local Tables = require "SecondNature/Core/Lang/Tables"
local Options = require "SecondNature/Map/Options"
local Body = require "SecondNature/Core/Body/Body"
local t = Words.t
local Select = { current = nil, pins = {}, playerNum = nil }

-- The local player's character of that number (a map, a card and a menu belong to one), nil when there is none.
function Select.characterOf(num)
    if num == nil then return nil end
    for body in Body.locals() do
        if body.num == num then return body.character end
    end
    return nil
end

-- The character answers are worked out for: the player of `Select.playerNum`, nil when none is set.
function Select.character() return Select.characterOf(Select.playerNum) end

-- The place a picked entry stands for, or nil for things that are not in one place
-- (an item, a kind of room, a saved route).
function Select.resolve(e)
    local kind = e.kind
    if kind == "building" then
        local b = World.byId[e.id]
        return b and Targets.building(b)
    elseif kind == "room" then
        -- A kind of room in a building: shown as the building.
        local b = World.byId[string.match(e.id, "^(.*)/[^/]*$") or ""]
        return b and Targets.building(b)
    elseif kind == "saved" then
        -- The same id, name and position (within a tile; a saved place always has one, so one without both is not it): an id
        -- alone could be a place made since, or another world's (a collection imported earlier); a plain export holds those back,
        -- and the picked list says so.
        for _, place in ipairs(Places.list) do
            if place.id == e.id and place.name == e.title and type(e.x) == "number" and type(e.y) == "number"
                and math.abs(e.x - place.x) <= 1 and math.abs(e.y - place.y) <= 1 then
                return Targets.saved(place)
            end
        end
    elseif kind == "vehicle" then
        local v = Memory.vehicles[e.id]
        return v and Targets.vehicle(v)
    elseif kind == "container" then
        local record = e.x and Memory.find(e.id, e.x, e.y)
        return record and Targets.container(record)
    elseif kind == "listed" then
        -- Gone when its provider is off or no longer lists it.
        local v = require("SecondNature/Map/Packs").find(e.id)
        return v and Targets.listed(v)
    elseif kind == "street" and e.x then
        return { kind = "point", name = e.title, x = e.x, y = e.y, z = 0, icon = "map_arroweast" }
    end
    return nil
end

-- Where each picked entry is, or could be: one pin for a place, the nearest few for an
-- item or a kind of room.
local function pickedJob(entries, x, y, accept)
    local out, i, inner, take = {}, 1, nil, nil
    return function()
        if inner then
            if not inner.step() then return false end
            take(inner)
            inner = nil
            i = i + 1
            return false
        end
        local e = entries[i]
        if not e then return true end
        local found = { entry = e, pins = {} }
        out[#out + 1] = found
        found.target = Select.resolve(e)
        if found.target then
            found.pins[1] = { target = found.target, color = Targets.pinColor() }
        elseif e.kind == "item" and Items.byType[e.id] then
            inner = Search.whereJob(Items.byType[e.id], x, y, accept, 3)
            take = function(job)
                for k, row in ipairs(job.result.seen) do if k <= 2 then found.pins[#found.pins + 1] = { target = Targets.container(row.record), color = Theme.colors.good } end end
                for _, row in ipairs(job.result.likely) do found.pins[#found.pins + 1] = { target = Targets.building(row.building), color = Targets.pinColor() } end
            end
            return false
        elseif e.kind == "place" then
            inner = World.withRoomsJob({ e.id }, x, y, 3, accept)
            take = function(job) for _, row in ipairs(job.list) do found.pins[#found.pins + 1] = { target = Targets.building(row.building), color = Targets.pinColor() } end end
            return false
        end
        i = i + 1
        return false
    end, out
end

local function next2(t) return not Tables.isEmpty(t) end

-- What is remembered, around the player: the nearest containers, those that changed
-- between visits, and those that may have restocked, with counts of everything.
local NEAREST = 80
local function memoryJob(x, y)
    local out = { nearest = {}, changed = {}, changedAll = 0, restock = {}, containers = 0, entered = 0, searched = 0 }
    local keys, k, cell, records, r = {}, 1, nil, nil, 1
    for key in pairs(Memory.cells) do keys[#keys + 1] = key end
    local function keep(list, row, most)
        local n = #list
        if n >= most and row.d >= list[n].d then return end
        local at = n < most and n + 1 or n
        while at > 1 and list[at - 1].d > row.d do
            list[at] = list[at - 1]
            at = at - 1
        end
        list[at] = row
    end
    local stage, s, bi = "cells", 1, 1
    return function()
        if stage == "cells" then
            if not records then
                local key = keys[k]
                if not key then
                    -- A few hundred buildings a step, in the order they were first seen (each is
                    -- asked whether it was searched, which counts its parts and basements).
                    local list = Memory.buildingList
                    for _ = 1, 400 do
                        local id = list[bi]
                        if not id then stage = "restock" return false end
                        bi = bi + 1
                        local state = Memory.buildings[id]
                        if state then
                            if state.entered then out.entered = out.entered + 1 end
                            if Memory.isSearched(id) then out.searched = out.searched + 1 end
                        end
                    end
                    return false
                end
                k = k + 1
                records, r = {}, 1
                for _, record in pairs(Memory.cells[key]) do if not record.gone then records[#records + 1] = record end end
                return false
            end
            for _ = 1, 40 do
                local record = records[r]
                if not record then records = nil return false end
                r = r + 1
                out.containers = out.containers + 1
                local row = { record = record, d = Geom.dist(x, y, record.x, record.y) }
                keep(out.nearest, row, NEAREST)
                if record.change then out.changedAll = out.changedAll + 1 keep(out.changed, row, 40) end
            end
            return false
        end
        -- The restock rule needs the zone of each, so only the nearest are asked about.
        local row = out.nearest[s]
        if not row then return true end
        s = s + 1
        local Actions = require "SecondNature/Map/UI/Actions"
        local text, status = Actions.restockText(row.record)
        if text and status.state == "possible" then row.restock = text out.restock[#out.restock + 1] = row end
        return false
    end, out
end

-- Items side by side: weight, category, how many seen, and where each is likeliest.
local function compareJob(entries)
    local out, i, step, sources = {}, 1, nil, nil
    return function()
        local e = entries[i]
        if not e then return true end
        local group = e.kind == "item" and Items.byType[e.id]
        if not group then i = i + 1 return false end
        if not step then
            step, sources = Loot.sourcesJob(group.types)
            return false
        end
        if not step() then return false end
        local bestRoom, best = nil, 0
        for room, info in pairs(sources.rooms) do if info.chance > best then bestRoom, best = room, info.chance end end
        -- Not in a kind of room is not "nowhere": zombies, bags, vehicles and any room count.
        local elsewhere = nil
        if not bestRoom then
            if next2(sources.anywhere) then elsewhere = "anywhere"
            elseif next2(sources.zombies) then elsewhere = "zombies"
            elseif next2(sources.vehicles) then elsewhere = "vehicles"
            elseif next2(sources.bags) then elsewhere = "bags"
            else
                for _, info in pairs(sources.rooms) do if info.special > 0 or #info.needs > 0 then elsewhere = "fixtures" end end
            end
        end
        local seen = 0
        for _, t in ipairs(group.types) do seen = seen + Memory.seenOf(t) end
        local weight = Safe.call(group.script, "getActualWeight")
        -- The chance is a kind of room's from the tables, no one building's: where the game's loot
        -- differs somewhere (diminishing loot under a Region zone with no name), said as for a
        -- kind of fixture (Search.lootKind).
        local loot = bestRoom and Search.lootNote(Search.lootKind(), nil) or nil
        out[#out + 1] = { group = group, room = bestRoom, chance = best, elsewhere = elsewhere, seen = seen, weight = weight, loot = loot }
        i, step = i + 1, nil
        return false
    end, out
end

local SHOWN = 60
local WHERE = 40
-- How long the cards' lists stay (the dock shows no more than these, whatever the pins setting).
Select.SHOWN, Select.WHERE = SHOWN, WHERE

-- The player's bound on the pins of a search (the `pins` setting) is the bound of every kind of
-- pin: what the jobs find is at least that many, so the setting is what limits the map, not 40
-- (an item) or 60 (a kind of room).
local function mostPins() return Options.get("pins") end

local function pinsFor(sel)
    local pins = {}
    if sel.kind == "item" and sel.where then
        local most = mostPins()
        for i, row in ipairs(sel.where.seen) do
            if i > most then break end
            pins[#pins + 1] = { target = Targets.container(row.record), color = Theme.colors.good, label = "x" .. tostring(row.count), seen = true }
        end
        for i, row in ipairs(sel.where.likely) do
            if #pins >= most then break end
            pins[#pins + 1] = { target = Targets.building(row.building), color = Targets.pinColor(), row = row }
        end
    elseif sel.kind == "rooms" and sel.list then
        for i = 1, math.min(#sel.list, mostPins()) do pins[#pins + 1] = { target = Targets.building(sel.list[i].building), color = Targets.pinColor() } end
    elseif sel.kind == "picked" and sel.found then
        -- What the setting leaves out is counted, for the card to say.
        sel.unpinned = 0
        for _, found in ipairs(sel.found) do
            local taken = 0
            for _, p in ipairs(found.pins) do
                if #pins >= mostPins() then break end
                pins[#pins + 1] = p
                taken = taken + 1
            end
            if taken < #found.pins then sel.unpinned = sel.unpinned + 1 end
        end
    elseif sel.kind == "target" and sel.target.kind ~= "stop" then
        pins[1] = { target = sel.target, color = Targets.pinColor() }
    end
    return pins
end

-- What a building could hold, a room type at a time.
local function contentsJob(b)
    local best, rooms, r, step, rows, sort = {}, {}, 1, nil, nil, nil
    for room in pairs(World.roomsOf(b)) do rooms[#rooms + 1] = room end
    local out = {}
    return function()
        -- The rows in order, the most likely first, Sort.STEP moves a step (a building can list a thousand kinds).
        if sort then return (sort(Sort.STEP, Work.slice(8))) end
        if not rooms[r] then
            -- At the game's multiplier in this building where it differs from the tables'
            -- (Search.lootAt); the rows are the tables' own, so scaled ones are copies.
            local factor, zone = Search.lootAt(b)
            out.loot = Search.lootNote(zone)
            for item, row in pairs(best) do
                if factor ~= 1 then row = { item = row.item, chance = Loot.rescale(row.chance, factor), special = row.special } end
                if row.chance > 0 then out[#out + 1] = row end
            end
            sort = Sort.job(out, function(a, c)
                if a.chance ~= c.chance then return a.chance > c.chance end
                return a.item < c.item
            end)
            return false
        end
        if not step then
            step, rows = Loot.inRoomJob(rooms[r], 40)
            return false
        end
        if step() then
            for _, row in ipairs(rows) do
                local known = best[row.item]
                -- Anywhere of the kind beats only particular fixtures.
                if Items.byType[row.item] and (not known or (known.special and not row.special) or (known.special == row.special and row.chance > known.chance)) then best[row.item] = row end
            end
            r, step = r + 1, nil
        end
        return false
    end, out
end

-- Works a selection out over the next frames. What was there before stays on show
-- until the new answer is ready.
local function build(sel, done)
    -- Asked again before it was answered, it still does what was wanted of the first.
    sel.after = done or sel.after
    local x, y = Game.position(Select.character())
    local step, finish
    local accept = Game.discovered()
    if sel.kind == "item" then
        local job = Search.whereJob(sel.group, x, y, accept, math.max(WHERE, mostPins()))
        step, finish = job.step, function() sel.where = job.result end
    elseif sel.kind == "rooms" then
        -- Buildings outside the regions asked for are not part of the answer; they are not
        -- "places you haven't discovered" (Claude's review).
        -- Nor are those the search did not take on their region and ways in: it hands over the
        -- very test it judged each building by (sel.keep), so either/not keep their meaning.
        local keep = sel.keep
        if not keep and sel.regions then
            local set = {}
            for _, r in ipairs(sel.regions) do set[r] = true end
            keep = function(b) return set[World.regionOf(b) or ""] == true end
        end
        local job = World.withRoomsJob(sel.rooms, x, y, math.max(SHOWN, mostPins()), accept, keep)
        step, finish = job.step, function() sel.list, sel.total, sel.hidden = job.list, job.total, job.hidden end
    elseif sel.kind == "picked" then
        local inner, out = pickedJob(Picked.copy(), x, y, accept)
        step, finish = inner, function() sel.found = out end
    elseif sel.kind == "compare" then
        local inner, out = compareJob(Picked.copy())
        step, finish = inner, function() sel.compare = out end
    elseif sel.kind == "memory" then
        local inner, out = memoryJob(x, y)
        step, finish = inner, function() sel.memory = out end
    elseif sel.target.kind == "building" then
        local inner, out = contentsJob(sel.target.ref)
        step, finish = inner, function() sel.contents = out end
    end
    local function ready()
        if Select.current ~= sel then return end
        if finish then finish() end
        sel.ready, sel.failed = true, nil
        sel.version = (sel.version or 0) + 1
        Select.pins = pinsFor(sel)
        log:event("selection.ready", { title = sel.title, pins = #Select.pins, hidden = (sel.where and sel.where.hidden) or sel.hidden,
            seen = sel.where and #sel.where.seen, likely = sel.where and sel.where.total or sel.total })
        local after = sel.after
        sel.after = nil
        if after then after(sel) end
    end
    local function failed()
        if Select.current ~= sel then return end
        sel.after, sel.failed, sel.version = nil, true, (sel.version or 0) + 1
    end
    if step then Work.now("select", step, ready, failed) else
        Work.cancel("select")
        ready()
    end
end

-- `done(sel)` runs once the answer is there, if it is still wanted.
function Select.set(sel, why, done)
    -- The last thing looked at, for going back to it from another view.
    if sel and sel.kind ~= "memory" then Select.last = sel end
    Select.current = sel
    Select.pins = sel and pinsFor(sel) or {}
    log:event("selected", { why = why, kind = sel and sel.kind, title = sel and sel.title })
    if sel then build(sel, done) else Work.cancel("select") end
    if Select.onChange then Select.onChange() end
end

function Select.item(group, done) Select.set({ kind = "item", title = group.name, group = group }, "item", done) end
-- `regions` (optional): only buildings in those regions; `keep` (optional): only the buildings
-- for which keep(b) is true (the search's own test of each building on its region and ways in).
function Select.rooms(title, rooms, icon, regions, done, keep)
    if type(regions) == "function" then regions, done = nil, regions end
    Select.set({ kind = "rooms", title = title, rooms = rooms, icon = icon, regions = regions, keep = keep }, "rooms", done)
end
function Select.memory() Select.set({ kind = "memory", title = t("memory") }, "memory") end
function Select.picked() Select.set({ kind = "picked", title = t("picked") }, "picked") end
function Select.compare() Select.set({ kind = "compare", title = t("compare") }, "compare") end
function Select.target(target) Select.set({ kind = "target", title = target.name, target = target }, "target") end
-- What a panel that has nothing to show yet says.
function Select.waitText(sel) return t(sel.failed and "searchFailed" or "working") end
-- What is cleared is not gone back to either.
function Select.clear()
    Select.last = nil
    if Select.current then Select.set(nil, "cleared") end
end
function Select.refresh()
    local sel = Select.current
    if not sel then return end
    -- A listed place is what its providers say now; when none lists it, it is let go.
    if sel.kind == "target" and sel.target.listed then
        local v = require("SecondNature/Map/Packs").find(sel.target.listed.key)
        if not v then Select.clear() return end
        sel = { kind = "target", title = v.name, target = Targets.listed(v) }
    end
    Select.set(sel, "refreshed")
end

-- The index is being read again (Index, DAT-05): its running job was cancelled, and what was worked
-- out from the old data is not shown or pinned as if it were current. When it is ready the
-- selection is worked out again, from its building or item as the new index has it.
local function indexStale()
    local sel = Select.current
    if not sel then return end
    sel.ready, sel.where, sel.list, sel.total, sel.hidden, sel.found, sel.compare, sel.memory, sel.contents = false, nil, nil, nil, nil, nil, nil, nil, nil
    Select.pins = {}
    log:event("selection.waits", { title = sel.title, kind = sel.kind })
    if Select.onChange then Select.onChange() end
end
local function indexFresh()
    local sel = Select.current
    if not sel then return end
    if sel.kind == "target" and sel.target.kind == "building" then
        local b = World.byId[sel.target.building]
        if not b then Select.clear() return end
        sel.target = Targets.building(b)
    elseif sel.kind == "item" then
        local group = Items.byName[sel.group.name]
        if not group then Select.clear() return end
        sel.group = group
    end
    Select.refresh()
end

-- The slots the game's index calls when it is read again. Called by the module's install (Actions.install), never at load.
function Select.install()
    Game.onIndexStale = indexStale
    Game.onIndexFresh = indexFresh
end

-- What is selected, for the log: its kind, title and how many pins it has.
function Select.describe()
    local s = Select.current
    return s and { kind = s.kind, title = s.title, pins = #Select.pins } or nil
end

return Select
