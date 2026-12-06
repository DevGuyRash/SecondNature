-- The kitchen: when the only food Autopilot knows needs cooking, it cooks it
-- on a powered stove, takes it out once cooked, and turns the stove off. It
-- never leaves a burner it lit unattended: the stove and the dish are written
-- down in the survivor's modData until both are dealt with.
local Safe = require "SecondNature/Core/Lang/Safe"
local Name = require "SecondNature/Core/Items/Name"
local Clock = require "SecondNature/Core/Runtime/Clock"
local Hooks = require "SecondNature/Core/Runtime/Hooks"
local Capacity = require "SecondNature/Core/Items/Capacity"
local Find = require "SecondNature/Core/Items/Find"
local Transfer = require "SecondNature/Core/Items/Transfer"
local log = require("SecondNature/Core/Runtime/Log").module("autopilot")
local Options = require "SecondNature/Autopilot/Options"
local Describe = require("SecondNature/Core/Runtime/Log").describe
local Grid = require "SecondNature/Autopilot/Grid"
local State = require "SecondNature/Core/Data/State"
local Keys = require "SecondNature/Autopilot/Keys"
local Needs = require "SecondNature/Autopilot/SurvivalNeeds"
local Fluids = require "SecondNature/Autopilot/Fluids"
local Diet = require "SecondNature/Autopilot/Diet"
local Progress = require "SecondNature/Autopilot/Progress"
local Dish = require "SecondNature/Autopilot/Dish"
local Craft = require "SecondNature/Autopilot/Craft"
local Boil = require "SecondNature/Autopilot/Boil"
local Fetch = require "SecondNature/Autopilot/Fetch"
local Geom = require "SecondNature/Core/Lang/Geom"
local Sort = require "SecondNature/Core/Lang/Sort"
local Fire = require "SecondNature/Autopilot/Fire"
local Alerts = require "SecondNature/Autopilot/Alerts"

local Kitchen = {policy = {radius = 10, lookMs = 30000, retryMs = 600000, attempts = 3, burnShare = 0.8, againMs = 120000,
    batch = 4, soonHours = 72, practiceMs = 60000, tired = 0.5, graceMs = 5000, thawMs = 600000, thawCount = 2, couldMs = 10000,
    unwatchedMs = 15000, warnMs = 60000}}
local watched, warned = {}, {}
local P

-- What the kitchen will not try again for a while. Its own: the controller's
-- rejected list also keeps food from being eaten, which a failed cook must not do.
local function skip(state)
    state.kitchenSkip = state.kitchenSkip or {}
    return state.kitchenSkip
end

function Kitchen.bind(parts)
    P = parts
    local shared = {write = function(player, entry) Kitchen.write(player, entry) end, ledger = Kitchen.ledger, heatKind = Kitchen.heatKind, accepts = Kitchen.accepts,
        fueled = function(object) return Kitchen.isFueled(object) end,
        place = function(...) return Kitchen.place(...) end,
        -- For water on the heat (Boil): the same drivers and the same ledger.
        scan = function(...) return Kitchen.scan(...) end, stoveAt = function(entry) return Kitchen.stoveAt(entry) end,
        toggle = function(...) return Kitchen.toggle(...) end, isOn = function(object) return Kitchen.isOn(object) end,
        canHeat = function(object) return Kitchen.canHeat(object) end, heatName = function(object) return Kitchen.heatName(object) end,
        isTap = function(object) return Dish.isTap(object) end, shared = function(object) return Kitchen.sharedHeat(object) end}
    Dish.bind(shared, parts)
    Craft.bind(shared, parts)
    Boil.bind(shared, parts)
end

-- ------------------------------------------------------------------ the food

-- Raw now, safe to eat once cooked. Never rotten, burnt, frozen or poisoned:
-- cooking does not make those safe.
-- frozenOk: would be worth cooking once thawed.
function Kitchen.cookable(item, frozenOk)
    if not item or not instanceof(item, "Food") or not item:isCookable() or item:isCooked() or item:isBurnt() then return false end
    if (item:isFrozen() and not frozenOk) or not Fluids.harmless(item) or Grid.favorite(item) then return false end
    -- Stricter than eating: any eating effect at all, even the stock wild-food one, is left raw.
    local effect = item:getOnEat()
    if effect and effect ~= "" then return false end
    -- Bread that turns into toast becomes a new item, which could not be followed in the stove.
    local replaced = item.getReplaceOnCooked and item:getReplaceOnCooked()
    if replaced and (type(replaced) == "string" and replaced ~= "" or type(replaced) ~= "string" and replaced.size and replaced:size() > 0) then
        return false
    end
    return item:getHungerChange() < 0
end

local function relief(item) return -item:getHungerChange() end

-- Frozen food worth thawing: raw food to cook, or cooked leftovers to eat.
local function thawable(item)
    if not instanceof(item, "Food") or not item:isFrozen() then return false end
    if Kitchen.cookable(item, true) then return true end
    return item:isCooked() and not item:isBurnt() and not item:isRotten() and item:getHungerChange() <= -0.05
        and Fluids.harmless(item) and not Grid.favorite(item)
end


-- ----------------------------------------------------------------- the stove

-- What can cook. Each kind says whether it is on, whether it can heat (power,
-- propane), what it takes, and which of the game's actions switch it. Coffee
-- machines and fryers are IsoStoves too, and are left alone.
local fireName = function(object) return instanceof(object, "IsoBarbecue") and "grill" or "fireplace" end
local heats = {
    {kind = "stove", name = "stove",
        match = function(object) return instanceof(object, "IsoStove") and object:getContainer() ~= nil
            and object:getContainer():getType() == "stove" end,
        on = function(object) return object:Activated() end,
        ready = function(object) return object:getContainer():isPowered() end,
        action = function(player, object) return ISToggleStoveAction:new(player, object) end},
    {kind = "microwave", name = "microwave",
        match = function(object) return instanceof(object, "IsoStove") and object:getContainer() ~= nil
            and object:getContainer():getType() == "microwave" end,
        on = function(object) return object:Activated() end,
        -- Its start command switches every appliance on the square: only when it stands alone,
        -- and never with anything metal already inside.
        ready = function(object)
            if not object:getContainer():isPowered() then return false end
            local objects, count = object:getSquare():getObjects(), 0
            for index = 0, objects:size() - 1 do if instanceof(objects:get(index), "IsoStove") then count = count + 1 end end
            if count ~= 1 then return false end
            local items = object:getContainer():getItems()
            for index = 0, items:size() - 1 do if Kitchen.metal(items:get(index)) then return false end end
            return true
        end,
        -- Metal in a microwave starts a fire: never. Food the game says tastes bad from one
        -- goes there only when nothing else can cook it.
        accepts = function(item) return not Kitchen.metal(item) end,
        prefers = function(item)
            local ok, bad = pcall(function() return item.isBadInMicrowave and item:isBadInMicrowave() end)
            return not (ok and bad)
        end,
        timed = true,
        action = function(player, object) return ISToggleStoveAction:new(player, object) end,
        -- Runs on a timer, then switches itself off: as long as the food needs, and a little more.
        start = function(player, object, dish, minutes)
            return Kitchen.step(player, function() return not object:Activated() and object:getContainer():contains(dish) end,
                function()
                    sendClientCommand(player, "stove", "setOvenParamsAndToggle", {x = object:getX(), y = object:getY(),
                        z = object:getZ(), timer = (minutes + 10) * 60, maxTemperature = 100})
                end)
        end},
    {kind = "grill", name = "grill",
        match = function(object) return instanceof(object, "IsoBarbecue") and object:isPropaneBBQ() and object:getContainer() ~= nil end,
        -- Out of propane it cannot heat and cannot be switched: off, in effect.
        on = function(object) return object:isLit() and object:hasFuel() end,
        ready = function(object) return object:hasFuel() end,
        action = function(player, object) return ISBBQToggle:new(player, object) end},
    -- Wood fires: fuel and a light, from what is nearby. One someone else lit is
    -- borrowed and left burning.
    {kind = "fire", name = fireName, shared = true, fueled = true,
        match = function(object) return Fire.kind(object) == "fire" end,
        on = function(object) return Fire.lit(object) end,
        ready = function() return true end,
        action = function(player, object) return Fire.stop(player, object) end,
        start = function(player, object, dish, minutes, entry, lit) return Fire.start(player, object, entry and entry.fire or {}, dish, lit) end},
    {kind = "campfire", name = "campfire", shared = true, fueled = true,
        match = function(object) return Fire.kind(object) == "campfire" end,
        on = function(object) return Fire.lit(object) end,
        ready = function() return true end,
        action = function(player, object) return Fire.stop(player, object) end,
        start = function(player, object, dish, minutes, entry, lit) return Fire.start(player, object, entry and entry.fire or {}, dish, lit) end},
}

-- A one-tick action that runs a check and a function in the queue, after what
-- came before it: the game's own actions have no "then do this" of their own.
-- What the game itself counts as metal in a microwave: a metal value, or the tag.
function Kitchen.metal(item)
    if (item.getMetalValue and item:getMetalValue() or 0) > 0 then return true end
    local ok, tagged = pcall(function() return ItemTag and ItemTag.HAS_METAL and item:hasTag(ItemTag.HAS_METAL) end)
    return ok and tagged == true
