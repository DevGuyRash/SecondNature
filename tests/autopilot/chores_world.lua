-- The game where 0.29.0's chores touch it, on top of tests/autopilot/roam_game.lua's ground: plants as the client farming system lists them and
-- the farming actions; designated animal zones, their animals and hutches and the animal actions; water objects, the wash; TVs and
-- radios, recorded media and the media XP a playing line pays. The numbers are the installed game's (worked out in the comments and
-- checked against its files by tests/autopilot/stock_stations_chores.lua): a harvest pays its owner health / 2 + 25 Farming XP, 1 to 100
-- (SFarmingSystem.gainXp); a water use is 0.2 litres and 10 points (ISWaterPlantAction, ZomboidGlobals); a cure use takes 10 plus
-- the Farming level off (SPlantGlobalObject); a hand watering pours 0.05 litres a tick for 2 Animal Care XP (ISGiveWaterToAnimal);
-- an egg from a nest box pays 1 (ISHutchGrabEgg); a wash takes ceil(4 + 3 x blood + dirt) litres (ISWashClothing.GetRequiredWater);
-- a media line pays 50 x its amount below LevelForMediaXPCutoff, once (ISRadioInteractions). With the game's media directory given,
-- the installed ISRadioInteractions.lua pays the media XP instead of the transcription below.
local CW = {}

local function list(items)
    return {size = function() return #items end, get = function(_, index) return items[index + 1] end,
        isEmpty = function() return #items == 0 end,
        contains = function(_, value) for _, item in ipairs(items) do if item == value then return true end end return false end}
end

-- A fluid container: water (or tainted water, or milk) in litres up to a capacity.
function CW.fluid(amount, capacity, kind)
    local f = {amount = amount or 0, capacity = capacity or 8, kind = kind or "Water"}
    function f:getAmount() return self.amount end
    function f:getCapacity() return self.capacity end
    function f:isEmpty() return self.amount <= 0 end
    function f:adjustAmount(value) self.amount = math.max(0, value) end
    function f:getPrimaryFluid() if self.amount <= 0 then return nil end local kind = self.kind; return {getFluidTypeString = function() return kind end} end
    return f
end

