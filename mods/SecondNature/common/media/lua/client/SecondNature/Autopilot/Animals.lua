-- Animal care (plan 4.9 and 5.2): the tame animals in the player's designated animal zones inside the roaming circle are watered
-- from a watering can, fed by hand from spare feed, milked, sheared and petted when the game allows it, eggs are taken from the
-- hutches' nest boxes, and the eggs and wool lying in the zones are picked up, each with the game's own action. Nothing is killed
-- or butchered.
--
-- The game, in short (client/ISUI/Animal/ISAnimalContextMenu.lua, shared/TimedActions/Animals, IsoAnimal, IsoHutch,
-- DesignationZoneAnimal):
--   * A designated zone (DesignationZoneAnimal.getAllZones; getX, getY, getW, getH, getZ) lists its animals and hutches with those
--     of the zones joined to it (getAnimalsConnected, getHutchsConnected). An animal has no owner; a wild one (isWild) is not
--     the player's. Animals inside a hutch are not in the world (isExistInTheWorld).
--   * Water by hand: the menu offers it at thirst 0.1 or more; ISGiveWaterToAnimal(character, animal, item) pours 0.05 litres a
--     tick until it has drunk its fill or the can is empty, 2 Animal Care XP a tick.
--   * Feed by hand: at hunger 0.1 or more, with an item whose animal feed type the animal eats (getEatTypePossibleFromHand);
--     ISFeedAnimalFromHand(character, animal, food), 4 to 9 XP.
--   * Milk: milk above 0.1 and canBeMilked, into a container the inventory has room in for the breed's milk
--     (getAvailableFluidContainer); ISMilkAnimal(character, animal, container, right, all), 2 to 4 XP a pull. Above stress 40 at
--     Animal Care 7 or lower the action always makes the animal flee and spill the milk (ISMilkAnimal.lua sets the chance to 120),
--     so it is not milked then. Shearing (ISShearAnimal(character, animal, shears), wool above 1 and canBeSheared, shears not
--     broken) has the same stress check, so it waits as well; the wool falls on the ground.
--   * Pet: canBePet and petTimerDone; ISPetAnimal(character, animal), 5 to 9 XP, then a cooldown.
--   * Eggs: a hutch's nest boxes (getMaxNestBox is the last index) hold eggs (getEggsNb); ISHutchGrabEgg(character, nestbox,
--     hutch) from the hutch's entry square, 1 XP an egg, not while a hen sits in that box. Hens without a hutch lay on the ground.
--   * On a server these actions complete there and the animal's new state reaches the client after; none checks a safehouse.
local Chores = require "SecondNature/Autopilot/Chores"
local Roam = require "SecondNature/Autopilot/Roam"
local Tending = require "SecondNature/Autopilot/Tending"
local Wants = require "SecondNature/Core/Items/Wants"
local Grid = require "SecondNature/Autopilot/Grid"
local Safe = require "SecondNature/Core/Lang/Safe"
local Num = require "SecondNature/Core/Lang/Num"
local Tables = require "SecondNature/Core/Lang/Tables"
local Geom = require "SecondNature/Core/Lang/Geom"
local Sort = require "SecondNature/Core/Lang/Sort"