end

local Step
function Kitchen.step(player, check, run)
    if not Step then
        Step = ISBaseTimedAction:derive("SecondNatureStep")
        function Step:isValid() return self.check() end
        function Step:perform() self.run(); ISBaseTimedAction.perform(self) end
        function Step:new(character, check, run)
            local o = ISBaseTimedAction.new(self, character)
            o.check, o.run, o.maxTime = check, run, 1
            return o
        end
    end
    return ISTimedActionQueue.add(Step:new(player, check, run))
end

-- A stove indoors first, a campfire last.
local ranks = {stove = 0, microwave = 1, grill = 2, fire = 3, campfire = 4}

local function heatOf(object)
    -- Every heat cooks in a container: most objects stop here, before any driver.
    if not object or not object.getContainer or not object:getContainer() then return nil end
    for _, heat in ipairs(heats) do
        local ok, matched = pcall(heat.match, object)
        if ok and matched then return heat end
    end
    return nil
end

-- Whether this heat takes this item at all (a microwave takes nothing metal).
function Kitchen.accepts(object, item)
    local heat = heatOf(object)
    return heat ~= nil and (not heat.accepts or heat.accepts(item))
end
-- The first heat that takes the dish, and does it well if any can.
function Kitchen.heatFor(stoves, item)
    for _, stove in ipairs(stoves) do
        local heat = heatOf(stove.object)
        if Kitchen.accepts(stove.object, item) and (not heat.prefers or heat.prefers(item)) then return stove end
    end
    for _, stove in ipairs(stoves) do
        if Kitchen.accepts(stove.object, item) then return stove end
    end
    return nil
end
function Kitchen.isFueled(object) local heat = heatOf(object); return heat ~= nil and heat.fueled == true end
function Kitchen.heatKind(object) local heat = heatOf(object); return heat and heat.kind or nil end
-- Gone or replaced since it was found: neither on nor able to heat.
local function isOn(object) local heat = heatOf(object); return heat ~= nil and heat.on(object) == true end
local function canHeat(object) local heat = heatOf(object); return heat ~= nil and heat.ready(object) == true end
Kitchen.isOn, Kitchen.canHeat = isOn, canHeat
function Kitchen.sharedHeat(object) local heat = heatOf(object); return heat ~= nil and heat.shared == true end
Kitchen.heatName = function(object)
    local heat = heatOf(object)
    local name = heat and heat.name or "stove"
    return type(name) == "function" and name(object) or name
end

local function stoveKey(object) return Grid.key(object:getSquare()) end
Kitchen.key = stoveKey

-- Nothing of anyone else's is cooking in it.
local function free(container)
    local items = container:getItems()
    for index = 0, items:size() - 1 do
        if instanceof(items:get(index), "Food") then return false end
    end
    return true
end

