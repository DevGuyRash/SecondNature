local Controller = require "SecondNature/Autopilot/Controller"
local Nearby = require "SecondNature/Autopilot/Nearby"
local Options = require "SecondNature/Autopilot/Options"

local function fluid(item)
    local world = item:getWorldItem()
    return (world and world:getFluidContainer()) or item:getFluidContainer()
end

local function provision(item)
    local container = fluid(item)
    return instanceof(item, "Food") or (container and not container:isEmpty())
end

local function clearProvisions(player)
    local inventory = player:getInventory()
    for i=inventory:getItems():size()-1,0,-1 do
        local item = inventory:getItems():get(i)
        if provision(item) then
            player:removeWornItem(item)
            inventory:Remove(item)
        end
    end
    local square = player:getSquare()
    for i=square:getWorldObjects():size()-1,0,-1 do
        local world = square:getWorldObjects():get(i)
        if instanceof(world, "IsoWorldInventoryObject") and provision(world:getItem()) then
            world:removeFromWorld()
            world:removeFromSquare()
        end
    end
end

local function clearLiterature(player)
    local inventory = player:getInventory()
    for i=inventory:getItems():size()-1,0,-1 do
        local item = inventory:getItems():get(i)
        if instanceof(item, "Literature") then inventory:Remove(item) end
    end
    local square = player:getSquare()
    for i=square:getWorldObjects():size()-1,0,-1 do
        local world = square:getWorldObjects():get(i)
        if instanceof(world, "IsoWorldInventoryObject") and instanceof(world:getItem(), "Literature") then
            world:removeFromWorld()
            world:removeFromSquare()
        end
    end
end

local fluidCase

