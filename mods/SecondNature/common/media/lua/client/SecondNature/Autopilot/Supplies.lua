require "ISUI/ISInventoryPaneContextMenu"
require "TimedActions/ISInventoryTransferUtil"
require "TimedActions/ISDropWorldItemAction"
local State = require "SecondNature/Core/Data/State"
require "SecondNature/Autopilot/Keys"
local Consumables = require "SecondNature/Autopilot/Consumables"
local Diet = require "SecondNature/Autopilot/Diet"
local WaterSources = require "SecondNature/Autopilot/WaterSources"
local Fluids = require "SecondNature/Autopilot/Fluids"
local Storage = require "SecondNature/Autopilot/Storage"
local Grid = require "SecondNature/Autopilot/Grid"
local PainCare = require "SecondNature/Autopilot/PainCare"
local Wants = require "SecondNature/Autopilot/Wants"

local Handles = require "SecondNature/Autopilot/Handles"
local Supplies = {}
local Needs = require "SecondNature/Autopilot/SurvivalNeeds"
Handles.Supplies = Supplies
local refreshes = {}

local function readingHistory(player, item)
    local data = item:hasModData() and item:getModData()
    if data and data.literatureTitle then
        local last = player:getReadLiterature():get(data.literatureTitle)
        return data.literatureTitle, last and tonumber(last) or nil
    end
    local key = "item:" .. tostring(item:getID())
    local history = State.get(player, "ReadHistory")
    return key, history and history[key] or nil
end

local function readingState(player, item)
    if not instanceof(item, "Literature") or item:getBoredomChange() >= 0 then return false end
    if SkillBook[item:getSkillTrained()] or item:hasTag(ItemTag.UNINTERESTING) then return false end
    if player:hasTrait(CharacterTrait.ILLITERATE)
            and not item:hasTag(ItemTag.PICTUREBOOK) and not item:hasTag(ItemTag.PICTURE) then return false end
    local data = item:hasModData() and item:getModData()
    if data and data.literatureTitle and player:isLiteratureRead(data.literatureTitle) then return "cooldown" end
    if data and data.printMedia and player:getReadPrintMedia():contains(data.printMedia.id) then return false end
    local _, last = readingHistory(player, item)
    return last ~= nil and "reread" or "unread"
end

-- Shared by adjacent scanning and read-only wider-area discovery.
function Supplies.literatureInfo(player, item)
    local state = readingState(player, item)
    local _, last = readingHistory(player, item)
    return state, last
end

function Supplies.eligibleLiterature(player, item)
    local state = readingState(player, item)
    return state == "unread" or state == "reread"
end

-- The loot window belongs to the player: a refresh rebuilds its buttons, sorts
-- its list, and fires an event other inventory and crafting mods act on. The
-- game already refreshes it on every step and turn, and containers are live
-- objects, so looking needs none. One per new square covers a hidden window.
local staleMs, arrivalMs = 30000, 1000
local function containers(player, arriving)
    local index = player:getPlayerNum()
    local loot = getPlayerLoot(index)
    if not getPlayerInventory(index) or not loot then return nil end
    local now, square = getTimestampMs(), player:getSquare()
    local previous = refreshes[player]
    if not previous or previous.square ~= square or now < previous.time
            or now - previous.time >= (arriving and arrivalMs or staleMs) then
        loot:refreshBackpacks()
        refreshes[player] = {square = square, time = now}
    end
    return ISInventoryPaneContextMenu.getContainers(player)
end

-- Arrived somewhere, or about to use something: current contents matter, and
-- in multiplayer this is what requests them.
function Supplies.refreshNearby(player)
    return containers(player, true)
end

-- Next to the survivor, with nothing in between.
local function reachable(player, square)
    local here = player:getSquare()
    return Grid.reachable(here, square)
end

local containerSquare = Grid.containerSquare

-- Where a container is: its own square, the bag lying there, the vehicle it
-- belongs to or the body whose pockets it is. nil when none of those (a
-- vehicle that is moving or shut counts as nowhere).
local function sourceSquare(container)
    local square = containerSquare(container)
    if square then return square end
    local part = Storage.partFor(container)
    if part then
        local _, vehicleSquare = Storage.vehiclePart(part)
        return vehicleSquare
    end
    local body = Storage.corpseFor(container)
    return body and body:getSquare() or nil
end
Supplies.sourceSquare = sourceSquare

local function canCollect(player, entry)
    return entry.worldSource ~= nil or entry.owned or entry.item:getContainer() == player:getInventory()
        or player:getInventory():hasRoomFor(player, entry.item)
end

-- The rule for which volume of a skill book is worth reading, kept once, by the game's own rules
-- in ISReadABook: the skill's next level lies within the volume's levels, its pages are not all
-- read yet by this survivor (the game keeps that count per book type), and the multiplier it sets
-- is not already there. It reads a volume record, {fullType, skill, from, to, pages}, so an item
-- in the world and a volume only known from its script (Books.lua) are judged by the same code.
-- Returns what it teaches, or nil and why not.
local volumeSlots = {[1] = "maxMultiplier1", [3] = "maxMultiplier2", [5] = "maxMultiplier3", [7] = "maxMultiplier4", [9] = "maxMultiplier5"}

