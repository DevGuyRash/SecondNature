-- Where items can spawn, derived from the loot tables the running game uses
-- (SuburbsDistributions, ProceduralDistributions, VehicleDistributions), so mods
-- and sandbox settings are included. The chance follows
-- ItemPickerJava.doRollItemInternal: every roll succeeds when
--   Rand.Next(10000) < weight * 100 * lootModifier * lootMultiplier
-- with junk lists using 1.4 x weight and no modifier. The zombie-density bonus is
-- left out because it depends on live state, so a figure is "about".
--
-- The index is kept as text: a list's items as "|Base.Axe=0.0123|...", where it is used
-- as "place share special needs|...", and the lists an item is in as "3,17,". A table per
-- entry would take around a hundred megabytes; this takes a few, and reading back what one
-- question needs is quick.
--   place = { room, container } or { bag } or { vehicle, part }
local Work = require "SecondNature/Core/Runtime/Work"
local Loot = { ready = false, lists = {}, order = {}, places = {}, byItem = {}, byRoom = {}, rooms = {}, inList = {}, forced = {} }

local function qualify(name)
    if string.find(name, ".", 1, true) then return name end
    return "Base." .. name
end
Loot.qualify = qualify

local function rollsOf(def, env)
    return math.max(math.floor((def.rolls or 1) * (env.rollsMultiplier or 1)), 1)
end

-- One item of a list (name, weight) into `into`: its chance of being drawn, joined with the one already there.
local function addOne(into, name, weight, junk, rolls, env)
    if type(name) == "string" and type(weight) == "number" and weight > 0 then
        name = qualify(name)
        local modifier = env.modifier(name)
        local p
        if modifier <= 0 then p = 0
        elseif junk then p = weight * 1.4 / 100 * (env.multiplier or 1)
        else p = weight / 100 * modifier * (env.multiplier or 1) end
        if p > 1 then p = 1 end
        local chance = 1 - (1 - p) ^ rolls
        if chance > 0 then
            local at = into[name]
            into[name] = at and (1 - (1 - at) * (1 - chance)) or chance
        end
    end
end

-- What a build fills in. A rebuild works on a state of its own and puts it in Loot only when it is
-- whole (Loot.builder), so a reader sees the old index or the new one, never half of each.
local function newState()
    return { lists = {}, order = {}, places = {}, byItem = {}, byRoom = {}, rooms = {}, inList = {}, forced = {} }
end

