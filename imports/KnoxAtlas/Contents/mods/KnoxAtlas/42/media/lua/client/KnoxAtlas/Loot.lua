-- Where items can spawn, derived from the loot tables the running game uses
-- (SuburbsDistributions, ProceduralDistributions, VehicleDistributions), so mods
-- and sandbox settings are included. The chance follows
-- ItemPickerJava.doRollItemInternal: every roll succeeds when
--   Rand.Next(10000) < weight * 100 * lootModifier * lootMultiplier
-- with junk lists using 1.4 x weight and no modifier. The zombie-density bonus is
-- left out because it depends on live state, so a figure is "about".
local Loot = { ready = false, lists = {}, byItem = {}, inList = {}, forced = {} }

local function qualify(name)
    if string.find(name, ".", 1, true) then return name end
    return "Base." .. name
end
Loot.qualify = qualify

local function rollsOf(def, env)
    return math.max(math.floor((def.rolls or 1) * (env.rollsMultiplier or 1)), 1)
end

local function addItems(list, def, junk, env)
    local items = def.items
    if type(items) ~= "table" then return end
    local rolls = rollsOf(def, env)
    local n = #items
    for i = 1, n - 1, 2 do
        local name, weight = items[i], items[i + 1]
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
                local at = list.items[name]
                list.items[name] = at and (1 - (1 - at) * (1 - chance)) or chance
            end
        end
    end
end

local function readList(key, def, env)
    local list = { key = key, items = {}, sources = {} }
    addItems(list, def, false, env)
    if type(def.junk) == "table" then addItems(list, def.junk, true, env) end
    Loot.lists[key] = list
    return list
end

