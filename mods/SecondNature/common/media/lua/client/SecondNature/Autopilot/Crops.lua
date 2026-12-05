-- Tending crops (plan 4.9, 5.1 and 5.2): the crops inside the roaming circle are harvested when ripe, sprayed against what ails them
-- with a spray the survivor carries, watered from a watering can when they are dry, and empty furrows are sown from spare seeds,
-- each with the game's own action and only where the stock farming menu would offer it.
--
-- The game, in short (client/Farming: CFarmingSystem, CPlantGlobalObject, ISFarmingMenu; shared/Farming/TimedActions):
--   * The client lists every plant through CFarmingSystem.instance (getLuaObjectCount, getLuaObjectByIndex from 1, getLuaObjectAt
--     refreshes one from its object). A plant's state is "plow" (an empty furrow), "seeded", or one of the dead, rotten,
--     destroyed and harvested states; canHarvest() is alive and holding a crop; waterLvl runs 0 to 100 and waterNeeded is what the
--     crop wants (the farming info shows it in red below that).
--   * Harvest: ISHarvestPlantAction(character, plant, 100); the crop and any seeds go into the main inventory. It is the only
--     farming action that pays XP: health / 2 + 25 (health / 2 - 15 after bad care), 1 to 100, and only to the plant's owner, the
--     one who sowed it (the online id on a server, which is a session's).
--   * Water: ISWaterPlantAction(character, item, uses, square, 20 + 6 x uses); a use is 0.2 litres and 10 points of water, at
--     most 10 an action and no more than takes it to 100.
--   * Cure: ISCurePlantAction(character, item, uses, plant, 10 x uses x 10, cure), one use of milk spray for mildew, cigarette
--     spray for flies and slug repellent for slugs, up to 10 uses of aphid spray; each use takes 10 plus the Farming level off.
--   * Sow: ISSeedActionNew(character, seed, typeOfSeed, plant) on a furrow, one seed item; a seed that is food must not be rotten,
--     cooked or burnt, a cutting must be fresh (the menu's predicateGoodSeed). The seed kinds are farming_vegetableconf.props'
--     seedTypes (else seedName); with growing seasons on, a crop sown outside its sowMonth fares badly, so it is sown only then.
--   * On a server every one of these completes there (complete()), and the plant's new state reaches the client a moment after.
local Chores = require "SecondNature/Autopilot/Chores"
local Roam = require "SecondNature/Autopilot/Roam"
local Tending = require "SecondNature/Autopilot/Tending"
local Wants = require "SecondNature/Core/Items/Wants"
local Safe = require "SecondNature/Core/Lang/Safe"
local Num = require "SecondNature/Core/Lang/Num"
local Geom = require "SecondNature/Core/Lang/Geom"
local Sort = require "SecondNature/Core/Lang/Sort"

local Crops = {}
Crops.lookMs = 3000
-- The cures the stock menu offers: the plant's level, the spray, the cure the action is told, the most uses one action takes.
Crops.cures = {
    {level = "mildewLvl", spray = "Base.GardeningSprayMilk", cure = "Mildew", most = 1, name = "mildew"},
    {level = "fliesLvl", spray = "Base.GardeningSprayCigarettes", cure = "Flies", most = 1, name = "flies"},
    {level = "slugsLvl", spray = "Base.SlugRepellent", cure = "Slugs", most = 1, name = "slugs"},
    {level = "aphidLvl", spray = "Base.GardeningSprayAphids", cure = "Aphids", most = 10, name = "aphids"},
}

local function system() return CFarmingSystem and CFarmingSystem.instance or nil end

local sprayTypes = {}
for _, row in ipairs(Crops.cures) do sprayTypes[row.spray] = true end
Wants.define{id = "garden-spray", label = "a garden spray", match = function(_, item) return sprayTypes[Safe.call(item, "getFullType")] == true end}

-- The seed kinds the farming scripts know: full type to the crop it sows.
local seedKinds
function Crops.seeds()
    if seedKinds then return seedKinds end
    local out, any = {}, false
    local props = farming_vegetableconf and farming_vegetableconf.props or {}
    for typeOfSeed, prop in pairs(props) do
        for _, name in ipairs(prop.seedTypes or {prop.seedName}) do
            if not out[name] then out[name] = typeOfSeed; any = true end
        end
    end
    if any then seedKinds = out end
    return out
end

Wants.define{id = "seed", label = "seeds", stock = true, bulk = true, match = function(_, item) return Crops.seeds()[Safe.call(item, "getFullType")] ~= nil end}

-- Whether a crop may be sown now: always without growing seasons, else in one of its sowing months.
function Crops.inSeason(prop)
    local ok, seasons = pcall(function() return getSandboxOptions():getOptionByName("PlantGrowingSeasons"):getValue() == true end)
    if not ok or not seasons or type(prop) ~= "table" or type(prop.sowMonth) ~= "table" then return true end
    local month = Num.of(Safe.call(getGameTime(), "getMonth"), 0) + 1
    for _, sow in ipairs(prop.sowMonth) do if sow == month then return true end end
    return false
end

-- The menu's predicateGoodSeed.
local function goodSeed(item)
    if not instanceof(item, "Food") then return true end
    if Safe.call(item, "isRotten") == true or Safe.call(item, "isCooked") == true or Safe.call(item, "isBurnt") == true then return false end
    if Chores.tag(item, "IS_CUTTING") and Safe.call(item, "isFresh") ~= true then return false end
    return true
end

-- The seeds that may be sown: seed items only (a kind whose name ends in Seed or Seeds: potatoes, corn, tomatoes and the other crops
-- that are food are never planted), good, not a favourite or held, beyond the last five good ones of their kind, of a crop in season.
local function spareSeeds(player, cache)
    if cache.seeds then return cache.seeds end
    local kinds = Crops.seeds()
    local props = farming_vegetableconf and farming_vegetableconf.props or {}
    local good, out = {}, {}
    for _, entry in ipairs(Chores.carried(player).items) do
        local full = Safe.call(entry.item, "getFullType")
        if kinds[full] and tostring(full):match("Seeds?$") and goodSeed(entry.item) then
            good[full] = (good[full] or 0) + 1
            if not Chores.inUse(entry.item) then out[#out + 1] = {item = entry.item, holder = entry.holder, typeOfSeed = kinds[full], full = full} end
        end
    end
    local taken, spare = {}, {}
    for _, row in ipairs(out) do
        taken[row.full] = (taken[row.full] or 0) + 1
        if good[row.full] - taken[row.full] >= Chores.keep and Crops.inSeason(props[row.typeOfSeed]) then spare[#spare + 1] = row end
    end
    cache.seeds = spare
    return spare
end

-- A carried spray of this kind with a use left, beyond the last five of its kind (a favourite or one in the hands is the player's), as
-- a carried row.
local function sprayOf(player, kind, cache)
    cache.sprays = cache.sprays or {}
    if cache.sprays[kind] ~= nil then return cache.sprays[kind] or nil end
    local rows, plain = {}, {}
    for _, entry in ipairs(Chores.carried(player).items) do
        if Safe.call(entry.item, "getFullType") == kind and not Chores.inUse(entry.item) and Num.of(Safe.call(entry.item, "getCurrentUses"), 0) >= 1 then
            rows[#rows + 1] = entry
            plain[#plain + 1] = entry.item
        end
    end
    local spare = Chores.surplus(player, plain)[1]
    local found = false
    for _, entry in ipairs(rows) do if entry.item == spare then found = entry end end
    cache.sprays[kind] = found
    return found or nil
end

-- The plants the game lists inside the circle on the roaming floors, on ground the survivor may work (squares loaded only), and
-- how far the nearest one outside it is. Places are kept a few seconds by origin; what a plant needs is read fresh.
function Crops.scan(player, origin)
    return Roam.cached("crops", player, origin, Crops.lookMs, function()
        local sys, cell = system(), getCell and getCell()
        local result = {rows = {}, outside = nil}
        if not sys or not cell then return result end
        local floors = {}
        for _, z in ipairs(Roam.floors(origin)) do floors[z] = true end
        for index = 1, Num.of(Safe.call(sys, "getLuaObjectCount"), 0) do
            local ok, listed = pcall(function() return sys:getLuaObjectByIndex(index) end)
            local x = ok and listed and Num.of(listed.x)
            local y = ok and listed and Num.of(listed.y)
            local z = ok and listed and Num.of(listed.z)
            if x and y and z and floors[z] then
                local inside, tiles = Roam.reach(origin, x, y)
                local square = inside and cell:getGridSquare(x, y, z)
                if square and Tending.mine(player, square, x, y) then
                    result.rows[#result.rows + 1] = {x = x, y = y, z = z, square = square, key = "crop:" .. x .. ":" .. y .. ":" .. z}
                elseif not inside and (not result.outside or tiles < result.outside) then
                    result.outside = tiles
                end
            end
        end
        return result
    end)
end

-- The plant at a place, fresh from its object, or nil when it is gone or out of the loaded ground.
local function live(row)
    local sys = system()
    local plant = sys and Safe.call(sys, "getLuaObjectAt", row.x, row.y, row.z)
    if plant and Safe.call(plant, "getIsoObject") ~= nil then return plant end
    return nil
end
Crops.live = live

local function farming(player) return Perks and Perks.Farming and Num.of(Safe.call(player, "getPerkLevel", Perks.Farming), 0) or 0 end

local function room(player)
    local limit = Num.of(Safe.call(player, "getMaxWeight"), 0)
    return limit <= 0 or Num.of(Safe.call(player, "getInventoryWeight"), 0) < limit
end

-- What a plant needs that the survivor can give it now, in the order the work is done, or nil: kind is harvest, cure, water or
-- sow; a dry plant with no water carried is thirsty (a can may be filled for it).
local function needOf(player, plant, cache)
    local alive = Safe.call(plant, "isAlive") == true
    if Safe.call(plant, "canHarvest") == true then
        if room(player) then return {kind = "harvest"} end
        cache.heavy = true
    end
    if plant.state == "seeded" and alive then
        for _, cure in ipairs(Crops.cures) do
            local level = Num.of(plant[cure.level], 0)
            local spray = level > 0 and sprayOf(player, cure.spray, cache)
            if spray then
                local uses = math.min(cure.most, math.ceil(level / (10 + farming(player))), Num.of(Safe.call(spray.item, "getCurrentUses"), 0))
                return {kind = "cure", cure = cure, spray = spray, uses = math.max(1, uses)}
            end
        end
        local water, needed = Num.of(plant.waterLvl, 0), Num.of(plant.waterNeeded, 0)
        if water < needed and water < 100 then
            local wanted = math.min(10, math.ceil((100 - water) / 10))
            local can = Tending.pour(player, 0.2)
            if can then
                local uses = ISFarmingMenu and ISFarmingMenu.getWaterUsesInteger and ISFarmingMenu.getWaterUsesInteger(can.item)
                    or math.floor(can.liters * 1000 / 200)
                return {kind = "water", can = can, uses = math.max(1, math.min(wanted, Num.of(uses, 0)))}
            end
            return {kind = "thirsty"}
        end
    end
    if plant.state == "plow" then
        local seed = spareSeeds(player, cache)[1]
        if seed then return {kind = "sow", seed = seed} end
    end
    return nil
end

-- What there is to do inside the circle: the plants with work (nearest the survivor first) and the dry ones that wait for water.
function Crops.look(ctx)
    ctx.cache = ctx.cache or {}
    if ctx.cache.crops then return ctx.cache.crops end
    local player = ctx.player
    local origin = Roam.origin(player, ctx.state)
    local result = {due = {}, thirsty = {}, rows = 0, origin = origin}
    if not origin then ctx.cache.crops = result; return result end
    local found = Crops.scan(player, origin)
    result.outside = found.outside
    local px, py = Num.of(player:getX(), 0), Num.of(player:getY(), 0)
    for _, row in ipairs(found.rows) do
        if not Roam.failed(ctx.plan, row.key) then
            local plant = live(row)
            if plant and plant.state ~= nil then
                result.rows = result.rows + 1
                local need = needOf(player, plant, ctx.cache)
                if need then
                    need.row, need.plant, need.away = row, plant, Geom.dist2(px, py, row.x, row.y)
                    if need.kind == "thirsty" then result.thirsty[#result.thirsty + 1] = need
                    else result.due[#result.due + 1] = need end
                end
            end
        end
    end
    Sort.sort(result.due, function(a, b) return a.away < b.away end)
    result.heavy = ctx.cache.heavy
    ctx.cache.crops = result
    return result
end

function Crops.count(ctx)
    local found = Crops.look(ctx)
    local n = #found.due
    if #found.thirsty > 0 and found.origin and Tending.fill(ctx.player, found.origin, ctx.plan) then n = n + #found.thirsty end
    return n
end

function Crops.nothing(player, state)
    local found = Crops.look({player = player, state = state, plan = state and state.plan, cache = {}})
    if found.rows == 0 then
        if state and state.plan and state.plan.roamFailed then return "The crops left inside the roaming area could not be reached" end
        if found.outside then return "No crops inside the roaming area: the nearest " .. Roam.outside("crop", found.outside) end
        return "No crops or furrows inside the roaming area"
    end
    if #found.thirsty > 0 then
        local _, why = Tending.fill(player, found.origin, state and state.plan)
        return "Dry crops wait for water: " .. tostring(why)
    end
    if found.heavy then return "A ripe crop waits, but the survivor carries all it can" end
    return "Nothing to do for the crops inside the roaming area now: none is ripe, dry or sick with a spray for it, and no spare seeds "
        .. "in season for an empty furrow (the last " .. Chores.keep .. " are kept)"
end

function Crops.choose(ctx)
    local player = ctx.player
    local found = Crops.look(ctx)
    local need = found.due[1]
    if not need and #found.thirsty > 0 and found.origin then
        local fill, why = Tending.fill(player, found.origin, ctx.plan)
        if fill then return fill end
        return nil, "Dry crops wait for water: " .. tostring(why)
    end
    if not need then return nil, Crops.nothing(player, ctx.state) end
    local row = need.row
    local at = row.x .. ", " .. row.y
    local setup = {kind = need.kind, row = row, key = row.key, gather = {}}
    if need.kind == "harvest" then
        setup.label = "Harvest the crop at " .. at
    elseif need.kind == "cure" then
        setup.cure, setup.spray, setup.uses = need.cure, need.spray.item, need.uses
        setup.gather = Chores.gather(player, {need.spray}, "garden-spray")
        setup.label = "Spray the crop at " .. at .. " against " .. need.cure.name
    elseif need.kind == "water" then
        setup.can, setup.uses = need.can.item, need.uses
        setup.gather = Chores.gather(player, {need.can}, "watering-can")
        setup.label = "Water the crop at " .. at
    else
        setup.seed, setup.typeOfSeed = need.seed.item, need.seed.typeOfSeed
        setup.gather = Chores.gather(player, {need.seed}, "seed")
        setup.label = "Sow " .. Chores.name(need.seed.item) .. " at " .. at
    end
    return setup
end

-- The walk beside a plant: the stock menu's own (it keeps off the neighbouring furrows), else the plain one.
local function walkTo(player, square)
    if ISFarmingMenu and ISFarmingMenu.walkToPlant then return ISFarmingMenu.walkToPlant(player, square) end
    return luautils.walkAdj(player, square, true)
end

function Crops.step(ctx, setup)
    if setup.kind == "fill" then return Tending.fillStep(ctx, setup, "crops") end
    local player, plan, row = ctx.player, ctx.plan, setup.row
    local first = live(row) or {}
    local before = {water = Num.of(first.waterLvl, 0), level = setup.cure and Num.of(first[setup.cure.level], 0) or 0}
    -- On a client the server writes the plant's new state a moment after an action ends: there an action that ran is taken at its word.
    local queued
    local function ran() return isClient() and queued ~= nil and queued.secondNatureFinished == true end
    local function did()
        if ran() then return true end
        local plant = live(row)
        if setup.kind == "harvest" then return plant == nil or plant.hasVegetable ~= true end
        if not plant then return false end
        if setup.kind == "water" then return Num.of(plant.waterLvl, 0) > before.water end
        if setup.kind == "cure" then return Num.of(plant[setup.cure.level], 0) < before.level end
        -- Sown when the seed is spent (a furrow another player sowed first is not this survivor's work).
        return plant.state ~= "plow" and not player:getInventory():contains(setup.seed)
    end
    return {phase = "crops", message = setup.label .. ".", unitMs = 20000,
        queue = function()
            local plant = live(row)
            if not plant or not walkTo(player, row.square) then return end
            if setup.kind == "harvest" then queued = ISHarvestPlantAction:new(player, plant, 100)
            elseif setup.kind == "water" then queued = ISWaterPlantAction:new(player, setup.can, setup.uses, row.square, 20 + 6 * setup.uses)
            elseif setup.kind == "cure" then queued = ISCurePlantAction:new(player, setup.spray, setup.uses, plant, 10 * (setup.uses * 10), setup.cure.cure)
            else queued = ISSeedActionNew:new(player, setup.seed, setup.typeOfSeed, plant) end
            -- Asked again as it starts: no other player has come within 12 tiles, and a furrow is still empty (another may have sown it).
            local valid = queued.isValid
            queued.isValid = function(self)
                local now = live(row)
                if not now or not Tending.mine(player, row.square, row.x, row.y) then return false end
                if setup.kind == "sow" and now.state ~= "plow" then return false end
                return valid(self)
            end
            ISTimedActionQueue.add(queued)
        end,
        progress = function() return Roam.motion(player) + (did() and 1e11 or 0) end,
        units = function() return did() and 1 or 0 end,
        -- A plant it could not tend is left for the rest of the plan (Roam.miss), and the others are still worked.
        done = function(cut) if not did() then setup.left = Roam.miss(plan, row.key, cut) end end,
        settled = function()
            if not did() and not setup.left then return false, "the crop was not tended" end
            return true
        end}
end

return Crops