function CW.install(T, W, G, media)
    local function noop() end
    CW.T, CW.G = T, G
    CharacterStat.HUNGER, CharacterStat.THIRST = "HUNGER", "THIRST"
    Perks.Farming = {name = "Farming", getName = function() return "Farming" end}
    Perks.Husbandry = {name = "Husbandry", getName = function() return "Animal Care" end}
    Perks.Cooking = {name = "Cooking", getName = function() return "Cooking" end}
    Perks.Electricity = {name = "Electricity", getName = function() return "Electrical" end}
    ItemTag.SHEAR, ItemTag.IS_CUTTING, ItemTag.BREAK_WHEN_WET = "shear", "cutting", "breakwhenwet"
    SandboxVars.LevelForMediaXPCutoff = 3
    W.seasons, W.month, W.others = false, 5, {}
    local clock = getGameTime
    function getGameTime()
        local base = clock()
        base.getMonth = function() return W.month - 1 end
        base.getMultiplier = function() return 1 end
        return base
    end
    function getSandboxOptions()
        return {getOptionByName = function(_, name) return {getValue = function() return name == "PlantGrowingSeasons" and W.seasons end} end}
    end
    -- Other players (a server): VehicleWork.near reads them.
    function getOnlinePlayers() return list(W.others) end
    -- What the game drops from the hands before some actions (ISEquipWeaponAction.lua): here, an item marked heavy.
    function isForceDropHeavyItem(item) return item ~= nil and item.heavy == true end
    function isServer() return false end

    -- ------------------------------------------------------------ farming
    W.plants = {}
    local dead = {dead = true, rotten = true, destroyed = true, harvested = true}
    local system = {}
    function system:getLuaObjectCount() return #W.plants end
    function system:getLuaObjectByIndex(index) return W.plants[index] end
    function system:getLuaObjectAt(x, y, z)
        for _, plant in ipairs(W.plants) do if plant.x == x and plant.y == y and plant.z == z and W.loadedAt(x, y, z) then return plant end end
    end
    function system:getLuaObjectOnSquare(square) return self:getLuaObjectAt(square:getX(), square:getY(), square:getZ()) end
    CFarmingSystem = {instance = system}
    SFarmingSystem = {instance = system}
    farming_vegetableconf = {props = {
        Carrots = {seedName = "Base.CarrotSeed", vegetableName = "Base.Carrots", sowMonth = {3, 4, 5, 6}},
        Corn = {seedName = "Base.Corn", vegetableName = "Base.Corn", sowMonth = {3, 4, 5, 6}},
        Barley = {seedName = "Base.BarleySheaf", seedTypes = {"Base.BarleySeed"}, vegetableName = "Base.BarleySheaf", sowMonth = {8, 9, 10}},
    }}
    ISFarmingMenu = {getWaterUsesInteger = function(item)
        local fluid = item and item:getFluidContainer()
        local primary = fluid and fluid:getPrimaryFluid()
        if not primary then return 0 end
        local kind = primary:getFluidTypeString()
        if kind ~= "Water" and kind ~= "TaintedWater" then return 0 end
        return math.floor(fluid:getAmount() * 1000 / 200)
    end}
    W.produce = 3

    local function action(name)
        local class = ISBaseTimedAction:derive(name)
        return class
    end
    function ISBaseTimedAction:forceComplete() if self.action then self.action:forceComplete() end end

    ISHarvestPlantAction = action("ISHarvestPlantAction")
    function ISHarvestPlantAction:isValid() return self.plant:canHarvest() end
    function ISHarvestPlantAction:complete()
        local plant, p = self.plant, self.character
        for _ = 1, W.produce do T.add(p.inventory, G.item(T, farming_vegetableconf.props[plant.typeOfSeed].vegetableName, {weight = 0.1})) end
        if plant.owner == p:getPlayerNum() then
            local xp = plant.badCare and plant.health / 2 - 15 or plant.health / 2 + 25
            addXp(p, Perks.Farming, math.max(1, math.min(100, xp)))
        end
        plant.hasVegetable, plant.state = false, "harvested"
        return true
    end
    function ISHarvestPlantAction:new(p, plant, time) local o = ISBaseTimedAction.new(self, p); o.plant, o.maxTime = plant, time; return o end

    ISWaterPlantAction = action("ISWaterPlantAction")
    function ISWaterPlantAction:isValid()
        local plant = system:getLuaObjectOnSquare(self.sq)
        return plant ~= nil and plant.waterLvl < 100 and self.character:getInventory():contains(self.item) and ISFarmingMenu.getWaterUsesInteger(self.item) > 0
    end
    function ISWaterPlantAction:complete()
        local plant = system:getLuaObjectOnSquare(self.sq)
        local fluid = self.item:getFluidContainer()
        for _ = 1, self.uses do
            if ISFarmingMenu.getWaterUsesInteger(self.item) > 0 then
                plant.waterLvl = math.min(100, plant.waterLvl + 10)
                fluid:adjustAmount(fluid:getAmount() - 0.2)
            end
        end
        return true
    end
    function ISWaterPlantAction:new(p, item, uses, sq, time) local o = ISBaseTimedAction.new(self, p); o.item, o.uses, o.sq, o.maxTime = item, uses, sq, time; return o end

    ISCurePlantAction = action("ISCurePlantAction")
    local cureLevels = {Mildew = "mildewLvl", Flies = "fliesLvl", Slugs = "slugsLvl", Aphids = "aphidLvl"}
    function ISCurePlantAction:isValid() return self.character:getInventory():contains(self.item) and self.item.uses >= self.uses end
    function ISCurePlantAction:complete()
        local level = cureLevels[self.cure]
        for _ = 1, self.uses do
            self.plant[level] = math.max(0, self.plant[level] - (10 + self.character:getPerkLevel(Perks.Farming)))
            self.item.uses = self.item.uses - 1
        end
        return true
    end
    function ISCurePlantAction:new(p, item, uses, plant, time, cure) local o = ISBaseTimedAction.new(self, p); o.item, o.uses, o.plant, o.maxTime, o.cure = item, uses, plant, time, cure; return o end

    ISSeedActionNew = action("ISSeedActionNew")
    function ISSeedActionNew:isValid() return self.character:getInventory():contains(self.seed) and self.plant:getIsoObject() ~= nil end
    function ISSeedActionNew:complete()
        self.plant.state, self.plant.typeOfSeed, self.plant.owner = "seeded", self.typeOfSeed, self.character:getPlayerNum()
        self.plant.waterLvl, self.plant.waterNeeded = 100, 70
        T.remove(self.character:getInventory(), self.seed)
        return true
    end
    function ISSeedActionNew:new(p, seed, typeOfSeed, plant) local o = ISBaseTimedAction.new(self, p); o.seed, o.typeOfSeed, o.plant = seed, typeOfSeed, plant; return o end

    ISTakeWaterAction = action("ISTakeWaterAction")
    function ISTakeWaterAction:isValid() return self.waterObject:getFluidAmount() > 0 end
    function ISTakeWaterAction:complete()
        local fluid = self.item:getFluidContainer()
        local take = math.min(fluid:getCapacity() - fluid:getAmount(), self.waterObject:getFluidAmount())
        fluid.kind = fluid.amount > 0 and fluid.kind or "Water"
        fluid:adjustAmount(fluid:getAmount() + take)
        self.waterObject.liters = self.waterObject.liters - take
        return true
    end
    function ISTakeWaterAction:new(p, item, object) local o = ISBaseTimedAction.new(self, p); o.item, o.waterObject = item, object; return o end

    -- ------------------------------------------------------------ animals
    W.zones = {}
    DesignationZoneAnimal = {getAllZones = function() return list(W.zones) end}
    W.rand = W.rand or function(a) return a end
    ISGiveWaterToAnimal = action("ISGiveWaterToAnimal")
    function ISGiveWaterToAnimal:isValid() return self.character:getInventory():contains(self.item) and not self.item:getFluidContainer():isEmpty() end
    function ISGiveWaterToAnimal:complete()
        local fluid = self.item:getFluidContainer()
        while self.animal.thirst > 1e-6 and fluid:getAmount() > 1e-6 do
            fluid:adjustAmount(fluid:getAmount() - 0.05)
            self.animal.thirst = math.max(0, self.animal.thirst - 0.05)
            addXp(self.character, Perks.Husbandry, 2)
        end
        return true
    end
    function ISGiveWaterToAnimal:new(p, animal, item) local o = ISBaseTimedAction.new(self, p); o.animal, o.item = animal, item; return o end
    ISFeedAnimalFromHand = action("ISFeedAnimalFromHand")
    function ISFeedAnimalFromHand:isValid() return self.character:getInventory():contains(self.food) end
    function ISFeedAnimalFromHand:complete()
        self.animal.hunger = 0
        T.remove(self.character:getInventory(), self.food)
        addXp(self.character, Perks.Husbandry, W.rand(4, 10))
        return true
    end
    function ISFeedAnimalFromHand:new(p, animal, food) local o = ISBaseTimedAction.new(self, p); o.animal, o.food = animal, food; return o end
    ISPetAnimal = action("ISPetAnimal")
    function ISPetAnimal:isValid() return math.abs(self.character:getSquare():getX() - self.animal.x) < 3 and math.abs(self.character:getSquare():getY() - self.animal.y) < 3 end
    function ISPetAnimal:complete()
        if self.animal.petReady then addXp(self.character, Perks.Husbandry, W.rand(5, 10)) end
        self.animal.petReady = false
        return true
    end
    function ISPetAnimal:new(p, animal) local o = ISBaseTimedAction.new(self, p); o.animal = animal; return o end
    ISMilkAnimal = action("ISMilkAnimal")
    function ISMilkAnimal:isValid() return math.abs(self.character:getSquare():getX() - self.animal.x) < 3 end
    -- ISMilkAnimal: a pull at a time (milk), each asking the stress first: above 40 at Animal Care 7 or lower the cow runs off, the
    -- milk is spilled and the bucket goes on the ground; a pull adds W.milkStress to the cow's stress (IsoAnimal.milkAnimal at low
    -- levels). It stops when the bucket is full or the milk is under 0.1.
    function ISMilkAnimal:milk()
        local fluid = self.bucket:getFluidContainer()
        if self.animal.stress > 40 and self.character:getPerkLevel(Perks.Husbandry) <= 7 then
            fluid:adjustAmount(0)
            T.remove(self.character:getInventory(), self.bucket)
            G.lay(W, self.bucket, W.square(self.animal.x, self.animal.y, 0))
            self:forceStop()
            return
        end
        if self.animal.milk < 0.1 - 1e-6 or fluid:getAmount() >= fluid:getCapacity() then self.ended = true; return end
        self.animal.milk = self.animal.milk - 0.1
        self.animal.stress = self.animal.stress + (W.milkStress or 0)
        fluid.kind = "CowMilk"
        fluid:adjustAmount(fluid:getAmount() + 0.1)
        addXp(self.character, Perks.Husbandry, W.rand(2, 5))
    end
    function ISMilkAnimal:complete()
        while not self.stopped and not self.ended do self:milk() end
        return true
    end
    function ISMilkAnimal:new(p, animal, bucket, right, all) local o = ISBaseTimedAction.new(self, p); o.animal, o.bucket = animal, bucket; return o end
    ISShearAnimal = action("ISShearAnimal")
    function ISShearAnimal:isValid() return self.character:getInventory():contains(self.shear) end
    function ISShearAnimal:complete()
        while self.animal.wool >= 1 do
            self.animal.wool = self.animal.wool - 1
            G.lay(W, G.item(T, "Base.WoolRaw", {weight = 0.1}), W.square(self.animal.x, self.animal.y, 0))
            addXp(self.character, Perks.Husbandry, W.rand(2, 5))
        end
        return true
    end
    function ISShearAnimal:new(p, animal, shear) local o = ISBaseTimedAction.new(self, p); o.animal, o.shear = animal, shear; return o end
    ISHutchGrabEgg = action("ISHutchGrabEgg")
    function ISHutchGrabEgg:isValid() return self.nestbox ~= nil and self.nestbox:getEggsNb() > 0 and self.hutch ~= nil end
    function ISHutchGrabEgg:complete()
        while self.nestbox:getEggsNb() > 0 do
            self.nestbox.eggs = self.nestbox.eggs - 1
            addXp(self.character, Perks.Husbandry, 1)
            T.add(self.character:getInventory(), G.item(T, "Base.Egg", {weight = 0.1}))
        end
        return true
    end
    function ISHutchGrabEgg:new(p, nestbox, hutch) local o = ISBaseTimedAction.new(self, p); o.nestbox, o.hutch = nestbox, hutch; return o end

    -- ------------------------------------------------------------ washing
    W.buildings = {}
    local square = W.square
    function W.square(x, y, z)
        local s = square(x, y, z)
        if not s.getBuilding then function s:getBuilding() return W.buildings[self.x .. ":" .. self.y] end end
        if not s.getDeviceData then
            function s:getDeviceData()
                for _, object in ipairs(self.objects) do if object.getDeviceData then return object:getDeviceData() end end
            end
        end
        return s
    end
    ISWashClothing = action("ISWashClothing")
    function ISWashClothing.GetRequiredWater(item) return math.ceil(4 + (item.blood or 0) * 3 + (item.dirt or 0)) end
    function ISWashClothing:isValid() return self.sink:getFluidAmount() >= ISWashClothing.GetRequiredWater(self.item) and self.character:getInventory():contains(self.item) end
    function ISWashClothing:complete()
        local water = ISWashClothing.GetRequiredWater(self.item)
        self.item.blood, self.item.dirt, self.item.wetness = 0, 0, 100
        self.sink.liters = self.sink.liters - water
        return true
    end
    function ISWashClothing:new(p, sink, item) local o = ISBaseTimedAction.new(self, p); o.sink, o.item = sink, item; return o end
    ISWorldObjectContextMenu = {onWashClothing = function(p, sink, soaps, washList, single)
        W.washSoaps = soaps
        if not luautils.walkAdj(p, sink:getSquare(), true) then return end
        washList = washList or {single}
        for _, item in ipairs(washList) do ISTimedActionQueue.add(ISWashClothing:new(p, sink, item)) end
    end}

    -- ------------------------------------------------------------ media
    W.devices, W.heard = {}, {}
    HaloTextHelper = {addTextWithArrow = noop, addText = noop, addGoodText = noop, getGoodColor = noop, getBadColor = noop}
    local handlers = {text = {}, tick = {}}
    Events.OnDeviceText = {Add = function(fn) handlers.text[#handlers.text + 1] = fn end}
    Events.OnTick = {Add = function(fn) handlers.tick[#handlers.tick + 1] = fn end}
    Events.OnGameBoot = {Add = function(fn) fn() end}
    if media then
        local file = assert(io.open(media .. "/lua/shared/RadioCom/ISRadioInteractions.lua", "rb"))
        local text = file:read("*a")
        file:close()
        assert(loadstring(text, "@shared/RadioCom/ISRadioInteractions.lua"))()
        W.mediaRules = "installed"
    else
        -- ISRadioInteractions, as it pays skill XP: a line not heard is marked heard; each skill code pays 50 x its amount below the
        -- cutoff, a code at most once in 30 ticks.
        local cooldowns, perks = {}, {COO = "Cooking", ELC = "Electricity", FRM = "Farming"}
        handlers.text[1] = function(guid, codes, x, y, z, line)
            local p = T.player
            if not p or math.abs(p:getX() - x) > 5 or math.abs(p:getY() - y) > 5 then return end
            if guid ~= "" and p:isKnownMediaLine(guid) then return end
            p:addKnownMediaLine(guid)
            for code in codes:gmatch("[^,]+") do
                local name, amount = perks[code:sub(1, 3)], tonumber(code:sub(5)) or 0
                if code:sub(4, 4) == "-" then amount = -amount end
                if name and (cooldowns[name] or 0) <= 0 then
                    if amount > 0 and p:getPerkLevel(Perks[name]) < SandboxVars.LevelForMediaXPCutoff then addXp(p, Perks[name], 50 * amount) end
                    cooldowns[name] = 30
                end
            end
        end
        handlers.tick[1] = function() for name, value in pairs(cooldowns) do cooldowns[name] = value - 1 end end
        W.mediaRules = "transcribed"
    end
    -- The game's world tick for media: each playing device speaks a line every 40 ticks (a line lasts 72 to 240 updates).
    function W.tickDevices()
        for _, fn in ipairs(handlers.tick) do fn() end
        for _, data in ipairs(W.devices) do
            if data.playing and data.on and data.volume > 0 then
                data.counter = data.counter + 1
                if data.counter >= 40 then
                    data.counter = 0
                    data.line = data.line + 1
                    local md = data.media:getMediaData()
                    local line = md:getLine(data.line - 1)
                    if not line then data:StopPlayMedia()
                    else for _, fn in ipairs(handlers.text) do fn(line:getTextGuid(), line:getCodes(), data.x, data.y, data.z, "words") end end
                end
            end
        end
    end
    ISDeviceMediaAction = action("ISDeviceMediaAction")
    function ISDeviceMediaAction:isValid()
        if self.isRemove then return self.deviceData:hasMedia() end
        return not self.deviceData:hasMedia() and self.deviceData:getMediaType() == self.secondaryItem:getMediaType()
    end
    function ISDeviceMediaAction:complete()
        if not self:isValid() then return true end
        if self.isRemove then self.deviceData:removeMediaItem(self.character:getInventory())
        else self.deviceData:addMediaItem(self.secondaryItem) end
        return true
    end
    function ISDeviceMediaAction:new(p, isRemove, item, parameter)
        local o = ISBaseTimedAction.new(self, p)
        o.isRemove, o.secondaryItem, o.parameter, o.deviceData = isRemove, item, parameter, parameter:getDeviceData()
        return o
    end
    ISRadioAction = action("ISRadioAction")
    local modes = {
        ToggleOnOff = {valid = function(d) return d:canBePoweredHere() end, run = function(d) d:setIsTurnedOn(not d:getIsTurnedOn()) end},
        SetVolume = {valid = function(d) return d:getIsTurnedOn() end, run = function(d, value) d:setDeviceVolume(value) end},
        SetChannel = {valid = function(d) return d:getIsTurnedOn() end, run = function(d, value) d:setChannel(value) end},
        TogglePlayMedia = {valid = function(d) return d:getIsTurnedOn() and d:hasMedia() end,
            run = function(d) if d:isPlayingMedia() then d:StopPlayMedia() else d:StartPlayMedia() end end},
    }
    function ISRadioAction:isValid() return modes[self.mode].valid(self.deviceData) end
    function ISRadioAction:complete() return true end
    function ISRadioAction:perform()
        if self:isValid() then modes[self.mode].run(self.deviceData, self.secondaryItem) end
        ISBaseTimedAction.perform(self)
    end
    function ISRadioAction:new(mode, p, device, value)
        local o = ISBaseTimedAction.new(self, p)
        o.mode, o.device, o.deviceData, o.secondaryItem = mode, device, device:getDeviceData(), value
        return o
    end
end

-- ---------------------------------------------------------------- the things a test lays out

-- A plant the farming system lists: state "seeded" (with a crop when ripe) or "plow".
function CW.plant(W, spec)
    local plant = {x = spec.x, y = spec.y, z = spec.z or 0, state = spec.state or "seeded", typeOfSeed = spec.seed or "Carrots",
        waterLvl = spec.water or 90, waterNeeded = spec.needed or 70, hasVegetable = spec.ripe or false, health = spec.health or 80,
        owner = spec.owner, mildewLvl = spec.mildew or 0, fliesLvl = 0, slugsLvl = 0, aphidLvl = spec.aphids or 0}
    if plant.state == "plow" then plant.typeOfSeed = "none" end
    function plant:isAlive() return self.state ~= "dead" and self.state ~= "rotten" and self.state ~= "destroyed" and self.state ~= "harvested" and self.state ~= "plow" end
    function plant:canHarvest() return self:isAlive() and self.hasVegetable == true end
    function plant:getIsoObject() return W.loadedAt(self.x, self.y, self.z) and {} or nil end
    function plant:updateFromIsoObject() end
    W.plants[#W.plants + 1] = plant
    W.square(plant.x, plant.y, plant.z)
    return plant
end

-- A fluid item as the contract fixtures make one (so the survivor's own supply checks read it), holding this many litres of a
-- fluid up to a capacity: a watering can (Base.WateredCan, 8 litres) or an empty bucket.
function CW.vessel(T, full, liters, capacity, kind)
    local item = T.water({capacity = capacity})
    item.fullType, item.weight = full, 1
    local f = item.fluid
    f.amount, f.capacity, f.kind = liters, capacity, kind
    function f:getCapacity() return self.capacity end
    function f:adjustAmount(value) self.amount = math.max(0, value) end
    function f:getPrimaryFluid() if self.amount <= 0 then return nil end local name = self.kind; return {getFluidTypeString = function() return name end} end
    return item
end
function CW.can(T, G, liters) return CW.vessel(T, "Base.WateredCan", liters, 8, "Water") end

-- An object on a square with water to take (a rain barrel): this many litres.
function CW.barrel(W, x, y, liters)
    local s = W.square(x, y, 0)
    local object = {liters = liters or 100, square = s}
    function object:hasWater() return self.liters > 0 end
    function object:getFluidAmount() return self.liters end
    function object:getSquare() return self.square end
    function object:getName() return "Barrel" end
    s.objects[#s.objects + 1] = object
    return object
end

-- A drainable item with uses (a garden spray).
function CW.spray(T, G, full, uses)
    local item = G.item(T, full, {weight = 1})
    item.uses = uses
    function item:getCurrentUses() return self.uses end
    return item
end

-- A designated animal zone (x, y, w, h on the ground).
function CW.zone(W, x, y, w, h)
    local zone = {x = x, y = y, w = w, h = h, animals = {}, hutches = {}}
    function zone:getX() return self.x end
    function zone:getY() return self.y end
    function zone:getW() return self.w end
    function zone:getH() return self.h end
    function zone:getZ() return 0 end
    function zone:getAnimalsConnected() return list(self.animals) end
    function zone:getHutchsConnected() return list(self.hutches) end
    W.zones[#W.zones + 1] = zone
    return zone
end

local animalIds = 0
-- An animal in a zone: thirst, hunger, stress, milk, wool, whether a pet is due; it eats the feed types listed.
function CW.animal(W, zone, spec)
    animalIds = animalIds + 1
    local animal = {id = animalIds, x = spec.x, y = spec.y, kind = spec.kind or "cow", thirst = spec.thirst or 0, hunger = spec.hunger or 0,
        stress = spec.stress or 10, milk = spec.milk or 0, wool = spec.wool or 0, petReady = spec.pet or false, wild = spec.wild or false,
        eats = spec.eats or {"AnimalFeed", "Grass"}}
    function animal:getSquare() return W.square(self.x, self.y, 0) end
    function animal:getAnimalID() return self.id end
    function animal:getAnimalType() return self.kind end
    function animal:isWild() return self.wild end
    function animal:isExistInTheWorld() return true end
    function animal:getStats() return {get = function(_, name) return name == "THIRST" and animal.thirst or name == "HUNGER" and animal.hunger or 0 end} end
    function animal:getEatTypePossibleFromHand() return list(self.eats) end
    function animal:getStress() return self.stress end
    function animal:getData() return {getMilkQuantity = function() return animal.milk end, getWoolQuantity = function() return animal.wool end} end
    function animal:canBeMilked() return self.kind == "cow" end
    function animal:canBeSheared() return self.kind == "sheep" end
    function animal:canBePet() return true end
    function animal:petTimerDone() return self.petReady end
    function animal:getBreed() return {getMilkType = function() return "CowMilk" end} end
    function animal:getBehavior()
        return {setBlockMovement = function(_, value) animal.blocked = value; if value then animal.blocks = (animal.blocks or 0) + 1 end end}
    end
    zone.animals[#zone.animals + 1] = animal
    return animal
end

-- A hutch with nest boxes holding these many eggs (a hen sits in the boxes named in sitting).
function CW.hutch(W, zone, x, y, eggs, sitting)
    local boxes = {}
    for index, count in ipairs(eggs) do
        local box = {eggs = count}
        function box:getEggsNb() return self.eggs end
        boxes[index] = box
    end
    local hutch = {x = x, y = y, boxes = boxes, sitting = sitting or {}}
    function hutch:getSquare() return W.square(self.x, self.y, 0) end
    function hutch:getEntrySq() return W.square(self.x, self.y + 1, 0) end
    function hutch:isSlave() return false end
    function hutch:getMaxNestBox() return #self.boxes - 1 end
    function hutch:getNestBox(index) return self.boxes[index + 1] end
    function hutch:getAnimalInNestBox(index) return self.sitting[index + 1] and {} or nil end
    zone.hutches[#zone.hutches + 1] = hutch
    return hutch
end

-- Animal feed (a feed type the animals eat).
function CW.feed(T, G, kind)
    local item = G.item(T, "Base.AnimalFeedBag", {weight = 1})
    function item:getAnimalFeedType() return kind or "AnimalFeed" end
    function item:isRotten() return false end
    return item
end

-- A sink in a building (or outside when building is nil) with this many litres.
function CW.sink(W, x, y, liters, building)
    local object = CW.barrel(W, x, y, liters)
    W.buildings[x .. ":" .. y] = building
    return object
end

-- A piece of clothing with blood and dirt (0 to 1 each, as the sum over its parts).
function CW.clothing(T, G, spec)
    local item = G.item(T, spec.full or "Base.Tshirt_DefaultTEXTURE", {kind = "Clothing", weight = 0.2})
    item.blood, item.dirt, item.worn = spec.blood or 0, spec.dirt or 0, spec.worn
    function item:hasBlood() return self.blood > 0 end
    function item:hasDirt() return self.dirt > 0 end
    function item:isHidden() return false end
    function item:isEquipped() return self.worn or false end
    return item
end

-- A TV (takes tapes, media type 1) or radio (discs, 0) on a square, with its state.
function CW.device(W, x, y, spec)
    local data = {x = x, y = y, z = 0, on = spec.on or false, channel = spec.channel or 200, volume = spec.volume or 0.5,
        takes = spec.takes or 1, tv = spec.tv ~= false, playing = false, line = 0, counter = 0}
    function data:getIsTurnedOn() return self.on end
    function data:setIsTurnedOn(value) self.on = value; if not value then self.playing = false end end
    function data:getChannel() return self.channel end
    function data:setChannel(value) self.channel = value end
    function data:getDeviceVolume() return self.volume end
    function data:setDeviceVolume(value) self.volume = value end
    function data:getMediaType() return self.takes end
    function data:getIsTelevision() return self.tv end
    function data:hasMedia() return self.media ~= nil end
    function data:getMediaIndex() return self.media and self.media:getRecordedMediaIndex() or -1 end
    function data:isPlayingMedia() return self.playing end
    function data:StartPlayMedia() if self.on and self.media and not self.playing then self.playing, self.line, self.counter = true, 0, 0 end end
    function data:StopPlayMedia() self.playing = false end
    function data:getIsBatteryPowered() return false end
    function data:getPower() return 0 end
    function data:canBePoweredHere() return W.power ~= false end
    function data:addMediaItem(item) self.media = item; if item.container then CW.T.remove(item.container, item) end end
    -- The game makes a new item when it ejects one (DeviceData.removeMediaItem): the tape that comes out is not the one that went in.
    function data:removeMediaItem(container) local item = self.media; self.media, self.playing = nil, false; CW.T.add(container, CW.tape(CW.T, CW.G, item.tapeId, item.tapeCodes, item.takes)) end
    local s = W.square(x, y, 0)
    local object = {kind = "IsoWaveSignal", data = data, square = s}
    function object:getDeviceData() return self.data end
    function object:getSquare() return self.square end
    s.objects[#s.objects + 1] = object
    W.devices[#W.devices + 1] = data
    return object, data
end

-- A recorded tape (VHS, 1) or disc (0) whose lines carry these codes, in order; each title has its own recorded media index.
local titles, titleCount = {}, 0
function CW.tape(T, G, id, codes, takes)
    if not titles[id] then titleCount = titleCount + 1; titles[id] = titleCount end
    local item = G.item(T, takes == 0 and "Base.Disc_Retail" or "Base.VHS_Retail", {weight = 0.1, name = id})
    local lines = {}
    for index, code in ipairs(codes) do
        lines[index] = {getTextGuid = function() return id .. "-" .. index end, getCodes = function() return code end}
    end
    local data = {}
    function data:getLineCount() return #lines end
    function data:getLine(index) return lines[index + 1] end
    function data:getId() return id end
    function item:isRecordedMedia() return true end
    function item:getMediaData() return data end
    function item:getMediaType() return takes or 1 end
    function item:getRecordedMediaIndex() return titles[id] end
    item.tapeId, item.tapeCodes, item.takes = id, codes, takes
    return item
end

return CW
