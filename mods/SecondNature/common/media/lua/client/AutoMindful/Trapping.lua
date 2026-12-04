-- Trap rounds (plan 4.9 and 5.2): the survivor's own traps inside the roaming circle are visited, catches taken out and empty
-- traps baited again from spare bait, with the game's own actions; between rounds it waits at the origin.
--
-- The game, in short (server/Traps: STrapSystem, STrapGlobalObject, TrapDefinition, ISTrapMenu, trappingCommands; the trap
-- timed actions):
--   * Every game hour each trap rolls for a catch, but only while its square is not loaded (STrapGlobalObject:checkForAnimal
--     returns at once when the square is there): nothing is caught near a survivor. A survivor keeps the chunks around it loaded,
--     13 chunks of 8 tiles across (IsoChunkMap.chunkGridWidth), so a trap within about 48 tiles of where it waits never catches.
--   * A catch is taken out with ISCheckTrapAction; on a client the stock menu first sends the server "checkTrap" (which drops
--     anything heavy from the hands there), in single player it drops it itself. A rabbit may come out alive, in both hands.
--     The XP is paid only to the player whose trap it is: a live animal 10 to 19, else a third of its size, at least 3.
--   * Bait is a food the trap's animals take (TrapAnimals[..].baits for traps[trapType]), put in with ISAddBaitAction from
--     the main inventory: it takes 0.05 of the food's hunger and uses the item up when less than 0.01 is left.
local Chores = require "AutoMindful/Chores"
local Roam = require "AutoMindful/Roam"
local Wants = require "AutoMindful/Wants"

local Trapping = {}
-- Tiles each way from where the survivor waits within which ground stays loaded; hours between visits to traps beyond them.
Trapping.loadedTiles, Trapping.waitHours = 48, 6

local number, try = Chores.number, Chores.try

Wants.define{id = "trap-bait", label = "bait", match = function(_, item) return instanceof(item, "Food") end}

local function system() return CTrapSystem and CTrapSystem.instance or nil end

local function hours()
    local ok, value = pcall(function() return getGameTime():getWorldAgeHours() end)
    return ok and number(value) or 0
end

-- The baits that catch something in a trap of this type: full type -> the best chance among its animals (trap + bait).
local baitSets = {}
function Trapping.baits(trapType)
    if baitSets[trapType] then return baitSets[trapType] end
    local out = {}
    for _, animal in ipairs(TrapAnimals or {}) do
        local trap = animal.traps and animal.traps[trapType]
        if trap then
            for bait, chance in pairs(animal.baits or {}) do
                if not out[bait] or trap + chance > out[bait] then out[bait] = trap + chance end
            end
        end
    end
    baitSets[trapType] = out
    return out
end

-- Whether a trap stays loaded while the survivor waits at the origin.
function Trapping.loaded(origin, x, y)
    return math.abs(x - origin.x) <= Trapping.loadedTiles and math.abs(y - origin.y) <= Trapping.loadedTiles
end

-- The survivor's own traps the game knows of: {object, x, y, z, loaded (its square is there), catch, baited, trapType, key}.
function Trapping.traps(player)
    local sys, out = system(), {}
    if not sys then return out end
    local name = try(player, "getUsername")
    for index = 1, number(try(sys, "getLuaObjectCount")) do
        local ok, listed = pcall(function() return sys:getLuaObjectByIndex(index) end)
        local x, y, z = ok and listed and number(listed.x), ok and listed and number(listed.y), ok and listed and number(listed.z)
        if x then
            -- Asked again by place: the game refreshes it from the trap object when its square is loaded.
            local trap = try(sys, "getLuaObjectAt", x, y, z) or listed
            if trap.player == name then
                local animal = type(trap.animal) == "table" and trap.animal.type or nil
                out[#out + 1] = {object = trap, x = x, y = y, z = z, loaded = try(trap, "getIsoObject") ~= nil, catch = animal ~= nil,
                    baited = trap.bait ~= nil and trap.bait ~= "", trapType = trap.trapType, key = x .. ":" .. y .. ":" .. z}
            end
        end
    end
    return out
end

