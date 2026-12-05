-- Blind ground truth for a live game (REL-03). Developer-only, never shipped.
--
-- Run through the lab's REPL, after the player has looked into some containers:
--   python3 lab/oracle_run.py --root <lab root>        (checks the files too)
--   (echo "ORACLE_RADIUS=30"; cat lab/oracle.lua) | tools/lab.py --root <lab root> lua - --timeout 300
--
-- The oracle reads the truth from the engine directly (what a container holds, which building a square
-- is in and what rooms it has, the loot respawn options of the world) and compares it with what the
-- mod says, through the mod's public read-only surface only:
--   KnoxAtlas/Memory   find, holding, cells, total, buildings, itemsOf, countOf   (what the player has seen)
--   KnoxAtlas/World    at, fromDef, roomsOf, roomCount, roomTotal               (the buildings the engine has)
--   KnoxAtlas/Restock  rules, verdict                           (the respawn rules the mod reads)
-- tools/check.py holds this file to that list (`check_oracle`): no other call into the mod, no
-- assignment to anything of the mod's, no file or mod-data writer, no event handler. And the other way:
-- no shipped Lua may name this file (the same check), so the truth cannot reach what the mod observes or
-- keeps. The proof that it did not: the whole state of every KnoxAtlas module, the mod's ModData and the
-- global names are fingerprinted before and after the run, in the one REPL call (the game runs no frame
-- in between), and must be the same.
--
-- Every number it reports is a count of something it read; what it could not know is said ("not
-- generated yet", "not seen"), never counted as empty or as fine.
local O = {}

-- Pure parts (tests/spec/lab_oracle.lua runs these outside the game) ------------------------------------

-- { [full type] = count } of a list of full types.
function O.counts(types)
    local out = {}
    for _, t in ipairs(types) do out[t] = (out[t] or 0) + 1 end
    return out
end

local function keysOf(t)
    local keys = {}
    for k in pairs(t or {}) do keys[#keys + 1] = k end
    table.sort(keys)
    return keys
end

-- How what the engine holds (`truth`: { [type] = n }) differs from what the mod recorded (`seen`). Types
-- the engine holds and the mod does not, types the mod holds and the engine does not, and counts that differ.
function O.diff(truth, seen)
    local out = {}
    for _, k in ipairs(keysOf(truth)) do
        local have = (seen or {})[k]
        if have == nil then out[#out + 1] = "missing " .. k .. " x" .. truth[k]
        elseif have ~= truth[k] then out[#out + 1] = k .. " " .. tostring(have) .. " seen, " .. truth[k] .. " there" end
    end
    for _, k in ipairs(keysOf(seen)) do
        if (truth or {})[k] == nil then out[#out + 1] = "phantom " .. k .. " x" .. tostring(seen[k]) end
    end
    return out
end

-- One container: nil record is "not seen" (the mod makes no claim); an engine container whose contents are
-- not generated yet is "not generated" and is not compared (what it will hold is not known, to either side).
--
-- `read` is how the mod's record is read: { items = function(record), rooms = function(building), roomTotal = function(building) }. The game
-- passes the mod's own accessors (Memory.itemsOf, World.roomsOf, World.roomTotal), since a record keeps its items and a building its rooms
-- as one string where it can; with none, the plain tables a record may also hold are read.
local plain = {
    items = function(record) return record.items end,
    rooms = function(b) return b.rooms end,
    roomTotal = function(b) return b.roomCount end,
}
function O.judge(truth, record, read)
    if not truth.explored then return "not generated" end
    if not record then return "not seen" end
    local problems = O.diff(truth.items, (read or plain).items(record))
    if record.building ~= truth.building then problems[#problems + 1] = "building " .. tostring(record.building) .. " seen, " .. tostring(truth.building) .. " there" end
    if record.type ~= truth.type then problems[#problems + 1] = "type " .. tostring(record.type) .. " seen, " .. tostring(truth.type) .. " there" end
    if #problems > 0 then return "differs", problems end
    return "match"
end

-- A building: the engine's box and rooms against the mod's.
function O.judgeBuilding(truth, b, read)
    if not b then return "missing", { "the mod has no building at " .. truth.id } end
    local problems = {}
    if b.id ~= truth.id then problems[#problems + 1] = "id " .. tostring(b.id) .. " against " .. truth.id end
    read = read or plain
    for _, d in ipairs(O.diff(truth.rooms, read.rooms(b))) do problems[#problems + 1] = "rooms: " .. d end
    local total = read.roomTotal(b)
    if total ~= truth.roomCount then problems[#problems + 1] = "room count " .. tostring(total) .. " against " .. truth.roomCount end
    if #problems > 0 then return "differs", problems end
    return "match"
end

-- The respawn rules: the engine's own table against what the mod reads. A rule the engine does not have is nil
-- on both sides (unknown, not zero).
function O.judgeRules(truth, rules)
    local problems = {}
    for _, pair in ipairs({ { "HoursForLootRespawn", "interval" }, { "MaxItemsForLootRespawn", "maxItems" }, { "SeenHoursPreventLootRespawn", "seenHours" }, { "ConstructionPreventsLootRespawn", "construction" } }) do
        local want, have = truth[pair[1]], (rules or {})[pair[2]]
        -- The mod counts a missing SeenHours as 0 (the rule is then off); every other rule stays nil.
        if pair[2] == "seenHours" and want == nil then want = 0 end
        if want ~= have then problems[#problems + 1] = pair[1] .. ": " .. tostring(have) .. " read, " .. tostring(want) .. " set" end
    end
    if #problems > 0 then return "differs", problems end
    return "match"
end

-- A fingerprint of everything reachable from the roots: tables by contents (the order of the keys does not
-- matter), functions and Java objects by kind only. Two states with the same fingerprint are taken to be the same
-- (a 32-bit sum: a collision between two different states is possible and about 1 in 4 billion). `cut` counts
-- the places where it stopped going deeper (depth 150), so a result with cut > 0 says what it did not see.
function O.fingerprint(roots)
    local M = 4294967296
    local strings, memo, cut, nodes = {}, {}, 0, 0
    local function ofString(s)
        local h = strings[s]
        if h then return h end
        h = 5381
        for i = 1, #s do h = (h * 33 + string.byte(s, i)) % M end
        strings[s] = h
        return h
    end
    local function mix(a, b) return ((a * 1000003) % M + b * 40503 + 17) % M end
    local walk
    function walk(v, depth)
        local kind = type(v)
        if kind == "string" then return mix(1, ofString(v)) end
        if kind == "number" then return mix(2, ofString(tostring(v))) end
        if kind == "boolean" then return v and 3 or 4 end
        if kind == "nil" then return 5 end
        if kind ~= "table" then return mix(6, ofString(kind)) end
        local known = memo[v]
        if known then return known end
        -- A table met again while it is still being read (a cycle) counts as a marker, not a loop.
        memo[v] = 7
        if depth > 150 then cut = cut + 1 return 8 end
        nodes = nodes + 1
        local sum = 9
        for k, x in pairs(v) do
            sum = (sum + mix(walk(k, depth + 1), walk(x, depth + 1))) % M
        end
        memo[v] = sum
        return sum
    end
    local sum = 0
    for _, name in ipairs(keysOf(roots)) do sum = (sum + mix(ofString(name), walk(roots[name], 0))) % M end
    return string.format("%08x", sum), nodes, cut
end

if ORACLE_EXPORT then return O end

-- In the game -----------------------------------------------------------------------------------------

local radius = ORACLE_RADIUS or 30
local Memory = require "KnoxAtlas/Memory"
local World = require "KnoxAtlas/World"
local Restock = require "KnoxAtlas/Restock"
local read = { items = Memory.itemsOf, rooms = World.roomsOf, roomTotal = World.roomTotal }

-- What the mod holds, all of it, as the roots of a fingerprint. The game has no package.loaded to list the mod's
-- modules from, so the driver (lab/oracle_run.py) passes the names of the files the mod ships (ORACLE_MODULES);
-- `require` of one the mod already loaded returns the table it uses. The first fingerprint is taken after all
-- are required, so a module the mod had not loaded yet (if any) is loaded before it, not between the two.
local function modState()
    local roots = {}
    for _, name in ipairs(ORACLE_MODULES or {}) do
        local ok, module = pcall(require, name)
        if ok and type(module) == "table" then roots[name] = module end
    end
    -- ModData.exists and get never create the table, unlike getOrCreate.
    if ModData.exists("KnoxAtlas") then roots["ModData:KnoxAtlas"] = ModData.get("KnoxAtlas") end
    local globals = {}
    for k in pairs(_G) do globals[#globals + 1] = tostring(k) end
    table.sort(globals)
    roots["globals"] = globals
    return roots
end

local before, nodesBefore, cutBefore = O.fingerprint(modState())

local player = getPlayer()
local px, py, pz = math.floor(player:getX()), math.floor(player:getY()), math.floor(player:getZ())
local cell = getCell()
local report = {}
local function say(...) report[#report + 1] = table.concat({ ... }, " ") end
local failures = 0
local function fail(...) failures = failures + 1 say("FAIL", ...) end

-- Ground truth: every container on a loaded square within `radius`, as the engine has it. The key is the
-- mod's documented one (x,y,z:type:nth among the same type on the square), worked out here from the squares.
local truth, buildings, order = {}, {}, {}
for x = px - radius, px + radius do
    for y = py - radius, py + radius do
        for z = 0, 3 do
            local sq = cell:getGridSquare(x, y, z)
            if sq then
                local objects = sq:getObjects()
                local nth = {}
                for i = 0, objects:size() - 1 do
                    local o = objects:get(i)
                    for c = 0, o:getContainerCount() - 1 do
                        local container = o:getContainerByIndex(c)
                        local ctype = container:getType()
                        local n = nth[ctype] or 0
                        nth[ctype] = n + 1
                        local building = sq:getBuilding()
                        local def = building and building:getDef()
                        local types = {}
                        local items = container:getItems()
                        for k = 0, items:size() - 1 do types[#types + 1] = items:get(k):getFullType() end
                        local box = def and (def:getX() .. "," .. def:getY() .. "," .. def:getX2() .. "," .. def:getY2()) or nil
                        local key = x .. "," .. y .. "," .. z .. ":" .. ctype .. ":" .. n
                        truth[key] = { x = x, y = y, z = z, type = ctype, explored = container:isExplored(), items = O.counts(types), building = box }
                        order[#order + 1] = key
                        if def and not buildings[box] then
                            local rooms, roomList = {}, def:getRooms()
                            for r = 0, roomList:size() - 1 do
                                local name = roomList:get(r):getName()
                                rooms[name] = (rooms[name] or 0) + 1
                            end
                            buildings[box] = { id = box, x = def:getX(), y = def:getY(), rooms = rooms, roomCount = roomList:size(), def = def, px = x, py = y }
                        end
                    end
                end
            end
        end
    end
end

-- 1. Containers.
local tally = { match = 0, differs = 0, ["not seen"] = 0, ["not generated"] = 0 }
local unseenTypes, seenTypes = {}, {}
for _, key in ipairs(order) do
    local t = truth[key]
    local record = Memory.find(key, t.x, t.y)
    local verdict, problems = O.judge(t, record, read)
    tally[verdict] = tally[verdict] + 1
    if verdict == "differs" then fail("container", key, table.concat(problems, "; ")) end
    -- A container the mod holds a record of, right or not, is one it saw: its types are not "only in containers not seen".
    for type_ in pairs(t.items) do
        if record then seenTypes[type_] = true elseif verdict == "not seen" then unseenTypes[type_] = (unseenTypes[type_] or 0) + 1 end
    end
end
say(string.format("containers: %d on loaded squares within %d of the player; %d seen and equal to the engine's, %d seen and different, %d not seen (no claim), %d not generated yet (not compared)",
    #order, radius, tally.match, tally.differs, tally["not seen"], tally["not generated"]))

-- A record the mod holds in that area that the engine has no container for (a container made up, or a gone one the
-- mod did not mark gone). Records are read from the memory's own cells, as the mod keeps them.
local phantom, held = 0, 0
for _, cellRecords in pairs(Memory.cells) do
    for key, record in pairs(cellRecords) do
        if math.abs(record.x - px) <= radius and math.abs(record.y - py) <= radius and not record.gone and not string.find(key, "^v") then
            held = held + 1
            if not truth[key] and cell:getGridSquare(record.x, record.y, record.z) then phantom = phantom + 1 fail("a container the engine has no square for:", key) end
        end
    end
end
say(string.format("records the mod holds in the area: %d, of which not in the engine: %d", held, phantom))

-- 2. What the mod does not know it does not claim: a type held only by containers that were not seen is not in
-- any answer of the memory (Memory.holding is what Search asks for "where I saw it").
local leaks, probed = 0, 0
for type_ in pairs(unseenTypes) do
    if not seenTypes[type_] then
        probed = probed + 1
        -- No container of the area has this type among what was seen, so no row for it may be one of the area's
        -- containers (a row from a container seen elsewhere in the world is not a leak).
        for _, row in ipairs(Memory.holding({ type_ }, px, py, 200)) do
            if truth[row.record.key] then leaks = leaks + 1 end
        end
    end
end
if leaks > 0 then fail("the memory answers for contents it was not shown:", leaks) end
say(string.format("blind: %d item types lie only in containers not seen; the memory's answers for them include none of those containers (leaks %d)", probed, leaks))

-- 3. Buildings. The engine's building of a loaded square (its def, which Watch and the index key on) against the
-- mod's list, asked both ways the mod asks: by the def (World.fromDef) and by a point on the map (World.at, which
-- the map's right-click uses and which the engine's meta grid answers for any floor of the point).
local bn, bd, atBad = 0, 0, 0
for _, id in ipairs(keysOf(buildings)) do
    local t = buildings[id]
    bn = bn + 1
    local verdict, problems = O.judgeBuilding(t, World.fromDef(t.def), read)
    if verdict ~= "match" then bd = bd + 1 fail("building by its def", id, table.concat(problems, "; ")) end
    local at = World.at(t.px + 0.5, t.py + 0.5)
    local atVerdict, atProblems = O.judgeBuilding(t, at, read)
    if atVerdict ~= "match" then atBad = atBad + 1 fail("building by a point on the map", id, "at", t.px .. "," .. t.py, table.concat(atProblems, "; ")) end
end
say(string.format("buildings: %d seen on loaded squares; by their defs %d agree with the mod's list (box id, rooms by name, room count) and %d do not; by a point of the map %d agree and %d do not",
    bn, bn - bd, bd, bn - atBad, atBad))

-- 4. The respawn rules: the engine's table of the world's options against what the mod reads.
local sandbox = {}
for _, name in ipairs({ "HoursForLootRespawn", "MaxItemsForLootRespawn", "SeenHoursPreventLootRespawn", "ConstructionPreventsLootRespawn" }) do sandbox[name] = SandboxVars[name] end
local verdict, problems = O.judgeRules(sandbox, Restock.rules())
if verdict ~= "match" then fail("respawn rules", table.concat(problems, "; ")) end
say(string.format("respawn rules: HoursForLootRespawn=%s MaxItemsForLootRespawn=%s SeenHoursPreventLootRespawn=%s ConstructionPreventsLootRespawn=%s; the mod reads the same: %s (its check of the build: %s)",
    tostring(sandbox.HoursForLootRespawn), tostring(sandbox.MaxItemsForLootRespawn), tostring(sandbox.SeenHoursPreventLootRespawn), tostring(sandbox.ConstructionPreventsLootRespawn), tostring(verdict == "match"),
    tostring(Restock.verdict and Restock.verdict.state)))

-- 5. The separation: nothing the oracle read is in the mod, nothing of the mod's changed.
local after, nodesAfter, cutAfter = O.fingerprint(modState())
if after ~= before then fail("the mod's state changed during the run:", before, "then", after) end
say(string.format("separation: fingerprint of the mod's modules, its mod data and the global names (%d tables, %d cut off) %s before and after the run in one call (%s)",
    nodesBefore, cutBefore + cutAfter, after == before and "the same" or "DIFFERENT", after))

say(failures == 0 and "ORACLE PASS" or ("ORACLE FAIL " .. failures))
return table.concat(report, "\n")