-- A list of the tables, read as a job within a step (found in lab batch 4: one step took 10 to 11 ms on the lists of thousands of items, each
-- asked of the game for its modifier, then written as text): `read(over)` does an item at a time (and, once they are all
-- in, a line of the text at a time) until `over()` says the step has had its time, and returns true with the list made
-- and put in `st` (and `done(list)` called) when it is whole. The items and the order they come out in are what the
-- whole read gave: the def's items, then its junk, joined by name, then the names as pairs gives them.
local function listReader(key, def, env, st, done)
    local items, out = {}, {}
    local parts = { { def = def, junk = false } }
    if type(def.junk) == "table" then parts[2] = { def = def.junk, junk = true } end
    local p, i, rolls = 1, 1, nil
    local iter, walk, ctl = nil, nil, nil
    return function(over)
        while p <= #parts do
            local part = parts[p]
            local list = part.def.items
            if type(list) ~= "table" or i > #list - 1 then
                p, i, rolls = p + 1, 1, nil
            else
                rolls = rolls or rollsOf(part.def, env)
                addOne(items, list[i], list[i + 1], part.junk, rolls, env)
                i = i + 2
                if over() then return false end
            end
        end
        if not iter then iter, walk, ctl = pairs(items) end
        while true do
            local item, chance = iter(walk, ctl)
            if item == nil then break end
            ctl = item
            if not string.find(item, "[|=]") then out[#out + 1] = item .. "=" .. string.format("%.8f", chance) end
            if over() then return false end
        end
        local list = { key = key, items = "|" .. table.concat(out, "|") .. "|", uses = {} }
        st.lists[key] = list
        st.order[#st.order + 1] = list
        if done then done(list) end
        return true
    end
end

-- The chance of an item in a list, per container it is drawn for.
function Loot.chance(list, item)
    local _, from = string.find(list.items, "|" .. item .. "=", 1, true)
    if not from then return nil end
    return tonumber(string.sub(list.items, from + 1, string.find(list.items, "|", from, true) - 1))
end

-- Calls fn(item, chance) for the next few items of a list, from a position (start with
-- 1), at most `count` and fewer once `over()` is true (when given). Returns where to go on from, or nil at the
-- end: some lists hold thousands.
function Loot.some(list, at, count, fn, over)
    local items = list.items
    for _ = 1, count do
        local equals = string.find(items, "=", at, true)
        if not equals then return nil end
        local stop = string.find(items, "|", equals, true)
        fn(string.sub(items, at + 1, equals - 1), tonumber(string.sub(items, equals + 1, stop - 1)))
        at = stop
        -- `over()` (a step's own clock) ends the step early; the position to go on from is returned as for `count`.
        if over and over() then break end
    end
    return at
end

-- Where a list is used: { place, share, special, needs }, ...
function Loot.uses(list)
    local out = {}
    for place, share, special, needs in string.gmatch(list.uses, "(%d+) (%S+) (%d) ([^|]*)|") do
        out[#out + 1] = { place = Loot.places[tonumber(place)], share = tonumber(share), special = special == "1" or nil, needs = needs ~= "" and Loot.split(needs) or nil }
    end
    return out
end

local function newPlace(place, st)
    st.places[#st.places + 1] = place
    place.id = #st.places
    return place
end

-- While building, list.uses is a table of pieces; it becomes one string at the end.
local function addUse(list, place, share, special, needs, st)
    list.uses[#list.uses + 1] = string.format("%d %.8f %d %s|", place.id, share, special and 1 or 0, needs or "")
    if place.room then
        local lists = st.byRoom[place.room]
        if not lists then
            lists = {}
            st.byRoom[place.room] = lists
            st.rooms[#st.rooms + 1] = place.room
        end
        if lists[#lists] ~= list then lists[#lists + 1] = list end
    end
end

function Loot.split(text)
    local out = {}
    for piece in string.gmatch(text, "[^;]+") do out[#out + 1] = piece end
    return out
end

-- Which procedural list a container gets. Forced entries replace the draw, but
-- only where their tile, item, zone or room is present.
local function addProcedural(room, container, def, st)
    local total, place = 0, newPlace({ room = room, container = container }, st)
    for _, p in pairs(def.procList or {}) do
        if type(p) == "table" and not (p.forceForItems or p.forceForZones or p.forceForTiles or p.forceForRooms) then
            local w = tonumber(p.weightChance) or 0
            total = total + (w > 0 and w or 1)
        end
    end
    for _, p in pairs(def.procList or {}) do
        local list = type(p) == "table" and p.name and st.lists[p.name]
        if list and p.forceForRooms and not (p.forceForItems or p.forceForZones or p.forceForTiles) then
            -- Where such a room exists this list replaces the ordinary draw.
            st.forced[room] = st.forced[room] or {}
            st.forced[room][container] = st.forced[room][container] or {}
            table.insert(st.forced[room][container], Loot.split(p.forceForRooms))
        end
        if list then
            local forced = p.forceForItems or p.forceForZones or p.forceForTiles or p.forceForRooms
            local w = tonumber(p.weightChance) or 0
            if w <= 0 then w = 1 end
            -- forceForRooms can be checked per building; the rest depend on the exact fixture.
            addUse(list, place, forced and 1 or w / math.max(total, 1), p.forceForItems or p.forceForZones or p.forceForTiles, p.forceForRooms, st)
        end
    end
end

-- env = { suburbs, procedural, vehicles, modifier(fullType), multiplier, rollsMultiplier }
-- Built aside: what Loot holds (ready or not) is left as it is until the last step, which puts
-- the finished index in its place at once.
function Loot.builder(env)
    local st = newState()
    -- Each task makes the job that does it (a step function of `over`, true when done): a list is read an item at a time.
    -- The tasks are found one at a time as the steps need them (nextTask), not all before the first step: the tables hold
    -- thousands of containers. The order is that of the tables' own traversal (`next`, as `pairs` does it): the procedural lists,
    -- then the suburbs' bags and containers, then the vehicles' parts.
    local function direct(room, container, def)
        if def.procedural then
            return function() addProcedural(room, container, def, st) return true end
        elseif def.items then
            return listReader(room .. "/" .. container, def, env, st, function(list)
                addUse(list, newPlace({ room = room, container = container }, st), 1, nil, nil, st)
            end)
        end
        return function() return true end
    end
    local function procedural(key, def) return function() return listReader(key, def, env, st) end end
    local function bag(room, def)
        return function()
            return listReader("bag/" .. room, def, env, st, function(list)
                addUse(list, newPlace({ bag = room }, st), 1, nil, nil, st)
            end)
        end
    end
    local function container(room, name, inner) return function() return direct(room, name, inner) end end
    local function part(name, partName, inner)
        return function()
            if inner.items then
                return listReader("vehicle/" .. name .. "/" .. partName, inner, env, st, function(list)
                    addUse(list, newPlace({ vehicle = name, part = partName }, st), 1, nil, nil, st)
                end)
            end
            return function() return true end
        end
    end
    local vehicles = env.vehicles and env.vehicles[1] or {}
    -- `walker(t)` gives the entries of a table one call at a time, in the order `pairs` gives them (Kahlua has no `next`).
    -- Kahlua's `pairs` copies the table's key set when the walk opens (KahluaTableImpl.iterator, keySet().toArray(): javap), so a
    -- walk is of the keys the table had then. A distribution entry that another mod replaces while the build runs is read
    -- when the build reaches it (the tables used to be captured whole at the start): that difference is accepted.
    local function walker(t)
        local iter, walk, ctl = pairs(t)
        return function()
            local k, v = iter(walk, ctl)
            ctl = k
            return k, v
        end
    end
    local stage, outer, outerDef, outerWalk, innerWalk = 1, nil, nil, walker(env.procedural or {}), nil
    -- The next task, nil when there are no more, or false when the step's time (`over`) ran out looking for one: every entry
    -- looked at and passed over (a room with no containers, a scalar) is charged to the step like a unit of work.
    local function nextTask(over)
        local looked = false
        while true do
            if looked and over() then return false end
            looked = true
            if stage == 1 then
                local key, def = outerWalk()
                if key == nil then stage, outerWalk = 2, walker(env.suburbs or {})
                elseif type(def) == "table" then return procedural(key, def) end
            elseif stage == 2 then
                if outerDef == nil then
                    outer, outerDef = outerWalk()
                    if outer == nil then stage, outerWalk = 3, walker(vehicles)
                    elseif type(outerDef) ~= "table" then outerDef = nil
                    elseif outerDef.rolls then
                        local room, def = outer, outerDef
                        outerDef = nil
                        return bag(room, def)
                    else innerWalk = walker(outerDef) end
                else
                    local name, def = innerWalk()
                    if name == nil then outerDef = nil
                    elseif type(def) == "table" then return container(outer, name, def) end
                end
            elseif stage == 3 then
                if outerDef == nil then
                    outer, outerDef = outerWalk()
                    if outer == nil then stage = 4
                    elseif type(outerDef) ~= "table" or type(outerDef.Normal) ~= "table" then outerDef = nil
                    else innerWalk = walker(outerDef.Normal) end
                else
                    local name, def = innerWalk()
                    if name == nil then outerDef = nil
                    elseif type(def) == "table" then return part(outer, name, def) end
                end
            else
                return nil
            end
        end
    end
    -- Procedural lists were queued first, so every procList reference resolves.
    -- A step ends when its time is up (`Work.slice`: about a millisecond, looked at every 8 items and between tasks) or at
    -- the units it always had (the lists of an item a step: 25 items in the second part), whichever comes first.
    local k, at, cur, tasksDone = 1, 1, nil, false
    return function()
        local over = Work.slice(8)
        if not cur and not tasksDone then
            local task = nextTask(over)
            if task == false then return false end
            if task then cur = task() else tasksDone = true end
        end
        if cur then
            if cur(over) then cur = nil end
            return false
        end
        local list = st.order[k]
        if not list then
            Loot.lists, Loot.order, Loot.places, Loot.byItem, Loot.byRoom, Loot.rooms, Loot.inList, Loot.forced = st.lists, st.order, st.places, st.byItem, st.byRoom, st.rooms, st.inList, st.forced
            -- The multiplier the chances were read at, for scaling them where the game uses another.
            Loot.multiplier = env.multiplier or 1
            Loot.ready = true
            return true
        end
        if at == 1 then list.uses = table.concat(list.uses) end
        if list.uses ~= "" then
            local id = tostring(k) .. ","
            -- A few dozen items a step: a frame's slice measured up to 19 ms with 100.
            at = Loot.some(list, at, 25, function(item) st.byItem[item] = (st.byItem[item] or "") .. id end, over)
        else at = nil end
        if not at then k, at = k + 1, 1 end
        return false
    end
end

-- Everywhere a set of item types can appear, as
--   rooms    = { [room] = { chance = per-container chance, containers = { [type] = chance },
--                           special = chance in particular fixtures only, needs = { { rooms, chance, container } } } }
--   anywhere = { [containerType] = chance }   containers in rooms with no table of their own
--   zombies, bags, vehicles = { [name] = chance }
function Loot.sourcesJob(types)
    local out = { rooms = {}, anywhere = {}, zombies = {}, bags = {}, vehicles = {} }
    local function add(t, key, chance)
        t[key] = 1 - (1 - (t[key] or 0)) * (1 - chance)
    end
    local function take(list, item)
        local base = Loot.chance(list, item)
        for _, use in ipairs(Loot.uses(list)) do
            local place, chance = use.place, base * use.share
            if place.bag then add(out.bags, place.bag, chance)
            elseif place.vehicle then add(out.vehicles, place.vehicle, chance)
            elseif place.room == "all" then
                if place.container == "inventorymale" or place.container == "inventoryfemale" then add(out.zombies, "any", chance)
                elseif string.sub(place.container, 1, 7) == "Outfit_" then add(out.zombies, string.sub(place.container, 8), chance)
                else add(out.anywhere, place.container, chance) end
            else
                local room = out.rooms[place.room]
                if not room then room = { chance = 0, containers = {}, special = 0, fixtures = {}, needs = {} } out.rooms[place.room] = room end
                if use.special then
                    add(room.fixtures, place.container, chance)
                    if room.fixtures[place.container] > room.special then room.special = room.fixtures[place.container] end
                elseif use.needs then room.needs[#room.needs + 1] = { rooms = use.needs, chance = chance, container = place.container }
                else add(room.containers, place.container, chance) end
            end
        end
    end
    local t, at = 1, 1
    return function()
        local item = types[t]
        if not item then
            for _, room in pairs(out.rooms) do
                for _, chance in pairs(room.containers) do if chance > room.chance then room.chance = chance end end
            end
            return true
        end
        local packed = Loot.byItem[item]
        local stop = packed and string.find(packed, ",", at, true)
        if not stop then
            t, at = t + 1, 1
            return false
        end
        take(Loot.order[tonumber(string.sub(packed, at, stop - 1))], item)
        at = stop + 1
        return false
    end, out
end

function Loot.sources(types)
    local step, out = Loot.sourcesJob(types)
    while not step() do end
    return out
end

-- The most likely items in a room type, for "what could be here". `special` marks
-- those found only in particular fixtures of the kind.
function Loot.inRoomJob(room, limit)
    if Loot.inList[room] then
        local rows = Loot.inList[room]
        return function() return true end, rows
    end
    local lists, best, fixture = Loot.byRoom[room] or {}, {}, {}
    local rows, i, at, share, special = {}, 1, nil, 0, 0
    return function()
        local list = lists[i]
        if list then
            if not at then
                share, special, at = 0, 0, 1
                for _, use in ipairs(Loot.uses(list)) do
                    if use.place.room == room and not use.needs then
                        if use.special then special = math.max(special, use.share) else share = math.max(share, use.share) end
                    end
                end
            elseif share > 0 or special > 0 then
                at = Loot.some(list, at, 60, function(item, chance)
                    if share > 0 and chance * share > (best[item] or 0) then best[item] = chance * share end
                    if special > 0 and chance * special > (fixture[item] or 0) then fixture[item] = chance * special end
                end)
            else at = nil end
            if not at then i = i + 1 end
            return false
        end
        -- Only the best few are shown, so they are kept in order as they are found.
        local function offer(item, chance, special)
            local n = #rows
            if n >= limit and chance <= rows[n].chance then return end
            local at = n < limit and n + 1 or n
            while at > 1 and (rows[at - 1].chance < chance or (rows[at - 1].chance == chance and rows[at - 1].item > item)) do
                rows[at] = rows[at - 1]
                at = at - 1
            end
            rows[at] = { item = item, chance = chance, special = special }
        end
        for item, chance in pairs(best) do offer(item, chance, nil) end
        for item, chance in pairs(fixture) do if not best[item] then offer(item, chance, true) end end
        Loot.inList[room] = rows
        return true
    end, rows
end

function Loot.inRoom(room, limit)
    local step, rows = Loot.inRoomJob(room, limit or 40)
    while not step() do end
    return rows
end

-- True when another list takes over this container in a building with these rooms.
function Loot.displaced(room, container, present)
    for _, rooms in ipairs(Loot.forced[room] and Loot.forced[room][container] or {}) do
        for _, other in ipairs(rooms) do if present[other] then return true end end
    end
    return false
end

-- The diminished-loot percentage the game uses for a square whose region (the name of the first
-- zone of type Region at it, IsoGridSquare.getSquareRegion) is null, from the one it uses
-- everywhere else. 42.22.2, SandboxOptions.getCurrentDiminishedLootPercentage(square), javap -c:
--   max <= 0: 0; untilDays <= 0: max (before any of the rest); otherwise the percentage
--   max * days / untilDays (ints), times (int) RuralLooted where the region is null, kept to 0..100.
-- `pct` is the game's percentage with no square (the same rule without RuralLooted), which is
-- the unclamped one: it is at most max, and max is at most 100. A square with no Region zone at
-- all gets "General", not null, so RuralLooted does not apply there. Nil where it cannot be told.
-- Java's (int) of a double, as the game takes RuralLooted: cut toward zero. Nil stays nil.
function Loot.whole(v)
    if v == nil then return nil end
    return v >= 0 and math.floor(v) or -math.floor(-v)
end

function Loot.namelessPercent(max, untilDays, pct, rural)
    if pct == 0 then return 0 end
    if max == nil or untilDays == nil or pct == nil or rural == nil then return nil end
    if max <= 0 then return 0 end
    if untilDays <= 0 then return max end
    local p = pct * Loot.whole(rural)
    if p < 0 then p = 0 end
    if p > 100 then p = 100 end
    return p
end

-- A chance read from the tables at one loot multiplier, estimated at `factor` times it. The game
-- scales every roll's chance by the multiplier; a chance in the tables is rolls, entries and the
-- share of the draw a list has, put together, and the parts are not kept, so it is taken as made
-- of many small rolls: 1 - (1 - c)^factor. It gives the same whether a container's chance or a
-- building's is scaled. It is close where the chance is made of many small rolls drawn every
-- time (one roll of 0.32 at 0.75: 0.251 against the game's 0.24); it is further off for a list
-- drawn only some of the time (half the time, 20 rolls of 0.1, at half the multiplier: 0.251
-- against the game's 0.321). So it is said to be an estimate.
function Loot.rescale(chance, factor)
    if factor == 1 or chance <= 0 then return chance end
    if factor <= 0 then return 0 end
    if chance >= 1 then return 1 end
    return 1 - (1 - chance) ^ factor
end

-- Plain words instead of a figure that would look more exact than it is.
function Loot.word(chance)
    if chance >= 0.30 then return "Common" end
    if chance >= 0.08 then return "Likely" end
    if chance >= 0.02 then return "Possible" end
    if chance >= 0.004 then return "Rare" end
    return "VeryRare"
end

return Loot
