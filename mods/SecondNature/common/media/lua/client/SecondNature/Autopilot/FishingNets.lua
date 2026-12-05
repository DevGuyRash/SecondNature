-- Fishing nets (plan 4.9 and 5.1): the fishing nets placed in the water by the roaming area are checked and baited again, from a
-- shore square inside the circle, with the game's own actions; nets carried beyond the last five are placed in the water there.
--
-- The game, in short (server/Fishing/BuildingObjects/FishingNet.lua, the net timed actions, ISWorldObjectContextMenuLogic):
--   * A placed net is an IsoObject named "FishingNet" on a water square; the square's mod data holds when it was last checked
--     (fishingNetTS, the game calendar's milliseconds) and its bait (fishingNetBait).
--   * It can be checked once a whole hour has passed: ISCheckFishingNetAction(character, net, hours), valid while the hours
--     are within 2 of the hours passed. Each check pays 1 Fishing XP, and 1 more when anything was caught; a net left more
--     than 15 hours breaks one time in five when it is checked (a broken net comes back instead of the catch).
--   * A net with no bait takes chum (Base.Chum, ISAddBaitToFishNetAction, from the main inventory).
--   * The stock menu walks to a shore square (a square that is not water, beside water) up to 5 tiles from the net, at ground
--     level only, and places a net from up to 5 tiles (ISPlaceFishingNetAction).
--   * On a client the catch and the XP are the server's: the actions' complete runs there.
local Chores = require "SecondNature/Autopilot/Chores"
local Roam = require "SecondNature/Autopilot/Roam"
local Wants = require "SecondNature/Autopilot/Wants"
local VehicleWork = require "SecondNature/Autopilot/VehicleWork"
local Safe = require "SecondNature/Core/Lang/Safe"
local Num = require "SecondNature/Core/Lang/Num"

local FishingNets = {}
FishingNets.net, FishingNets.chum = "Base.FishingNet", "Base.Chum"
FishingNets.sprite = "constructedobjects_01_15"
-- The stock menu's walk looks for shore up to this many tiles from the net; a look at the water is kept this long (ms).
FishingNets.shore, FishingNets.lookMs = 5, 3000

Wants.define{id = "chum", label = "chum", stock = true, bulk = true, match = function(_, item) return Safe.call(item, "getFullType") == FishingNets.chum end}
Wants.define{id = "fishing-net", label = "a fishing net", stock = true, bulk = true, match = function(_, item) return Safe.call(item, "getFullType") == FishingNets.net end}

local function list(value)
    local out = {}
    for index = 0, value and Num.of(Safe.call(value, "size"), 0) - 1 or -1 do out[#out + 1] = value:get(index) end
    return out
end

local function waterFloor(square)
    local floor = square and Safe.call(square, "getFloor")
    return floor ~= nil and IsoFlagType ~= nil and Safe.call(floor, "hasProperty", IsoFlagType.water) == true
end

-- A square to stand on and reach the water from, as the stock menu has it: not solid, a floor that is not water, water beside it.
local function shore(square)
    if not square or Safe.call(square, "isSolid") == true or Safe.call(square, "isSolidTrans") == true then return false end
    local floor = Safe.call(square, "getFloor")
    if not floor or waterFloor(square) then return false end
    for index = 0, 7 do
        local beside = IsoDirections and Safe.call(square, "getAdjacentSquare", IsoDirections.fromIndex(index))
        if waterFloor(beside) then return true end
    end
    return false
end

local function netOn(square)
    for _, object in ipairs(list(Safe.call(square, "getObjects"))) do
        if Safe.call(object, "getName") == "FishingNet" then return object end
    end
end

local function nowMs()
    local ok, value = pcall(function() return getGameTime():getCalender():getTimeInMillis() end)
    return ok and Num.of(value, 0) or 0
end

-- Whole hours since the net was last checked (the stock menu's own sum).
function FishingNets.hours(net)
    local data = Safe.call(Safe.call(net, "getSquare"), "getModData")
    local stamp = data and tonumber(tostring(data.fishingNetTS))
    if not stamp then return 0 end
    return math.floor((nowMs() - stamp) / 60000 / 60)
end

local function baited(net)
    local data = Safe.call(Safe.call(net, "getSquare"), "getModData")
    return data ~= nil and data.fishingNetBait ~= nil
end

-- The shore squares inside the circle within reach of a water square at (x, y): {square, x, y}, nearest the water first.
local function shoreFor(cell, origin, x, y, z, range)
    local found = {}
    for dx = -range, range do
        for dy = -range, range do
            local square = (dx ~= 0 or dy ~= 0) and cell:getGridSquare(x + dx, y + dy, z)
            if square and Roam.inside(origin, x + dx, y + dy) and shore(square) then
                found[#found + 1] = {square = square, x = x + dx, y = y + dy, away = math.max(math.abs(dx), math.abs(dy))}
            end
        end
    end
    table.sort(found, function(a, b) return a.away < b.away end)
    return found
end

-- Whether open water at (x, y) borders the land: only such water can have a shore square beside it.
local function edge(cell, x, y)
    for dx = -1, 1 do
        for dy = -1, 1 do
            local other = (dx ~= 0 or dy ~= 0) and cell:getGridSquare(x + dx, y + dy, 0)
            if other and not waterFloor(other) then return true end
        end
    end
    return false
end

-- What lies by the roaming area at ground level: the nets with a shore inside the circle ({net, square, shores, key}) and the
-- water squares a new net could go on (beside a shore square inside the circle, no net, fishing allowed there). Kept a few
-- seconds by origin (Roam.cached); water away from the land is passed over at once.
function FishingNets.scan(player, origin)
    return Roam.cached("nets", player, origin, FishingNets.lookMs, function()
        local cell = getCell and getCell()
        local result = {nets = {}, water = {}}
        if not cell then return result end
        local ground = {x = origin.x, y = origin.y, z = 0}
        Roam.squares(ground, function(square, x, y, z)
            if z ~= 0 or not waterFloor(square) then return end
            local net = netOn(square)
            if not net and not edge(cell, x, y) then return end
            local shores = shoreFor(cell, origin, x, y, 0, net and FishingNets.shore or 1)
            if #shores == 0 then return end
            local key = "net:" .. x .. ":" .. y
            if net then
                if not VehicleWork.near(player, x + 0.5, y + 0.5) then
                    result.nets[#result.nets + 1] = {net = net, square = square, x = x, y = y, shores = shores, key = key}
                end
            else
                local noFish = false
                if Fishing and Fishing.isNoFishZone then
                    local ok, value = pcall(Fishing.isNoFishZone, x, y)
                    noFish = ok and value == true
                end
                if not noFish then result.water[#result.water + 1] = {square = square, x = x, y = y, shores = shores, key = key} end
            end
        end, Roam.distance() + FishingNets.shore)
        table.sort(result.water, function(a, b) return (a.x - origin.x) ^ 2 + (a.y - origin.y) ^ 2 < (b.x - origin.x) ^ 2 + (b.y - origin.y) ^ 2 end)
        return result
    end)
end

-- The nets and water this plan has not had to leave (one it could not reach is left for the rest of the plan).
local function open(plan, rows)
    if not (plan and plan.roamFailed) then return rows end
    local out = {}
    for _, row in ipairs(rows) do if not Roam.failed(plan, row.key) then out[#out + 1] = row end end
    return out
end

-- What is carried for the nets: chum and nets that are not favourites (or held), and the nets beyond the last five.
local function carried(player)
    local chum, nets = {}, {}
    for _, entry in ipairs(Chores.carried(player).items) do
        local kind = Safe.call(entry.item, "getFullType")
        if not Chores.inUse(entry.item) then
            if kind == FishingNets.chum then chum[#chum + 1] = entry
            elseif kind == FishingNets.net then nets[#nets + 1] = entry end
        end
    end
    local spare, plain = {}, {}
    for _, entry in ipairs(nets) do plain[#plain + 1] = entry.item end
    local surplus = {}
    for _, item in ipairs(Chores.surplus(player, plain)) do surplus[item] = true end
    for _, entry in ipairs(nets) do if surplus[entry.item] then spare[#spare + 1] = entry end end
    return chum, spare
end

-- The work at a net: checked when a whole hour has passed, baited when it has none and chum is carried.
local function work(row, chum)
    local hours = FishingNets.hours(row.net)
    local bait = not baited(row.net) and #chum > 0
    return hours >= 1, bait, hours
end

function FishingNets.count(ctx)
    local origin = Roam.origin(ctx.player, ctx.state)
    if not origin then return 0 end
    local found = FishingNets.scan(ctx.player, origin)
    local chum, spare = carried(ctx.player)
    local n = 0
    for _, row in ipairs(open(ctx.plan, found.nets)) do
        local check, bait = work(row, chum)
        if check or bait then n = n + 1 end
    end
    return n + math.min(#spare, #open(ctx.plan, found.water))
end

function FishingNets.nothing(player, state)
    local origin = Roam.origin(player, state)
    local found = origin and FishingNets.scan(player, origin)
    if found and #found.nets == 0 and #found.water == 0 then
        -- How far the nearest water outside the circle is: looked for on loaded ground only when asked (kept 10 s).
        local tiles = Roam.cached("nets-outside", player, origin, 10000, function()
            return Roam.nearestOutside({x = origin.x, y = origin.y, z = 0}, function(square, _, _, z) return z == 0 and waterFloor(square) end) or false
        end)
        if tiles then return "No water inside the roaming area: the nearest " .. Roam.outside("water", tiles) end
        return "No water inside the roaming area"
    end
    if found and state and state.plan and state.plan.roamFailed then return "The nets left by the roaming area could not be reached" end
    if found and #found.nets == 0 then return "No fishing net in the water inside the roaming area, and none to spare (the last 5 are kept)" end
    return "Every net inside the roaming area was checked within the hour and is baited, or there is no chum"
end

function FishingNets.choose(ctx)
    local player = ctx.player
    local origin = Roam.origin(player, ctx.state)
    if not origin then return nil, "No roaming origin" end
    local found = FishingNets.scan(player, origin)
    local chum, spare = carried(player)
    local px, py = Num.of(player:getX(), 0), Num.of(player:getY(), 0)
    local best, bestAway
    for _, row in ipairs(open(ctx.plan, found.nets)) do
        local check, bait, hours = work(row, chum)
        if check or bait then
            local away = (row.x - px) ^ 2 + (row.y - py) ^ 2
            if not bestAway or away < bestAway then
                best, bestAway = {kind = "net", net = row.net, square = row.square, shores = row.shores, hours = check and hours or nil,
                    chum = bait and chum[1] or nil, x = row.x, y = row.y, key = row.key}, away
            end
        end
    end
    if best then
        local gather = best.chum and Chores.gather(player, {best.chum}, "chum") or {}
        best.chum = best.chum and best.chum.item
        best.gather = gather
        best.label = (best.hours and "Check the fishing net at " or "Bait the fishing net at ") .. best.x .. ", " .. best.y
            .. (best.hours and best.chum and " and bait it" or "")
        return best
    end
    local water = open(ctx.plan, found.water)[1]
    if #spare > 0 and water then
        return {kind = "place", item = spare[1].item, square = water.square, shores = water.shores, x = water.x, y = water.y, key = water.key,
            gather = Chores.gather(player, {spare[1]}, "fishing-net"),
            label = "Place a fishing net in the water at " .. water.x .. ", " .. water.y}
    end
    return nil, FishingNets.nothing(player, ctx.state)
end

-- The walk to the nearest shore square inside the circle within reach of the net or the water (none when already on one).
local function walk(player, shores)
    local here = player:getSquare()
    for _, spot in ipairs(shores) do if spot.square == here then return true end end
    local locations = {}
    for _, spot in ipairs(shores) do
        locations[#locations + 1] = spot.x + 0.5
        locations[#locations + 1] = spot.y + 0.5
        locations[#locations + 1] = 0
    end
    local action = ISPathFindAction:pathToNearest(player, locations)
    if not action then return false end
    ISTimedActionQueue.add(action)
    return true
end

function FishingNets.step(ctx, setup)
    local player = ctx.player
    -- On a client the server writes the net's new state a moment after an action ends: there an action that ran is taken at its word.
    local queued = {}
    local function ran(name) return isClient() and queued[name] ~= nil and queued[name].secondNatureFinished == true end
    local function add(name, action) queued[name] = action; ISTimedActionQueue.add(action) end
    if setup.kind == "place" then
        local function placed() return netOn(setup.square) ~= nil or ran("place") end
        return {phase = "nets", message = setup.label .. ".", unitMs = 20000,
            queue = function()
                if not walk(player, setup.shores) then return end
                add("place", ISPlaceFishingNetAction:new(player, setup.item, setup.square, FishingNets.sprite))
            end,
            progress = function() return Roam.motion(player) + (placed() and 1e11 or 0) end,
            units = function() return placed() and 1 or 0 end,
            done = function(cut)
                Roam.forget("nets")
                if not placed() then setup.left = Roam.miss(ctx.plan, setup.key, cut) end
            end,
            settled = function()
                if not placed() and not setup.left then return false, "the net was not placed" end
                return true
            end}
    end
    local net = setup.net
    local function data() return Safe.call(setup.square, "getModData") or {} end
    local stamp = data().fishingNetTS
    local function checked() return setup.hours ~= nil and (data().fishingNetTS ~= stamp or netOn(setup.square) == nil or ran("check")) end
    local function fed() return setup.chum ~= nil and (data().fishingNetBait ~= nil or ran("bait")) end
    return {phase = "nets", message = setup.label .. ".", unitMs = 20000,
        queue = function()
            if not walk(player, setup.shores) then return end
            if setup.hours then add("check", ISCheckFishingNetAction:new(player, net, setup.hours)) end
            if setup.chum then
                -- Not into the water where the check broke the net: the chum stays carried.
                local bait = ISAddBaitToFishNetAction:new(player, net, setup.chum)
                local valid = bait.isValid
                bait.isValid = function(self) return netOn(setup.square) ~= nil and valid(self) end
                add("bait", bait)
            end
        end,
        progress = function() return Roam.motion(player) + (checked() and 1e11 or 0) + (fed() and 2e11 or 0) end,
        units = function() return (checked() or fed()) and 1 or 0 end,
        done = function(cut)
            Roam.forget("nets")
            if not (checked() or fed()) then setup.left = Roam.miss(ctx.plan, setup.key, cut) end
        end,
        settled = function()
            if not (checked() or fed()) and not setup.left then return false, "the net was not checked" end
            return true
        end}
end

return FishingNets