-- Spare bait for a trap of this type: the carried food its animals take, not a favourite, rotten, cooked or one of the last
-- five of its kind, the best chance first. {item, holder} or nil.
local function baitFor(player, trapType, cache)
    cache.foods = cache.foods or (function()
        local rows, plain = {}, {}
        for _, entry in ipairs(Chores.carried(player).items) do
            local item = entry.item
            if instanceof(item, "Food") and not Chores.inUse(item) and try(item, "isRotten") ~= true and try(item, "isCooked") ~= true
                    and try(item, "haveExtraItems") ~= true then
                rows[#rows + 1] = entry
                plain[#plain + 1] = item
            end
        end
        local spare = {}
        for _, item in ipairs(Chores.surplus(player, plain)) do spare[item] = true end
        local out = {}
        for _, entry in ipairs(rows) do if spare[entry.item] then out[#out + 1] = entry end end
        return out
    end)()
    local wanted, best, bestChance = Trapping.baits(trapType), nil, nil
    for _, entry in ipairs(cache.foods) do
        local chance = wanted[try(entry.item, "getFullType")]
        if chance and (not bestChance or chance > bestChance) then best, bestChance = entry, chance end
    end
    return best
end

-- What there is to do: the traps inside the circle, each with its work, and those out of the loaded area around the origin.
function Trapping.look(ctx)
    ctx.cache = ctx.cache or {}
    if ctx.cache.traps then return ctx.cache.traps end
    local player = ctx.player
    local origin = Roam.origin(player, ctx.state)
    local result = {inside = {}, due = {}, far = 0, outside = nil, origin = origin}
    if not origin then ctx.cache.traps = result; return result end
    local visits = ctx.plan and ctx.plan.trapVisits or {}
    local now = hours()
    for _, trap in ipairs(Trapping.traps(player)) do
        local inside, tiles = Roam.reach(origin, trap.x, trap.y)
        if inside then
            result.inside[#result.inside + 1] = trap
            trap.far = not Trapping.loaded(origin, trap.x, trap.y)
            if trap.far then result.far = result.far + 1 end
            local needsBait = not trap.baited and baitFor(player, trap.trapType, ctx.cache) or nil
            if trap.loaded and (trap.catch or needsBait) then
                trap.bait = needsBait
                result.due[#result.due + 1] = trap
            elseif trap.far and trap.loaded then
                -- Out of the origin's loaded ground but in reach now, with nothing to do: that counts as a visit.
                if ctx.plan then
                    ctx.plan.trapVisits = ctx.plan.trapVisits or {}
                    ctx.plan.trapVisits[trap.key] = now
                end
            elseif trap.far and (not visits[trap.key] or now - visits[trap.key] >= Trapping.waitHours) then
                result.due[#result.due + 1] = trap
            end
        elseif not result.outside or tiles < result.outside then
            result.outside = tiles
        end
    end
    ctx.cache.traps = result
    return result
end

function Trapping.count(ctx)
    local found = Trapping.look(ctx)
    local n = found.far
    for _, trap in ipairs(found.due) do if not trap.far then n = n + 1 end end
    return n
end

function Trapping.nothing(player, state)
    local found = Trapping.look({player = player, state = state, cache = {}})
    if #found.inside == 0 then
        if found.outside then return "No trap of yours inside the roaming area: the nearest " .. Roam.outside("trap", found.outside) end
        return "No trap of yours inside the roaming area"
    end
    return "Every trap inside the roaming area stays loaded while the survivor waits at its origin (within about "
        .. Trapping.loadedTiles .. " tiles), and the game rolls no catch in loaded ground: they catch while the survivor is away from here"
end

local function holdingCatch(player)
    local hands = try(player, "getPrimaryHandItem")
    return hands ~= nil and try(hands, "getFullType") == "Base.Animal"
end

-- Ready while something is due; between rounds it waits at the origin, and a live catch goes home before anything else.
function Trapping.ready(ctx)
    local player = ctx.player
    if holdingCatch(player) and Roam.away(player, ctx.plan) then return false, "Bringing a live catch home to the roaming origin" end
    local found = Trapping.look(ctx)
    if #found.due > 0 or found.far == 0 then return true end
    local visits, now, soonest = ctx.plan and ctx.plan.trapVisits or {}, hours(), nil
    for _, trap in ipairs(found.inside) do
        if trap.far and visits[trap.key] then
            local left = Trapping.waitHours - (now - visits[trap.key])
            if not soonest or left < soonest then soonest = left end
        end
    end
    return false, "Waiting at the roaming origin for catches: " .. found.far .. (found.far == 1 and " trap is" or " traps are")
        .. " out of the loaded ground around it; the next round in about " .. math.max(1, math.ceil(soonest or 1)) .. " game hours"
end

function Trapping.choose(ctx)
    local player = ctx.player
    local found = Trapping.look(ctx)
    local px, py = number(player:getX()), number(player:getY())
    table.sort(found.due, function(a, b) return (a.x - px) ^ 2 + (a.y - py) ^ 2 < (b.x - px) ^ 2 + (b.y - py) ^ 2 end)
    local trap = found.due[1]
    if not trap then return nil, Trapping.nothing(player) end
    local at = trap.x .. ", " .. trap.y
    if not trap.loaded then
        return {kind = "walk", trap = trap, label = "Walk to the trap at " .. at}
    end
    local label = trap.catch and ("Take the catch out of the trap at " .. at .. (trap.bait and " and bait it" or ""))
        or ("Bait the trap at " .. at)
    return {kind = "visit", trap = trap, catch = trap.catch, bait = trap.bait and trap.bait.item or nil,
        gather = trap.bait and Chores.gather(player, {trap.bait}, "trap-bait") or {}, label = label}
end

function Trapping.step(ctx, setup)
    local player, plan = ctx.player, ctx.plan
    local trap = setup.trap
    local object = trap.object
    local function state()
        local live = try(system(), "getLuaObjectAt", trap.x, trap.y, trap.z) or object
        return type(live.animal) == "table" and live.animal.type ~= nil, live.bait ~= nil and live.bait ~= ""
    end
    local queued = {}
    local function ran(name) return isClient() and queued[name] ~= nil and queued[name].autoMindfulFinished == true end
    local function add(name, action) queued[name] = action; ISTimedActionQueue.add(action) end
    local function emptied() local catch = state(); return setup.catch and (not catch or ran("check")) end
    local function baited() local _, bait = state(); return setup.bait ~= nil and (bait or ran("bait")) end
    if setup.kind == "walk" then
        local function near() return try(object, "getIsoObject") ~= nil end
        return {phase = "traps", message = setup.label .. ".", unitMs = 20000,
            queue = function()
                local x, y, z = trap.x, trap.y, trap.z
                local action = ISPathFindAction:pathToNearest(player, {x + 1.5, y + 0.5, z, x - 0.5, y + 0.5, z, x + 0.5, y + 1.5, z, x + 0.5, y - 0.5, z})
                if action then ISTimedActionQueue.add(action) end
            end,
            progress = function() return Roam.motion(player) end,
            units = function() return 0 end,
            settled = function()
                if not near() then return false, "the trap's ground did not come into reach" end
                return true
            end}
    end
    return {phase = "traps", message = setup.label .. ".", unitMs = 15000,
        queue = function()
            local square = try(object, "getSquare")
            if not square or not luautils.walkAdj(player, square, true) then return end
            if setup.catch then
                -- As the stock menu does: anything heavy leaves the hands first (on a client, the server does it).
                if isClient() then
                    system():sendCommand(player, "checkTrap", {x = trap.x, y = trap.y, z = trap.z})
                elseif forceDropHeavyItems then
                    forceDropHeavyItems(player)
                end
                add("check", ISCheckTrapAction:new(player, object))
            end
            if setup.bait then add("bait", ISAddBaitAction:new(player, setup.bait, object)) end
        end,
        progress = function() return Roam.motion(player) + (emptied() and 1e11 or 0) + (baited() and 2e11 or 0) end,
        units = function() return (emptied() or baited()) and 1 or 0 end,
        done = function()
            if trap.far and plan then
                plan.trapVisits = plan.trapVisits or {}
                plan.trapVisits[trap.key] = hours()
            end
        end,
        settled = function()
            if (setup.catch or setup.bait) and not (emptied() or baited()) then return false, "the trap was not emptied or baited" end
            return true
        end}
end

return Trapping
