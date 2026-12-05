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
local Chores = require "SecondNature/Autopilot/Chores"
local Roam = require "SecondNature/Autopilot/Roam"
local Wants = require "SecondNature/Core/Items/Wants"
local State = require "SecondNature/Core/Data/State"
local Keys = require "SecondNature/Autopilot/Keys"
local Safe = require "SecondNature/Core/Lang/Safe"
local Num = require "SecondNature/Core/Lang/Num"
local Geom = require "SecondNature/Core/Lang/Geom"
local Sort = require "SecondNature/Core/Lang/Sort"

local Trapping = {}
-- Game hours between visits to traps out of the ground the game keeps loaded around the origin.
Trapping.waitHours = 6

Wants.define{id = "trap-bait", label = "bait", match = function(_, item) return instanceof(item, "Food") end}

local function system() return CTrapSystem and CTrapSystem.instance or nil end

local function hours()
    local ok, value = pcall(function() return getGameTime():getWorldAgeHours() end)
    return ok and Num.of(value, 0) or 0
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

-- The traps the survivor has seen with an owner, by place: true for its own, false for someone else's (State, so a trap out of
-- the loaded ground, whose owner the game does not send at login, is still known as the survivor's after a load).
Trapping.key = Keys.Traps

local function remember(player, key, own)
    local data = player:getModData()
    local known = data[Trapping.key] or {}
    if known[key] == own then return end
    known[key] = own
    State.set(player, "Traps", known)
end

-- The survivor's traps the game knows of: {object, x, y, z, loaded (its square is there), catch, baited, trapType, key}. A
-- trap out of the loaded ground with no owner known yet counts too unless it was seen to be someone else's: the round walks
-- to it, and leaves it once its owner shows.
function Trapping.traps(player)
    local sys, out = system(), {}
    if not sys then return out end
    local name = Safe.call(player, "getUsername")
    local known = player:getModData()[Trapping.key] or {}
    for index = 1, Num.of(Safe.call(sys, "getLuaObjectCount"), 0) do
        local ok, listed = pcall(function() return sys:getLuaObjectByIndex(index) end)
        local x, y, z = ok and listed and Num.of(listed.x, 0), ok and listed and Num.of(listed.y, 0), ok and listed and Num.of(listed.z, 0)
        if x then
            -- Asked again by place: the game refreshes it from the trap object when its square is loaded.
            local trap = Safe.call(sys, "getLuaObjectAt", x, y, z) or listed
            local key = x .. ":" .. y .. ":" .. z
            local loaded = Safe.call(trap, "getIsoObject") ~= nil
            local owner = type(trap.player) == "string" and trap.player ~= "" and trap.player or nil
            if owner and loaded then remember(player, key, owner == name) end
            if owner == name or (not owner and not loaded and known[key] ~= false) then
                local animal = type(trap.animal) == "table" and trap.animal.type or nil
                out[#out + 1] = {object = trap, x = x, y = y, z = z, loaded = loaded, catch = animal ~= nil,
                    baited = trap.bait ~= nil and trap.bait ~= "", trapType = trap.trapType, key = key}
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
            if instanceof(item, "Food") and not Chores.inUse(item) and Safe.call(item, "isRotten") ~= true and Safe.call(item, "isCooked") ~= true
                    and Safe.call(item, "haveExtraItems") ~= true then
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
        local chance = wanted[Safe.call(entry.item, "getFullType")]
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
    -- Whether a trap's ground stays loaded while the survivor waits at the origin: as last seen from the origin itself (how much
    -- ground the game keeps loaded depends on the screen), else whether it is loaded now.
    local here = Roam.at(player:getSquare(), origin)
    local plan = ctx.plan
    if plan then plan.trapLoaded = plan.trapLoaded or {} end
    for _, trap in ipairs(Trapping.traps(player)) do
        local inside, tiles = Roam.reach(origin, trap.x, trap.y)
        if inside and not Roam.failed(plan, trap.key) then
            result.inside[#result.inside + 1] = trap
            local stays = trap.loaded
            if plan and here then plan.trapLoaded[trap.key] = trap.loaded
            elseif plan and plan.trapLoaded[trap.key] ~= nil then stays = plan.trapLoaded[trap.key] end
            trap.far = not stays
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
        elseif not inside and (not result.outside or tiles < result.outside) then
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
        if state and state.plan and state.plan.roamFailed then return "The traps left inside the roaming area could not be reached" end
        if found.outside then return "No trap of yours inside the roaming area: the nearest " .. Roam.outside("trap", found.outside) end
        return "No trap of yours inside the roaming area"
    end
    return "Every trap inside the roaming area stays in the ground the game keeps loaded while the survivor waits at its origin, "
        .. "and the game rolls no catch there: they catch while the survivor is away from here"
end

local function holdingCatch(player)
    local hands = Safe.call(player, "getPrimaryHandItem")
    return hands ~= nil and Safe.call(hands, "getFullType") == "Base.Animal"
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
    local px, py = Num.of(player:getX(), 0), Num.of(player:getY(), 0)
    Sort.sort(found.due, function(a, b) return Geom.dist2(px, py, a.x, a.y) < Geom.dist2(px, py, b.x, b.y) end)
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
        local live = Safe.call(system(), "getLuaObjectAt", trap.x, trap.y, trap.z) or object
        return type(live.animal) == "table" and live.animal.type ~= nil, live.bait ~= nil and live.bait ~= ""
    end
    local queued = {}
    local function ran(name) return isClient() and queued[name] ~= nil and queued[name].secondNatureFinished == true end
    local function add(name, action) queued[name] = action; ISTimedActionQueue.add(action) end
    local function emptied() local catch = state(); return setup.catch and (not catch or ran("check")) end
    local function baited() local _, bait = state(); return setup.bait ~= nil and (bait or ran("bait")) end
    if setup.kind == "walk" then
        local function near() return Safe.call(object, "getIsoObject") ~= nil end
        return {phase = "traps", message = setup.label .. ".", unitMs = 20000,
            queue = function()
                local x, y, z = trap.x, trap.y, trap.z
                local action = ISPathFindAction:pathToNearest(player, {x + 1.5, y + 0.5, z, x - 0.5, y + 0.5, z, x + 0.5, y + 1.5, z, x + 0.5, y - 0.5, z})
                if action then ISTimedActionQueue.add(action) end
            end,
            progress = function() return Roam.motion(player) end,
            units = function() return 0 end,
            done = function(cut) if not near() then setup.left = Roam.miss(plan, trap.key, cut) end end,
            settled = function()
                if not near() and not setup.left then return false, "the trap's ground did not come into reach" end
                return true
            end}
    end
    return {phase = "traps", message = setup.label .. ".", unitMs = 15000,
        queue = function()
            local square = Safe.call(object, "getSquare")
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
        done = function(cut)
            if trap.far and plan then
                plan.trapVisits = plan.trapVisits or {}
                plan.trapVisits[trap.key] = hours()
            end
            if (setup.catch or setup.bait) and not (emptied() or baited()) then setup.left = Roam.miss(plan, trap.key, cut) end
        end,
        settled = function()
            if (setup.catch or setup.bait) and not (emptied() or baited()) and not setup.left then return false, "the trap was not emptied or baited" end
            return true
        end}
end

return Trapping