-- The multiplier the survivor has for the perk now (the game's own, 1 when none).
function Supplies.multiplierOf(player, perk)
    local ok, value = pcall(function() return player:getXp():getMultiplier(perk) end)
    value = ok and tonumber(tostring(value)) or 1
    -- The game applies a book's multiplier only above 1 (a few pages read are x0.15): below that there is none.
    return value > 1 and value or 1
end

function Supplies.volumeInfo(player, record)
    local trained = SkillBook and SkillBook[record.skill]
    if type(trained) ~= "table" or not trained.perk then return nil end
    local pages = record.pages
    if not pages or pages <= 0 then return nil, "no-pages" end
    local level = player:getPerkLevel(trained.perk)
    if record.from > level + 1 then return nil, "too-advanced" end
    if record.to < level + 1 then return nil, "already-past" end
    -- The survivor's own count: the game sets the book's from it before reading.
    local read = player:getAlreadyReadPages(record.fullType) or 0
    if read >= pages then return nil, "finished" end
    -- What finishing it sets (ISReadABook:new picks it by the volume's first level) against what is set now.
    local key = volumeSlots[record.from]
    local multiplier = key and tonumber(trained[key]) or nil
    local current = Supplies.multiplierOf(player, trained.perk)
    if multiplier and current >= multiplier then return nil, "multiplied" end
    local name = record.skill
    pcall(function() name = trained.perk:getName() or name end)
    local id = name
    pcall(function() id = trained.perk:getId() or id end)
    -- The XP still to earn inside its levels: what the multiplier would speed up.
    local band
    pcall(function()
        local top = trained.perk:getTotalXpForLevel(record.to)
        band = math.max(0, top - player:getXp():getXP(trained.perk))
    end)
    return {perk = trained.perk, perkId = tostring(id), skill = tostring(name), level = level, read = read, pages = pages,
        from = record.from, to = record.to, fullType = record.fullType, volume = math.floor((record.from + 1) / 2),
        multiplier = multiplier, current = current, bandXp = band}
end

-- A skill book worth reading now (see volumeInfo): nil and why not, or the book with what it teaches.
function Supplies.skillBookInfo(player, item)
    if not instanceof(item, "Literature") then return nil end
    local trained = SkillBook and SkillBook[item:getSkillTrained()]
    if type(trained) ~= "table" or not trained.perk then return nil end
    local entry, why = Supplies.volumeInfo(player, {fullType = item:getFullType(), skill = item:getSkillTrained(),
        from = item:getLvlSkillTrained(), to = item:getMaxLevelTrained(), pages = item:getNumberOfPages()})
    if entry then entry.item = item end
    return entry, why
end

-- The skill book to read next: carried, in a carried bag, or in a container or
-- on the floor within reach (no walking). Of the perks the caller prefers (filter.priority maps a
-- perk to its place in line; filter.only drops the rest), the first; then one already started, the
-- most the multiplier would save on the XP still to earn, the lowest levels, then one already in
-- hand. counts says what was passed over.
function Supplies.skillBook(player, filter)
    local counts = {seen = 0}
    if player:hasTrait(CharacterTrait.ILLITERATE) then return nil, counts, "illiterate" end
    local priority = filter and filter.priority or {}
    local inventory, visited, best = player:getInventory(), {}, nil
    local function consider(item, owned)
        local entry, why = Supplies.skillBookInfo(player, item)
        if entry == nil and why == nil then return end
        counts.seen = counts.seen + 1
        if not entry then counts[why] = (counts[why] or 0) + 1; return end
        if filter and filter.only and not priority[entry.perk] then counts.unwanted = (counts.unwanted or 0) + 1; return end
        local inHand = item:getContainer() == inventory
        if not inHand and (Grid.favorite(item) or not (owned or inventory:hasRoomFor(player, item))) then
            counts.blocked = (counts.blocked or 0) + 1
            return
        end
        entry.owned, entry.inHand = owned, inHand
        local function key(e)
            local worth = e.bandXp and e.multiplier and e.bandXp * (1 - e.current / e.multiplier) or 0
            return {priority[e.perk] or 99, e.read > 0 and 0 or 1, -worth, e.from, e.inHand and 0 or 1, e.owned and 0 or 1}
        end
        if best then
            local a, b = key(entry), key(best)
            for index = 1, #a do
                if a[index] ~= b[index] then
                    if a[index] < b[index] then best = entry end
                    return
                end
            end
            return
        end
        best = entry
    end
    local function visit(container, owned, recurse, floor)
        if not container or visited[container] then return end
        visited[container] = true
        local items = container:getItems()
        for index = 0, items:size() - 1 do
            local item = items:get(index)
            local world = floor and item:getWorldItem()
            if not floor or (world and reachable(player, world:getSquare())
                    and Storage.permitted(player, world:getSquare())) then
                consider(item, owned)
            end
            if recurse and instanceof(item, "InventoryContainer") then visit(item:getInventory(), owned, true) end
        end
    end
    visit(inventory, true, true)
    local nearby = containers(player)
    if nearby then
        for index = 0, nearby:size() - 1 do
            local container = nearby:get(index)
            local owned = container:getOutermostContainer() == inventory
            local floor = container:getType() == "floor"
            -- (Not from a vehicle: a loan from its trunk could not be named in the saved record, and so not returned after a load.)
            if owned or floor or (not Storage.partFor(container) and Storage.containerReachable(player, container, reachable(player, containerSquare(container)))
                    and Storage.permitted(player, sourceSquare(container))) then
                visit(container, owned, owned, floor)
            end
        end
    end
    return best, counts
end

local function transferCompatible(player, source, vessel)
    if not Fluids.emptyVessel(vessel.item) then return false, "A clean empty drinking vessel is needed for bulk liquids." end
    if not canCollect(player, source) or not canCollect(player, vessel) then
        return false, "Make room in your inventory for the bulk source and drinking vessel."
    end
    local fluid, target = source.description.fluid, Fluids.container(vessel.item)
    if not fluid or fluid == target then return false, "The bulk source is no longer available." end
    if not FluidContainer.CanTransfer(fluid, target)
            and not (source.description.needsOpening and source.description.openingRecipe) then
        return false, "No clean empty drinking vessel can receive this liquid."
    end
    return true
end

-- wanted: ids of registered wants (Wants.lua). Every item that satisfies one is listed
-- under result.wanted[id], with where it lies, beside what the rest of the scan reads.
local function scanSupplies(player, includeNearby, useNearbyTools, wanted)
    if useNearbyTools == nil then useNearbyTools = includeNearby end
    local wants = Wants.resolve(wanted)
    local result = {food = {}, water = {}, literature = {}, pain = {}, vessels = {}, waterSources = {}, wanted = {},
        cooldownLiterature = 0, nearbyCooldownLiterature = 0, worldFluidSourceCount = 0}
    for _, want in ipairs(wants) do result.wanted[want.id] = {} end
    local worldSources = includeNearby and WaterSources.scan(player) or {}
    result.waterSources.reason = worldSources.reason
    result.fluidReason = worldSources.reason
    local bulk, worldFluids = {}, {}
    for _, source in ipairs(worldSources) do
        if source.description.fluid then worldFluids[source.description.fluid] = true end
        if source.directDrink then
            result.waterSources[#result.waterSources + 1] = source
            result.worldFluidSourceCount = result.worldFluidSourceCount + 1
        else
            bulk[#bulk + 1] = {worldSource = source, item = source.item, owned = false, description = source.description}
        end
    end
    local inventory, visited = player:getInventory(), {}
    local nearby = includeNearby and containers(player) or nil
    local function visit(container, owned, recurse, floor)
        if not container or visited[container] then return end
        visited[container] = true
        local items = container:getItems()
        for index = 0, items:size() - 1 do
            local item = items:get(index)
            local world = floor and item:getWorldItem()
            if not floor or (world and reachable(player, world:getSquare())) then
                local entry = {item = item, owned = owned}
                local hits = #wants > 0 and Wants.matching(player, item, wants)
                for _, id in ipairs(hits or {}) do
                    local listed = result.wanted[id]
                    listed[#listed + 1] = {item = item, owned = owned, container = container, floor = floor or nil}
                end
                if PainCare.eligible(item) then
                    if owned or Storage.permitted(player, world and world:getSquare() or sourceSquare(container)) then
                        result.pain[#result.pain + 1] = entry
                    else
                        -- Seen, but not to be taken from here: said, never silently dropped.
                        result.painBlocked = (result.painBlocked or 0) + 1
                    end
                else
                    local consumable = Consumables.inspect(player, item, useNearbyTools)
                    entry.description = consumable
                    if Fluids.emptyVessel(item) and (owned or useNearbyTools) then result.vessels[#result.vessels + 1] = entry end
                    if consumable.needsVessel then
                        if not worldFluids[consumable.fluid] then bulk[#bulk + 1] = entry end
                    else
                        if consumable.food then result.food[#result.food + 1] = entry end
                        if consumable.water then result.water[#result.water + 1] = entry end
                    end
                    if Fluids.container(item) and consumable.reason and not consumable.needsVessel and not consumable.unsafeFluid then
                        result.fluidReason = result.fluidReason or consumable.reason
                    end
                    if consumable.needsOpening and consumable.reason and instanceof(item, "Food") then
                        result.openingReason = consumable.reason
                    end
                    local reading = readingState(player, item)
                    if reading == "cooldown" then
                        local key = owned and "cooldownLiterature" or "nearbyCooldownLiterature"
                        result[key] = result[key] + 1
                    elseif reading then
                        local _, last = readingHistory(player, item)
                        entry.lastRead = last
                        result.literature[#result.literature + 1] = entry
                    end
                end
            end
            if recurse and instanceof(item, "InventoryContainer") then visit(item:getInventory(), owned, true) end
        end
    end
    visit(inventory, true, true)
    if includeNearby then
        if nearby then
            for index = 0, nearby:size() - 1 do
                local container = nearby:get(index)
                local owned = container:getOutermostContainer() == inventory
                local floor = container:getType() == "floor"
                if owned or floor or Storage.containerReachable(player, container, reachable(player, containerSquare(container))) then
                    visit(container, owned, owned, floor)
                end
            end
        end
    end
    for _, source in ipairs(bulk) do
        local usable, reason
        for _, vessel in ipairs(result.vessels) do
            usable, reason = transferCompatible(player, source, vessel)
            if usable then break end
        end
        if usable then
            if source.description.food then result.food[#result.food + 1] = source end
            if source.description.water then result.water[#result.water + 1] = source end
            if source.worldSource and source.description.water then result.worldFluidSourceCount = result.worldFluidSourceCount + 1 end
        else
            reason = reason or "A clean empty drinking vessel is needed for bulk liquids."
            if source.description.water then result.waterReason = result.waterReason or reason end
            if source.description.food then result.foodReason = result.foodReason or reason end
        end
    end
    -- A reason is only shown for the need that supply would have met.
    result.waterReason = result.waterReason or result.fluidReason
    result.fluidReason = result.waterReason
    return result
end

-- Find an exact already-carried or native-accessible adjacent care item.
-- Do not request unloaded remote loot or rummage in other people's storage.
function Supplies.findCareItem(player, eligible, includeNearby)
    local main, visited, seenCount = player:getInventory(), {}, 0
    local function visit(container, depth, floor)
        if not container or visited[container] or depth > 8 then return nil end
        visited[container] = true
        local items = container:getItems()
        for i=0,items:size()-1 do
            if seenCount >= 2048 then return nil end
            seenCount = seenCount+1
            local item=items:get(i)
            if item and item:getContainer()==container then
                local world=floor and item:getWorldItem()
                local legal=not floor or (world and reachable(player,world:getSquare())
                    and Storage.permitted(player,world:getSquare()))
                if legal and not Grid.favorite(item) and eligible(item)
                        and (container==main or main:hasRoomFor(player,item)) then return item end
            end
        end
        if depth < 8 then
            for i=0,items:size()-1 do
                if seenCount >= 2048 then return nil end
                local item=items:get(i)
                if item and item:getContainer()==container and instanceof(item, "InventoryContainer") then
                    local nested=visit(item:getInventory(),depth+1,false)
                    if nested then return nested end
                end
            end
        end
    end
    local item=visit(main,0,false)
    if item or not includeNearby then return item end
    local nearby=containers(player)
    if not nearby then return nil end
    for i=0,nearby:size()-1 do
        local container=nearby:get(i)
        if container and not visited[container] then
            local floor=container:getType()=="floor"
            local square=containerSquare(container)
            if floor or (Storage.permitted(player,square)
                    and Storage.containerReachable(player,container,reachable(player,square))) then
                item=visit(container,8,floor)
                if item then return item end
            end
        end
    end
end

local rejectedItem=Needs.supplyRejected

local intakeKey={}
local function stockStamp(item)
    local fluid=Fluids.container(item)
    local effects=fluid and fluid:getProperties()
    return table.concat({item:getFullType(), tostring(item:isSealed()),
        tostring(fluid and fluid:getAmount()), tostring(fluid and fluid.getPrimaryFluid and fluid:getPrimaryFluid()),
        tostring(fluid and fluid:isTainted()), tostring(fluid and fluid:canPlayerEmpty()),
        tostring(effects and effects:getThirstChange()), tostring(effects and effects:getHungerChange()),
        tostring(instanceof(item,"Food") and item:getHungerChange()),
        tostring(instanceof(item,"Food") and item:getThirstChange())}, "|")
end

function Supplies.scoutIntakeDetails(item)
    local fluid=Fluids.container(item)
    local primary=fluid and fluid.getPrimaryFluid and fluid:getPrimaryFluid()
    local holder=item:getContainer()
    return "item="..tostring(item:getID()).." type="..tostring(item:getFullType())
        .." itemHolder="..tostring(holder and holder:getType() or "ground-or-unassigned")
        .." sealed="..tostring(item:isSealed()).." fluid="..tostring(primary or "n/a")
        .." liters="..tostring(fluid and fluid:getAmount() or "n/a")
        .." capacity="..tostring(fluid and fluid:getCapacity() or "n/a")
        .." tainted="..tostring(fluid and fluid:isTainted() or false)
end

-- This is evidence about an item on one need, not a blacklist of its crate or
-- a permanent ban: a late server receipt looks exactly like an item that did
-- nothing. Changed contents clear it at once; otherwise the wait doubles, and
-- starts longer for an item that also costs a walk.
function Supplies.rejectScoutIntake(rejected,item,kind,carried)
    rejected[intakeKey]=rejected[intakeKey] or {}
    local id=item:getID()
    local byItem=rejected[intakeKey]
    local entry=byItem[id]
    if not entry or entry.stamp~=stockStamp(item) then
        entry={stamp=stockStamp(item)}
        byItem[id]=entry
    end
    local record=entry[kind] or {count=0}
    record.count=record.count+1
    record.nextAt=getTimestampMs()+math.min(1800000,(carried and 60000 or 600000)*2^(record.count-1))
    entry[kind]=record
end

local function rejectedIntake(rejected,item,kind)
    if not item then return false end
    local evidence=rejected[intakeKey]
    local id=item:getID()
    local entry=evidence and evidence[id]
    if not entry then return false end
    if entry.stamp~=stockStamp(item) then
        evidence[id]=nil
        return false
    end
    return entry[kind]~=nil and getTimestampMs()<entry[kind].nextAt
end

local function preparationCost(player, entry)
    if entry.source then return 1 + (player:isSitOnGround() and 1 or 0) end
    local source = entry.transfer and entry.transfer.source or entry
    local description, inventory = source.description, player:getInventory()
    local cost = (entry.transfer and 2 or 1) + (description.needsOpening and 1 or 0)
    if not source.worldSource and source.item:getContainer() ~= inventory then cost = cost + 2 end
    if entry.transfer and entry.transfer.vessel.item:getContainer() ~= inventory then cost = cost + 2 end
    for _, tool in ipairs(description.returnItems or {}) do
        if tool:getContainer() ~= inventory then cost = cost + 2 end
    end
    return cost
end

local function rejectedSource(rejected, entry)
    return (entry.item and rejectedItem(rejected, entry.item:getID()))
        or (entry.worldSource and rejectedItem(rejected, entry.worldSource.object))
end

function Supplies.transferPlan(player, source, vessel, kind)
    local description, world
    if source.worldSource then
        local reason
        world, reason = WaterSources.inspect(player, source.worldSource.object, source.worldSource.part)
        if not world or world.directDrink then return nil, reason or "The bulk source is no longer available." end
        description = world.description
    else
        description = Consumables.inspect(player, source.item, source.useNearbyTools == true)
    end
    if not description.needsVessel or not description[kind] then return nil, description.reason or "This bulk source cannot restore that need." end
    local current = {worldSource = world, item = source.item, owned = source.owned, description = description,
        useNearbyTools = source.useNearbyTools}
    if world then current.item = world.item end
    local compatible, reason = transferCompatible(player, current, vessel)
    if not compatible then return nil, reason end
    local target = Fluids.container(vessel.item)
    local available = math.min(description.remainingLiters, target:getCapacity() - target:getAmount())
    local projected = Fluids.project(description, available)
    local plan = Consumables.plan(player, projected, kind)
    if not plan then return nil, "That need is already restored." end
    return {item = current.item, owned = current.owned, description = projected, plan = plan,
        transfer = {source = current, vessel = vessel, kind = kind, amount = available * plan.fraction}}
end

local function better(candidate, best, kind, critical)
    if not best then return true end
    local comparisons = {}
    if critical then comparisons[#comparisons + 1] = {candidate.plan.primary, best.plan.primary} end
    comparisons[#comparisons + 1] = {candidate.plan.utility, best.plan.utility}
    comparisons[#comparisons + 1] = {candidate.plan.secondary > 0 and 1 or 0, best.plan.secondary > 0 and 1 or 0}
    if kind == "water" then comparisons[#comparisons + 1] = {candidate.reserve, best.reserve} end
    comparisons[#comparisons + 1] = {-candidate.cost, -best.cost}
    -- Otherwise equal: do not make the survivor unhappier, then eat what will
    -- spoil first.
    if kind == "food" then
        comparisons[#comparisons + 1] = {-candidate.gloom, -best.gloom}
        comparisons[#comparisons + 1] = {-candidate.keeps, -best.keeps}
    end
    for _, comparison in ipairs(comparisons) do
        if math.abs(comparison[1] - comparison[2]) > 0.000001 then return comparison[1] > comparison[2] end
    end
    return candidate.item and best.item and candidate.item:getID() < best.item:getID() or false
end

-- Whether the kitchen may cook (read when needed: Options loads the game's settings).
local function kitchenCooks()
    local ok, options = pcall(require, "SecondNature/Autopilot/Options")
    return ok and type(options) == "table" and type(options.cookMeals) == "function" and options.cookMeals() == true
end

local function consider(player, candidate, best, kind, critical)
    -- Food kept for later is not eaten for the diet goal (Consumables.dietFor).
    if kind == "food" and Consumables.dietFor == player and candidate.item and Grid.favorite(candidate.item) then return best end
    if not candidate.plan then
        candidate.plan = Consumables.plan(player, candidate.description, kind)
        -- The diet goal decides between foods that would do about as well.
        if candidate.plan and kind == "food" and candidate.item then
            candidate.plan.utility = Diet.adjust(player, candidate.plan.utility, candidate.item)
        end
    end
    if not candidate.plan then return best end
    -- Worse than nothing (dry pasta that only makes the survivor thirstier): left
    -- for the kitchen to cook, unless hunger is critical.
    local dry = kind == "food" and not candidate.transfer and candidate.item and instanceof(candidate.item, "Food")
        and candidate.item:getThirstChange() > 0
    -- Only when the kitchen may cook it instead; with cooking off it is still food.
    local cooks = dry and kitchenCooks()
    if dry and cooks and not critical and (candidate.plan.utility or 0) <= 0 then return best end
    local reserve = candidate.transfer and candidate.transfer.source.description or candidate.description
    candidate.reserve = reserve.remainingLiters or reserve.thirstRelief * 2
    candidate.cost = preparationCost(player, candidate)
    candidate.gloom, candidate.keeps = 0, 1000
    local food = candidate.item
    if kind == "food" and food and instanceof(food, "Food") then
        candidate.gloom = math.max(0, food.getUnhappyChange and food:getUnhappyChange() or 0)
        local limit, age = food.getOffAgeMax and food:getOffAgeMax(), food.getAge and food:getAge()
        if type(limit) == "number" and type(age) == "number" then candidate.keeps = math.max(0, math.min(1000, limit - age)) end
    end
    if better(candidate, best, kind, critical) then return candidate end
    return best
end

function Supplies.chooseTransfer(player, source, kind, includeNearby, rejected)
    if rejectedSource(rejected, source) then return nil, "This bulk source was temporarily rejected." end
    local container = source.item and source.item:getContainer()
    if not includeNearby and (source.worldSource or not container or container:getOutermostContainer() ~= player:getInventory()) then
        return nil, "Adjacent supplies must be enabled to use this bulk source."
    end
    local scan, best, reason = Supplies.scan(player, includeNearby)
    local critical = player:getMoodles():getMoodleLevel(kind == "water" and MoodleType.THIRST or MoodleType.HUNGRY) >= 4
    source.useNearbyTools = includeNearby == true
    for _, vessel in ipairs(scan.vessels) do
        if not rejectedItem(rejected, vessel.item:getID()) then
            local candidate, currentReason = Supplies.transferPlan(player, source, vessel, kind)
            if candidate then best = consider(player, candidate, best, kind, critical) end
            reason = reason or currentReason
        end
    end
    if best then return best end
    return nil, reason or scan.fluidReason or "A clean empty drinking vessel is needed for bulk liquids."
end

-- The radius report can show potential donors. Admission must instead prove
-- a usable current portion. For a bulk donor the vessel must travel with us
-- or already be positively visible in the same holder (or same ground tile).
-- No loot refresh, load request, remote transfer, or inferred empty vessel.
function Supplies.scoutProbe(player,kind,rejected)
    local inventory=player:getInventory()
    local carried,byHolder=nil,{}
    local function vessels(holder,owned,ground)
        local results,visited,left={},{},256
        local function visit(container,depth)
            if visited[container] or left<=0 then return end
            visited[container]=true
            local items=container:getItems()
            for i=0,math.min(items:size(),left)-1 do
                if left<=0 then break end
                left=left-1
                local item=items:get(i)
                if item and item:getContainer()==container then
                    if not rejectedItem(rejected,item:getID()) and Fluids.emptyVessel(item) then
                        results[#results+1]={item=item,owned=owned}
                    elseif owned and depth<8 and instanceof(item,"InventoryContainer") then
                        visit(item:getInventory(),depth+1)
                    end
                end
            end
        end
        if ground then
            local objects=holder:getWorldObjects()
            for i=0,math.min(objects:size(),128)-1 do
                local object=objects:get(i)
                local item=object and object:getItem()
                if item and item:getWorldItem()==object and object:getSquare()==holder
                        and not rejectedItem(rejected,item:getID()) and Fluids.emptyVessel(item) then
                    results[#results+1]={item=item,owned=false}
                end
            end
        else visit(holder,0) end
        return results
    end
    return function(entry)
        local item,holder=entry.item,entry.container
        if not item or rejectedItem(rejected,item:getID()) or rejectedIntake(rejected,item,kind) then return false end
        if holder then
            if item:getContainer()~=holder or not holder:contains(item) then return false end
        else
            local world=item:getWorldItem()
            if not world or not entry.square or world:getSquare()~=entry.square or world:getItem()~=item then return false end
        end
        local source={item=item,owned=false}
        if not canCollect(player,source) then return false end
        if kind=="literature" then return Supplies.eligibleLiterature(player,item) end
        if kind=="pain" then return PainCare.eligible(item) end
        local want=Wants.get(kind)
        if want then
            local ok,hit=pcall(want.match,player,item)
            return ok and hit==true and not Grid.favorite(item) and not (want.base=="book" and (entry.part or holder and Storage.partFor(holder)))
        end
        local d=Consumables.inspect(player,item,false,holder)
        if not d[kind] then return false end
        if not d.needsVessel then return Consumables.plan(player,d,kind)~=nil end
        source.description=d
        local function viable(list)
            for _,v in ipairs(list) do
                if transferCompatible(player,source,v) then
                    local fc=Fluids.container(v.item)
                    local available=math.min(d.remainingLiters,fc:getCapacity()-fc:getAmount())
                    if available>0 and Consumables.plan(player,Fluids.project(d,available),kind) then return true end
                end
            end
        end
        carried=carried or vessels(inventory,true,false)
        if viable(carried) then return true end
        local key=holder or entry.square
        if not byHolder[key] then byHolder[key]=vessels(key,false,holder==nil) end
        return viable(byHolder[key])==true
    end
end

-- Read only already-replicated stock of this recalled stop; observing positive contents
-- needs no request. A container the game has explored with nothing in it is empty, on a
-- client too (world containers stream in explored, with their contents), so the stop is
-- obsolete; an unexplored one is merely unknown, not obsolete.
function Supplies.scoutedStock(player,kind,container,rejected)
    local items=container:getItems()
    local size=items:size()
    if size==0 then return false,container:isExplored() end
    local probe=Supplies.scoutProbe(player,kind,rejected)
    for i=0,math.min(size,128)-1 do
        if probe({item=items:get(i),container=container}) then return true end
    end
    return false
end

-- explain, when given, receives one line per candidate: its score or the
-- reason it was not eligible. It never changes the choice.
function Supplies.choose(player, kind, includeNearby, rejected, worldOnly, exactContainer, explain)
    if exactContainer and (not includeNearby or worldOnly) then return nil end
    local scan = Supplies.scan(player, includeNearby)
    local function note(entry, why, candidate)
        if not explain or #explain >= 8 then return end
        local plan = candidate and candidate.plan
        explain[#explain + 1] = (entry.item and (tostring(entry.item:getFullType()) .. "#" .. tostring(entry.item:getID())) or "fixture")
            .. (entry.owned and " owned" or " nearby") .. " "
            .. (why or plan and string.format("utility=%.2f relief=%.2f cost=%d", plan.utility, plan.primary, candidate.cost or 0) or "eligible")
    end
    if explain and scan.fluidReason then explain[1] = "fluids: " .. scan.fluidReason end
    if explain and scan.openingReason then explain[#explain + 1] = "opening: " .. scan.openingReason end
    local function selected(entry)
        return not exactContainer or (not entry.worldSource and entry.item and entry.item:getContainer()==exactContainer)
    end
    local best
    if kind == "pain" then
        -- Only the painkillers' own story: the general notes above are about drinks and food.
        if explain then for index = #explain, 1, -1 do explain[index] = nil end end
        if explain and (scan.painBlocked or 0) > 0 then
            explain[#explain + 1] = scan.painBlocked .. " painkillers seen where taking them is not allowed (safehouse rules, or the place is unknown)"
        end
        local inspected = false
        for _, entry in ipairs(scan.pain) do
            local blocked = not selected(entry) and "not-in-the-inspected-container"
                or rejectedItem(rejected, entry.item:getID()) and "rejected-earlier"
                or not canCollect(player, entry) and "no-room-to-carry"
                or not PainCare.eligible(entry.item) and "not-plain-painkillers"
            inspected = inspected or selected(entry)
            if blocked then
                note(entry, blocked)
            else
                note(entry, "eligible")
                if entry.owned then return entry end
                best = best or entry
            end
        end
        if explain and exactContainer and not inspected then
            explain[#explain + 1] = "no painkillers visible in the inspected container from here (not in the loot list, not reachable, or not permitted)"
        end
        return best
    end
    if kind == "literature" then
        for _, entry in ipairs(scan.literature) do
            if selected(entry) and not rejectedItem(rejected, entry.item:getID()) and canCollect(player, entry)
                    and (not best or (entry.lastRead == nil and best.lastRead ~= nil)
                        or ((entry.lastRead == nil) == (best.lastRead == nil)
                            and ((entry.lastRead or -1) < (best.lastRead or -1)
                                or (entry.lastRead == best.lastRead and entry.owned and not best.owned)))) then
                best = entry
            end
        end
        return best
    end
    local critical = player:getMoodles():getMoodleLevel(kind == "water" and MoodleType.THIRST or MoodleType.HUNGRY) >= 4
    if not worldOnly then
        for _, entry in ipairs(scan[kind]) do
            local blocked = not selected(entry) and "not-in-the-inspected-container"
                or rejectedSource(rejected, entry) and "rejected-earlier" or rejectedIntake(rejected,entry.item,kind) and "no-relief-last-time"
                or not canCollect(player, entry) and "no-room-to-carry"
            if blocked then note(entry, blocked)
            elseif entry.description.needsVessel then
                entry.useNearbyTools = includeNearby == true
                for _, vessel in ipairs(scan.vessels) do
                    if not rejectedItem(rejected, vessel.item:getID()) then
                        local candidate, reason = Supplies.transferPlan(player, entry, vessel, kind)
                        if candidate then best = consider(player, candidate, best, kind, critical) end
                        note(entry, not candidate and reason or nil, candidate)
                    end
                end
            else
                best = consider(player, entry, best, kind, critical)
                note(entry, not entry.plan and "cannot-take-a-useful-portion" or nil, entry)
            end
        end
    end
    if kind == "water" and not exactContainer then
        for _, source in ipairs(scan.waterSources) do
            if not rejectedItem(rejected, source.object) and not (source.item and rejectedItem(rejected, source.item:getID())) then
                local candidate = {source = source, description = source.description}
                best = consider(player, candidate, best, kind, critical)
                note(candidate, nil, candidate)
            end
        end
    end
    return best
end

-- The best place to fetch a want from, among what the scan sees: one entry
-- {item, items, count, container, owned, want}. A bulk want (rounds) is gathered from
-- one holder, up to limit items; anything else is a single item. Never a favourite,
-- never an item already rejected, never without room, never from where taking is not
-- allowed. exactContainer: only what that container holds (the trip's inspected one).
function Supplies.chooseWant(player, kind, includeNearby, rejected, exactContainer, limit)
    local want = Wants.get(kind)
    if not want then return nil end
    if exactContainer and not includeNearby then return nil end
    local scan = Supplies.scan(player, includeNearby, nil, {kind})
    local inventory = player:getInventory()
    local holders, order = {}, {}
    for _, entry in ipairs(scan.wanted and scan.wanted[kind] or {}) do
        local item = entry.item
        local holder = entry.container or item:getContainer()
        local legal = (not exactContainer or holder == exactContainer)
            and holder ~= inventory and not rejectedItem(rejected, item:getID()) and not Grid.favorite(item)
            and (entry.owned or Storage.permitted(player, entry.floor and item:getWorldItem() and item:getWorldItem():getSquare()
                or sourceSquare(holder)))
        if legal and (entry.owned or canCollect(player, entry)) then
            -- The loot window folds the floor of several squares into one container: each square is its own place,
            -- because what is taken from it goes back on it.
            local world = entry.floor and item:getWorldItem()
            local where = world and world:getSquare() or holder
            local group = holders[where]
            if not group then
                group = {container = holder, owned = entry.owned, items = {}, floor = entry.floor}
                holders[where], order[#order + 1] = group, group
            end
            if want.bulk then
                if #group.items < (limit or math.huge) then group.items[#group.items + 1] = item end
            elseif #group.items == 0 then group.items[1] = item end
        end
    end
    local best
    for _, group in ipairs(order) do
        -- What is carried needs no walk: first. Then the most that is in one place.
        if not best or (group.owned and not best.owned) or (group.owned == best.owned and #group.items > #best.items) then
            best = group
        end
    end
    if not best or #best.items == 0 then return nil end
    return {item = best.items[1], items = best.items, count = #best.items, container = best.container,
        owned = best.owned, floor = best.floor, want = kind}
end

-- A stock loan: so many of one full type taken from one container, to go back there as
-- the same type and count (any items of it), never as the same items. For what the game
-- recreates (rounds out of a magazine are new items), never for items whose condition matters.
function Supplies.loanStock(player, items, origin, held)
    local first = items[1]
    local loan = {fungible = true, fullType = first:getFullType(), count = #items, origin = origin, items = {first},
        original = first, before = Supplies.inventoryIDs(player), expected = {}, defer = true}
    -- The survivor's own loose ones of the type are not the loan's: a return never sends them.
    local keep, list = 0, player:getInventory():getItems()
    for index = 0, list:size() - 1 do
        local item = list:get(index)
        if item:getFullType() == loan.fullType and not Grid.favorite(item) and item:getContainer() == player:getInventory() then keep = keep + 1 end
    end
    for _, item in ipairs(items) do
        if item:getContainer() == player:getInventory() then keep = keep - 1 end
    end
    -- Rounds an earlier loan of the type still holds are not the survivor's own either.
    loan.keep = math.max(0, keep - (held or 0))
    -- The very items taken: only for noticing, as they arrive, how many have (Supplies.pollStock). What is owed is
    -- loan.count, which starts at none and follows the transfers; it is never worked out from items again, because
    -- the game replaces the item when it loads, unloads or ejects.
    loan.ids = {}
    for _, item in ipairs(items) do loan.ids[#loan.ids + 1] = item:getID() end
    loan.fetching, loan.count = loan.ids, 0
    -- Lying on the ground: it goes back by being set down on that square.
    local world = first:getWorldItem()
    if world then loan.floor = {square = world:getSquare(), x = world:getOffX(), y = world:getOffY(), z = world:getOffZ()} end
    -- A magazine goes back as the one that holds what it held (the practice put its rounds back).
    local ammo = first.getMaxAmmo and first:getMaxAmmo()
    if type(ammo) == "number" and ammo > 0 and first.getCurrentAmmoCount then
        loan.ammo = first:getCurrentAmmoCount()
        -- The survivor's own magazines of the type: the practice may swap the borrowed one for a new item, and
        -- what goes back is never one of these.
        loan.ownIds = {}
        for index = 0, list:size() - 1 do
            local item = list:get(index)
            if item:getFullType() == loan.fullType and item:getID() ~= first:getID() then loan.ownIds[#loan.ownIds + 1] = item:getID() end
        end
    end
    return loan
end

function Supplies.markRead(player, item)
    local data = item:hasModData() and item:getModData()
    if data and data.literatureTitle then return end
    local history = State.get(player, "ReadHistory") or {}
    history["item:" .. tostring(item:getID())] = getGameTime():getNightsSurvived()
    State.set(player, "ReadHistory", history)
end

local function guardStorageAction(player, action, container)
    if not (Storage.partFor(container) or Storage.corpseFor(container)) then return true end
    local function accessible()
        return Storage.containerReachable(player, container, reachable(player, containerSquare(container)))
    end
    if not accessible() then return false end
    local nativeValid = action.isValid
    action.isValid = function(self)
        return accessible() and (not nativeValid or nativeValid(self))
    end
    return true
end

function Supplies.careLoanAllowed(player, loan, worldAllowed)
    if not loan then return true end
    local origin = loan.origin
    if not origin then return false end
    if not loan.floor and origin:getOutermostContainer() == player:getInventory() then return true end
    if not worldAllowed then return false end
    if loan.floor then
        local square = loan.floor.square
        return reachable(player, square) and Storage.permitted(player, square)
    end
    local nearby = containers(player)
    if not nearby or not nearby:contains(origin) then return false end
    local part = Storage.partFor(origin)
    if part then return Storage.vehicleAccessible(player, part) end
    local square = containerSquare(origin)
    return Storage.permitted(player, square) and Storage.containerReachable(player, origin, reachable(player, square))
end

Supplies.painLoanAllowed = Supplies.careLoanAllowed

local function guardCareLoanAction(action, accessible)
    if not accessible() then return false end
    local nativeValid = action.isValid
    action.isValid = function(self)
        return accessible() and (not nativeValid or nativeValid(self))
    end
    return true
end

local function refuseMerge() return false end
local function onExactTransferComplete() end

local function exactTransfer(player, item, source, target)
    local action = ISInventoryTransferUtil.newInventoryTransferAction(player, item, source, target)
    if action.canMergeAction then
        -- Stock's merged head replaces self.item. An exact loan guard and
        -- ownership receipt belong to one item, not a batch of same-shelf moves.
        action.canMergeAction = refuseMerge
        -- Stock also rejects merging an incoming action with an onComplete.
        -- This protects our action if some other work becomes the native head.
        if action.setOnComplete and not action.onCompleteFunc then
            action:setOnComplete(onExactTransferComplete)
        end
    end
    return action
end

function Supplies.transfer(player, item, careLoan, beforeQueue)
    local source = item:getContainer()
    if source == player:getInventory() then return true end
    if not player:getInventory():hasRoomFor(player, item) then return false end
    local action = exactTransfer(player, item, source, player:getInventory())
    if action.ignoreAction then return false end
    if careLoan then
        if not guardCareLoanAction(action, function()
            if item ~= careLoan.original or item:getContainer() ~= careLoan.origin then return false end
            if careLoan.floor then
                local world = item:getWorldItem()
                if not world or world:getSquare() ~= careLoan.floor.square then return false end
            end
            return Supplies.careLoanAllowed(player, careLoan, true)
        end) then return false end
    elseif not guardStorageAction(player, action, source) then return false end
    if beforeQueue then
        if not action:isValid() or action.dontAdd then return false end
        beforeQueue()
    end
    ISTimedActionQueue.add(action)
    return true
end

-- Moves these items into the main inventory, in one run of stock transfers (the game folds
-- the neighbouring ones into a single bulk move). Returns how many were queued.
function Supplies.transferMany(player, items)
    local inventory, queued = player:getInventory(), 0
    for _, item in ipairs(items) do
        local source = item:getContainer()
        local world = item:getWorldItem()
        if world and inventory:hasRoomFor(player, item) then
            -- Lying on the ground: the game's own pick-up (the item's container is not set once it is dropped).
            ISTimedActionQueue.add(Grid.grabAction(player, item, world))
            queued = queued + 1
        elseif source and source ~= inventory and inventory:hasRoomFor(player, item) then
            local action = ISInventoryTransferUtil.newInventoryTransferAction(player, item, source, inventory)
            if not action.ignoreAction and guardStorageAction(player, action, source) then
                ISTimedActionQueue.add(action)
                queued = queued + 1
            end
        end
    end
    return queued
end

function Supplies.inventoryItem(player, item)
    return player:getInventory():getItemById(item:getID())
end

function Supplies.inventoryIDs(player)
    local ids = {}
    local items = player:getInventory():getItems()
    for index = 0, items:size() - 1 do ids[items:get(index):getID()] = true end
    return ids
end

function Supplies.newOutputs(player, before, types)
    local found = {}
    local items = player:getInventory():getItems()
    for index = 0, items:size() - 1 do
        local item = items:get(index)
        if not before[item:getID()] and types[item:getFullType()] then found[#found + 1] = item end
    end
    return found
end

function Supplies.loan(player, item)
    if item:getContainer() == player:getInventory() then return nil end
    local loan = {origin = item:getContainer(), items = {item}, original = item,
        before = Supplies.inventoryIDs(player), expected = Consumables.replacements(item), defer = true}
    local world = item:getWorldItem()
    if world then
        loan.floor = {square = world:getSquare(), x = world:getOffX(), y = world:getOffY(), z = world:getOffZ()}
    end
    return loan
end

function Supplies.watchLoan(player, loan, item)
    if not loan then return end
    loan.before = Supplies.inventoryIDs(player)
    loan.interference = nil
    loan.expected = Consumables.replacements(item)
    loan.usedItem = item
    local known = false
    for index, entry in ipairs(loan.items) do
        if entry:getID() == item:getID() then loan.items[index] = item; known = true; break end
    end
    if not known then loan.items[#loan.items + 1] = item end
end

local function expectsReplacement(types)
    for _ in pairs(types) do return true end
    return false
end

function Supplies.finishLoan(player, loan, now)
    if not loan or not loan.usedItem then return true end
    if not Supplies.inventoryItem(player, loan.usedItem) and not loan.interference then
        local replacements = Supplies.newOutputs(player, loan.before, loan.expected)
        if #replacements == 1 then loan.items[#loan.items + 1] = replacements[1]
        elseif #replacements > 1 then loan.notice = "An empty container could not be identified safely; it stays in your inventory."
        elseif now and expectsReplacement(loan.expected) then
            loan.awaitResultUntil = loan.awaitResultUntil or now + 3000
            if now < loan.awaitResultUntil then return false end
            loan.notice = "The game did not confirm an empty container; any delayed result stays in your inventory."
        end
    end
    loan.usedItem, loan.awaitResultUntil = nil, nil
    return true
end

-- Moves the owed count with the world, one completed transfer at a time: while collecting, each of the very items
-- taken that is loose in the main inventory is one more owed; while returning, each one sent that has left it is one
-- fewer. Returns whether the count changed (so it is saved).
function Supplies.pollStock(player, loan)
    if not loan.fungible then return false end
    local inventory, changed = player:getInventory(), false
    if loan.fetching then
        local arrived = 0
        for _, id in ipairs(loan.fetching) do
            local item = inventory:getItemById(id)
            if item and item:getContainer() == inventory then arrived = arrived + 1 end
        end
        if arrived ~= loan.count then loan.count, changed = arrived, true end
    end
    if loan.sent then
        loan.sentGone = loan.sentGone or {}
        for _, id in ipairs(loan.sent) do
            if not loan.sentGone[id] then
                local item = inventory:getItemById(id)
                if not item or item:getContainer() ~= inventory then
                    loan.sentGone[id] = true
                    loan.count = math.max(0, loan.count - 1)
                    loan.returnedTotal = (loan.returnedTotal or 0) + 1
                    changed = true
                end
            end
        end
    end
    return changed
end

-- The loose items of a type in the main inventory, never a favourite.
local function looseOfType(player, fullType)
    local found, list = {}, player:getInventory():getItems()
    for index = 0, list:size() - 1 do
        local item = list:get(index)
        if item:getFullType() == fullType and not Grid.favorite(item) then found[#found + 1] = item end
    end
    return found
end

-- Gives a stock loan back: as many of its items as are loose in the main inventory move
-- to its origin, one batch. What went last time is counted off first, by the items that
-- have left the main inventory. nil and a notice when it cannot go yet; complete when
-- nothing is owed.
local returnLimit, returnTries = 100, 3
local function returnStock(player, loan)
    local inventory = player:getInventory()
    Supplies.pollStock(player, loan)
    if loan.sent then
        -- The batch is over: how many of it got there, counted by the poll as each left.
        local gone = 0
        for _ in pairs(loan.sentGone or {}) do gone = gone + 1 end
        loan.tries = gone > 0 and 0 or (loan.tries or 0) + 1
        loan.sent, loan.sentGone = nil, nil
    end
    local loose = looseOfType(player, loan.fullType)
    -- What goes first: the very items that were lent, then (for a magazine, which the game recreates) one that is
    -- not among the survivor's own, then the one holding the count it held; the lowest id last of all.
    local mine, own = {}, {}
    for _, id in ipairs(loan.ids or {}) do mine[id] = true end
    for _, id in ipairs(loan.ownIds or {}) do own[id] = true end
    local function rank(item)
        if mine[item:getID()] then return 0 end
        if loan.ownIds and own[item:getID()] then return 3 end
        if loan.ammo and item:getCurrentAmmoCount() == loan.ammo then return 1 end
        return 2
    end
    table.sort(loose, function(a, b)
        local ra, rb = rank(a), rank(b)
        if ra ~= rb then return ra < rb end
        return a:getID() < b:getID()
    end)
    -- A magazine of the survivor's own is never sent in the place of the borrowed one.
    if loan.ownIds then
        local kept = {}
        for _, item in ipairs(loose) do if not own[item:getID()] then kept[#kept + 1] = item end end
        loose = kept
    end
    -- Only what came on top of the survivor's own: decided after the own are set aside.
    local owed = loan.ownIds and #loose or #loose - (loan.keep or 0)
    if loan.count <= 0 then return nil, nil, true end
    if #loose == 0 or owed <= 0 then
        loan.notice = loan.count > 0 and "The borrowed rounds are not in your inventory any more; nothing was left to return." or nil
        return nil, nil, true
    end
    if (loan.tries or 0) >= returnTries then
        loan.notice = "Borrowed supplies stay with you because their original container did not take them back."
        return nil, nil, true
    end
    local origin = loan.origin
    if loan.floor then
        if not reachable(player, loan.floor.square) then
            return nil, "Borrowed supplies stay with you because their original floor square is out of reach."
        end
        local actions, sent = {}, {}
        for index = 1, math.min(loan.count, owed, returnLimit) do
            local item = loose[index]
            local action = ISDropWorldItemAction:new(player, item, loan.floor.square, loan.floor.x, loan.floor.y, loan.floor.z, 0, false)
            action.isPlaceItem = true
            if action:isValid() then actions[#actions + 1], sent[#sent + 1] = action, item:getID() end
        end
        if #actions == 0 then return nil, "Borrowed supplies stay with you because the original floor square cannot accept them." end
        loan.sent = sent
        local rest = {}
        for index = 2, #actions do rest[#rest + 1] = actions[index] end
        return actions[1], nil, nil, rest
    end
    local owned = origin:getOutermostContainer() == inventory
    if not owned then
        local nearby = containers(player)
        if not nearby or not nearby:contains(origin)
                or not Storage.containerReachable(player, origin, reachable(player, containerSquare(origin))) then
            return nil, "Borrowed supplies stay with you because their original container is no longer reachable."
        end
    end
    if not origin:hasRoomFor(player, loose[1]) then
        return nil, "Borrowed supplies stay with you because their original container is full."
    end
    local actions, sent = {}, {}
    for index = 1, math.min(loan.count, owed, returnLimit) do
        local item = loose[index]
        local action = ISInventoryTransferUtil.newInventoryTransferAction(player, item, inventory, origin)
        if action.ignoreAction then break end
        if not owned and not guardStorageAction(player, action, origin) then
            return nil, "Borrowed supplies stay with you because the original container cannot currently accept them."
        end
        actions[#actions + 1] = action
        sent[#sent + 1] = item:getID()
    end
    if #actions == 0 then return nil, "Borrowed supplies stay with you because the original container cannot currently accept them." end
    loan.sent = sent
    local rest = {}
    for index = 2, #actions do rest[#rest + 1] = actions[index] end
    return actions[1], nil, nil, rest
end
Supplies.returnStock = returnStock

local favoriteReturnNotice = "Borrowed supplies marked as favorites stay in your inventory. Unfavorite them to allow their return."

local favorite = Grid.favorite

local function protectFavoriteReturn(action, item)
    local nativeValid = action.isValid
    action.isValid = function(self, ...)
        return not favorite(self.item or item) and nativeValid(self, ...)
    end
end

function Supplies.returnAction(player, loan)
    if loan.fungible then return returnStock(player, loan) end
    local inventory = player:getInventory()
    local origin = loan.origin
    local item, protected
    for _, candidate in ipairs(loan.items) do
        local current = Supplies.inventoryItem(player, candidate)
        if current and current:getContainer() ~= origin then
            if favorite(current) then protected = true
            else item = current; break end
        end
    end
    if not item then
        -- Native container returns silently do nothing for a favorite, and
        -- native exact placement can drop it. Don't queue either kind; leave
        -- this loan pending without blocking other loans or training.
        if protected then return nil, favoriteReturnNotice end
        return nil, nil, true
    end
    local function painReturnAllowed()
        -- Returning a borrowed bottle does not require permission to take a new dose.
        return Supplies.painLoanAllowed(player, loan, true)
    end
    if loan.pain and not painReturnAllowed() then
        return nil, "Borrowed supplies stay with you because their original source cannot currently be accessed."
    end
    if loan.floor then
        if not reachable(player, loan.floor.square) then
            return nil, "Borrowed supplies stay with you because their original floor square is out of reach."
        end
        local floor = loan.floor
        local action = ISDropWorldItemAction:new(player, item, floor.square, floor.x, floor.y, floor.z, 0, false)
        action.isPlaceItem = true
        if loan.pain and not guardCareLoanAction(action, painReturnAllowed) then
            return nil, "Borrowed supplies stay with you because their original floor square cannot be accessed."
        end
        protectFavoriteReturn(action, item)
        if not action:isValid() then return nil, "Borrowed supplies stay with you because the original floor square cannot accept them." end
        return action
    end
    local owned = origin:getOutermostContainer() == inventory
    if not owned then
        local nearby = containers(player)
        if not nearby or not nearby:contains(origin) or not Storage.containerReachable(player, origin, reachable(player, containerSquare(origin))) then
            return nil, "Borrowed supplies stay with you because their original container is no longer reachable."
        end
    end
    if not origin:hasRoomFor(player, item) then
        return nil, "Borrowed supplies stay with you because their original container is full."
    end
    local action = exactTransfer(player, item, item:getContainer(), origin)
    local guarded = not action.ignoreAction and ((loan.pain and guardCareLoanAction(action, painReturnAllowed))
        or (not loan.pain and guardStorageAction(player, action, origin)))
    if guarded then protectFavoriteReturn(action, item) end
    if not guarded or not action:isValid() then
        return nil, "Borrowed supplies stay with you because the original container cannot currently accept them."
    end
    return action
end

-- Where a walking search looks, in words: the place's own scope indoors (this building, floor or
-- room, and any nearby buildings searched too), the radius outdoors. `short` heads the Supplies
-- column; `phrase` finishes a sentence ("Known in this building, on 3 floors").
function Supplies.place(area)
    if not area or not area.radius then return nil end
    local scope = area.scope
    if not scope then
        local text = "within " .. tostring(area.radius) .. " tiles"
        return {short = "Within " .. tostring(area.radius) .. " tiles", phrase = text}
    end
    local floors = scope.floors and #scope.floors or 1
    -- Only what is counted is named: the yard and cars (outside) and other buildings, when something there is in the
    -- numbers. "This building" must not stand for a rain barrel or a shop next door.
    local yard, buildings = false, {}
    for _, name in ipairs({"food", "water", "literature", "pain", "waterSources", "unknownTargets"}) do
        for _, entry in ipairs(area[name] or {}) do
            if entry.outdoor then
                if entry.building then buildings[entry.building] = true else yard = true end
            end
        end
    end
    local others = 0
    for _ in pairs(buildings) do others = others + 1 end
    -- The heading is short (the column is narrow): the place, and a "+" when more than it is counted. The summary says what.
    local short, phrase
    if scope.mode == "room" then
        short, phrase = "This room", "in this room"
    elseif scope.mode == "floor" then
        short, phrase = "This floor", "on this floor"
    else
        short, phrase = "This building", "in this building"
        if floors > 1 then phrase = phrase .. ", on " .. floors .. " floors" end
    end
    if others > 0 then
        phrase = phrase .. ", and " .. (others == 1 and "1 nearby building" or (others .. " nearby buildings"))
    end
    if yard then phrase = phrase .. ", and the yard or cars outside" end
    if yard or others > 0 then short = short .. " +" end
    return {short = short, phrase = phrase}
end

function Supplies.report(player, includeNearby, collectNearby, area, collectArea)
    if collectNearby == nil then collectNearby = includeNearby end
    local scan = Supplies.scan(player, includeNearby, collectNearby)
    local adjacent = {food=0, water=0, literature=0, pain=0}
    local adjacentWater = {}
    for _, kind in ipairs({"food", "water", "literature", "pain"}) do
        for _, entry in ipairs(scan[kind]) do
            if not entry.owned then adjacent[kind] = adjacent[kind] + 1 end
            if kind == "water" and entry.item then adjacentWater[entry.item] = true end
        end
    end
    for _, source in ipairs(scan.waterSources) do
        if not source.item or not adjacentWater[source.item] then adjacent.water = adjacent.water + 1 end
    end
    if area then
        for _, kind in ipairs({"food", "water", "literature", "pain"}) do
            local entries = {}
            for _, entry in ipairs(scan[kind]) do if entry.owned then entries[#entries + 1] = entry end end
            for _, entry in ipairs(area[kind] or {}) do entries[#entries + 1] = entry end
            scan[kind] = entries
        end
        scan.waterSources = area.waterSources
        scan.worldFluidSourceCount = #area.waterSources
        scan.nearbyCooldownLiterature = area.cooldownLiterature or 0
    end
    local report = {food = 0, water = 0, literature = 0, nearbyFood = 0, nearbyWater = 0,
        nearbyLiterature = 0, pain = 0, nearbyPain = 0, adjacentPain = adjacent.pain,
        unreadLiterature = 0, rereadLiterature = 0,
        nearbyUnreadLiterature = 0, nearbyRereadLiterature = 0, warnings = {}}
    if area then
        report.radius, report.containerCount = area.radius, area.containerCount
        report.place = Supplies.place(area)
        report.unknownContainers, report.unloadedSquares = #area.unknownTargets, area.unloadedSquares
        if (area.potentialBulk or 0) > 0 then
            report.warnings[#report.warnings + 1] = tostring(area.potentialBulk)
                .. " known bulk liquid source(s) need a compatible empty vessel. Counts are potential supplies; care rechecks prerequisites at the source."
        end
        if report.unknownContainers > 0 then
            report.warnings[#report.warnings + 1] = tostring(report.unknownContainers)
                .. " container(s) have uninspected or unconfirmed contents. Counts show known supplies, not a guarantee of access."
        end
        -- Unloaded squares outside count only where the survivor would go: not with outdoor trips never, from inside.
        local ok, Outdoors = pcall(require, "SecondNature/Autopilot/Outdoors")
        local ignoreOutside = ok and type(Outdoors) == "table" and Outdoors.settings().trips == "never"
            and player:getSquare() and Outdoors.insidePlace(player:getSquare())
        local unloaded = report.unloadedSquares - (ignoreOutside and (area.unloadedOutside or 0) or 0)
        if unloaded > 0 then
            report.warnings[#report.warnings + 1] = "Part of the search area is not loaded; those supplies are unknown."
        end
    end
    report.cooldownLiterature, report.nearbyCooldownLiterature = scan.cooldownLiterature, scan.nearbyCooldownLiterature
    report.openingReason = scan.openingReason
    report.fluidReason = scan.fluidReason
    report.foodReason = scan.foodReason or scan.openingReason
    report.nearbyWaterSourceCount = scan.worldFluidSourceCount
    report.waterSourceReason = scan.waterSources.reason
    local nearbyKeys = {food = "nearbyFood", water = "nearbyWater", literature = "nearbyLiterature", pain = "nearbyPain"}
    for _, kind in ipairs({"food", "water", "literature", "pain"}) do
        for _, entry in ipairs(scan[kind]) do
            local key = entry.owned and kind or nearbyKeys[kind]
            report[key] = report[key] + 1
            if kind == "literature" then
                local typeKey = entry.lastRead and "rereadLiterature" or "unreadLiterature"
                if not entry.owned then typeKey = entry.lastRead and "nearbyRereadLiterature" or "nearbyUnreadLiterature" end
                report[typeKey] = report[typeKey] + 1
            end
        end
    end
    local portableWater = {}
    for _, entry in ipairs(scan.water) do if entry.item then portableWater[entry.item] = true end end
    for _, source in ipairs(scan.waterSources) do
        if not source.item or not portableWater[source.item] then report.nearbyWater = report.nearbyWater + 1 end
    end
    local allowed = area and not collectArea and adjacent
        or {food=report.nearbyFood, water=report.nearbyWater, literature=report.nearbyLiterature}
    local usableFood = report.food + (collectNearby and allowed.food or 0)
    local usableWater = report.water + (collectNearby and allowed.water or 0)
    local usableLiterature = report.literature + (collectNearby and allowed.literature or 0)
    if area and not collectArea then
        report.warnings[#report.warnings + 1] = "Care trips are off. Distant known stock is shown but will not be used."
    end
    if includeNearby and not collectNearby then report.warnings[#report.warnings + 1] = "Nearby stock is visible, but collection is off. Enable it or move supplies into your inventory." end
    local foodWarning
    if usableFood == 0 then
        foodWarning = report.foodReason or "Bring safe food or a nourishing drink. Opening tools must be available for sealed food."
        report.warnings[#report.warnings + 1] = foodWarning
    end
    if usableWater == 0 then
        local waterWarning = scan.fluidReason or report.waterSourceReason or "Bring safe water or another safe hydrating drink, or enable a reachable clean-water source."
        if waterWarning ~= foodWarning then report.warnings[#report.warnings + 1] = waterWarning end
    end
    if usableLiterature == 0 then
        report.warnings[#report.warnings + 1] = scan.cooldownLiterature + scan.nearbyCooldownLiterature > 0
            and "Available literature was read too recently. The native reread cooldown must expire; unread literature or yoga can help now."
            or "Bring boredom-reducing literature that is unread or past the game's reread cooldown. Yoga can also help."
    end
    if player:tooDarkToRead() then report.warnings[#report.warnings + 1] = "It is too dark to read here. Use a lit training spot." end
    local lines = {string.format("In your inventory: %d food, %d hydrating drinks, %d useful literature.", report.food, report.water, report.literature)}
    if includeNearby then
        local scope = report.place and ("Known " .. report.place.phrase) or "Within adjacent loot range"
        lines[#lines + 1] = string.format("%s: %d food, %d drinks, %d literature.", scope, report.nearbyFood, report.nearbyWater, report.nearbyLiterature)
        lines[#lines + 1] = "Borrowed supplies and their empty containers are returned to their original reachable source."
    end
    for _, warning in ipairs(report.warnings) do lines[#lines + 1] = warning end
    lines[#lines + 1] = "Unread literature is used first, then eligible rereads from oldest to newest. Native cooldowns still apply."
    report.message = table.concat(lines, "\n")
    return report
end

-- One scan is one batch for Consumables: what every item in it shares is looked up once.
function Supplies.scan(...)
    if Consumables.scan then return Consumables.scan(scanSupplies, ...) end
    return scanSupplies(...)
end

return Supplies