local Animals = {}
Animals.lookMs = 3000
-- The needs at which the menu offers water and food, the stress above which milking and shearing fail, and the level that lifts it.
Animals.thirst, Animals.hunger, Animals.stress, Animals.calm = 0.1, 0.1, 40, 8
-- What the animals leave lying in their zones that is picked up (the breeds' eggType and woolType).
Animals.goods = {["Base.Egg"] = true, ["Base.TurkeyEgg"] = true, ["Base.WoolRaw"] = true}

Wants.define{id = "animal-feed", label = "animal feed", match = function(_, item) local kind = Safe.call(item, "getAnimalFeedType"); return kind ~= nil and kind ~= "" end}
Wants.define{id = "shears", label = "shears", match = function(_, item) return Chores.tag(item, "SHEAR") end}

local function stat(animal, name)
    local stats = Safe.call(animal, "getStats")
    if stats and CharacterStat and CharacterStat[name] then return Num.of(Safe.call(stats, "get", CharacterStat[name]), 0) end
    return Num.of(Safe.call(animal, name == "HUNGER" and "getHunger" or "getThirst"), 0)
end

local function husbandry(player) return Perks and Perks.Husbandry and Num.of(Safe.call(player, "getPerkLevel", Perks.Husbandry), 0) or 0 end

local function room(player)
    local limit = Num.of(Safe.call(player, "getMaxWeight"), 0)
    return limit <= 0 or Num.of(Safe.call(player, "getInventoryWeight"), 0) < limit
end

-- Whether the zone's ground comes inside the circle on a roaming floor.
local function zoneNear(zone, origin, floors)
    local z = Num.of(Safe.call(zone, "getZ"), 0)
    if not floors[z] then return false end
    local x0, y0 = Num.of(Safe.call(zone, "getX"), 0), Num.of(Safe.call(zone, "getY"), 0)
    local x1, y1 = x0 + Num.of(Safe.call(zone, "getW"), 0) - 1, y0 + Num.of(Safe.call(zone, "getH"), 0) - 1
    local nx, ny = math.max(x0, math.min(origin.x, x1)), math.max(y0, math.min(origin.y, y1))
    return Roam.inside(origin, nx, ny)
end

local function at(object)
    local square = Safe.call(object, "getSquare")
    if not square then return nil end
    return square, Num.of(Safe.call(square, "getX"), 0), Num.of(Safe.call(square, "getY"), 0), Num.of(Safe.call(square, "getZ"), 0)
end

-- What the zones inside the circle hold, on ground the survivor may work: the tame animals in the world, the hutches, and the
-- squares where eggs or wool lie; and how far the nearest zone outside the circle is. Kept a few seconds by origin.
function Animals.scan(player, origin)
    return Roam.cached("animals", player, origin, Animals.lookMs, function()
        local result = {animals = {}, hutches = {}, goods = {}, zones = 0, outside = nil}
        local cell = getCell and getCell()
        local ok, zones = pcall(function() return DesignationZoneAnimal.getAllZones() end)
        if not ok or not zones or not cell then return result end
        local floors, seen = {}, {}
        for _, z in ipairs(Roam.floors(origin)) do floors[z] = true end
        for _, zone in ipairs(Tables.list(zones)) do
            if zoneNear(zone, origin, floors) then
                result.zones = result.zones + 1
                for _, animal in ipairs(Tables.list(Safe.call(zone, "getAnimalsConnected"))) do
                    local square, x, y, z = at(animal)
                    local key = "animal:" .. tostring(Safe.call(animal, "getAnimalID") or tostring(animal))
                    if square and not seen[key] and Safe.call(animal, "isWild") ~= true and Safe.call(animal, "isExistInTheWorld") ~= false
                            and floors[z] and Roam.inside(origin, x, y) and Tending.mine(player, square, x, y) then
                        seen[key] = true
                        result.animals[#result.animals + 1] = {animal = animal, x = x, y = y, z = z, key = key}
                    end
                end
                for _, hutch in ipairs(Tables.list(Safe.call(zone, "getHutchsConnected"))) do
                    local square, x, y, z = at(hutch)
                    local key = square and ("hutch:" .. x .. ":" .. y .. ":" .. z)
                    if square and not seen[key] and Safe.call(hutch, "isSlave") ~= true and floors[z] and Roam.inside(origin, x, y)
                            and Tending.mine(player, square, x, y) then
                        seen[key] = true
                        result.hutches[#result.hutches + 1] = {hutch = hutch, square = square, entry = Safe.call(hutch, "getEntrySq") or square,
                            x = x, y = y, z = z, key = key}
                    end
                end
                local x0, y0, z = Num.of(Safe.call(zone, "getX"), 0), Num.of(Safe.call(zone, "getY"), 0), Num.of(Safe.call(zone, "getZ"), 0)
                for x = x0, x0 + Num.of(Safe.call(zone, "getW"), 0) - 1 do
                    for y = y0, y0 + Num.of(Safe.call(zone, "getH"), 0) - 1 do
                        local key = "goods:" .. x .. ":" .. y .. ":" .. z
                        local square = not seen[key] and Roam.inside(origin, x, y) and cell:getGridSquare(x, y, z)
                        if square then
                            seen[key] = true
                            for _, world in ipairs(Tables.list(Safe.call(square, "getWorldObjects"))) do
                                if Animals.goods[Safe.call(Safe.call(world, "getItem"), "getFullType")] and Tending.mine(player, square, x, y) then
                                    result.goods[#result.goods + 1] = {square = square, x = x, y = y, z = z, key = key}
                                    break
                                end
                            end
                        end
                    end
                end
            elseif floors[Num.of(Safe.call(zone, "getZ"), 0)] then
                local x0, y0 = Num.of(Safe.call(zone, "getX"), 0), Num.of(Safe.call(zone, "getY"), 0)
                local nx = math.max(x0, math.min(origin.x, x0 + Num.of(Safe.call(zone, "getW"), 0) - 1))
                local ny = math.max(y0, math.min(origin.y, y0 + Num.of(Safe.call(zone, "getH"), 0) - 1))
                local _, tiles = Roam.reach(origin, nx, ny)
                if not result.outside or tiles < result.outside then result.outside = tiles end
            end
        end
        return result
    end)
end

-- The feed that may be given: carried items with an animal feed type, not rotten, a favourite or held, beyond the last five.
local function spareFeed(player, cache)
    if cache.feed then return cache.feed end
    local rows, plain = {}, {}
    for _, entry in ipairs(Chores.carried(player).items) do
        local kind = Safe.call(entry.item, "getAnimalFeedType")
        if kind and kind ~= "" and not Chores.inUse(entry.item) and Safe.call(entry.item, "isRotten") ~= true then
            rows[#rows + 1] = entry
            plain[#plain + 1] = entry.item
        end
    end
    local spare = {}
    for _, item in ipairs(Chores.surplus(player, plain)) do spare[item] = true end
    local out = {}
    for _, entry in ipairs(rows) do if spare[entry.item] then out[#out + 1] = entry end end
    cache.feed = out
    return out
end

-- Spare feed this animal eats from the hand, as a carried row.
local function feedFor(animal, feed)
    local eats = {}
    for _, kind in ipairs(Tables.list(Safe.call(animal, "getEatTypePossibleFromHand"))) do eats[tostring(kind)] = true end
    for _, entry in ipairs(feed) do
        if eats[tostring(Safe.call(entry.item, "getAnimalFeedType"))] then return entry end
    end
    return nil
end

-- Shears that work: not broken, and electric ones charged; not a favourite or held.
local function shearsOf(player, cache)
    if cache.shears ~= nil then return cache.shears or nil end
    cache.shears = false
    for _, entry in ipairs(Chores.carried(player).items) do
        local item = entry.item
        if Chores.tag(item, "SHEAR") and not Chores.inUse(item) and Safe.call(item, "isBroken") ~= true
                and (Safe.call(item, "IsDrainable") ~= true or Num.of(Safe.call(item, "getCurrentUsesFloat"), 0) > 0) then
            cache.shears = entry
            break
        end
    end
    return cache.shears or nil
end

-- A container for the breed's milk the main inventory has room in (the game's own choice), not the watering can, or nil. None while a
-- favourite of the same kind is in the main inventory: when the first fills, the game's action goes on into another of its kind.
local function milkContainer(player, animal)
    local breed = Safe.call(animal, "getBreed")
    local milk = breed and Safe.call(breed, "getMilkType")
    local inventory = player:getInventory()
    local found = milk and Safe.call(inventory, "getAvailableFluidContainer", milk)
    for _, item in ipairs(Tables.list(found)) do
        local kind = Safe.call(item, "getFullType")
        if kind ~= Tending.can and not Chores.inUse(item) then
            for _, other in ipairs(Tables.list(Safe.call(inventory, "getItemsFromFullType", kind))) do
                if Chores.inUse(other) then return nil end
            end
            return item
        end
    end
    return nil
end

-- Something in the hands the game drops to pet an animal (a generator, a corpse): the pet waits.
local function heavyInHands(player)
    if not isForceDropHeavyItem then return false end
    for _, item in ipairs({Safe.call(player, "getPrimaryHandItem") or false, Safe.call(player, "getSecondaryHandItem") or false}) do
        if item and isForceDropHeavyItem(item) then return true end
    end
    return false
end

-- What an animal needs that the survivor can give it now, or nil: water, feed, milk, shear or pet; thirsty when only water is
-- wanted and no can holds any (a can may be filled for it).
local function needOf(player, animal, cache)
    local thirsty = stat(animal, "THIRST") >= Animals.thirst
    if thirsty then
        local can = Tending.pour(player, 0.05)
        if can then return {kind = "water", can = can} end
    end
    if stat(animal, "HUNGER") >= Animals.hunger then
        local food = feedFor(animal, spareFeed(player, cache))
        if food then return {kind = "feed", food = food} end
    end
    local calm = Num.of(Safe.call(animal, "getStress"), 0) <= Animals.stress or husbandry(player) >= Animals.calm
    local data = Safe.call(animal, "getData")
    -- On a server the milking runs there, where the stress is not asked again between pulls: only from Animal Care 8, which the game's
    -- check never stops.
    local milkCalm = calm and (not isClient() or husbandry(player) >= Animals.calm)
    if milkCalm and Safe.call(animal, "canBeMilked") == true and Num.of(Safe.call(data, "getMilkQuantity"), 0) > 0.1 and Safe.call(player, "hasFullInventory") ~= true then
        local bucket = milkContainer(player, animal)
        if bucket then return {kind = "milk", bucket = bucket} end
    end
    if calm and Safe.call(animal, "canBeSheared") == true and Num.of(Safe.call(data, "getWoolQuantity"), 0) > 1 then
        local shears = shearsOf(player, cache)
        if shears then return {kind = "shear", shears = shears} end
    end
    if Safe.call(animal, "canBePet") == true and Safe.call(animal, "petTimerDone") == true and not heavyInHands(player) then return {kind = "pet"} end
    if thirsty then return {kind = "thirsty"} end
    return nil
end

-- The nest boxes of a hutch with eggs and no hen sitting in them: rows of box and eggs.
local function nests(hutch)
    local out = {}
    for index = 0, Num.of(Safe.call(hutch, "getMaxNestBox"), 0) do
        local box = Safe.call(hutch, "getNestBox", index)
        local eggs = box and Num.of(Safe.call(box, "getEggsNb"), 0) or 0
        if eggs > 0 and Safe.call(hutch, "getAnimalInNestBox", index) == nil then out[#out + 1] = {box = box, eggs = eggs} end
    end
    return out
end

-- The eggs and wool lying on a square, as rows of item and world object.
local function goodsOn(square)
    local out = {}
    for _, world in ipairs(Tables.list(Safe.call(square, "getWorldObjects"))) do
        local item = Safe.call(world, "getItem")
        if Animals.goods[Safe.call(item, "getFullType")] then out[#out + 1] = {item = item, world = world} end
    end
    return out
end

-- What there is to do inside the circle: the work, nearest the survivor first, and the animals that wait for water.
function Animals.look(ctx)
    ctx.cache = ctx.cache or {}
    if ctx.cache.animals then return ctx.cache.animals end
    local player = ctx.player
    local origin = Roam.origin(player, ctx.state)
    local result = {due = {}, thirsty = {}, origin = origin, zones = 0}
    if not origin then ctx.cache.animals = result; return result end
    local found = Animals.scan(player, origin)
    result.zones, result.outside, result.animals = found.zones, found.outside, #found.animals
    local px, py = Num.of(player:getX(), 0), Num.of(player:getY(), 0)
    local function add(need, row)
        need.row, need.away = row, Geom.dist2(px, py, row.x, row.y)
        if need.kind == "thirsty" then result.thirsty[#result.thirsty + 1] = need else result.due[#result.due + 1] = need end
    end
    for _, row in ipairs(found.animals) do
        if not Roam.failed(ctx.plan, row.key) then
            local need = needOf(player, row.animal, ctx.cache)
            if need then add(need, row) end
        end
    end
    local carry = room(player)
    for _, row in ipairs(found.hutches) do
        local boxes = carry and not Roam.failed(ctx.plan, row.key) and nests(row.hutch) or {}
        if #boxes > 0 then add({kind = "eggs", boxes = boxes}, row) end
    end
    for _, row in ipairs(found.goods) do
        local items = carry and not Roam.failed(ctx.plan, row.key) and goodsOn(row.square) or {}
        if #items > 0 then add({kind = "goods", items = items}, row) end
    end
    Sort.sort(result.due, function(a, b) return a.away < b.away end)
    ctx.cache.animals = result
    return result
end

function Animals.count(ctx)
    local found = Animals.look(ctx)
    local n = #found.due
    if #found.thirsty > 0 and found.origin and Tending.fill(ctx.player, found.origin, ctx.plan) then n = n + #found.thirsty end
    return n
end

function Animals.nothing(player, state)
    local found = Animals.look({player = player, state = state, plan = state and state.plan, cache = {}})
    if found.zones == 0 then
        if found.outside then return "No animal zone inside the roaming area: the nearest " .. Roam.outside("animal zone", found.outside) end
        return "No designated animal zone inside the roaming area"
    end
    if state and state.plan and state.plan.roamFailed then return "The animals left inside the roaming area could not be reached" end
    if #found.thirsty > 0 then
        local _, why = Tending.fill(player, found.origin, state and state.plan)
        return "Thirsty animals wait for water: " .. tostring(why)
    end
    return "The animals inside the roaming area need nothing the survivor can give now: none is thirsty, hungry with spare feed for it "
        .. "(the last " .. Chores.keep .. " are kept), calm with milk or wool to take, or due a pet, and no eggs or wool lie about"
end

local function named(animal) return tostring(Safe.call(animal, "getAnimalType") or "animal") end

function Animals.choose(ctx)
    local player = ctx.player
    local found = Animals.look(ctx)
    local need = found.due[1]
    if not need and #found.thirsty > 0 and found.origin then
        local fill, why = Tending.fill(player, found.origin, ctx.plan)
        if fill then return fill end
        return nil, "Thirsty animals wait for water: " .. tostring(why)
    end
    if not need then return nil, Animals.nothing(player, ctx.state) end
    local row = need.row
    local where = " at " .. row.x .. ", " .. row.y
    local setup = {kind = need.kind, row = row, key = row.key, gather = {}}
    if need.kind == "water" then
        setup.can, setup.gather = need.can.item, Chores.gather(player, {need.can}, "watering-can")
        setup.label = "Water the " .. named(row.animal) .. where
    elseif need.kind == "feed" then
        setup.food, setup.gather = need.food.item, Chores.gather(player, {need.food}, "animal-feed")
        setup.label = "Feed the " .. named(row.animal) .. where .. " " .. Chores.name(need.food.item)
    elseif need.kind == "milk" then
        setup.bucket = need.bucket
        setup.label = "Milk the " .. named(row.animal) .. where
    elseif need.kind == "shear" then
        setup.shears, setup.gather = need.shears.item, Chores.gather(player, {need.shears}, "shears")
        setup.label = "Shear the " .. named(row.animal) .. where
    elseif need.kind == "pet" then
        setup.label = "Pet the " .. named(row.animal) .. where
    elseif need.kind == "eggs" then
        local eggs = 0
        for _, nest in ipairs(need.boxes) do eggs = eggs + nest.eggs end
        setup.boxes = need.boxes
        setup.label = "Collect " .. eggs .. (eggs == 1 and " egg" or " eggs") .. " from the hutch" .. where
    else
        setup.label = "Pick up the eggs and wool lying" .. where
    end
    return setup
end

-- What a step measures to know it worked, read now.
local function measure(setup)
    local row = setup.row
    local animal = row.animal
    if setup.kind == "water" then return stat(animal, "THIRST") end
    if setup.kind == "feed" then return stat(animal, "HUNGER") end
    if setup.kind == "milk" then return Num.of(Safe.call(Safe.call(animal, "getData"), "getMilkQuantity"), 0) end
    if setup.kind == "shear" then return Num.of(Safe.call(Safe.call(animal, "getData"), "getWoolQuantity"), 0) end
    if setup.kind == "pet" then return Safe.call(animal, "petTimerDone") == true and 1 or 0 end
    if setup.kind == "eggs" then
        local eggs = 0
        for _, nest in ipairs(setup.boxes) do eggs = eggs + Num.of(Safe.call(nest.box, "getEggsNb"), 0) end
        return eggs
    end
    return #goodsOn(row.square)
end

function Animals.step(ctx, setup)
    if setup.kind == "fill" then return Tending.fillStep(ctx, setup, "animals") end
    local player, plan, row = ctx.player, ctx.plan, setup.row
    local inventory = player:getInventory()
    local before = measure(setup)
    -- On a client the server writes the animal's new state a moment after an action ends: there an action that ran is taken at its word.
    local queued = {}
    local function ran()
        if not isClient() then return false end
        for _, action in ipairs(queued) do if action.secondNatureFinished == true then return true end end
        return false
    end
    local function did()
        if ran() then return true end
        if setup.kind == "feed" and not inventory:contains(setup.food) then return true end
        return measure(setup) < before - 0.001
    end
    local function add(action) queued[#queued + 1] = action; ISTimedActionQueue.add(action) end
    local blocked
    return {phase = "animals", message = setup.label .. ".", unitMs = 20000,
        queue = function()
            if setup.kind == "eggs" then
                if not luautils.walkAdj(player, row.entry, true) then return end
                for _, nest in ipairs(setup.boxes) do add(ISHutchGrabEgg:new(player, nest.box, row.hutch)) end
                return
            end
            if setup.kind == "goods" then
                if not luautils.walkAdj(player, row.square, true) then return end
                for _, good in ipairs(goodsOn(row.square)) do add(Grid.grabAction(player, good.item, good.world)) end
                return
            end
            local animal = row.animal
            local square = Safe.call(animal, "getSquare")
            if not square then return end
            -- As the stock menu does: the animal stays put while the survivor walks to it (let go in done, whatever happened).
            Safe.call(Safe.call(animal, "getBehavior"), "setBlockMovement", true)
            blocked = true
            if not luautils.walkAdj(player, square, true) then return end
            if setup.kind == "water" then add(ISGiveWaterToAnimal:new(player, animal, setup.can))
            elseif setup.kind == "feed" then add(ISFeedAnimalFromHand:new(player, animal, setup.food))
            elseif setup.kind == "milk" then
                -- Each pull asks the stress again: a pull can raise it past 40, and the next would make the cow run off and spill it all.
                local action = ISMilkAnimal:new(player, animal, setup.bucket, true, false)
                local milk = action.milk
                action.milk = function(self)
                    if Num.of(Safe.call(self.animal, "getStress"), 0) > Animals.stress and husbandry(player) < Animals.calm then
                        self:forceStop()
                        return
                    end
                    return milk(self)
                end
                add(action)
            elseif setup.kind == "shear" then add(ISShearAnimal:new(player, animal, setup.shears))
            else add(ISPetAnimal:new(player, animal)) end
        end,
        progress = function() return Roam.motion(player) + (did() and 1e11 or 0) end,
        units = function() return did() and 1 or 0 end,
        -- An animal, hutch or square it could not see to is left for the rest of the plan (Roam.miss); the others are still worked.
        done = function(cut)
            Roam.forget("animals")
            if blocked then Safe.call(Safe.call(row.animal, "getBehavior"), "setBlockMovement", false) end
            if not did() then setup.left = Roam.miss(plan, row.key, cut) end
        end,
        settled = function()
            if not did() and not setup.left then return false, "the animal was not seen to" end
            return true
        end}
end

return Animals