function Loot.split(text)
    local out = {}
    for piece in string.gmatch(text, "[^;]+") do out[#out + 1] = piece end
    return out
end

-- Which procedural list a container gets. Forced entries replace the draw, but
-- only where their tile, item, zone or room is present.
local function addProcedural(room, container, def)
    local total = 0
    for _, p in pairs(def.procList or {}) do
        if type(p) == "table" and not (p.forceForItems or p.forceForZones or p.forceForTiles or p.forceForRooms) then
            local w = tonumber(p.weightChance) or 0
            total = total + (w > 0 and w or 1)
        end
    end
    for _, p in pairs(def.procList or {}) do
        local list = type(p) == "table" and p.name and Loot.lists[p.name]
        if list and p.forceForRooms and not (p.forceForItems or p.forceForZones or p.forceForTiles) then
            -- Where such a room exists this list replaces the ordinary draw.
            Loot.forced[room] = Loot.forced[room] or {}
            Loot.forced[room][container] = Loot.forced[room][container] or {}
            table.insert(Loot.forced[room][container], Loot.split(p.forceForRooms))
        end
        if list then
            local forced = p.forceForItems or p.forceForZones or p.forceForTiles or p.forceForRooms
            local w = tonumber(p.weightChance) or 0
            if w <= 0 then w = 1 end
            list.sources[#list.sources + 1] = { room = room, container = container, share = forced and 1 or w / math.max(total, 1),
                -- forceForRooms can be checked per building; the rest depend on the exact fixture.
                needs = p.forceForRooms and Loot.split(p.forceForRooms) or nil, special = (p.forceForItems or p.forceForZones or p.forceForTiles) and true or nil }
        end
    end
end

-- env = { suburbs, procedural, vehicles, modifier(fullType), multiplier, rollsMultiplier }
function Loot.builder(env)
    Loot.ready, Loot.lists, Loot.byItem, Loot.inList, Loot.forced = false, {}, {}, {}, {}
    local tasks = {}
    for key, def in pairs(env.procedural or {}) do
        if type(def) == "table" then tasks[#tasks + 1] = function() readList(key, def, env) end end
    end
    local function direct(room, container, def)
        if def.procedural then
            addProcedural(room, container, def)
        elseif def.items then
            local list = readList(room .. "/" .. container, def, env)
            list.sources[1] = { room = room, container = container, share = 1 }
        end
    end
    for room, def in pairs(env.suburbs or {}) do
        if type(def) == "table" then
            if def.rolls then
                tasks[#tasks + 1] = function()
                    local list = readList("bag/" .. room, def, env)
                    list.sources[1] = { bag = room, share = 1 }
                end
            else
                for container, inner in pairs(def) do
                    if type(inner) == "table" then tasks[#tasks + 1] = function() direct(room, container, inner) end end
                end
            end
        end
    end
    local vehicles = env.vehicles and env.vehicles[1]
    for name, def in pairs(vehicles or {}) do
        if type(def) == "table" and type(def.Normal) == "table" then
            for part, inner in pairs(def.Normal) do
                if type(inner) == "table" then
                    tasks[#tasks + 1] = function()
                        if inner.items then
                            local list = readList("vehicle/" .. name .. "/" .. part, inner, env)
                            list.sources[1] = { vehicle = name, part = part, share = 1 }
                        end
                    end
                end
            end
        end
    end
    -- Procedural lists were queued first, so every procList reference resolves.
    local i, keys, k = 1, nil, 1
    return function()
        if tasks[i] then
            tasks[i]()
            i = i + 1
            return false
        end
        if not keys then
            keys = {}
            for key in pairs(Loot.lists) do keys[#keys + 1] = key end
        end
        local list = Loot.lists[keys[k]]
        if not list then
            Loot.ready = true
            return true
        end
        if #list.sources > 0 then
            for item, chance in pairs(list.items) do
                local rows = Loot.byItem[item]
                if not rows then rows = {} Loot.byItem[item] = rows end
                rows[#rows + 1] = { list = list, chance = chance }
            end
        end
        k = k + 1
        return false
    end
end

-- Everywhere a set of item types can appear, as
--   rooms    = { [room] = { chance = per-container chance, containers = { [type] = chance },
--                           special = chance in particular fixtures only, needs = { { rooms, chance, container } } } }
--   anywhere = { [containerType] = chance }   containers in rooms with no table of their own
--   zombies, bags, vehicles = { [name] = chance }
function Loot.sources(types)
    local out = { rooms = {}, anywhere = {}, zombies = {}, bags = {}, vehicles = {} }
    local function add(t, key, chance)
        t[key] = 1 - (1 - (t[key] or 0)) * (1 - chance)
    end
    for _, item in ipairs(types) do
        for _, row in ipairs(Loot.byItem[item] or {}) do
            for _, s in ipairs(row.list.sources) do
                local chance = row.chance * s.share
                if s.bag then add(out.bags, s.bag, chance)
                elseif s.vehicle then add(out.vehicles, s.vehicle, chance)
                elseif s.room == "all" then
                    if s.container == "inventorymale" or s.container == "inventoryfemale" then add(out.zombies, "any", chance)
                    elseif string.sub(s.container, 1, 7) == "Outfit_" then add(out.zombies, string.sub(s.container, 8), chance)
                    else add(out.anywhere, s.container, chance) end
                else
                    local room = out.rooms[s.room]
                    if not room then room = { chance = 0, containers = {}, special = 0, fixtures = {}, needs = {} } out.rooms[s.room] = room end
                    if s.special then
                        add(room.fixtures, s.container, chance)
                        if room.fixtures[s.container] > room.special then room.special = room.fixtures[s.container] end
                    elseif s.needs then room.needs[#room.needs + 1] = { rooms = s.needs, chance = chance, container = s.container }
                    else add(room.containers, s.container, chance) end
                end
            end
        end
    end
    for _, room in pairs(out.rooms) do
        for _, chance in pairs(room.containers) do if chance > room.chance then room.chance = chance end end
    end
    return out
end

-- The most likely items in a room type, for "what could be here".
function Loot.inRoom(room, limit)
    if Loot.inList[room] then return Loot.inList[room] end
    local best = {}
    for _, list in pairs(Loot.lists) do
        for _, s in ipairs(list.sources) do
            if s.room == room and not s.needs then
                for item, chance in pairs(list.items) do
                    local v = chance * s.share
                    if not best[item] or v > best[item] then best[item] = v end
                end
            end
        end
    end
    local rows = {}
    for item, chance in pairs(best) do rows[#rows + 1] = { item = item, chance = chance } end
    table.sort(rows, function(a, b)
        if a.chance ~= b.chance then return a.chance > b.chance end
        return a.item < b.item
    end)
    for i = #rows, (limit or 40) + 1, -1 do rows[i] = nil end
    Loot.inList[room] = rows
    return rows
end

-- True when another list takes over this container in a building with these rooms.
function Loot.displaced(room, container, present)
    for _, rooms in ipairs(Loot.forced[room] and Loot.forced[room][container] or {}) do
        for _, other in ipairs(rooms) do if present[other] then return true end end
    end
    return false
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