local function fixtureFluidState(player, label)
    if not fluidCase then return end
    local status = Controller.status(player)
    local actions = {}
    for _, action in ipairs(ISTimedActionQueue.getTimedActionQueue(player).queue) do actions[#actions + 1] = action.Type end
    local function itemState(item)
        if not item then return "none" end
        local contents = fluid(item)
        local parent = item:getContainer()
        local bag = parent and parent:getContainingItem()
        local world = item:getWorldItem()
        return "id=" .. item:getID() .. ",amount=" .. tostring(contents and contents:getAmount())
            .. ",tainted=" .. tostring(contents and contents:isTainted())
            .. ",bag=" .. tostring(bag and bag:getID()) .. ",world=" .. tostring(world ~= nil)
    end
    print("[SecondNatureFixture] FLUIDCASE label=" .. label .. " mode=" .. fluidCase.mode
        .. " phase=" .. status.phase .. " active=" .. tostring(status.active) .. " returns=" .. status.pendingReturns
        .. " hunger=" .. player:getStats():get(CharacterStat.HUNGER) .. " thirst=" .. player:getStats():get(CharacterStat.THIRST)
        .. " source={" .. itemState(fluidCase.source) .. "} vessel={" .. itemState(fluidCase.vessel) .. "}"
        .. " sourceOrigin=" .. tostring(fluidCase.sourceBag and fluidCase.sourceBag:getID())
        .. " vesselOrigin=" .. tostring(fluidCase.vesselBag and fluidCase.vesselBag:getID())
        .. " worldUnchanged=" .. tostring(fluidCase.initialWorld and fluidCase.source:getWorldItem() == fluidCase.initialWorld)
        .. " queue=" .. table.concat(actions, ",") .. " notice=" .. tostring(status.returnNotice))
end

local function removeFixtureItem(item)
    if not item then return end
    local world = item:getWorldItem()
    if world then world:removeFromWorld(); world:removeFromSquare()
    elseif item:getContainer() then item:getContainer():Remove(item) end
end

local function scoutTargetSquare(origin)
    for _, delta in ipairs({{1,0},{-1,0},{0,1},{0,-1}}) do
        local previous = origin
        for step=1,6 do
            local square = getCell():getGridSquare(origin:getX()+delta[1]*step, origin:getY()+delta[2]*step, origin:getZ())
            if not square or not square:isFree(false) or not previous:canReachTo(square) then break end
            previous = square
            if step==6 then return square end
        end
    end
end

local scoutCase
local function startScoutCase(player, mode)
    if mode == "stop" and scoutCase then
        Controller.stop(player, "Finished the scouting journey fixture.")
        removeFixtureItem(scoutCase.item)
        scoutCase = nil
        return
    end
    if mode ~= "book" and mode ~= "fast-empty" and mode ~= "corn" then return end
    local corn = mode == "corn"
    local status, origin = Controller.status(player), player:getSquare()
    if status.active or status.pendingReturns > 0 or (not corn and player:tooDarkToRead()) then
        print("[SecondNatureFixture] SCOUTCASE_PRECONDITION need idle survivor, no loans and reading light"); return
    end
    if scoutCase then removeFixtureItem(scoutCase.item); scoutCase=nil end
    if corn then clearProvisions(player) else clearLiterature(player) end
    local target = scoutTargetSquare(origin)
    if not target then print("[SecondNatureFixture] SCOUTCASE_PRECONDITION need six clear floor tiles"); return end
    local itemType = corn and "Base.Corn" or (mode == "book" and "Base.Book" or "Base.Bag_Schoolbag")
    local item = target:AddWorldInventoryItem(itemType, 0.4, 0.4, 0)
    if mode=="fast-empty" then item:getInventory():setExplored(false) end
    Options.setSearchNearby(true)
    Nearby.invalidate(player)
    local selected = Nearby.find(player, corn and "food" or "literature", origin, Options.searchRadius(), {})
    if not selected or ((corn or mode=="book") and selected.item~=item)
            or (mode=="fast-empty" and selected.container~=item:getInventory()) then
        removeFixtureItem(item)
        print("[SecondNatureFixture] SCOUTCASE_PRECONDITION move away from competing supplies"); return
    end
    local stats = player:getStats()
    for _, key in ipairs({"HUNGER","THIRST","FATIGUE","PANIC"}) do stats:set(CharacterStat[key], 0) end
    stats:set(CharacterStat.ENDURANCE, 1)
    stats:set(CharacterStat.BOREDOM, corn and 0 or (mode=="book" and 40 or 25))
    local before
    if corn then
        local consumables = require "SecondNature/Autopilot/Consumables"
        local supplies = require "SecondNature/Autopilot/Supplies"
        stats:set(CharacterStat.HUNGER, math.max(0.16, -item:getHungerChange()+0.005))
        player:getNutrition():setCalories(1000)
        supplies.refreshNearby(player)
        local hasReplacement = false
        for _ in pairs(consumables.replacements(item)) do hasReplacement = true end
        if hasReplacement or supplies.choose(player, "food", true, {}) then
            removeFixtureItem(item)
            print("[SecondNatureFixture] SCOUTCASE_PRECONDITION need corn with no replacement and no food reachable at origin"); return
        end
        before = supplies.inventoryIDs(player)
    end
    local started,message = Controller.start(player, "meditation", false)
    if started then scoutCase = {mode=mode, item=item, origin=origin, target=target, before=before}
    else removeFixtureItem(item) end
    print("[SecondNatureFixture] SCOUTCASE mode="..mode.." started="..tostring(started).." itemID="..item:getID().." "..tostring(message))
end

local waterCase, waterProbe
local function beginWaterCase(player, mode, item, origin, source)
    local started, message = Controller.start(player, "meditation", false)
    if started then
        waterCase = {mode=mode, item=item, origin=origin, source=source, before=source:getFluidAmount()}
        print("[SecondNatureFixture] WATERCASE mode=" .. mode .. " started=true target=" .. source:getSquare():getX()
            .. "," .. source:getSquare():getY() .. " amount=" .. waterCase.before)
    else
        removeFixtureItem(item)
        print("[SecondNatureFixture] WATERCASE_PRECONDITION " .. tostring(message))
    end
end

local function mainsSource(source)
    local reservoir = source:getFluidContainer()
    return not instanceof(source, "IsoWorldInventoryObject") and not source:isTaintedWater()
        and source:getFluidAmount() == 10000 and source:getFluidCapacity() == 10000
        and not source:getUsesExternalWaterSource() and (not reservoir or reservoir:getAmount() ~= 10000)
end

local function waterPosition(square)
    return square:getX() .. "," .. square:getY()
end

local function finishWaterProbe(player)
    local probe = waterProbe
    if not probe then return end
    if player:hasTimedActions() then
        if getTimestampMs() > probe.deadline then
            waterProbe = nil
            print("[SecondNatureFixture] WATERCASE_PRECONDITION native preflight did not finish in 20 seconds")
        end
        return
    end
    local here = player:getSquare()
    local supplies = require "SecondNature/Autopilot/Supplies"
    supplies.refreshNearby(player)
    local choice = supplies.choose(player, "water", true, {})
    if probe.walkingOut then
        if here == probe.origin or here:getRoom() ~= probe.origin:getRoom()
                or not choice or not choice.source or choice.source.object ~= probe.source then
            waterProbe = nil
            print("[SecondNatureFixture] WATERCASE_PRECONDITION native walkAdjObject ended at " .. waterPosition(here)
                .. " without the intended same-room mains drink"); return
        end
        print("[SecondNatureFixture] WATERCASE_ROUTE native walkAdjObject usable endpoint=" .. waterPosition(here))
        probe.walkingOut = false
        ISTimedActionQueue.add(ISWalkToTimedAction:new(player, probe.origin))
        return
    end
    waterProbe = nil
    if here ~= probe.origin or choice then
        print("[SecondNatureFixture] WATERCASE_PRECONDITION native return missed origin or hydration is reachable there"); return
    end
    print("[SecondNatureFixture] WATERCASE_ROUTE native return reached origin=" .. waterPosition(here))
    beginWaterCase(player, "mains", nil, probe.origin, probe.source)
end

local function startWaterCase(player, mode)
    if mode == "stop" and waterCase then
        Controller.stop(player, "Finished the water journey fixture.")
        removeFixtureItem(waterCase.item)
        waterCase = nil
        return
    end
    if mode ~= "finite" and mode ~= "mains" then return end
    local status, origin = Controller.status(player), player:getSquare()
    if status.active or status.pendingReturns > 0 or player:hasTimedActions() or waterProbe then
        print("[SecondNatureFixture] WATERCASE_PRECONDITION need idle survivor and no loans"); return
    end
    if waterCase then removeFixtureItem(waterCase.item); waterCase = nil end
    clearProvisions(player)
    local item
    if mode == "finite" then
        local target = scoutTargetSquare(origin)
        if not target then print("[SecondNatureFixture] WATERCASE_PRECONDITION need six clear floor tiles"); return end
        item = target:AddWorldInventoryItem("Base.Bucket", 0.4, 0.4, 0)
        local water = fluid(item)
        water:Empty()
        water:addFluid(Fluid.Water, 5)
    end
    Options.setSearchNearby(true)
    Nearby.invalidate(player)
    local selected = Nearby.find(player, "water", origin, Options.searchRadius(), {}, mode == "finite")
    local source = selected and selected.object and selected.object:getMasterObject()
    local adjacent = require "SecondNature/Autopilot/WaterSources"
    if adjacent.choose(player, {}) or not source or (mode == "finite" and source ~= item:getWorldItem())
            or (mode == "mains" and (not origin:getRoom() or not mainsSource(source))) then
        removeFixtureItem(item)
        print("[SecondNatureFixture] WATERCASE_PRECONDITION need expected distant clean source and no adjacent water"); return
    end
    local stats = player:getStats()
    for _, key in ipairs({"HUNGER","BOREDOM","FATIGUE","PANIC"}) do stats:set(CharacterStat[key], 0) end
    stats:set(CharacterStat.ENDURANCE, 1)
    stats:set(CharacterStat.THIRST, 0.25)
    player:getNutrition():setCalories(1000)
    if mode == "finite" then beginWaterCase(player, mode, item, origin, source); return end
    local supplies = require "SecondNature/Autopilot/Supplies"
    supplies.refreshNearby(player)
    if supplies.choose(player, "water", true, {}) or getGameSpeed() ~= 1
            or not luautils.walkAdjObject(player, source, true, true) or not player:hasTimedActions() then
        print("[SecondNatureFixture] WATERCASE_PRECONDITION need normal speed, no competing hydration, and a native outbound walk"); return
    end
    waterProbe = {origin=origin, source=source, walkingOut=true, deadline=getTimestampMs()+20000}
    print("[SecondNatureFixture] WATERCASE_ROUTE probing native walkAdjObject from=" .. waterPosition(origin)
        .. " target=" .. waterPosition(source:getSquare()))
end

local function setupFluidCase(player, mode)
    if Controller.status(player).pendingReturns > 0 then
        print("[SecondNatureFixture] FLUIDCASE_PRECONDITION pending returns")
        return
    end
    Controller.stop(player, "Preparing a controlled fluid fixture.")
    if fluidCase then
        for _, name in ipairs({"source", "vessel", "sourceBag", "vesselBag"}) do removeFixtureItem(fluidCase[name]) end
        for _, item in ipairs(fluidCase.extraVessels or {}) do removeFixtureItem(item) end
    end
    clearProvisions(player)
    clearLiterature(player)
    local inventory = player:getInventory()
    for index = inventory:getItems():size() - 1, 0, -1 do
        local item = inventory:getItems():get(index)
        if fluid(item) then player:removeWornItem(item); inventory:Remove(item) end
    end
    local square = player:getSquare()
    local case = {mode = mode, extraVessels = {}}
    fluidCase = case
    if mode == "borrowed" or mode == "partial" then
        case.sourceBag = square:AddWorldInventoryItem("Base.Bag_Schoolbag", 0.2, 0.2, 0)
        case.sourceBag:setName("Fixture bulk source bag")
        case.source = case.sourceBag:getInventory():AddItem("Base.Bucket")
    elseif mode == "ground" or mode == "mixed" or mode == "tainted" or mode == "contaminate" then
        case.source = square:AddWorldInventoryItem("Base.Bucket", 0.3, 0.3, 0)
        case.initialWorld = case.source:getWorldItem()
    else case.source = inventory:AddItem("Base.Bucket") end
    local source = fluid(case.source)
    source:Empty()
    local milk = instanceItem("Base.Milk"):getFluidContainer():getPrimaryFluid()
    if mode == "mixed" then
        source:addFluid(milk, 2.5); source:addFluid(Fluid.Water, 2.5)
    elseif mode == "tainted" then
        source:addFluid(milk, 4.999); source:addFluid(FluidType.FromNameLower("taintedwater"), 0.001)
    else source:addFluid(milk, 5) end
    if mode ~= "missing" then
        if mode == "borrowed" or mode == "partial" or mode == "contaminate" then
            case.vesselBag = square:AddWorldInventoryItem("Base.Bag_Schoolbag", 0.7, 0.7, 0)
            case.vesselBag:setName("Fixture empty vessel bag")
            case.vessel = case.vesselBag:getInventory():AddItem("Base.WaterBottle")
        else case.vessel = inventory:AddItem("Base.WaterBottle") end
        fluid(case.vessel):Empty()
        if mode == "nonempty" then fluid(case.vessel):addFluid(Fluid.Water, 0.3) end
    end
    if mode == "many" then
        for index = 1, 4 do
            local item = inventory:AddItem("Base.WaterBottle")
            fluid(item):Empty(); case.extraVessels[#case.extraVessels + 1] = item
        end
    end
    local hunger, thirst = 0.2, 0.2
    if mode == "mixed" then hunger = 0.1
    elseif mode == "nonempty" then thirst = 0
    elseif mode == "partial" then hunger, thirst = 0.6, 0.6 end
    player:getStats():set(CharacterStat.HUNGER, hunger)
    player:getStats():set(CharacterStat.THIRST, thirst)
    player:getStats():set(CharacterStat.BOREDOM, 0)
    player:getStats():set(CharacterStat.FATIGUE, 0)
    player:getStats():set(CharacterStat.ENDURANCE, 1)
    player:getStats():set(CharacterStat.PANIC, 0)
    player:getNutrition():setCalories(1000)
    getPlayerLoot(0):refreshBackpacks()
    fixtureFluidState(player, "seeded")
    local report = Controller.prepare(player, true, true)
    print("[SecondNatureFixture] FLUIDCOUNTS food=" .. report.food .. " water=" .. report.water
        .. " nearbyFood=" .. report.nearbyFood .. " nearbyWater=" .. report.nearbyWater
        .. " reason=" .. tostring(report.fluidReason))
end

-- reloadcase <case>: a survivor with something to train Reloading on, and a line of what the world holds,
-- so that a stop at any phase can be judged against it (ammo, magazines, guns, in the main inventory and bags).
local function reloadState(player, label)
    local counts = {}
    local function walk(container, where)
        local list = container:getItems()
        for index = 0, list:size() - 1 do
            local item = list:get(index)
            local kind = item:getFullType()
            if instanceof(item, "HandWeapon") and item:isRanged() then
                kind = kind .. "[clip=" .. tostring(item:isContainsClip()) .. ",n=" .. tostring(item:getCurrentAmmoCount())
                    .. ",chambered=" .. tostring(item:isRoundChambered()) .. "]"
            elseif item:getMaxAmmo() and item:getMaxAmmo() > 0 then
                kind = kind .. "[n=" .. tostring(item:getCurrentAmmoCount()) .. "]"
            end
            local key = where .. ":" .. kind
            counts[key] = (counts[key] or 0) + 1
            if instanceof(item, "InventoryContainer") then walk(item:getInventory(), "bag") end
        end
    end
    walk(player:getInventory(), "main")
    local names = {}
    for key, n in pairs(counts) do names[#names + 1] = key .. "=" .. n end
    table.sort(names)
    print("[Fixture] reload " .. label .. " xp=" .. tostring(player:getXp():getXP(Perks.Reloading)) .. " level=" .. tostring(player:getPerkLevel(Perks.Reloading))
        .. " :: " .. table.concat(names, " "))
end

local function setupReloadCase(player, case)
    local inventory = player:getInventory()
    local function add(kind, n) for _ = 1, n or 1 do inventory:AddItem(kind) end end
    local function loaded(kind, count)
        local magazine = instanceItem(kind)
        magazine:setCurrentAmmoCount(count)
        inventory:AddItem(magazine)
    end
    if case == "pistol" then
        add("Base.Pistol"); loaded("Base.9mmClip", 15); loaded("Base.9mmClip", 15); add("Base.Bullets9mm", 10)
    elseif case == "revolver" then
        add("Base.Revolver"); add("Base.Bullets38", 14)
    elseif case == "revolver3" then
        -- A revolver holding 3 of its 6, and 14 loose rounds: exactly 3 must end in it, the 14 loose.
        local gun = instanceItem("Base.Revolver")
        gun:setCurrentAmmoCount(3)
        inventory:AddItem(gun)
        add("Base.Bullets38", 14)
    elseif case == "partialmag" then
        -- No bag at all: a spare magazine holding 7 and 20 loose rounds, so the surplus has to be set on the floor.
        add("Base.Pistol"); loaded("Base.9mmClip", 7); add("Base.Bullets9mm", 20)
    elseif case == "shotgun" then
        add("Base.Shotgun"); add("Base.ShotgunShells", 8)
    elseif case == "seated" or case == "seatedloaded" then
        -- The only magazine is in the gun, loaded, and the gun chambered (or, "seatedloaded", not chambered).
        local gun = instanceItem("Base.Pistol")
        gun:setContainsClip(true)
        gun:setCurrentAmmoCount(15)
        gun:setRoundChambered(case == "seated")
        inventory:AddItem(gun)
    elseif case == "drum" then
        local drum = instanceItem("Base.SecondNatureDrum100")
        inventory:AddItem(drum)
        add("Base.Bullets9mm", 150)
    elseif case == "shotgunloaded" then
        -- Shells in the tube with nothing chambered: the mod must leave it alone.
        local gun = instanceItem("Base.Shotgun")
        gun:setCurrentAmmoCount(3)
        inventory:AddItem(gun)
        add("Base.ShotgunShells", 8)
    elseif case == "bag" then
        local bag = instanceItem("Base.Bag_DuffelBag")
        inventory:AddItem(bag)
        local inner = bag:getInventory()
        inner:AddItem(instanceItem("Base.9mmClip"))
        for _ = 1, 20 do inner:AddItem("Base.Bullets9mm") end
    end
    reloadState(player, "start " .. tostring(case))
end

local function progressSnapshot(player)
    local host = SecondNature.autopilot.UI.windows[0]
    local window = host and host.window
    local status = Controller.status(player)
    for _, name in ipairs({"meditation", "yoga"}) do
        local sample = status.progress[name]
        if sample then
            print("[SecondNatureFixture] XP skill=" .. name .. " level=" .. sample.level
                .. " current=" .. sample.current .. " required=" .. sample.required
                .. " fraction=" .. sample.fraction .. " total=" .. tostring(sample.total))
        end
    end
    if window then
        print("[SecondNatureFixture] GEOMETRY x=" .. window:getX() .. " y=" .. window:getY()
            .. " width=" .. window.width .. " height=" .. window.height
            .. " bodyHeight=" .. window.body.height .. " contentHeight=" .. window.body.contentHeight
            .. " view=" .. host.view .. " mini=" .. tostring(window.mini) .. " visible=" .. tostring(window:getIsVisible()))
    end
    for _, kind in ipairs({"food", "water"}) do
        local choice = SecondNature.autopilot.Supplies.choose(player, kind, true, {})
        print("[SecondNatureFixture] CHOICE kind=" .. kind
            .. " item=" .. tostring(choice and choice.item and choice.item:getFullType())
            .. " world=" .. tostring(choice and choice.source ~= nil)
            .. " reserve=" .. tostring(choice and choice.reserve)
            .. " utility=" .. tostring(choice and choice.plan.utility)
            .. " fraction=" .. tostring(choice and choice.plan.fraction))
    end
end

local function stockSnapshot(player)
    local counts = {inventoryBooks=0, floorBooks=0, inventoryFood=0, floorFood=0,
        inventoryTools=0, floorTools=0, inventoryEmptyCans=0, floorEmptyCans=0}
    local function count(item, prefix)
        if instanceof(item, "Literature") then counts[prefix .. "Books"] = counts[prefix .. "Books"] + 1 end
        if instanceof(item, "Food") then counts[prefix .. "Food"] = counts[prefix .. "Food"] + 1 end
        if item:getFullType() == "Base.TinOpener" then counts[prefix .. "Tools"] = counts[prefix .. "Tools"] + 1 end
        if item:getFullType() == "Base.TinCanEmpty" then counts[prefix .. "EmptyCans"] = counts[prefix .. "EmptyCans"] + 1 end
        if instanceof(item, "Food") or item:getFullType() == "Base.TinOpener" or item:getFullType() == "Base.TinCanEmpty" then
            local source = item:getContainer()
            local parent = source and source:getContainingItem()
            print("[SecondNatureFixture] LOCATION type=" .. item:getFullType() .. " itemID=" .. item:getID()
                .. " containingItemID=" .. tostring(parent and parent:getID()) .. " location=" .. prefix)
        end
        local container = fluid(item)
        if container and not container:isEmpty() then
            print("[SecondNatureFixture] FLUID " .. prefix .. " type=" .. item:getFullType()
                .. " amount=" .. container:getAmount() .. " worn=" .. tostring(player:isEquipped(item)))
        end
        if instanceof(item, "Food") and item:getHungerChange() < 0 then
            counts[prefix .. "HungerRemaining"] = (counts[prefix .. "HungerRemaining"] or 0) - item:getHungerChange()
        end
        if instanceof(item, "InventoryContainer") then
            local contents = item:getInventory():getItems()
            for i=0,contents:size()-1 do count(contents:get(i), prefix) end
        end
    end
    for i=0,player:getInventory():getItems():size()-1 do count(player:getInventory():getItems():get(i), "inventory") end
    for i=0,player:getSquare():getWorldObjects():size()-1 do
        local world = player:getSquare():getWorldObjects():get(i)
        if instanceof(world, "IsoWorldInventoryObject") then count(world:getItem(), "floor") end
    end
    local host = SecondNature.autopilot.UI.windows[0]
    local window = host and host.window
    local status = Controller.status(player)
    if window then
        local shown = host.report or {}
        print("[SecondNatureFixture] WINDOW food=" .. tostring(shown.food) .. " nearbyFood=" .. tostring(shown.nearbyFood)
            .. " water=" .. tostring(shown.water) .. " nearbyWater=" .. tostring(shown.nearbyWater)
            .. " reportAgeMs=" .. tostring(getTimestampMs() - (host.reportAt or 0))
            .. " visible=" .. tostring(window:getIsVisible()) .. " range=" .. require("SecondNature/Autopilot/Preferences").range(player))
    end
    local report = Controller.prepare(player, require("SecondNature/Autopilot/Preferences").collectNearby(player), true)
    print("[SecondNatureFixture] SNAPSHOT phase=" .. status.phase .. " active=" .. tostring(status.active)
        .. " visible=" .. tostring(window and window:getIsVisible()) .. " pendingReturns=" .. tostring(status.pendingReturns)
        .. " hunger=" .. player:getStats():get(CharacterStat.HUNGER) .. " thirst=" .. player:getStats():get(CharacterStat.THIRST)
        .. " food=" .. report.food .. " nearbyFood=" .. report.nearbyFood .. " water=" .. report.water .. " nearbyWater=" .. report.nearbyWater
        .. " literature=" .. report.literature .. " nearbyLiterature=" .. report.nearbyLiterature
        .. " worldWater=" .. tostring(report.nearbyWaterSourceCount) .. " returnNotice=" .. tostring(status.returnNotice)
        .. " position=" .. player:getX() .. "," .. player:getY())
    for key,value in pairs(counts) do print("[SecondNatureFixture] STOCK " .. key .. "=" .. value) end
end

Events.OnMainMenuEnter.Add(function()
    if SecondNatureFixtureLaunched then return end
    SecondNatureFixtureLaunched = true
    require "DebugUIs/DebugScenarios"
    MainScreen.instance:setDefaultSandboxVars()
    getWorld():setGameMode(GameMode.SANDBOX)
    SandboxVars.Zombies = 6
    SandboxVars.ZombieConfig.PopulationMultiplier = 0
    SandboxVars.ZombieConfig.PopulationStartMultiplier = 0
    SandboxVars.ZombieConfig.RespawnHours = 0
    SandboxVars.MultiplierConfig.Meditation = 1000
    if SandboxVars.Yoga then SandboxVars.Yoga.YogaXPMultiplier = 5 end
    local start = {x=11778, y=6749, z=0}
    local location = getFileReader("secondnature-fixture-location.txt", false)
    if location then
        local line = location:readLine()
        location:close()
        if line then
            local x,y,z = line:match("^(%d+),(%d+),(%d+)$")
            if x then start = {x=tonumber(x),y=tonumber(y),z=tonumber(z)} end
        end
    end
    local scenario = {name = "Second Nature isolated verification", startLoc = start,
        onStart = function()
            local player = getSpecificPlayer(0)
            getCore():setOptionPauseOnFocusloss(false)
            local square = player:getSquare()
            for i=1,10 do square:AddWorldInventoryItem("Base.Crisps", 0.4, 0.4, 0) end
            for i=1,20 do square:AddWorldInventoryItem("Base.Book", 0.4, 0.4, 0) end
            for i=1,5 do
                local bottle = square:AddWorldInventoryItem("Base.WaterBottle", 0.4, 0.4, 0)
                local world = bottle and bottle:getWorldItem()
                local fluid = (world and world:getFluidContainer()) or (bottle and bottle:getFluidContainer())
                if fluid then
                    fluid:Empty()
                    fluid:addFluid(Fluid.Water, 1)
                end
            end
            player:getStats():set(CharacterStat.BOREDOM, 40)
            player:getStats():set(CharacterStat.HUNGER, 0.25)
            player:getStats():set(CharacterStat.THIRST, 0.25)
            print("[SecondNatureFixture] SEEDED " .. tostring(getCore():getVersionNumber()))
        end}
    DebugScenarios.instance = DebugScenarios:new(0, 0, 100, 100)
    DebugScenarios.instance:launchScenario(scenario)
end)

local nextReport, lastPhase, lastLevels = 0, nil, nil
local lastWaterAction
local nextFluidSample = 0
Events.OnPlayerUpdate.Add(function(player)
    if player == getSpecificPlayer(0) then
        local queue = ISTimedActionQueue.getTimedActionQueue(player).queue
        for _,action in ipairs(queue) do
            if scoutCase and scoutCase.mode == "corn" and not scoutCase.eat and action.Type == "ISEatFoodAction"
                    and (action.item == scoutCase.item or action.food == scoutCase.item)
                    and scoutCase.item:getContainer() == player:getInventory() and player:getSquare() ~= scoutCase.origin then
                scoutCase.eat = true
                print("[SecondNatureFixture] CORNACTION native ISEatFoodAction for borrowed itemID=" .. scoutCase.item:getID())
            end
            if action.Type == "ISTakeWaterAction" and action ~= lastWaterAction then
                lastWaterAction = action
                local object = action.waterObject
                if waterCase and object == waterCase.source and player:getSquare() ~= waterCase.origin then
                    waterCase.drinks = (waterCase.drinks or 0) + 1
                end
                local sprite = object and object:getSprite()
                print("[SecondNatureFixture] WATERACTION x=" .. object:getSquare():getX() .. " y=" .. object:getSquare():getY()
                    .. " sprite=" .. tostring(sprite and sprite:getName()))
            end
            if fluidCase and action.Type == "ISFluidTransferAction" and getTimestampMs() >= nextFluidSample then
                nextFluidSample = getTimestampMs() + 150
                local target = fluid(fluidCase.vessel)
                if fluidCase.mode == "contaminate" and not fluidCase.contaminated and target and target:getAmount() > 0.001 then
                    target:addFluid(FluidType.FromNameLower("taintedwater"), 0.001)
                    fluidCase.contaminated = true
                    print("[SecondNatureFixture] FLUIDCONTAMINATED vessel=" .. fluidCase.vessel:getID())
                end
                fixtureFluidState(player, "pouring")
            end
        end
    end
    if player ~= getSpecificPlayer(0) or getTimestampMs() < nextReport then return end
    nextReport = getTimestampMs() + 1000
    finishWaterProbe(player)
    local status = Controller.status(player)
    if waterCase and not waterCase.reported and (status.phase == "meditation" or status.phase == "stopped") then
        waterCase.reported = true
        local amount = waterCase.source:getFluidAmount()
        local thirst = player:getStats():get(CharacterStat.THIRST)
        local atOrigin = player:getSquare() == waterCase.origin
        local expectedReserve = waterCase.mode == "finite" and amount < waterCase.before
            or waterCase.mode == "mains" and amount == waterCase.before
        local passed = status.active and status.phase == "meditation" and atOrigin and waterCase.drinks == 1
            and thirst <= 0.01 and expectedReserve
        print("[SecondNatureFixture] WATERCASE_RESULT mode=" .. waterCase.mode .. " pass=" .. tostring(passed)
            .. " phase=" .. status.phase .. " atOrigin=" .. tostring(atOrigin) .. " drinks=" .. (waterCase.drinks or 0)
            .. " thirst=" .. thirst .. " before=" .. waterCase.before .. " after=" .. amount)
    end
    if scoutCase and scoutCase.mode == "corn" and not scoutCase.reported
            and (status.phase == "meditation" or status.phase == "stopped") then
        scoutCase.reported = true
        local supplies = require "SecondNature/Autopilot/Supplies"
        local absent = not supplies.inventoryItem(player, scoutCase.item)
        local objects = scoutCase.target:getWorldObjects()
        for index=0,objects:size()-1 do
            if objects:get(index):getItem():getID() == scoutCase.item:getID() then absent = false end
        end
        local replacements = 0
        for id in pairs(supplies.inventoryIDs(player)) do
            if not scoutCase.before[id] then replacements = replacements+1 end
        end
        local atOrigin = player:getSquare() == scoutCase.origin
        local passed = status.active and status.phase == "meditation" and atOrigin and scoutCase.eat
            and absent and replacements == 0 and status.pendingReturns == 0 and not status.returnNotice
        print("[SecondNatureFixture] SCOUTCASE_RESULT mode=corn pass=" .. tostring(passed == true)
            .. " phase=" .. status.phase .. " atOrigin=" .. tostring(atOrigin) .. " ate=" .. tostring(scoutCase.eat == true)
            .. " absent=" .. tostring(absent) .. " newItems=" .. replacements .. " pendingReturns=" .. status.pendingReturns)
    end
    local levelText = tostring(status.meditation) .. "/" .. tostring(status.yoga)
    if scoutCase and scoutCase.mode=="fast-empty" and not scoutCase.sped and status.phase=="scouting" then
        scoutCase.sped=true; setGameSpeed(4)
        print("[SecondNatureFixture] SCOUTCASE fast-forward during inspection")
    end
    if status.phase ~= lastPhase or levelText ~= lastLevels then
        lastPhase = status.phase
        lastLevels = levelText
        print("[SecondNatureFixture] STATE " .. status.phase .. " meditation=" .. tostring(status.meditation)
            .. " yoga=" .. tostring(status.yoga) .. " " .. status.message)
        if scoutCase then print("[SecondNatureFixture] SCOUTCASE phase="..status.phase.." active="..tostring(status.active)
            .." atOrigin="..tostring(player:getSquare()==scoutCase.origin).." speed="..getGameSpeed()) end
    end
    local reader = getFileReader("secondnature-fixture-command.txt", false)
    if reader then
        local line = reader:readLine()
        reader:close()
        if line and line ~= SecondNatureFixtureLastCommand then
            SecondNatureFixtureLastCommand = line
            local command = line:match("^(%S+)")
            if command == "boredom" then player:getStats():set(CharacterStat.BOREDOM, 40)
            elseif command == "hunger" then player:getStats():set(CharacterStat.HUNGER, 0.25)
            elseif command == "thirst" then player:getStats():set(CharacterStat.THIRST, 0.25)
            elseif command == "fatigue" then player:getStats():set(CharacterStat.FATIGUE, 0.65)
            elseif command == "fast" then getGameTime():setMultiplier(200)
            elseif command == "normal" then getGameTime():setMultiplier(1)
            elseif command == "stock" then stockSnapshot(player)
            elseif command == "diagnostic" then
                print("[SecondNatureFixture] INPUT mouse=" .. getMouseX() .. "," .. getMouseY()
                    .. " screen=" .. getCore():getScreenWidth() .. "x" .. getCore():getScreenHeight()
                    .. " position=" .. player:getX() .. "," .. player:getY())
            elseif command == "open" then SecondNature.autopilot.UI.open(player)
            elseif command == "tab" then SecondNature.autopilot.UI.open(player):show(line:match("^%S+%s+(%S+)"))
            elseif command == "start" then print(tostring(require("SecondNature/Autopilot/Jobs").launch(player, line:match("^%S+%s+(%S+)"), tonumber(line:match("^%S+%s+%S+%s+(%d+)")))))
            elseif command == "stopjob" then Controller.stop(player, "Fixture stop.")
            elseif command == "stat" then
                local name, amount = line:match("^%S+%s+(%S+)%s+([%d%.]+)")
                player:getStats():set(CharacterStat[name], tonumber(amount))
            elseif command == "level" then
                local amount = tonumber(line:match("^%S+%s+(%d+)"))
                for _=1,amount do player:LevelPerk(Perks.Meditation) end
                local skill = HiddenSkills.getSkill(player, "Yoga")
                skill[1] = amount
            elseif command == "mat" then
                local here = player:getSquare()
                local east = here:getE()
                for square, sprite in pairs({[here]="floors_rugs_01_52", [east]="floors_rugs_01_53"}) do
                    square:AddTileObject(IsoObject.new(getCell(), square, sprite))
                end
            elseif command == "reloadcase" then setupReloadCase(player, line:match("^%S+%s+(%S+)"))
            elseif command == "reloadstate" then reloadState(player, line:match("^%S+%s+(%S+)") or "now")
            elseif command == "watercase" then startWaterCase(player, line:match("^%S+%s+(%S+)"))
            elseif command == "scoutcase" then startScoutCase(player, line:match("^%S+%s+(%S+)"))
            elseif command == "fluidcase" then setupFluidCase(player, line:match("^%S+%s+(%S+)") or "owned")
            elseif command == "fluidstate" then fixtureFluidState(player, "requested")
            elseif command == "xpstate" then progressSnapshot(player)
            elseif command == "give" then
                local kind, count = line:match("^%S+%s+(%S+)%s*(%d*)")
                for _ = 1, tonumber(count) or 1 do player:getInventory():AddItem(kind) end
            elseif command == "clear" then clearProvisions(player); clearLiterature(player)
            elseif command == "wound" then
                player:getBodyDamage():getBodyPart(BodyPartType.ForeArm_L):setCut(true)
                player:getBodyDamage():getBodyPart(BodyPartType.ForeArm_L):setBleedingTime(20)
            elseif command == "injure" then
                -- Scripted injuries for first aid: "injure <kind> [BodyPartType]", as the game's own
                -- cheat menu sets them (ISHealthPanel.onCheatCurrentPlayer).
                local kind, where = line:match("^%S+%s+(%S+)%s*(%a*_?%a*)")
                local part = player:getBodyDamage():getBodyPart(BodyPartType[where ~= "" and where or "ForeArm_L"])
                if kind == "bleeding" then part:setCut(true); part:setBleedingTime(20)
                elseif kind == "deep" then part:generateDeepWound()
                elseif kind == "glass" then part:generateDeepShardWound()
                elseif kind == "bullet" then part:setHaveBullet(true, 0)
                elseif kind == "fracture" then part:setFractureTime(21)
                elseif kind == "infected" then part:setCut(true); part:setInfectedWound(true); part:setWoundInfectionLevel(10)
                elseif kind == "burn" then part:setBurned(); part:setNeedBurnWash(true)
                elseif kind == "scratch" then part:setScratched(true, true)
                elseif kind == "bite" then part:SetBitten(true)
                elseif kind == "dirty" then part:setBandaged(true, 0, false, "Base.Bandage"); part:setCut(true)
                elseif kind == "goodstitch" then part:setStitched(true); part:setStitchTime(45)
                elseif kind == "healedsplint" then part:setSplint(true, 2); part:setSplintItem("Base.Splint"); part:setFractureTime(0)
                elseif kind == "heal" then player:getBodyDamage():RestoreToFullHealth() end
                print("[SecondNatureFixture] INJURED " .. kind .. " " .. tostring(part:getType()))
            elseif command == "body" then
                -- What the health panel would show, part by part.
                local parts = player:getBodyDamage():getBodyParts()
                for index = 0, parts:size() - 1 do
                    local b = parts:get(index)
                    if b:HasInjury() or b:bandaged() or b:stitched() or b:getSplintFactor() > 0 or b:getFractureTime() > 0 then
                        print(string.format("[SecondNatureFixture] BODY %s bleed=%s bandaged=%s dirty=%s sterile=%s cut=%s scratch=%s deep=%s glass=%s bullet=%s stitched=%s stitchTime=%.1f fracture=%.1f splint=%.1f burn=%.1f wash=%s infected=%s alcohol=%.2f herbs=%.1f/%.1f/%.1f",
                            tostring(b:getType()), tostring(b:bleeding()), tostring(b:bandaged()), tostring(b:isBandageDirty()), tostring(b:getBandageType()),
                            tostring(b:isCut()), tostring(b:scratched()), tostring(b:deepWounded()), tostring(b:haveGlass()), tostring(b:haveBullet()),
                            tostring(b:stitched()), b:getStitchTime(), b:getFractureTime(), b:getSplintFactor(), b:getBurnTime(), tostring(b:isNeedBurnWash()),
                            tostring(b:isInfectedWound()), b:getAlcoholLevel(), b:getPlantainFactor(), b:getComfreyFactor(), b:getGarlicFactor()))
                    end
                end
                local items = {}
                local inventory = player:getInventory():getItems()
                for index = 0, inventory:size() - 1 do items[#items + 1] = inventory:get(index):getFullType() end
                print("[SecondNatureFixture] BODY inventory " .. table.concat(items, ","))
            elseif command == "work" then
                -- A row of ordinary actions nobody in Second Nature owns, like chopping a row of trees.
                local Work = ISBaseTimedAction:derive("FixtureWork")
                function Work:isValid() return true end
                function Work:perform()
                    print("[SecondNatureFixture] WORK done " .. self.number)
                    ISBaseTimedAction.perform(self)
                end
                function Work:stop()
                    print("[SecondNatureFixture] WORK stopped " .. self.number)
                    ISBaseTimedAction.stop(self)
                end
                local ticks, count = line:match("^%S+%s+(%d+)%s+(%d+)")
                for index = 1, tonumber(count) do
                    local action = ISBaseTimedAction.new(Work, player)
                    action.number, action.maxTime = index, tonumber(ticks)
                    ISTimedActionQueue.add(action)
                end
            elseif command == "zombie" then
                local dx = tonumber(line:match("^%S+%s+(%-?%d+)")) or 8
                local made = createZombie(player:getX() + dx, player:getY(), player:getZ(), nil, 0, IsoDirections.S)
                print("[SecondNatureFixture] ZOMBIE " .. tostring(made ~= nil))
            elseif command == "unzombie" then
                local list = getCell():getZombieList()
                for index = list:size() - 1, 0, -1 do
                    local zombie = list:get(index)
                    zombie:removeFromWorld(); zombie:removeFromSquare()
                end
            elseif command == "health" then player:getBodyDamage():AddGeneralHealth(tonumber(line:match("^%S+%s+(%-?%d+)")))
            elseif command == "goto" then
                local dx, dy = line:match("^%S+%s+(%-?%d+)%s+(%-?%d+)")
                player:setX(player:getX() + tonumber(dx)); player:setY(player:getY() + tonumber(dy))
            elseif command == "save" then save(true)
            elseif command == "probe" then
                -- Squares around the survivor: what is on them and how the game treats them.
                local here = player:getSquare()
                local r = tonumber(line:match("^%S+%s+(%d+)")) or 6
                for dy = -r, r do for dx = -r, r do
                    local sq = getCell():getGridSquare(here:getX()+dx, here:getY()+dy, here:getZ())
                    if sq then
                        local names = {}
                        local objects = sq:getObjects()
                        for i = 0, objects:size()-1 do
                            local o = objects:get(i)
                            local sprite = o:getSprite() and o:getSprite():getName()
                            if sprite and not sprite:find("^floors_") and not sprite:find("^blends") then names[#names+1] = sprite end
                        end
                        if #names > 0 or sq:isSolid() or sq:isSolidTrans() then
                            print(string.format("[SecondNatureFixture] SQ %d,%d stand=%s free=%s solid=%s trans=%s reach=%s room=%s %s", sq:getX(), sq:getY(),
                                tostring(sq:canStand()), tostring(sq:isFree(false)), tostring(sq:isSolid()), tostring(sq:isSolidTrans()),
                                tostring(here:canReachTo(sq)), tostring(sq:getRoom() and sq:getRoom():getName()), table.concat(names, ",")))
                        end
                    end
                end end
            elseif command == "place" then
                local dx, dy, sprite = line:match("^%S+%s+(%-?%d+)%s+(%-?%d+)%s+(%S+)")
                local here = player:getSquare()
                local sq = getCell():getGridSquare(here:getX()+tonumber(dx), here:getY()+tonumber(dy), here:getZ())
                local object = IsoObject.new(getCell(), sq, sprite)
                sq:AddTileObject(object)
                if object.createContainersFromSpriteProperties then object:createContainersFromSpriteProperties() end
                print("[SecondNatureFixture] PLACED " .. sprite .. " at " .. sq:getX() .. "," .. sq:getY() .. " container=" .. tostring(object:getContainer() ~= nil))
            elseif command == "crate" then
                -- A crate as the carpentry menu builds it: thumpable, a container, blocking its whole tile.
                local x, y = line:match("^%S+%s+(%d+)%s+(%d+)")
                local sq = getCell():getGridSquare(tonumber(x), tonumber(y), player:getZ())
                local crate = IsoThumpable.new(getCell(), sq, "carpentry_01_16", false, {})
                crate:setIsContainer(true)
                crate:setBlockAllTheSquare(true)
                crate:setIsThumpable(true)
                crate:setMaxHealth(300); crate:setHealth(300)
                sq:AddSpecialObject(crate)
                print("[SecondNatureFixture] CRATE at " .. x .. "," .. y .. " container=" .. tostring(crate:getContainer() ~= nil))
            elseif command == "window" then
                local x, y, sprite, north = line:match("^%S+%s+(%d+)%s+(%d+)%s+(%S+)%s*(%S*)")
                local sq = getCell():getGridSquare(tonumber(x), tonumber(y), player:getZ())
                local window = IsoWindow.new(getCell(), sq, getSprite(sprite), north == "north")
                sq:AddSpecialObject(window)
                print("[SecondNatureFixture] WINDOW " .. sprite .. " at " .. x .. "," .. y)
            elseif command == "remove" then
                local x, y = line:match("^%S+%s+(%d+)%s+(%d+)")
                local sq = getCell():getGridSquare(tonumber(x), tonumber(y), player:getZ())
                local objects, removed = sq:getObjects(), {}
                for i = objects:size()-1, 0, -1 do
                    local o = objects:get(i)
                    local name = o:getSprite() and o:getSprite():getName() or ""
                    if not name:find("^floors_") and not name:find("^walls_") and not name:find("^fixtures_windows") and not instanceof(o, "IsoWindow") then
                        removed[#removed+1] = name
                        sq:transmitRemoveItemFromSquare(o)
                    end
                end
                print("[SecondNatureFixture] REMOVED " .. table.concat(removed, ","))
            elseif command == "fill" then
                local x, y, kind, n = line:match("^%S+%s+(%d+)%s+(%d+)%s+(%S+)%s*(%d*)")
                local sq = getCell():getGridSquare(tonumber(x), tonumber(y), player:getZ())
                local filled = 0
                local objects = sq and sq:getObjects()
                for i = objects and objects:size()-1 or -1, 0, -1 do
                    local container = objects:get(i):getContainer()
                    if container and filled == 0 then
                        for _ = 1, tonumber(n) or 1 do container:AddItem(kind) end
                        container:setExplored(true)
                        filled = tonumber(n) or 1
                    end
                end
                print("[SecondNatureFixture] FILLED " .. tostring(filled) .. " " .. kind .. " at " .. x .. "," .. y)
            elseif command == "nofood" then
                -- Takes every food item out of the containers around the survivor.
                local here, r, removed = player:getSquare(), tonumber(line:match("^%S+%s+(%d+)")) or 10, 0
                for dy = -r, r do for dx = -r, r do
                    local sq = getCell():getGridSquare(here:getX()+dx, here:getY()+dy, here:getZ())
                    local worlds = sq and sq:getWorldObjects()
                    for i = worlds and worlds:size()-1 or -1, 0, -1 do
                        local world = worlds:get(i)
                        if instanceof(world:getItem(), "Food") then world:removeFromWorld(); world:removeFromSquare(); removed = removed + 1 end
                    end
                    local objects = sq and sq:getObjects()
                    for i = 0, objects and objects:size()-1 or -1 do
                        local object = objects:get(i)
                        for c = 0, (object.getContainerCount and object:getContainerCount() or 0) - 1 do
                            local function strip(container)
                                local items = container:getItems()
                                for k = items:size()-1, 0, -1 do
                                    local it = items:get(k)
                                    if instanceof(it, "InventoryContainer") then strip(it:getInventory()) end
                                    local fluid = it.getFluidContainer and it:getFluidContainer()
                                    if instanceof(it, "Food") or (fluid and not fluid:isEmpty()) then container:Remove(it); removed = removed + 1 end
                                end
                            end
                            strip(object:getContainerByIndex(c))
                        end
                    end
                end end
                print("[SecondNatureFixture] NOFOOD removed=" .. removed)
            elseif command == "stove" then
                -- What every stove nearby is doing, and what is cooking in it.
                local here = player:getSquare()
                for dy = -8, 8 do for dx = -8, 8 do
                    local sq = getCell():getGridSquare(here:getX()+dx, here:getY()+dy, here:getZ())
                    local objects = sq and sq:getObjects()
                    for i = 0, objects and objects:size()-1 or -1 do
                        local o = objects:get(i)
                        if instanceof(o, "IsoStove") then
                            local c, dishes = o:getContainer(), {}
                            for k = 0, c:getItems():size()-1 do
                                local it = c:getItems():get(k)
                                if instanceof(it, "Food") then
                                    dishes[#dishes+1] = string.format("%s cook=%.1f/%.1f burn=%.1f cooked=%s burnt=%s", it:getFullType(), it:getCookingTime(), it:getMinutesToCook(), it:getMinutesToBurn(), tostring(it:isCooked()), tostring(it:isBurnt()))
                                end
                            end
                            print(string.format("[SecondNatureFixture] STOVE %d,%d type=%s on=%s powered=%s temp=%.1f max=%.1f %s", sq:getX(), sq:getY(), c:getType(), tostring(o:Activated()), tostring(c:isPowered()), (c.getTemprature and c:getTemprature() or -1), o:getMaxTemperature(), table.concat(dishes, "; ")))
                        end
                    end
                end end
            elseif command == "perkxp" then
                local name = line:match("^%S+%s+(%S+)") or "Cooking"
                local perk = Perks[name]
                print("[SecondNatureFixture] PERKXP " .. name .. " level=" .. tostring(player:getPerkLevel(perk)) .. " xp=" .. tostring(player:getXp():getXP(perk)))
            elseif command == "option" then
                local id, value = line:match("^%S+%s+(%S+)%s+(%S+)")
                local parsed = value == "true" or (value ~= "false" and (tonumber(value) or value))
                print("[SecondNatureFixture] OPTION " .. id .. "=" .. tostring(require("SecondNature/Autopilot/Options").set(id, parsed)))
            elseif command == "lua" then
                -- Test fixture only: run a probe line against the live game and print what it returns.
                -- The command file ends with " #<nonce>"; that is not Lua.
                local code = line:match("^%S+%s+(.-)%s+#%d+%s*$") or line:match("^%S+%s+(.+)$")
                local chunk, failure = loadstring("local player = ...; " .. code)
                local ok, value = pcall(chunk or error, player)
                print("[SecondNatureFixture] LUA " .. tostring(chunk and ok) .. " " .. tostring(chunk and value or failure))
            elseif command == "zen" then
                local moodles = player:getModData().LSMoodles
                local value = tonumber(line:match("^%S+%s+([%d%.]+)"))
                for _, name in ipairs({"Zen", "MindfulState"}) do if moodles and moodles[name] then moodles[name].Value = value end end
                print("[SecondNatureFixture] ZEN " .. tostring(moodles and moodles.Zen and moodles.Zen.Value))
            elseif command == "rates" then
                local s = player:getStats()
                print("[SecondNatureFixture] RATES h=" .. getGameTime():getWorldAgeHours() .. " hunger=" .. s:get(CharacterStat.HUNGER)
                    .. " thirst=" .. s:get(CharacterStat.THIRST) .. " day=" .. getGameTime():getMinutesPerDay())
            elseif command == "pos" then
                print("[SecondNatureFixture] POS " .. player:getX() .. "," .. player:getY() .. " asleep=" .. tostring(player:isAsleep())
                    .. " bed=" .. tostring(player:getBedType()) .. " queue=" .. #ISTimedActionQueue.getTimedActionQueue(player).queue)
            elseif command == "staminastate" then
                local actions = {}
                for _, action in ipairs(ISTimedActionQueue.getTimedActionQueue(player).queue) do
                    actions[#actions + 1] = tostring(action.Type)
                end
                print("[SecondNatureFixture] STAMINA phase=" .. status.phase .. " mode=" .. tostring(status.mode)
                    .. " active=" .. tostring(status.active) .. " endurance=" .. player:getStats():get(CharacterStat.ENDURANCE)
                    .. " fatigue=" .. player:getStats():get(CharacterStat.FATIGUE)
                    .. " boredom=" .. player:getStats():get(CharacterStat.BOREDOM)
                    .. " queue=" .. table.concat(actions, ","))
                progressSnapshot(player)
            elseif command == "endurance" then
                local amount = tonumber(line:match("^%S+%s+([%d%.]+)"))
                if amount then player:getStats():set(CharacterStat.ENDURANCE, amount) end
            elseif command == "lowstamina" then
                clearLiterature(player)
                player:getStats():set(CharacterStat.HUNGER, 0)
                player:getStats():set(CharacterStat.THIRST, 0)
                player:getStats():set(CharacterStat.BOREDOM, 0)
                player:getStats():set(CharacterStat.FATIGUE, 0)
                player:getStats():set(CharacterStat.ENDURANCE, 0.1)
                player:getStats():set(CharacterStat.PANIC, 0)
                player:getModData().LSMoodles.Embarrassed.Value = 0
                player:getModData().LSMoodles.Embarrassed.Level = 0
                SandboxVars.Yoga.RequiresMat = false
            elseif command == "xpadd" then
                local amount = tonumber(line:match("^%S+%s+([%d%.%-]+)"))
                if amount then player:getXp():AddXPNoMultiplier(Perks.Meditation, amount) end
            elseif command == "calm" then
                player:getStats():set(CharacterStat.HUNGER, 0)
                player:getStats():set(CharacterStat.THIRST, 0)
                player:getStats():set(CharacterStat.BOREDOM, 0)
                player:getStats():set(CharacterStat.FATIGUE, 0)
                player:getStats():set(CharacterStat.ENDURANCE, 1)
                player:getStats():set(CharacterStat.PANIC, 0)
            elseif command == "medblock" then
                clearLiterature(player)
                player:getStats():set(CharacterStat.HUNGER, 0)
                player:getStats():set(CharacterStat.THIRST, 0)
                player:getStats():set(CharacterStat.BOREDOM, 40)
                player:getStats():set(CharacterStat.FATIGUE, 0)
                player:getStats():set(CharacterStat.ENDURANCE, 1)
                SandboxVars.Yoga.RequiresMat = false
            elseif command == "watermix" or command == "milkmix" then
                clearProvisions(player)
                local bucket = player:getSquare():AddWorldInventoryItem("Base.Bucket", 0.4, 0.4, 0)
                fluid(bucket):Empty()
                fluid(bucket):addFluid(Fluid.Water, 5)
                local bottle = player:getInventory():AddItem(command == "milkmix" and "Base.Milk" or "Base.WaterBottle")
                local contents = fluid(bottle)
                local milk = instanceItem("Base.Milk"):getFluidContainer():getPrimaryFluid()
                contents:Empty()
                contents:addFluid(command == "milkmix" and milk or Fluid.Water, command == "milkmix" and 1 or 0.5)
                player:getStats():set(CharacterStat.HUNGER, command == "milkmix" and 0.2 or 0)
                player:getStats():set(CharacterStat.THIRST, 0.2)
                player:getStats():set(CharacterStat.BOREDOM, 0)
                print("[SecondNatureFixture] MIX bucket=" .. bucket:getID() .. " amount=" .. fluid(bucket):getAmount()
                    .. " owned=" .. bottle:getFullType() .. " amount=" .. contents:getAmount())
                progressSnapshot(player)
            elseif command == "waterlocate" then
                local seen = {}
                for x=player:getSquare():getX()-20,player:getSquare():getX()+20 do
                    for y=player:getSquare():getY()-20,player:getSquare():getY()+20 do
                        local square = getCell():getGridSquare(x,y,player:getSquare():getZ())
                        if square then
                            for i=0,square:getObjects():size()-1 do
                                local object = square:getObjects():get(i):getMasterObject()
                                if object and not seen[object] and object:hasWater() and object:getFluidAmount() > 0 then
                                    seen[object] = true
                                    print("[SecondNatureFixture] WATERPOINT x=" .. object:getSquare():getX()
                                        .. " y=" .. object:getSquare():getY() .. " amount=" .. object:getFluidAmount()
                                        .. " tainted=" .. tostring(object:isTaintedWater())
                                        .. " sprite=" .. tostring(object:getSprite() and object:getSprite():getName()))
                                    local sink = object:getSquare()
                                    local room = sink:getRoom()
                                    if room and mainsSource(object) then
                                        for _, delta in ipairs({{1,0},{-1,0},{0,1},{0,-1}}) do
                                            for step=2,4 do
                                                local origin = getCell():getGridSquare(sink:getX()+delta[1]*step,
                                                    sink:getY()+delta[2]*step, sink:getZ())
                                                if origin and origin:getRoom() == room and origin:isFree(false) then
                                                    print("[SecondNatureFixture] WATERORIGIN candidate=" .. waterPosition(origin)
                                                        .. " sink=" .. waterPosition(sink))
                                                end
                                            end
                                        end
                                    end
                                end
                            end
                        end
                    end
                end
            elseif command == "inspectcans" then
                local supplies = require "SecondNature/Autopilot/Consumables"
                getPlayerLoot(0):refreshBackpacks()
                local containers = ISInventoryPaneContextMenu.getContainers(player)
                for i=0,containers:size()-1 do
                    local container = containers:get(i)
                    local parent = container:getContainingItem()
                    print("[SecondNatureFixture] CONTAINER type=" .. container:getType() .. " grid=" .. tostring(container:getSourceGrid())
                        .. " containingItemID=" .. tostring(parent and parent:getID()))
                    for j=0,container:getItems():size()-1 do
                        local item = container:getItems():get(j)
                        if item:getFullType() == "Base.TinnedBeans" then
                            local descriptor = supplies.inspect(player, item, true)
                            local outputTypes = {}
                            for name in pairs(descriptor.outputTypes) do outputTypes[#outputTypes+1] = name end
                            print("[SecondNatureFixture] CANPLAN food=" .. tostring(descriptor.food) .. " opening=" .. tostring(descriptor.needsOpening)
                                .. " reason=" .. tostring(descriptor.reason) .. " outputs=" .. table.concat(outputTypes, ","))
                        end
                    end
                end
            elseif command == "nostock" then
                clearProvisions(player)
                player:getStats():set(CharacterStat.HUNGER, 0.25)
                player:getStats():set(CharacterStat.THIRST, 0.25)
                player:getStats():set(CharacterStat.BOREDOM, 0)
                player:getNutrition():setCalories(0)
            elseif command == "cans" then
                clearProvisions(player)
                player:getSquare():AddWorldInventoryItem("Base.TinnedBeans", 0.2, 0.2, 0)
                player:getSquare():AddWorldInventoryItem("Base.TinOpener", 0.7, 0.7, 0)
                player:getStats():set(CharacterStat.HUNGER, 0.16)
                player:getStats():set(CharacterStat.THIRST, 0)
                player:getStats():set(CharacterStat.BOREDOM, 0)
                player:getNutrition():setCalories(0)
            elseif command == "wearable" then
                clearProvisions(player)
                local item = player:getInventory():AddItem("Base.CanteenCowboy")
                local milk = instanceItem("Base.Milk"):getFluidContainer():getPrimaryFluid()
                item:getFluidContainer():Empty()
                item:getFluidContainer():addFluid(milk, 0.9)
                player:getStats():set(CharacterStat.HUNGER, 0.25)
                player:getStats():set(CharacterStat.THIRST, 0.25)
                player:getStats():set(CharacterStat.BOREDOM, 0)
                player:getNutrition():setCalories(0)
            elseif command == "cansbags" then
                clearProvisions(player)
                local foodBag = player:getSquare():AddWorldInventoryItem("Base.Bag_Schoolbag", 0.2, 0.2, 0)
                local toolBag = player:getSquare():AddWorldInventoryItem("Base.Bag_Schoolbag", 0.7, 0.7, 0)
                foodBag:setName("Fixture food bag")
                toolBag:setName("Fixture opener bag")
                foodBag:getInventory():AddItem("Base.TinnedBeans")
                toolBag:getInventory():AddItem("Base.TinOpener")
                print("[SecondNatureFixture] SOURCES foodBagID=" .. foodBag:getID() .. " openerBagID=" .. toolBag:getID())
                player:getStats():set(CharacterStat.HUNGER, 0.16)
                player:getStats():set(CharacterStat.THIRST, 0)
                player:getStats():set(CharacterStat.BOREDOM, 0)
                player:getNutrition():setCalories(0)
            elseif command == "groundwater" then
                clearProvisions(player)
                local item = player:getSquare():AddWorldInventoryItem("Base.Bucket", 0.4, 0.4, 0)
                local water = fluid(item)
                water:Empty()
                water:addFluid(Fluid.Water, 5)
                print("[SecondNatureFixture] GROUNDBUCKET itemID=" .. item:getID() .. " amount=" .. water:getAmount())
                player:getStats():set(CharacterStat.HUNGER, 0)
                player:getStats():set(CharacterStat.THIRST, 0.25)
                player:getStats():set(CharacterStat.BOREDOM, 0)
                player:getNutrition():setCalories(1000)
            elseif command == "ownedbook" then
                local bag = player:getInventory():AddItem("Base.Bag_Schoolbag")
                bag:setName("Fixture owned book bag")
                local book = bag:getInventory():AddItem("Base.Book")
                print("[SecondNatureFixture] OWNEDBOOK bagID=" .. bag:getID() .. " bookID=" .. book:getID())
                player:getStats():set(CharacterStat.HUNGER, 0)
                player:getStats():set(CharacterStat.THIRST, 0)
                player:getStats():set(CharacterStat.BOREDOM, 40)
                player:getNutrition():setCalories(1000)
            elseif command == "bench" then
                -- Times the mod's costly paths in the live game: each run n times, ms per call.
                local function time(label, n, fn)
                    local ok, failure = pcall(fn)
                    if not ok then print("[SecondNatureFixture] BENCH " .. label .. " failed: " .. tostring(failure)); return end
                    local started = getTimestampMs()
                    for _ = 1, n do fn() end
                    local spent = getTimestampMs() - started
                    print(string.format("[SecondNatureFixture] BENCH %-22s %8.3f ms/call (%d calls, %d ms)", label, spent / n, n, spent))
                end
                local Supplies = require "SecondNature/Autopilot/Supplies"
                local NearbyScan = require "SecondNature/Autopilot/Nearby"
                local NutritionModel = require "SecondNature/Autopilot/Nutrition"
                local Hover = require "SecondNature/Autopilot/FoodHover"
                local JobList = require "SecondNature/Autopilot/Jobs"
                local radius = Options.searchRadius()
                local inventory = player:getInventory()
                local beans = inventory:getFirstType("TinnedBeans") or inventory:AddItem("Base.TinnedBeans")
                local worm = inventory:getFirstType("Worm") or inventory:AddItem("Base.Worm")
                local crisps = inventory:getFirstType("Crisps") or inventory:AddItem("Base.Crisps")
                local sock = inventory:getFirstType("Socks_Ankle") or inventory:AddItem("Base.Socks_Ankle")
                time("supplies.scan", 20, function() Supplies.scan(player, true, true) end)
                time("supplies.choose food", 20, function() Supplies.choose(player, "food", true, {}) end)
                time("nearby.scan forced", 10, function() NearbyScan.scan(player, player:getSquare(), radius, true) end)
                time("controller.status", 200, function() Controller.status(player) end)
                time("jobs.list", 50, function() JobList.list(player, Controller.status(player)) end)
                time("nutrition.project", 10, function() NutritionModel.project(NutritionModel.read(player), 60) end)
                time("hover food", 200, function() Hover.lines(player, crisps) end)
                time("hover can", 200, function() Hover.lines(player, beans) end)
                time("hover bait", 200, function() Hover.lines(player, worm) end)
                time("hover other", 1000, function() Hover.lines(player, sock) end)
                local window = SecondNature.autopilot.UI.open(player)
                for _, tab in ipairs({"now", "body", "supplies", "kitchen"}) do
                    window:show(tab)
                    time("refresh " .. tab, 20, function() window:refresh() end)
                    time("draw " .. tab, 50, function() window.window.body:prerender() end)
                end
                window:close()
            elseif command == "snapshot" then
                local scout = PZAPI.ModOptions:getOptions("SecondNature"):getOption("autopilot.searchNearby")
                print("[SecondNatureFixture] SNAPSHOT xp=" .. tostring(player:getXp():getXP(Perks.Meditation))
                    .. " yogaXP=" .. tostring(HiddenSkills.getSkill(player, "Yoga")[2])
                    .. " thirst=" .. tostring(player:getStats():get(CharacterStat.THIRST))
                    .. " range=" .. require("SecondNature/Autopilot/Preferences").range(player)
                    .. " scoutOption=" .. tostring(scout:getValue())
                    .. " scoutMods=" .. tostring(scout.element and scout.element:isSelected(1)))
            end
            print("[SecondNatureFixture] COMMAND " .. command)
        end
    end
end)