-- One pass over the squares nearby: stoves that could cook now, raw food in the
-- containers around them, and powered fridges. fridgesOnly skips the food.
function Kitchen.scan(player, rejected, now, fridgesOnly)
    -- heats: every stove or grill seen, on or off, busy or not.
    -- bases: what a dish can start from; ingredients: what recipes take; dishes: made dishes ready to eat.
    local result = {stoves = {}, food = {}, fridges = {}, bases = {}, ingredients = {}, vessels = {}, taps = {}, ready = 0, dishes = 0, heats = 0,
        fuel = {}, tinder = {}, starters = {}, frozen = {}, freezers = {}, heatList = {},
        -- For crafts: every kind of thing around, every container it is in, and the nearest counter.
        types = {}, containers = {}, surface = nil}
    if not player:getSquare() then return result end
    -- Too spent to work a notched plank, as the game's own menu judges it.
    result.tired = not select(2, pcall(function() return player:getStats():isAboveMinimum(CharacterStat.ENDURANCE) end)) or nil
    local seen, take = {}, nil
    -- One item, wherever it is: in a container, a bag, or on the floor.
    local function classify(item, container, world, carried, floor, holder, woodOnly, body)
        if body then
            -- From the dead only food to cook, and only indoors: eating already reaches the rest.
            if not woodOnly and Kitchen.cookable(item) and not (rejected and rejected[item:getID()] and now < rejected[item:getID()]) then
                result.food[#result.food + 1] = Fetch.entry(item, container, world, carried, holder, body)
            end
            return
        elseif woodOnly then
            -- From the yard only what a fire takes: a woodpile, a branch to rub a plank with, often outside.
            Fire.collect(item, result, function() return Fetch.entry(item, container, world, carried, holder) end)
            return
        end
        local free = not (rejected and rejected[item:getID()] and now < rejected[item:getID()])
        if free then result.types[item:getFullType()] = true end
        -- For a dish: what it starts from (a pot, a pan, bread slices) and what goes in.
        if free and Dish.recipesFor(item) then result.bases[#result.bases + 1] = Fetch.entry(item, container, world, carried, holder) end
        if free and Dish.ingredient(item) then result.ingredients[#result.ingredients + 1] = Fetch.entry(item, container, world, carried, holder) end
        if free and Craft.vessel(item) then result.vessels[#result.vessels + 1] = Fetch.entry(item, container, world, carried, holder) end
        if free and Kitchen.cookable(item) then
            result.food[#result.food + 1] = Fetch.entry(item, container, world, carried, holder)
        elseif not floor and instanceof(item, "Food") and Fluids.safeFood(item) and item:getHungerChange() <= -0.05
                and not item:getOpeningRecipe() and not Grid.favorite(item) then
            -- Ready to eat as it is: cooked food, leftovers, tins.
            result.ready = result.ready + 1
            if Dish.made(item) then result.dishes = result.dishes + 1 end
        elseif (carried or container and container:getType() == "freezer" and container:isPowered()) and thawable(item) then
            -- Frozen in a running freezer, or carried and thawing already.
            result.frozen[#result.frozen + 1] = Fetch.entry(item, container, world, carried, holder)
        elseif carried and instanceof(item, "InventoryContainer") then
            take(item:getInventory(), true)
        end
        -- What a fire needs: fuel, and tinder and a starter, petrol, or a notched plank and a stick.
        Fire.collect(item, result, function() return Fetch.entry(item, container, world, carried, holder) end)
    end
    take = function(container, carried)
        if fridgesOnly or not container or seen[container] then return end
        seen[container] = true
        result.containers[#result.containers + 1] = container
        local items = container:getItems()
        for index = 0, items:size() - 1 do classify(items:get(index), container, nil, carried) end
    end
    take(player:getInventory(), true)
    local home = player:getSquare():getBuilding()
    Find.around(player, Kitchen.policy.radius, function(square, dx, dy)
        local distance = dx * dx + dy * dy
        -- From indoors the yard is only for a grill: food, fridges and taps stay inside.
        local yard = home ~= nil and square:getBuilding() == nil
        -- Food lying on the floor, or in bags left there, counts like any cupboard;
        -- from the yard, only firewood and the like. Floor food is fetched for
        -- cooking, but is not "ready" food: eating never reaches it.
        if not fridgesOnly then
            Find.lying(player, square, function(item, container, world, holder, body)
                classify(item, container, world, false, true, holder, yard, body)
            end)
        end
        local objects = square:getObjects()
        for index = 0, objects:size() - 1 do
            local object = objects:get(index)
            -- Looked up once: the drivers are tried in turn.
            local heat = heatOf(object)
            local outside = yard and not heat
            -- The nearest place to craft on, as the game judges it (the walk there comes later).
            if not outside and not fridgesOnly and object.isGenericCraftingSurface and (not result.surface or distance < result.surface.distance) then
                local ok, usable = pcall(object.isGenericCraftingSurface, object)
                if ok and usable then result.surface = {object = object, square = square, distance = distance} end
            end
            if not outside and not fridgesOnly and Dish.isTap(object) then
                result.taps[#result.taps + 1] = {object = object, square = square, distance = distance}
            end
            if heat then
                result.heats = result.heats + 1
                result.heatList[#result.heatList + 1] = {object = object, square = square, distance = distance}
            end
            if outside then
                -- nothing but heat out there
            elseif heat then
                local container = object:getContainer()
                local waiting = rejected and rejected["stove:" .. stoveKey(object)]
                if not fridgesOnly and heat.ready(object) == true and (heat.shared or heat.on(object) ~= true) and free(container)
                        and not (waiting and now < waiting) then
                    result.stoves[#result.stoves + 1] = {object = object, square = square, distance = distance,
                        rank = ranks[heat.kind] or 5}
                end
            elseif object.getContainerCount then
                for c = 0, object:getContainerCount() - 1 do
                    local container = object:getContainerByIndex(c)
                    if container and container:getType() ~= "stove" then
                        take(container, false)
                        if container:getType() == "fridge" and container:isPowered() then
                            result.fridges[#result.fridges + 1] = {container = container, square = square, distance = distance}
                        elseif container:getType() == "freezer" and container:isPowered() then
                            result.freezers[#result.freezers + 1] = {container = container, square = square, distance = distance}
                        end
                    end
                end
            end
        end
    end, true)
    -- A fire is only a heat source with the fuel and a light to go with it.
    local usable = {}
    for _, stove in ipairs(result.stoves) do
        if not heatOf(stove.object).fueled or Fire.lit(stove.object) or Fire.plan(stove.object, 60, result) then
            usable[#usable + 1] = stove
        end
    end
    result.stoves = usable
    -- A stove indoors before a grill outside, then the nearest.
    Sort.sort(result.stoves, function(a, b)
        if a.rank ~= b.rank then return a.rank < b.rank end
        return a.distance < b.distance
    end)
    Sort.sort(result.fridges, function(a, b) return a.distance < b.distance end)
    Sort.sort(result.freezers, function(a, b) return a.distance < b.distance end)
    Sort.sort(result.taps, function(a, b) return a.distance < b.distance end)
    -- A base already carried first.
    Sort.sort(result.bases, function(a, b) return (a.carried and 1 or 0) > (b.carried and 1 or 0) end)
    return result
end

-- What to cook: what is already carried first, then whatever spoils soonest,
-- and enough of it to matter.
function Kitchen.choose(food, player)
    local best, score
    for _, entry in ipairs(food) do
        local item = entry.item
        local hoursLeft = math.max(0, item:getOffAge() - item:getAge()) * 24
        -- The diet goal scales the relief, so it never beats a much more filling dish.
        local value = Diet.adjust(player, relief(item) * 100, item) - math.min(hoursLeft, 240) / 10 + (entry.carried and 20 or 0)
        if not score or value > score then best, score = entry, value end
    end
    return best
end

local function hoursLeft(item) return math.max(0, item:getOffAge() - item:getAge()) * 24 end
-- Hours until it rots, not just goes stale.
local function rotHours(item) return math.max(0, item:getOffAgeMax() - item:getAge()) * 24 end

-- Cooked together with the main dish: from the same place, done at about the
-- same time, and better cooked now than left to spoil.
function Kitchen.companions(main, food, limit)
    local list = {}
    local minutes = main.item:getMinutesToCook()
    for _, entry in ipairs(food) do
        local item = entry.item
        if #list >= limit then break end
        if item ~= main.item and entry.from == main.from
                and item:getMinutesToCook() <= minutes * 1.5 + 5 and item:getMinutesToBurn() >= minutes
                and hoursLeft(item) <= Kitchen.policy.soonHours then
            list[#list + 1] = entry
        end
    end
    return list
end

-- ------------------------------------------------------------------- ledger

-- The stove a survivor lit and what is in it, kept across saves and Stop.
function Kitchen.ledger(player) return State.get(player, "Kitchen") end

local function write(player, entry) State.set(player, "Kitchen", entry) end
-- Where the things being fetched were found; in memory only, like the soup's.
local sources = {}
Kitchen.write = write

local function stoveAt(entry)
    -- A dish that needs no cooking has no stove.
    local square = entry and entry.x and getCell():getGridSquare(entry.x, entry.y, entry.z)
    if not square or not square.getObjects then return nil end
    local objects = square:getObjects()
    for index = 0, objects:size() - 1 do
        local object = objects:get(index)
        local heat = heatOf(object)
        -- The kind it lit, when a square holds more than one.
        if heat and (entry.heat == nil or entry.heat == heat.kind) then return object end
    end
    return nil
end
Kitchen.stoveAt = stoveAt

local function ids(entry) return entry.items or {entry.item} end

local function dishesIn(stove, entry)
    local list = {}
    if not stove or not entry then return list end
    local container = stove:getContainer()
    for _, id in ipairs(ids(entry)) do
        local item = container:getItemById(id)
        if item then list[#list + 1] = item end
    end
    return list
end

local function dishIn(stove, entry) return dishesIn(stove, entry)[1] end

-- Food in the stove that is not this survivor's.
local function others(container, entry)
    local mine = {}
    for _, id in ipairs(entry and ids(entry) or {}) do mine[id] = true end
    local items = container:getItems()
    for index = 0, items:size() - 1 do
        local item = items:get(index)
        if instanceof(item, "Food") and not mine[item:getID()] then return true end
    end
    return false
end


-- A walk away from bags set down for a practice waits until they are back on: the one
-- rule lives in the controller (bagsHold). True when this walk must wait.
local function held(player, state, square)
    return square ~= nil and not Find.reach(player, square) and P.bagsHold ~= nil and P.bagsHold(state)
end

-- A toggle that only ever moves the stove the way it was meant to: someone
-- else may have switched it in the meantime.
local function toggle(player, stove, on, dish, minutes, entry, lit)
    local heat = heatOf(stove)
    if on and heat.start then return heat.start(player, stove, dish, minutes or 30, entry, lit) end
    local action = heat.action(player, stove)
    local valid = action.isValid
    function action:isValid()
        local object = stove
        if not valid(self) or isOn(object) == on then return false end
        -- Lit only for our own dish, in a stove that still has power.
        return not on or (canHeat(object) and (not dish or object:getContainer():contains(dish)))
    end
    ISTimedActionQueue.add(action)
end
Kitchen.toggle = toggle

local function transfer(player, item, from, to)
    local action = Transfer.move(player, item, from, to)
    ISTimedActionQueue.add(action)
    return action
end

-- ------------------------------------------------------------------ cooking

local function progress(dish)
    local cook = dish:getMinutesToCook()
    return cook > 0 and math.min(1, dish:getCookingTime() / cook) or 0
end

local function nearBurning(dish)
    local burn = dish:getMinutesToBurn()
    return dish:isBurnt() or (burn > 0 and dish:getCookingTime() >= burn * Kitchen.policy.burnShare)
end

local function giveUp(player, state, entry, now, why)
    skip(state)["stove:" .. entry.x .. ":" .. entry.y .. ":" .. entry.z] = now + Kitchen.policy.retryMs
    log:event("kitchen.giveup", {"why", why, "stove", entry.x .. ":" .. entry.y}, player)
end

-- Take the dish out and switch off, from beside the stove.
local function finish(player, state, entry, stove, take, all, message)
    entry.stage, entry.taking, entry.all = "finishing", {}, all or nil
    entry.cooked = entry.cooked or {}
    for _, dish in ipairs(take) do
        entry.taking[#entry.taking + 1] = dish:getID()
        local id = dish:getID()
        local fetched = entry.fetched and entry.fetched[tostring(id)]
        local known = false
        for _, seen in ipairs(entry.cooked) do known = known or seen == id end
        -- Only what came out of a fridge or cupboard goes back cold; what was carried stays carried.
        if fetched and not known and dish:isCooked() and not dish:isBurnt() then entry.cooked[#entry.cooked + 1] = id end
    end
    write(player, entry)
    return P.ownBatch(player, state, "kitchen", message, function()
        if not Find.reach(player, stove:getSquare()) and not luautils.walkAdj(player, stove:getSquare(), true) then return end
        if all and entry.lit and isOn(stove) then toggle(player, stove, false) end
        for _, dish in ipairs(take) do transfer(player, dish, stove:getContainer(), player:getInventory()) end
    end)
end

-- Looks after a dish already on the stove. Safe to call when nothing is.
-- walk: false while zombies are about, when only what needs no steps is done.
function Kitchen.duty(player, state, now, walk)
    local entry = Kitchen.ledger(player)
    if not entry then return false end
    local stove = stoveAt(entry)
    -- A dish in the making: it checks for its own stove, and some need none.
    if Dish.handles(entry.stage) then
        if not state or state.pending then return false end
        if stove then watched[player] = now end
        return Dish.step(player, state, now, entry, stove)
    end
    -- Water heated to sterilize dressings: its own steps, on its own heat.
    if Boil.handles(entry.stage) then
        if not state or state.pending then return false end
        if stove then watched[player] = now end
        return Boil.step(player, state, now, entry, stove)
    end
    -- A craft for a dish: no stove at all.
    if Craft.handles(entry.stage) then
        if not state or state.pending then return false end
        return Craft.step(player, state, now, entry)
    end
    if not stove then
        -- Nothing lit yet and no stove any more: the plan is over.
        if not entry.lit and state and (entry.stage ~= "cooking" and entry.stage ~= "finishing") then
            write(player, nil)
            return false
        end
        -- Too far to see. The stove is only ever left on beside the survivor.
        if state then state.kitchenNotice = "The stove that was cooking is out of sight." end
        return false
    end
    watched[player] = now
    if entry.stage == "fetching" then
        if state and state.pending then return false end
        return Kitchen.fetchStep(player, state, now, entry)
    end
    if entry.stage == "ready" then return Kitchen.place(player, state, now, entry, stove) end
    local present = dishesIn(stove, entry)
    local dish = present[1]
    -- Nothing is eaten out of the stove half cooked: raw vegetables count as safe food.
    if state and state.rejected then
        for _, cooking in ipairs(present) do state.rejected[cooking:getID()] = now + Kitchen.policy.lookMs end
    end
    -- Still waiting for a timed appliance to answer: counts as on.
    local on = isOn(stove) or (entry.grace ~= nil and now < entry.grace)
    if not dish and on and not entry.lit then
        -- Lit by someone else: theirs, not ours.
        write(player, nil)
        Alerts.clear(player, "stove")
        log:event("kitchen.released", {"stove", entry.x .. ":" .. entry.y, "lit", entry.lit}, player)
        return false
    end
    if not dish and not on then
        Alerts.clear(player, "stove")
        -- A hot drink is for drinking now, not for the fridge.
        if entry.cooked and #entry.cooked > 0 and entry.reason ~= "drink" then
            -- Added to what is still waiting for the fridge, never in its place.
            local list, seen = {}, {}
            for _, id in ipairs(State.get(player, "Leftovers") or {}) do list[#list + 1], seen[id] = id, true end
            for _, id in ipairs(entry.cooked) do if not seen[id] then list[#list + 1] = id end end
            State.set(player, "Leftovers", list)
        end
        -- Out and the stove off: free to be eaten.
        if state and state.rejected then for _, id in ipairs(ids(entry)) do state.rejected[id] = nil end end
        write(player, nil)
        if state then state.kitchenNotice = nil end
        log:event("kitchen.done", {"stove", entry.x .. ":" .. entry.y}, player)
        return false
    end
    if not state or not state.active then return false end
    -- Each dish comes out when it is cooked, or before it burns; the stove goes
    -- off with the last one.
    local ready, burning, slowest = {}, false, nil
    for _, item in ipairs(present) do
        local hot = nearBurning(item)
        burning = burning or hot
        if item:isCooked() or hot then ready[#ready + 1] = item
        elseif not slowest or progress(item) < progress(slowest) then slowest = item end
    end
    local done = dish ~= nil and #ready == #present
    local unpowered = not canHeat(stove)
    local blocked = (entry.tries or 0) >= Kitchen.policy.attempts
    local all = not dish or done or unpowered or not on
    -- Cut short again and again (danger, the player): after a few, it counts as stuck.
    blocked = blocked or (entry.cuts or 0) >= Kitchen.policy.attempts * 2
    if all or #ready > 0 or blocked then
        if blocked then
            -- Beside it, at least the heat goes off.
            if on and entry.lit and Find.reach(player, stove:getSquare()) and walk ~= false then
                P.ownBatch(player, state, "kitchen", "Turning the " .. Kitchen.heatName(stove) .. " off.", function() toggle(player, stove, false) end)
            end
            state.kitchenNotice = "The " .. Kitchen.heatName(stove) .. " is still on. Second Nature could not reach it."
            Alerts.raise(player, "stove", "The stove is still on and Second Nature cannot reach it.", now, true)
            entry.blockedAt = entry.blockedAt or now
            if now < entry.blockedAt or now - entry.blockedAt >= Kitchen.policy.againMs then
                entry.tries, entry.cuts, entry.blockedAt = 0, 0, nil
                write(player, entry)
            end
            return false
        end
        if walk == false and not Find.reach(player, stove:getSquare()) then
            state.kitchenNotice = "The " .. Kitchen.heatName(stove) .. " is on. It will be turned off once it is safe to walk."
            return false
        end
        -- A walk to the stove waits for bags set down for a practice: they go back on first
        -- (the controller's rule), a moment, and the dish comes out once they are.
        if held(player, state, stove:getSquare()) then return false end
        local take = all and present or ready
        local first = take[1]
        local name = first and (Name.of(first, "item") .. (#take > 1 and (" and " .. (#take - 1) .. " more") or "")) or "the stove"
        local cooked = first ~= nil
        for _, item in ipairs(take) do cooked = cooked and item:isCooked() and not nearBurning(item) end
        burning = first and nearBurning(first)
        local heatName = Kitchen.heatName(stove)
        local message = not dish and ("Turning the " .. heatName .. " off.") or cooked and ("Taking " .. name .. " out. Cooked.")
            or burning and ("Taking " .. name .. " out before it burns.")
            or unpowered and ((heatName == "grill" and "The propane ran out. Taking " or "The power went off. Taking ") .. name .. " out.")
            or ("The " .. heatName .. " went off. Taking " .. name .. " out.")
        if (unpowered or not on) and not cooked then giveUp(player, state, entry, now, "stove-off") end
        log:event("kitchen.finish", {"dish", first and Describe.item(first), "count", #take, "cooked", cooked, "burning", burning, "unpowered", unpowered, "on", on}, player)
        return finish(player, state, entry, stove, take, all, message)
    end
    entry.stage, entry.tries = "cooking", 0
    local share = math.floor(progress(slowest) * 100)
    state.kitchenNotice = nil
    local name = Name.of(slowest, "item") .. (#present > 1 and (" and " .. (#present - 1) .. " more") or "")
    -- Stay near the stove; the dishes need taking out on time.
    P.setPhase(state, "kitchen-watch", "Cooking " .. name .. ": " .. share .. "%. Staying near the " .. Kitchen.heatName(stove) .. ".")
    return true
end

-- A stove this survivor lit is still on, or cannot be seen to be off.
function Kitchen.lit(player)
    local entry = Kitchen.ledger(player)
    if not entry then return false end
    local stove = stoveAt(entry)
    local stage = entry.stage
    return stove ~= nil and isOn(stove) and (stage == "starting" or stage == "cooking" or stage == "finishing" or Boil.hot(stage))
end

-- Something on the stove needs a hand now, not just watching.
function Kitchen.urgent(player)
    local entry = Kitchen.ledger(player)
    if not entry or entry.stage ~= "cooking" and entry.stage ~= "finishing" then return false end
    local stove = stoveAt(entry)
    if not stove then return false end
    local present = dishesIn(stove, entry)
    local waiting = entry.grace ~= nil and Clock.wallMs() < entry.grace
    if #present == 0 or not canHeat(stove) or not (isOn(stove) or waiting) then return true end
    for _, dish in ipairs(present) do
        if dish:isCooked() or nearBurning(dish) then return true end
    end
    return false
end

-- Starts a meal when hunger is due and nothing ready to eat is known.
-- Hungry, but not yet badly, and not thirsty: cook what can be cooked rather
-- than eat it raw. Runs before ordinary eating; when nothing can be cooked,
-- eating goes on as usual.
-- diet: the diet goal wants calories though hunger is not due (Needs.diet).
function Kitchen.prefer(player, state, now, diet)
    local entry = Kitchen.ledger(player)
    if entry then
        -- A plan under way goes on before anything is eaten, unless hunger presses:
        -- otherwise its ingredients would be eaten raw between the steps.
        if entry.stage ~= "cooking" and entry.stage ~= "finishing" and not Needs.pressing(player, "food") then
            return Kitchen.duty(player, state, now, true)
        end
        return false
    end
    if diet and Needs.diet(player) <= 0 then return false end
    if not Options.cookMeals() or not (diet or Needs.due(player, "food")) or Needs.pressing(player, "food") or Needs.due(player, "water")
            or Needs.lowHealth(player) or P.stat(player, "FATIGUE") >= Kitchen.policy.tired then return false end
    -- Its own timer: a look that found nothing must not hold up the real meal.
    if state.preferNext and now < state.preferNext and state.preferNext - now <= Kitchen.policy.lookMs then return false end
    state.preferNext = now + Kitchen.policy.lookMs
    return Kitchen.meal(player, state, now, diet and "diet" or true)
end

-- Dishes are not planned on a wood fire: its fuel is not planned with them.
local function dishHeat(found)
    local stoves = {}
    for _, stove in ipairs(found.stoves) do
        if not Kitchen.isFueled(stove.object) then stoves[#stoves + 1] = stove end
    end
    return function(item) return Kitchen.heatFor(stoves, item) end
end

-- ------------------------------------------------------------- making room

local function heldInPlace(item)
    if Safe.call(item, "isEquipped") then return true end
    local slot = Safe.call(item, "getAttachedSlot")
    return type(slot) == "number" and slot >= 0
end

-- Too much to carry for a dish: set some carried things aside in the nearest
-- kitchen cupboard or counter with room, heaviest first, and remember where.
-- Nothing worn, held, on the belt, favourite or held back for the meal. True
-- when a batch was queued; the dish is tried again afterwards.
function Kitchen.makeRoom(player, state, weight, found, keep)
    if not weight or weight <= 0 then return false end
    local inventory = player:getInventory()
    -- Never what another part of Autopilot has borrowed: it goes back where it came from.
    local lent = {}
    for _, loan in ipairs(state.loans or {}) do
        for _, item in ipairs(loan.items or {}) do lent[item:getID()] = true end
    end
    local candidates, items = {}, inventory:getItems()
    for index = 0, items:size() - 1 do
        local item = items:get(index)
        local held = state.rejected and state.rejected[item:getID()]
        local fluid = item.getFluidContainer and item:getFluidContainer()
        -- Not food, bags, weapons, anything holding liquid, or what the meal itself needs.
        if not heldInPlace(item) and not Grid.favorite(item) and not held and not lent[item:getID()]
                and not (keep and keep[item]) and not instanceof(item, "Food") and not instanceof(item, "InventoryContainer")
                and not instanceof(item, "HandWeapon") and not (fluid and not fluid:isEmpty())
                and item:getActualWeight() >= 0.5 then
            candidates[#candidates + 1] = item
        end
    end
    Sort.sort(candidates, function(a, b) return a:getActualWeight() > b:getActualWeight() end)
    -- The nearest cupboard or counter (not a fridge or freezer) that is not carried.
    local here = player:getSquare()
    local target, targetSquare, best
    for _, container in ipairs(found.containers or {}) do
        local kind = container:getType()
        local square = Find.squareOf(container)
        local owner = container.getParent and container:getParent()
        -- A cupboard, counter or shelf: never a fridge, a freezer, the floor, or anything that heats.
        if square and kind ~= "fridge" and kind ~= "freezer" and kind ~= "floor" and not heatOf(owner)
                and container:getOutermostContainer() ~= inventory and Find.permitted(player, square) then
            local distance = Geom.dist2(here:getX(), here:getY(), square:getX(), square:getY())
            if not best or distance < best then target, targetSquare, best = container, square, distance end
        end
    end
    if not target then return false end
    local chosen, freed = {}, 0
    for _, item in ipairs(candidates) do
        if freed >= weight then break end
        if Capacity.room(player, target, freed + item:getActualWeight()) then
            chosen[#chosen + 1] = item
            freed = freed + item:getActualWeight()
        end
    end
    if freed < weight then return false end
    local list = {}
    for _, record in ipairs(State.get(player, "SetAside") or {}) do list[#list + 1] = record end
    for _, item in ipairs(chosen) do
        list[#list + 1] = {id = item:getID(), x = targetSquare:getX(), y = targetSquare:getY(), z = targetSquare:getZ(), type = item:getFullType()}
    end
    log:event("kitchen.setaside", {"count", #chosen, "weight", freed, "to", Grid.key(targetSquare)}, player)
    if held(player, state, targetSquare) then return false end
    local queued = P.ownBatch(player, state, "kitchen", "Setting a few things down to make room for cooking.", function()
        if not Find.reach(player, targetSquare) and not luautils.walkAdj(player, targetSquare, true) then return end
        for _, item in ipairs(chosen) do transfer(player, item, inventory, target) end
    end)
    -- Not picked up again before the dish has had its chance to start.
    if queued then State.set(player, "SetAside", list); state.reclaimNext = Clock.wallMs() + 120000 else state.pending = nil end
    return queued
end

-- What was set aside comes back once the kitchen is done, from where it was put.
function Kitchen.reclaim(player, state, now)
    local list = State.get(player, "SetAside")
    if not list or #list == 0 or Kitchen.ledger(player) then return false end
    if state.reclaimNext and now < state.reclaimNext and state.reclaimNext - now <= Kitchen.policy.lookMs then return false end
    state.reclaimNext = now + Kitchen.policy.lookMs
    local inventory = player:getInventory()
    local left, take, square, weight = {}, {}, nil, 0
    for _, record in ipairs(list) do
        if not inventory:getItemById(record.id) then
            local sq = getCell():getGridSquare(record.x, record.y, record.z)
            local found
            local objects = sq and sq:getObjects()
            -- Out of sight (an unloaded square) is not gone: kept for later.
            if not sq then left[#left + 1] = record end
            for index = 0, objects and objects:size() - 1 or -1 do
                local object = objects:get(index)
                for c = 0, (object.getContainerCount and object:getContainerCount() or 0) - 1 do
                    local container = object:getContainerByIndex(c)
                    local item = container and container:getItemById(record.id)
                    if item then found = {item = item, container = container} end
                end
            end
            if found and (not square or sq == square) and Capacity.room(player, inventory, weight + found.item:getActualWeight()) then
                square = sq
                weight = weight + found.item:getActualWeight()
                take[#take + 1] = found
                left[#left + 1] = record
            elseif found then
                left[#left + 1] = record
            elseif sq then
                -- Someone took it, or it moved: not ours to chase.
                log:event("kitchen.setaside-lost", {"type", record.type}, player)
            end
        end
    end
    if #take == 0 then
        State.set(player, "SetAside", #left > 0 and left or nil)
        return false
    end
    -- Records stay until each item is really back: the next look drops those in the pockets.
    State.set(player, "SetAside", left)
    if held(player, state, square) then return false end
    local queued = P.ownBatch(player, state, "kitchen", "Picking up what was set down for cooking.", function()
        if not Find.reach(player, square) and not luautils.walkAdj(player, square, true) then return end
        for _, found in ipairs(take) do transfer(player, found.item, found.container, inventory) end
    end)
    if not queued then state.pending = nil end
    return queued
end

-- A hot drink while only mildly thirsty: coffee or tea instead of plain water,
-- when a mug, water, something to brew and heat are at hand.
function Kitchen.drink(player, state, now)
    if Kitchen.ledger(player) or not Options.cookMeals() or not Options.makeSoup() then return false end
    if not Needs.due(player, "water") or Needs.pressing(player, "water") or Needs.lowHealth(player) then return false end
    if state.drinkNext and now < state.drinkNext and state.drinkNext - now <= Kitchen.policy.lookMs then return false end
    state.drinkNext = now + Kitchen.policy.lookMs
    -- A hot drink already in the pockets is drunk first.
    local items = player:getInventory():getItems()
    for index = 0, items:size() - 1 do
        if Dish.isDrink(items:get(index)) then return false end
    end
    local found = Kitchen.scan(player, skip(state), now)
    local plan = Dish.plan(player, found, "drink", dishHeat(found), skip(state), now)
    log:event("kitchen.drink", {"plan", plan and plan.def.name, "with", plan and #plan.items}, player)
    return plan ~= nil and Dish.start(player, state, now, plan, "drink")
end

function Kitchen.meal(player, state, now, preferring)
    if Kitchen.ledger(player) then return Kitchen.duty(player, state, now, true) end
    if not Options.cookMeals() or not (Needs.due(player, "food") or preferring == "diet") then return false end
    if not preferring then
        if state.kitchenNext and now < state.kitchenNext and state.kitchenNext - now <= Kitchen.policy.lookMs then return false end
        state.kitchenNext = now + Kitchen.policy.lookMs
    end
    if not preferring and P.available(player, state, "food") then return false end
    local found = Kitchen.scan(player, skip(state), now)
    -- Dishes already made are eaten before anything new is made.
    if preferring and found.dishes > 0 then return false end
    -- A dish from the game's recipes when one fits: it makes more of what there is.
    local plan, why
    if Options.makeSoup() then plan, why = Dish.plan(player, found, "meal", dishHeat(found), skip(state), now) end
    -- Why no dish: bases and ingredients seen, recipes ruled out for no water, no heat, a cooked base or too little.
    if why and not plan then
        log:event("dish.none", {"reason", "meal", "bases", why.bases, "ingredients", why.ingredients, "noWater", why.dry, "noHeat", why.cold, "cooked", why.cooked, "tooFew", why.few}, player)
    end
    -- A craft first when what it makes leads to a better meal: a pie crust, a pot
    -- of pasta, an opened can, a hot dog.
    local prep, look
    if Options.makeSoup() then prep, look = Craft.best(player, found, plan, dishHeat(found), skip(state), now) end
    if look and look.options > 0 then
        log:event("craft.look", {"options", look.options, "best", look.top, "score", look.score, "toBeat", look.bar, "chosen", prep and prep.option.def.name}, player)
    elseif look then
        log:event("craft.look", {"options", 0, "surface", look.surface}, player)
    end
    if prep then
        local started, why, weight = Craft.start(player, state, now, prep)
        if started then state.kitchenNotice = nil; return true end
        local keep = {}
        for _, item in ipairs(prep.option.inputs or {}) do keep[item] = true end
        if why == "room" and Kitchen.makeRoom(player, state, weight, found, keep) then return true end
    end
    if plan then
        state.kitchenNotice = nil
        local started, why, weight = Dish.start(player, state, now, plan, "meal")
        if started then return true end
        local keep = {[plan.base.item] = true}
        for _, chosen in ipairs(plan.items) do keep[chosen.item] = true end
        if why == "room" and Kitchen.makeRoom(player, state, weight, found, keep) then return true end
    end
    -- Other ready food is eaten as it is rather than waited on.
    if preferring and found.ready > 0 then return false end
    local entry = Kitchen.choose(found.food, player)
    -- Never a heat that refuses the dish (a microwave and a metal tin).
    local stove = entry and Kitchen.heatFor(found.stoves, entry.item) or nil
    log:event("kitchen.look", {"raw", #found.food, "stoves", #found.stoves, "diet", Diet.goal(player), "chosen", entry and Describe.item(entry.item)}, player)
    if not entry then
        state.kitchenNotice = nil
        return false
    end
    if not stove then
        if not preferring then state.kitchenNotice = "Only raw food is left, and there is no powered stove or propane grill nearby." end
        return false
    end
    state.kitchenNotice = nil
    return Kitchen.cook(player, state, now, entry, stove, found.food, "meal", found)
end

-- Whether any powered fridge found has room for this item or weight (not only the nearest).
local function coldRoom(found, player, what)
    for _, fridge in ipairs(found.fridges) do
        if Capacity.room(player, fridge.container, what) then return true end
    end
    return false
end

-- Cooking practice: when nobody is hungry, raw food from the cupboards is cooked
-- for Cooking XP and put back cold. "spoiling" takes only what would spoil
-- within three days; "all" any spare raw food. What is carried stays carried.
-- `forced` is the Cooking job the player started: the same cooking (food that
-- would spoil when the setting is Off), without the wait between looks, and
-- state.cookingEnd says why there is nothing left to do (the job then hands
-- back to Autopilot).
function Kitchen.practice(player, state, now, forced)
    local mode = Options.cookTraining()
    if forced and mode == "off" then mode = "spoiling" end
    if forced then state.cookingEnd = nil end
    if forced and not Options.cookMeals() then state.cookingEnd = "Cooking is switched off in Settings." end
    if mode == "off" or not Options.cookMeals() or Kitchen.ledger(player) or Needs.due(player, "food") then return false end
    -- Practice waits for a rested, watered survivor: a lit stove holds up sleep and trips for water.
    if Needs.due(player, "water") or P.stat(player, "FATIGUE") >= Kitchen.policy.tired then return false end
    -- At level 10 there is nothing left to learn.
    local skill = Progress.perk(player, Perks and Perks.Cooking)
    if skill and skill.capped then
        if forced then state.cookingEnd = "Cooking is level 10: nothing left to learn." end
        return false
    end
    if not forced and state.practiceNext and now < state.practiceNext and state.practiceNext - now <= Kitchen.policy.practiceMs then return false end
    state.practiceNext = now + Kitchen.policy.practiceMs
    local found = Kitchen.scan(player, skip(state), now)
    -- A dish from spare ingredients first, when there is a fridge for it afterwards.
    local plan, why
    if Options.makeSoup() and coldRoom(found, player, 1) then plan, why = Dish.plan(player, found, "practice", dishHeat(found), skip(state), now) end
    if why and not plan then
        log:event("dish.none", {"reason", "practice", "bases", why.bases, "ingredients", why.ingredients, "noWater", why.dry, "noHeat", why.cold, "cooked", why.cooked, "tooFew", why.few}, player)
    end
    if plan and Dish.start(player, state, now, plan, "practice") then return true end
    local pool = {}
    for _, entry in ipairs(found.food) do
        if not entry.carried and (mode == "all" or rotHours(entry.item) <= Kitchen.policy.soonHours) then pool[#pool + 1] = entry end
    end
    local entry = Kitchen.choose(pool, player)
    local stove = entry and Kitchen.heatFor(found.stoves, entry.item) or nil
    -- The cooked food needs somewhere cold to go back to.
    local cold = entry and coldRoom(found, player, entry.item)
    log:event("kitchen.practice", {"mode", mode, "raw", #pool, "stoves", #found.stoves, "fridge", cold == true, "chosen", entry and Describe.item(entry.item)}, player)
    if not entry or not stove or not cold then
        if forced then
            state.cookingEnd = not entry and (mode == "all" and "No spare raw food is left to cook."
                    or "No spare raw food that would spoil soon is left to cook.")
                or not stove and "There is no free powered stove, microwave or grill to cook it on."
                or "There is no powered fridge with room to put the cooked food in."
        end
        return false
    end
    return Kitchen.cook(player, state, now, entry, stove, pool, "practice", found)
end

-- Puts the chosen dish and what goes with it on the stove: from a fridge
-- first, then to the stove from wherever that leaves the survivor.
function Kitchen.cook(player, state, now, entry, stove, pool, reason, found)
    local item, object = entry.item, stove.object
    local inventory = player:getInventory()
    if not entry.carried and not Capacity.room(player, inventory, item) then
        skip(state)[item:getID()] = now + Kitchen.policy.retryMs
        return false
    end
    -- What spoils soon and cooks in about the same time goes in alongside.
    local batch, weight = {entry}, item:getActualWeight()
    for _, extra in ipairs(Kitchen.companions(entry, pool, Kitchen.policy.batch - 1)) do
        local extraWeight = extra.item:getActualWeight()
        if Kitchen.accepts(object, extra.item) and Capacity.room(player, object:getContainer(), weight + extraWeight)
                and (extra.carried or Capacity.room(player, inventory, weight + extraWeight)) then
            batch[#batch + 1], weight = extra, weight + extraWeight
        end
    end
    local list, fetched = {}, {}
    for _, chosen in ipairs(batch) do
        list[#list + 1] = chosen.item:getID()
        if not chosen.carried then fetched[tostring(chosen.item:getID())] = true end
    end
    local square = object:getSquare()
    local heat = heatOf(object)
    local record = {x = square:getX(), y = square:getY(), z = square:getZ(), heat = heat.kind, item = item:getID(), items = list,
        name = Name.of(item, "item") .. (#list > 1 and (" and " .. (#list - 1) .. " more") or ""), fetched = fetched,
        tries = 0, stage = "fetching", reason = reason}
    -- Everything to bring: food from the cupboards and, for a fire, wood and a light.
    local fetch, seen = {}, {}
    -- Carried in a bag still needs taking out: the game's actions want it in hand.
    local function want(found)
        if found and (not found.carried or found.item:getContainer() ~= inventory) and not seen[found.item:getID()] then
            seen[found.item:getID()] = true
            fetch[#fetch + 1] = found
        end
    end
    for _, chosen in ipairs(batch) do want(chosen) end
    if heat.fueled then
        record.borrowed = Fire.lit(object) or nil
        local minutes = 0
        for _, chosen in ipairs(batch) do minutes = math.max(minutes, chosen.item:getMinutesToCook()) end
        local plan = Fire.plan(object, minutes, found or {})
        if not plan then
            skip(state)["stove:" .. stoveKey(object)] = now + Kitchen.policy.lookMs
            return false
        end
        record.fire = Fire.record(plan)
        for _, wanted in ipairs(Fire.wanted(plan)) do want(wanted) end
    end
    local load = 0
    for _, found in ipairs(fetch) do load = load + found.item:getActualWeight() end
    if load > 0 and not Capacity.room(player, inventory, load) then
        skip(state)[item:getID()] = now + Kitchen.policy.retryMs
        return false
    end
    record.need = {}
    for _, found in ipairs(fetch) do record.need[#record.need + 1] = found.item:getID() end
    write(player, record)
    log:event("kitchen.start", {"reason", reason, "dish", Describe.item(item), "count", #list, "stove", stoveKey(object), "heat", heat.kind, "fetch", #fetch, "borrowed", record.borrowed}, player)
    if #fetch == 0 then
        record.stage = "ready"
        write(player, record)
        return Kitchen.place(player, state, now, record, object)
    end
    sources[player] = fetch
    return Kitchen.fetchStep(player, state, now, record)
end

-- One place per batch: what is still to fetch, from wherever the survivor
-- stands now. Then to the heat with it.
function Kitchen.fetchStep(player, state, now, entry)
    local inventory = player:getInventory()
    local list = sources[player]
    if not list then
        -- After a reload: go on if everything is here, otherwise give it up.
        for _, id in ipairs(entry.need or ids(entry)) do
            if not inventory:getItemById(id) then write(player, nil); return false end
        end
        entry.stage = "ready"
        write(player, entry)
        return false
    end
    local missing = {}
    for _, found in ipairs(list) do
        if found.item:getContainer() ~= inventory then
            if not Fetch.present(found) then
                -- Someone took it: this plan is over.
                log:event("kitchen.lost", {"item", Describe.item(found.item)}, player)
                skip(state)[found.item:getID()] = now + Kitchen.policy.retryMs
                sources[player] = nil
                write(player, nil)
                return false
            end
            missing[#missing + 1] = found
        end
    end
    if #missing == 0 then
        sources[player] = nil
        entry.stage = "ready"
        write(player, entry)
        return Kitchen.place(player, state, now, entry, stoveAt(entry))
    end
    local first = missing[1]
    if held(player, state, Fetch.square(first)) then return false end
    local queued = P.ownBatch(player, state, "kitchen", "Getting what it takes to cook " .. entry.name .. ".", function()
        local square = Fetch.square(first)
        if square and not Find.reach(player, square) and not luautils.walkAdj(player, square, true) then return end
        for _, found in ipairs(missing) do
            if found.from == first.from then Fetch.queue(player, found) end
        end
    end)
    if not queued then
        sources[player] = nil
        write(player, nil)
        skip(state)[entry.item] = now + Kitchen.policy.retryMs
        state.pending = nil
    end
    return queued
end

-- The dish is carried: to the stove with it, in, and on.
function Kitchen.place(player, state, now, entry, object)
    local inventory = player:getInventory()
    local item = inventory:getItemById(entry.item)
    local carried, list = {}, {}
    for _, id in ipairs(ids(entry)) do
        local found = inventory:getItemById(id)
        if found and Kitchen.cookable(found) then carried[#carried + 1] = found; list[#list + 1] = id end
    end
    entry.items = list
    item = item and Kitchen.cookable(item) and item or carried[1]
    if item then entry.item = item:getID() end
    local container = object and object:getContainer()
    local heat = heatOf(object)
    if not item or not container or not heat or (isOn(object) and not heat.shared) or not canHeat(object)
            or others(container, entry) then
        write(player, nil)
        if item then skip(state)[item:getID()] = now + Kitchen.policy.retryMs end
        skip(state)["stove:" .. entry.x .. ":" .. entry.y .. ":" .. entry.z] = now + Kitchen.policy.lookMs
        log:event("kitchen.unplaced", {"carried", item ~= nil, "stove", entry.x .. ":" .. entry.y}, player)
        return false
    end
    if held(player, state, object:getSquare()) then return false end
    entry.stage = "starting"
    write(player, entry)
    local square = object:getSquare()
    local queued = P.ownBatch(player, state, "kitchen", "Cooking " .. (entry.name or Name.of(item, "item")) .. " on the " .. Kitchen.heatName(object) .. ".", function()
        if not Find.reach(player, square) and not luautils.walkAdj(player, square, true) then return end
        for _, dish in ipairs(carried) do
            local into = transfer(player, dish, dish:getContainer(), container)
            local valid = into.isValid
            function into:isValid()
                -- Someone else may have started cooking here in the meantime.
                return (not valid or valid(self)) and (heat.shared or not isOn(object)) and canHeat(object) and not others(container, entry)
            end
        end
        -- As long as the slowest dish still needs.
        local minutes = 0
        for _, dish in ipairs(carried) do minutes = math.max(minutes, dish:getMinutesToCook() - dish:getCookingTime()) end
        -- A fire is ours only once our own light caught.
        toggle(player, object, true, item, minutes, entry, function()
            local current = Kitchen.ledger(player)
            if current then current.litHere = true; write(player, current) end
        end)
    end)
    if not queued then
        write(player, nil)
        skip(state)[item:getID()] = now + Kitchen.policy.retryMs
        state.pending = nil
    end
    return queued
end

-- The batch is over. The world says what happened, not how the actions ended.
-- cut: an action was stopped (danger, the player), which is no failed try.
function Kitchen.settle(player, state, now, cut)
    local entry = Kitchen.ledger(player)
    if not entry then return end
    if Dish.handles(entry.stage) then return Dish.settle(player, state, now, cut) end
    if Craft.handles(entry.stage) then return Craft.settle(player, state, now, cut) end
    if Boil.handles(entry.stage) then return Boil.settle(player, state, now, cut) end
    local stove = stoveAt(entry)
    local dish = dishIn(stove, entry)
    if entry.stage == "fetching" then
        -- Progress is anything more in hand than before; the next step goes on from there.
        local count = 0
        for _, id in ipairs(entry.need or ids(entry)) do
            if player:getInventory():getItemById(id) then count = count + 1 end
        end
        if count > (entry.fetchCount or 0) then
            entry.fetchCount = count
            if state.placeFails then state.placeFails[entry.item] = nil end
            write(player, entry)
        else
            -- Practice is never worth a second try at the same food soon; a meal may be.
            state.placeFails = state.placeFails or {}
            local fails = (state.placeFails[entry.item] or 0) + 1
            state.placeFails[entry.item] = fails
            if not cut or entry.reason == "practice" or fails >= Kitchen.policy.attempts then
                skip(state)[entry.item] = now + Kitchen.policy.retryMs
                state.placeFails[entry.item] = nil
                sources[player] = nil
                write(player, nil)
            end
        end
    elseif entry.stage == "starting" then
        local on = stove and isOn(stove)
        if dish then
            -- In the stove. Lit by us, or about to be taken out again.
            -- A timed appliance answers late in multiplayer: once its command went, it is ours.
            local heat = heatOf(stove)
            local timed = heat and heat.timed
            if heat and heat.fueled then
                -- Ours only if our own light caught; in multiplayer the fire's state may come late.
                entry.stage, entry.lit = "cooking", entry.litHere or nil
                if not on and entry.litHere then entry.grace = now + Kitchen.policy.graceMs end
            else
                entry.stage, entry.lit = "cooking", (on or timed) and true or nil
                if timed and not on then entry.grace = now + Kitchen.policy.graceMs end
            end
            write(player, entry)
        else
            -- Never reached the stove, or someone else lit it first: nothing of ours to clean up.
            -- A walk the game refuses looks like an interruption too: three of those are a failure.
            state.placeFails = state.placeFails or {}
            local fails = (state.placeFails[entry.item] or 0) + 1
            state.placeFails[entry.item] = fails
            if not cut or fails >= Kitchen.policy.attempts then
                skip(state)[entry.item] = now + Kitchen.policy.retryMs
                state.placeFails[entry.item] = nil
            end
            write(player, nil)
        end
    elseif entry.stage == "finishing" then
        local left = false
        local container = stove and stove:getContainer()
        -- A ledger saved before batches has no list: everything was being taken out.
        local all = entry.all or not entry.taking
        for _, id in ipairs(entry.taking or ids(entry)) do left = left or (container and container:getItemById(id) ~= nil) end
        if all and stove and isOn(stove) then left = true end
        if left and cut then entry.cuts = (entry.cuts or 0) + 1
        elseif left then entry.tries = (entry.tries or 0) + 1
        else entry.stage, entry.tries, entry.cuts = "cooking", 0, 0 end
        entry.taking, entry.all = nil, nil
        write(player, entry)
    end
end

-- Nothing ready and nothing raw left, but food in the freezer: take a little
-- out so it thaws for a later meal. The thawing itself is the game's.
function Kitchen.thaw(player, state, now)
    if not Options.cookMeals() or Kitchen.ledger(player) then return false end
    if state.thawNext and now < state.thawNext and state.thawNext - now <= Kitchen.policy.thawMs then return false end
    local previous = state.thawNext
    state.thawNext = now + Kitchen.policy.thawMs
    local found = Kitchen.scan(player, skip(state), now)
    if #found.food > 0 or found.ready > 0 then return false end
    local waiting = {}
    for _, entry in ipairs(found.frozen) do
        -- One meal out at a time: what is thawing in a pocket comes first.
        if entry.carried then return false end
        -- Raw food only with something to cook it on.
        if entry.item:isCooked() or found.heats > 0 then waiting[#waiting + 1] = entry end
    end
    if #waiting == 0 then return false end
    local first = Kitchen.choose(waiting, player)
    local take, weight = {}, 0
    for _, entry in ipairs(waiting) do
        if #take >= Kitchen.policy.thawCount then break end
        if entry.container == first.container then
            weight = weight + entry.item:getActualWeight()
            if Capacity.room(player, player:getInventory(), weight) then take[#take + 1] = entry end
        end
    end
    if #take == 0 then return false end
    -- While the bags are being put back on the next look comes soon, not after ten
    -- minutes; a walk that could not be queued keeps the full wait.
    if held(player, state, Fetch.square(take[1])) then state.thawNext = previous; return false end
    log:event("kitchen.thaw", {"count", #take, "first", Describe.item(take[1].item)}, player)
    local queued = P.ownBatch(player, state, "kitchen", "Taking " .. Name.of(take[1].item, "item") .. " out of the freezer to thaw.", function()
        local square = Fetch.square(take[1])
        if square and not Find.reach(player, square) and not luautils.walkAdj(player, square, true) then return end
        for _, entry in ipairs(take) do Fetch.queue(player, entry) end
    end)
    if not queued then state.pending = nil end
    return queued
end

-- Cooked food that was not eaten goes into a powered fridge nearby, where it
-- keeps, instead of spoiling in a pocket.
function Kitchen.store(player, state, now)
    local data = player:getModData()
    local list = State.get(player, "Leftovers")
    if not list or Kitchen.ledger(player) or Needs.due(player, "food") or Needs.diet(player) > 0 or not Options.cookMeals() then return false end
    local inventory, items = player:getInventory(), {}
    for _, id in ipairs(list) do
        local item = inventory:getItemById(id)
        -- Cooked dishes, dishes that need no cooking, and what a dish did not use.
        if item and instanceof(item, "Food") and not item:isBurnt() and not item:isFrozen() and Fluids.harmless(item)
                and not Grid.favorite(item) then items[#items + 1] = item end
    end
    if #items == 0 then State.set(player, "Leftovers", nil); return false end
    if state.storeNext and now < state.storeNext and state.storeNext - now <= Kitchen.policy.lookMs then return false end
    state.storeNext = now + Kitchen.policy.lookMs
    -- A fridge with room for all of it, otherwise a freezer: cooked food keeps there too.
    local fridge, weight = nil, 0
    for _, item in ipairs(items) do weight = weight + item:getActualWeight() end
    local cold = Kitchen.scan(player, nil, now, true)
    for _, list in ipairs({cold.fridges, cold.freezers}) do
        for _, candidate in ipairs(list) do
            if not fridge and Capacity.room(player, candidate.container, weight) then fridge = candidate end
        end
    end
    if not fridge then return false end
    local square = fridge.square
    log:event("kitchen.store", {"count", #items, "fridge", square:getX() .. ":" .. square:getY()}, player)
    if held(player, state, square) then return false end
    local queued = P.ownBatch(player, state, "kitchen", "Putting the leftovers in the fridge.", function()
        if not Find.reach(player, square) and not luautils.walkAdj(player, square, true) then return end
        for _, item in ipairs(items) do
            local into = transfer(player, item, item:getContainer(), fridge.container)
            local valid = into.isValid
            function into:isValid()
                return (not valid or valid(self)) and fridge.container:isPowered() and Capacity.room(player, fridge.container, item)
            end
        end
    end)
    if queued then State.set(player, "Leftovers", nil) else state.pending = nil end
    return queued
end

-- Stop, death or a switch: the stove is not left burning if it can be helped.
function Kitchen.ended(player)
    local entry = Kitchen.ledger(player)
    if not entry then return nil end
    local stove = stoveAt(entry)
    if Boil.handles(entry.stage) then return Boil.ended(player, entry, stove) end
    if entry.stage == "fetching" or entry.stage == "ready" or Dish.handles(entry.stage) or Craft.handles(entry.stage) then
        Dish.forget(player); Craft.forget(player); write(player, nil); return nil
    end
    if not stove or not isOn(stove) or not entry.lit then return nil end
    if Find.reach(player, stove:getSquare()) and not player:isDead() then
        toggle(player, stove, false)
        for _, dish in ipairs(dishesIn(stove, entry)) do transfer(player, dish, stove:getContainer(), player:getInventory()) end
        return "Turning the " .. Kitchen.heatName(stove) .. " off."
    end
    return "The " .. Kitchen.heatName(stove) .. " is still on" .. (entry.name and (" with " .. entry.name .. " inside") or "") .. "."
end

-- Nobody minding a lit stove: Stop far away, a load without Autopilot, a
-- cancelled toggle, or the player busy elsewhere. Say so; never act unasked.
function Kitchen.watchdog(player, now)
    local entry = Kitchen.ledger(player)
    if not entry or player:isDead() then return end
    if watched[player] and now >= watched[player] and now - watched[player] < Kitchen.policy.unwatchedMs then return end
    if warned[player] and now >= warned[player] and now - warned[player] < Kitchen.policy.warnMs then return end
    if not entry.lit then return end
    local stove = stoveAt(entry)
    if stove and not isOn(stove) then return end
    local dish = dishIn(stove, entry)
    local heatName = stove and Kitchen.heatName(stove) or "stove"
    local detail = dish and nearBurning(dish) and (Name.of(dish, "item") .. " is about to burn on the " .. heatName .. ".")
        or ("The " .. heatName .. " is on" .. (entry.name and (" with " .. entry.name .. " inside") or "") .. " and nothing is watching it.")
    warned[player] = now
    log:headline("kitchen.unwatched", {"detail", detail}, player)
    Alerts.notice(player, "Kitchen", detail)
end

function Kitchen.install()
    Hooks.on("autopilot", "EveryOneMinute", function()
        local now = Clock.wallMs()
        for index = 0, getNumActivePlayers() - 1 do
            local player = getSpecificPlayer(index)
            if player then pcall(Kitchen.watchdog, player, now) end
        end
    end, "kitchen.watchdog")
end

-- What the Kitchen tab shows: each heat source nearby and what it needs, the
-- food the kitchen could cook, and where leftovers would keep. Plain data.
local duration = require("SecondNature/Autopilot/Clock").game

-- Everything a fire is missing, or more wood when all of it is there but not enough.
local function fireNeeds(found)
    local missing = {}
    if #found.fuel == 0 then missing[#missing + 1] = "wood" end
    local starters, petrol = #found.starters > 0, #(found.petrol or {}) > 0
    local kindle = #(found.kindling or {}) > 0 and #(found.sticks or {}) > 0
    -- Any one way to light it will do: tinder and a starter, petrol and a starter, or a notched plank and a stick.
    if not ((starters and (#found.tinder > 0 or petrol)) or kindle) then
        if #found.tinder == 0 and not petrol then missing[#missing + 1] = "paper or twigs" end
        if not starters then missing[#missing + 1] = "a lighter or matches" end
    end
    if #missing == 0 then return "more wood" end
    return table.concat(missing, ", ")
end

-- Why a heat source cannot cook: the microwave has three reasons.
local function notReady(object, heat)
    if heat.kind == "grill" then return "No propane" end
    if not object:getContainer():isPowered() then return "No power" end
    if heat.kind ~= "microwave" then return "No power" end
    local items = object:getContainer():getItems()
    for index = 0, items:size() - 1 do if Kitchen.metal(items:get(index)) then return "Metal inside" end end
    return "Shares its spot with another appliance"
end

local doing = {fetching = "Getting food for ", ready = "Getting food for ", starting = "Starting ", cooking = "Cooking ",
    finishing = "Taking out "}

local could = {}
function Kitchen.summary(player, now)
    local found = Kitchen.scan(player, nil, now)
    local usable = {}
    for _, stove in ipairs(found.stoves) do usable[stove.object] = true end
    local entry = Kitchen.ledger(player)
    local ours = entry and stoveAt(entry)
    local result = {radius = Kitchen.policy.radius, soonDays = Kitchen.policy.soonHours / 24, heats = {}, raw = #found.food, ready = found.ready, frozen = 0, soon = 0,
        fridges = #found.fridges, freezers = #found.freezers, wood = #found.fuel, tinder = #found.tinder,
        starters = #found.starters}
    for _, seen in ipairs(found.heatList) do
        local object, heat = seen.object, heatOf(seen.object)
        local state, tone
        if ours and object == ours then
            state, tone = (doing[entry.stage] or "Making ") .. (entry.name or "food"), "warn"
        elseif heat.fueled and Fire.lit(object) then
            state, tone = "Burning, " .. duration(Fire.fuel(object)) .. " of fuel left", "good"
        elseif not heat.ready(object) then
            state, tone = notReady(object, heat), "bad"
        elseif heat.on(object) then
            state, tone = "On (not Second Nature's)", "muted"
        elseif not free(object:getContainer()) then
            state, tone = "Something is already inside", "muted"
        elseif heat.fueled and not usable[object] then
            state, tone = "Not lit: needs " .. fireNeeds(found), "warn"
        elseif heat.fueled then
            state, tone = "Not lit: wood and a light at hand", "good"
        else
            state, tone = "Ready", "good"
        end
        result.heats[#result.heats + 1] = {name = Kitchen.heatName(object), state = state, tone = tone,
            fueled = heat.fueled == true, tiles = math.floor(math.sqrt(seen.distance) + 0.5)}
    end
    Sort.sort(result.heats, function(a, b) return a.tiles < b.tiles end)
    for _, item in ipairs(found.food) do
        if rotHours(item.item) <= Kitchen.policy.soonHours then result.soon = result.soon + 1 end
    end
    for _, item in ipairs(found.frozen) do
        if not item.carried then result.frozen = result.frozen + 1 end
    end
    -- What it could make now: the best plan for each recipe and the crafts it
    -- could do. Slower to work out than the rest, so looked at every ten seconds,
    -- and on its own: a failure here leaves the rest of the tab as it is.
    local cached = could[player]
    if not Options.makeSoup() then
        could[player] = nil
    elseif cached and now >= cached.at and now - cached.at < Kitchen.policy.couldMs then
        result.dishes, result.more, result.reason, result.crafts, result.moreCrafts = cached.dishes, cached.more, cached.reason, cached.crafts, cached.moreCrafts
    else
        local ok, list = pcall(function()
            local _, why, each = Dish.plan(player, found, "meal", dishHeat(found), {}, now)
            local out = {dishes = {}, crafts = {}, more = math.max(0, #each - 6), moreCrafts = 0, at = now}
            for index, plan in ipairs(each) do
                if index > 6 then break end
                out.dishes[#out.dishes + 1] = {name = Dish.title(plan.def), base = Name.of(plan.base.item, "item"), count = plan.real,
                    heat = plan.heat and Kitchen.heatName(plan.heat.object) or nil}
            end
            if #each == 0 then
                -- The one reason that ruled out most of what was there.
                local top, reason = 0, "nothing nearby fits a recipe"
                for _, pick in ipairs({{why.cold, "no free stove or grill can cook them (dishes are not cooked on a wood fire)"},
                        {why.dry, "no running water for the pot"}, {why.cooked, "what is nearby is already cooked"},
                        {why.few, "not enough ingredients for a dish"}}) do
                    if (pick[1] or 0) > top then top, reason = pick[1], pick[2] end
                end
                if why.bases == 0 then reason = "no pot, pan, bowl, bread or crust nearby"
                elseif why.ingredients == 0 then reason = "nothing nearby that a recipe takes" end
                out.reason = reason
            end
            local seen = {}
            for _, option in ipairs(Craft.options(player, found, {}, now)) do
                local name = option.def.recipe.getTranslationName and option.def.recipe:getTranslationName() or option.def.name
                if name and not seen[name] then
                    seen[name] = true
                    if #out.crafts < 6 then out.crafts[#out.crafts + 1] = name else out.moreCrafts = out.moreCrafts + 1 end
                end
            end
            return out
        end)
        if ok then
            could[player] = list
            result.dishes, result.more, result.reason, result.crafts, result.moreCrafts = list.dishes, list.more, list.reason, list.crafts, list.moreCrafts
        else
            log:detail("kitchen.could", {"error", tostring(list)}, player)
        end
    end
    return result
end
-- A setting changed: look again now.
function Kitchen.lookAgain(player) could[player] = nil end

function Kitchen.status(player, state)
    local entry = Kitchen.ledger(player)
    local notice = state and state.kitchenNotice
    if not entry then return notice and {notice = notice} or nil end
    local stove = stoveAt(entry)
    -- The slowest dish still in the stove says how long is left.
    local slowest
    local present = dishesIn(stove, entry)
    for _, dish in ipairs(present) do
        if not slowest or progress(dish) < progress(slowest) then slowest = dish end
    end
    local name = slowest and (Name.of(slowest, "item") .. (#present > 1 and (" and " .. (#present - 1) .. " more") or "")) or entry.name
    return {dish = name, progress = slowest and progress(slowest) or nil, notice = notice,
        on = stove and isOn(stove) and canHeat(stove) or nil}
end

return Kitchen
