-- The game where the roaming chores touch it: the ground around a roaming origin (squares that load within 48 tiles of the
-- survivor, logs lying on them, containers, water and shore), fishing nets and their square mod data, traps as the trap system
-- lists them, and the timed actions that walk, pick up, put down, check, bait and place. The numbers are the installed game's:
-- a log weighs 9 (scripts/generated/items/normal.txt), a square's floor holds 50 (ISDropWorldItemAction:isValid), a net is
-- checked once a whole hour has passed and pays 1 XP and 1 more for a catch (ISCheckFishingNetAction, FishingNet.lua), a trap
-- pays its owner a third of the catch's size and at least 3 (STrapGlobalObject:removeAnimalItem), bait takes 0.05 of a food's
-- hunger (ISAddBaitAction). With the game's media directory given (tests/autopilot/stock_roaming.lua) the installed net and trap timed
-- actions, FishingNet.lua and TrapDefinition.lua run instead of the transcriptions below.
local G = {}
G.loaded = 48
G.logWeight = 9

local function list(items)
    return {size = function() return #items end, get = function(_, index) return items[index + 1] end,
        isEmpty = function() return #items == 0 end,
        contains = function(_, value) for _, item in ipairs(items) do if item == value then return true end end return false end}
end
G.list = list

-- ------------------------------------------------------------------ the ground

function G.install(T, W, media)
    local function noop() end
    W.squares, W.clock, W.hours, W.sent, W.dropped = {}, 1000000000, 100, {}, {}
    W.maxCarried = 0
    IsoFlagType = {water = "water"}
    local dirs = {{0, -1}, {1, -1}, {1, 0}, {1, 1}, {0, 1}, {-1, 1}, {-1, 0}, {-1, -1}}
    IsoDirections = {fromIndex = function(index) return {dx = dirs[index + 1][1], dy = dirs[index + 1][2]} end}
    Perks.Fishing = {name = "Fishing", getName = function() return "Fishing" end}
    Perks.Trapping = {name = "Trapping", getName = function() return "Trapping" end}
    Perks.Woodwork = Perks.Woodwork or {name = "Woodwork", getName = function() return "Carpentry" end}
    Metabolics = {MediumWork = 1, LightDomestic = 2, HeavyDomestic = 3}
    function addXp(p, perk, amount) p.xpOf[perk.name] = (p.xpOf[perk.name] or 0) + amount end
    function sendAddItemToContainer() end
    function sendRemoveItemFromContainer() end
    function addSound() end
    function sendPlaySound() end
    function getGameTime()
        return {getNightsSurvived = function() return T.nights end, getWorldAgeHours = function() return W.hours end,
            getHour = function() return 12 end, getCalender = function() return {getTimeInMillis = function() return W.clock end} end}
    end
    function getGameSpeed() return 1 end
    W.roll = W.roll or function() return 1 end
    function ZombRand(a, b) return W.roll(a, b) end
    ISTransferAction = {GetDropItemOffset = function() return 0.5, 0.5, 0 end}

    -- The cell: a square is there while it lies within 48 tiles of the survivor (the chunks the game keeps loaded).
    local function key(x, y, z) return x .. ":" .. y .. ":" .. z end
    function W.square(x, y, z)
        local k = key(x, y, z or 0)
        local square = W.squares[k]
        if square then return square end
        square = T.square(x, y, z or 0)
        square.worldObjects, square.objects, square.data = {}, {}, {}
        function square:getWorldObjects() return list(self.worldObjects) end
        function square:getObjects() return list(self.objects) end
        function square:getFloor() return {hasProperty = function(_, flag) return flag == "water" and square.water == true end} end
        function square:getProperties() return {has = function(_, flag) return flag == "water" and square.water == true end} end
        function square:isSolid() return false end
        function square:isSolidTrans() return square.solidTrans == true end
        function square:canStand() return not square.water end
        function square:isOutside() return true end
        function square:isBlockedTo() return false end
        function square:getModData() return self.data end
        function square:transmitModdata() end
        function square:getAdjacentSquare(dir) return W.loadedAt(self.x + dir.dx, self.y + dir.dy, self.z) end
        function square:getTotalWeightOfItemsOnFloor()
            local total = 0
            for _, world in ipairs(self.worldObjects) do total = total + world.item:getUnequippedWeight() end
            return total
        end
        function square:AddWorldInventoryItem(item) return G.lay(W, item, self) end
        function square:AddTileObject(object) self.objects[#self.objects + 1] = object; object.square = self end
        function square:transmitRemoveItemFromSquare(object)
            for index, other in ipairs(self.objects) do if other == object then table.remove(self.objects, index); return end end
        end
        function square:playSound() end
        function square:canReachTo(other) return math.abs(self.x - other:getX()) <= 1 and math.abs(self.y - other:getY()) <= 1 and self.z == other:getZ() end
        W.squares[k] = square
        return square
    end
    function W.loadedAt(x, y, z)
        local p = T.player
        local here = p and p:getSquare()
        if not here or math.abs(here:getX() - x) > G.loaded or math.abs(here:getY() - y) > G.loaded then return nil end
        -- Ground level is all there (plain ground unless a test made it water); other floors only where a test built them.
        if (z or 0) == 0 then return W.square(x, y, 0) end
        return W.squares[key(x, y, z or 0)]
    end
    function getCell()
        return {getGridSquare = function(_, x, y, z) return W.loadedAt(x, y, z) end,
            getZombieList = function() return list({}) end,
            getVehicles = function() return {iterator = function() return {hasNext = function() return false end} end} end}
    end
    function getWorld() return {getCell = function() return getCell() end} end

    -- Moving about: walks put the survivor where they lead.
    luautils = luautils or {}
    function luautils.walkAdj(p, square, keepActions)
        assert(keepActions, "Do not clear standing or user actions when walking")
        local here = p:getSquare()
        if math.abs(here:getX() - square:getX()) <= 1 and math.abs(here:getY() - square:getY()) <= 1 and here:getZ() == square:getZ() then return true end
        local beside
        for _, d in ipairs(dirs) do
            local candidate = W.square(square:getX() + d[1], square:getY() + d[2], square:getZ())
            if not candidate.water and (not beside or (candidate.x - here.x) ^ 2 + (candidate.y - here.y) ^ 2 < (beside.x - here.x) ^ 2 + (beside.y - here.y) ^ 2) then beside = candidate end
        end
        local walk = T.action(p, "ISWalkToTimedAction", function() p.square = beside; W.walked = (W.walked or 0) + 1 end)
        function walk:isValid() return not (W.unreachable and W.unreachable[square:getX() .. ":" .. square:getY()]) end
        ISTimedActionQueue.add(walk)
        return true
    end
    ISWalkToTimedAction = {new = function(_, p, square)
        local a = T.action(p, "ISWalkToTimedAction", function() p.square = W.square(square:getX(), square:getY(), square:getZ()); W.walked = (W.walked or 0) + 1 end)
        a.square = square
        return a
    end}
    ISPathFindAction = {
        pathToNearest = function(_, p, locations)
            local here, best = p:getSquare(), nil
            for index = 1, #locations, 3 do
                local x, y, z = math.floor(locations[index]), math.floor(locations[index + 1]), locations[index + 2]
                if not best or (x - here.x) ^ 2 + (y - here.y) ^ 2 < (best[1] - here.x) ^ 2 + (best[2] - here.y) ^ 2 then best = {x, y, z} end
            end
            local walk = T.action(p, "ISPathFindAction", function() p.square = W.square(best[1], best[2], best[3]); W.walked = (W.walked or 0) + 1 end)
            function walk:isValid() return not (W.unreachable and W.unreachable[best[1] .. ":" .. best[2]]) end
            return walk
        end,
        pathToLocationF = function(_, p, x, y, z)
            return T.action(p, "ISPathFindAction", function() p.square = W.square(math.floor(x), math.floor(y), z); W.walked = (W.walked or 0) + 1 end)
        end,
    }

    -- Picking up and putting down (ISGrabItemAction: from the square's world objects; ISDropWorldItemAction: 50 a square).
    ISInventoryPage = {}
    ISGrabItemAction = {new = function(_, p, world)
        local a = T.action(p, "ISGrabItemAction", function()
            G.lift(W, world)
            T.add(p.inventory, world.item)
            W.maxCarried = math.max(W.maxCarried, p:getInventoryWeight())
        end)
        function a:isValid() return world.square ~= nil end
        return a
    end}
    ISDropWorldItemAction = {new = function(_, p, item, square)
        local a = T.action(p, "ISDropWorldItemAction", function()
            T.remove(p.inventory, item)
            G.lay(W, item, square)
        end)
        function a:isValid()
            return square:getTotalWeightOfItemsOnFloor() + item:getUnequippedWeight() <= 50 and p.inventory:contains(item)
        end
        return a
    end}

    -- The fishing nets' and traps' own actions, from the installed files or as they are transcribed below.
    ISBaseTimedAction = {}
    function ISBaseTimedAction:derive(name)
        local class = {Type = name}
        class.__index = class
        return setmetatable(class, {__index = self})
    end
    function ISBaseTimedAction.new(self, character) return setmetatable({character = character}, self) end
    function ISBaseTimedAction:isValid() return true end
    function ISBaseTimedAction:begin()
        local me = self
        self.action = {forceStop = function() me:stop() end, forceComplete = function() me:perform() end, getJobDelta = function() return 0 end}
        self.character.nativeHead = self.action
        if self.start then self:start() end
    end
    function ISBaseTimedAction:perform()
        if self.character.nativeHead == self.action then self.character.nativeHead = nil end
        ISTimedActionQueue.getTimedActionQueue(self.character):onCompleted(self)
    end
    function ISBaseTimedAction:stop()
        self.stopped = true
        if self.character.nativeHead == self.action then self.character.nativeHead = nil end
        ISTimedActionQueue.getTimedActionQueue(self.character):resetQueue()
    end
    function ISBaseTimedAction:forceCancel() self.cancelled = true end
    function ISBaseTimedAction:isStarted() return self.action ~= nil end
    function ISBaseTimedAction:forceStop() if self.action then self.action:forceStop() end end
    function ISBaseTimedAction:setActionAnim() end
    function ISBaseTimedAction:setOverrideHandModels() end
    function ISBaseTimedAction:setAnimVariable() end
    function ISBaseTimedAction:getJobDelta() return 0 end
    package.loaded["TimedActions/ISBaseTimedAction"] = true
    package.loaded["BuildingObjects/ISBuildingObject"] = true
    ISBuildingObject = {derive = function(self, name) local class = {Type = name}; class.__index = class; return setmetatable(class, {__index = self}) end,
        init = noop, setNorthSprite = noop, setSprite = noop}
    function getText(text) return text end
    Fishing = {fishNet = {"Base.Crayfish"}, fishNetWithBait = {"Base.BaitFish"}, fishes = {}}
    RecipeCodeOnTest = {cutFish = function() return true end}
    IsoObject = {new = function(square, sprite, name)
        local object = {square = square, sprite = sprite, name = name, data = {}}
        function object:getName() return self.name end
        function object:getSquare() return self.square end
        function object:transmitCompleteItemToClients() end
        return object
    end}
    function instanceItem(full) return G.item(T, full, {}) end
    W.traps = {}
    local trapSystem = {sent = W.sent}
    function trapSystem:getLuaObjectCount() return #W.traps end
    function trapSystem:getLuaObjectByIndex(index) return W.traps[index] end
    function trapSystem:getLuaObjectAt(x, y, z)
        for _, trap in ipairs(W.traps) do if trap.x == x and trap.y == y and trap.z == z then trap:updateFromIsoObject(); return trap end end
    end
    function trapSystem:sendCommand(p, command, args) self.sent[#self.sent + 1] = {command = command, x = args.x, y = args.y} end
    CTrapSystem = {instance = trapSystem}
    STrapSystem = {instance = trapSystem}
    function forceDropHeavyItems(p) W.droppedHeavy = (W.droppedHeavy or 0) + 1 end
    local function read(path)
        local file = assert(io.open(media .. "/lua/" .. path, "rb"), path)
        local text = file:read("*a")
        file:close()
        return text
    end
    if media then
        for _, path in ipairs({"server/Fishing/BuildingObjects/FishingNet.lua",
                "shared/TimedActions/Fishing/TimedActions/ISCheckFishingNetAction.lua",
                "shared/TimedActions/Fishing/TimedActions/ISAddBaitToFishNetAction.lua",
                "shared/TimedActions/Fishing/TimedActions/ISPlaceFishingNetAction.lua",
                "shared/Traps/TimedActions/ISCheckTrapAction.lua", "shared/Traps/TimedActions/ISAddBaitAction.lua",
                "server/Traps/TrapDefinition.lua"}) do
            assert(loadstring(read(path), "@" .. path))()
        end
        W.rules = "installed"
    else
        G.transcribe(T, W)
        W.rules = "transcribed"
    end
end

-- An item where the chores and the actions touch it: weight, hunger for food, and a world object when it lies on the ground.
function G.item(T, full, spec)
    local item = T.item(spec.kind or "InventoryItem", {fullType = full, name = spec.name or full:gsub("^Base%.", ""), weight = spec.weight or 1,
        hunger = spec.hunger, favorite = spec.favorite})
    function item:getActualWeight() return self.weight end
    function item:getWeight() return self.weight end
    function item:getUnequippedWeight() return self.weight end
    function item:isFavorite() return self.favorite or false end
    function item:getType() return self.fullType:gsub("^Base%.", "") end
    function item:getHungChange() return self.hunger or 0 end
    function item:haveExtraItems() return false end
    function item:multiplyFoodValues(factor) self.hunger = (self.hunger or 0) * factor end
    function item:UseAndSync() if self.container then T.remove(self.container, self) end; self.used = true end
    function item:getTex() return nil end
    function item:setJobType() end
    function item:setJobDelta() end
    function item:getAge() return 0 end
    return item
end

function G.food(T, full, hunger) return G.item(T, full, {kind = "Food", hunger = hunger, weight = 0.2}) end

-- Laying an item on a square and lifting it off again, as world objects.
function G.lay(W, item, square)
    local world = {item = item, square = square}
    function world:getItem() return self.item end
    function world:getSquare() return self.square end
    function world:getOffX() return 0.5 end
    function world:getOffY() return 0.5 end
    function world:getOffZ() return 0 end
    square.worldObjects[#square.worldObjects + 1] = world
    item.world, item.container = world, nil
    return world
end
function G.lift(W, world)
    local square = world.square
    for index, other in ipairs(square.worldObjects) do if other == world then table.remove(square.worldObjects, index) end end
    world.square, world.item.world = nil, nil
end

function G.log(T, W, x, y, z, full)
    local item = G.item(T, full or "Base.Log", {weight = full == "Base.LogStacks4" and 12 or G.logWeight})
    G.lay(W, item, W.square(x, y, z or 0))
    return item
end

-- A crate at a square: a container object with a weight capacity.
function G.crate(T, W, x, y, capacity)
    local square = W.square(x, y, 0)
    local container = T.container(x, y)
    container.square = square
    square.solidTrans = true
    container.capacity = capacity or 50
    function container:getContentsWeight()
        local total = 0
        for _, item in ipairs(self.items) do total = total + (item.weight or 1) end
        return total
    end
    function container:hasRoomFor(_, what)
        local weight = type(what) == "number" and what or what:getUnequippedWeight()
        return self:getContentsWeight() + weight <= self.capacity
    end
    function container:isItemAllowed() return true end
    function container:getType() return "crate" end
    local object = {container = container, square = square}
    function object:getContainer() return self.container end
    function object:getSquare() return self.square end
    function object:getName() return "Crate" end
    square.objects[#square.objects + 1] = object
    return container
end

-- Water squares in a column from (x, y0) to (x, y1), with the shore to their west.
function G.water(W, x, y0, y1)
    for y = y0, y1 do
        local square = W.square(x, y, 0)
        square.water = true
        W.square(x - 1, y, 0)
    end
end

-- A net placed on a water square, last checked `hours` ago, with or without bait.
function G.net(W, x, y, hours, bait)
    local square = W.square(x, y, 0)
    local net = IsoObject.new(square, "constructedobjects_01_15", "FishingNet")
    square.objects[#square.objects + 1] = net
    square.data.fishingNetTS = W.clock - hours * 3600000
    square.data.fishingNetBait = bait
    return net
end

-- A trap the trap system lists, of a player, with a catch (an animal definition) or bait.
function G.trap(T, W, spec)
    local square = W.square(spec.x, spec.y, 0)
    local iso = {name = "Trap", square = square}
    function iso:getName() return "Trap" end
    function iso:getSquare() return self.square end
    square.objects[#square.objects + 1] = iso
    local trap = {x = spec.x, y = spec.y, z = 0, player = not spec.hidden and spec.player or nil, owner = spec.player,
        trapType = spec.trapType or "Base.TrapBox", animal = spec.animal or {}, bait = spec.bait, iso = iso}
    function trap:getIsoObject() return W.loadedAt(self.x, self.y, self.z) and self.iso or nil end
    function trap:getSquare() return W.loadedAt(self.x, self.y, self.z) end
    function trap:updateFromIsoObject() if self:getIsoObject() then self.player = self.owner end end
    -- STrapGlobalObject's removeAnimal (an item, not alive) and addBait, as transcribed from the server's code.
    function trap:removeAnimal(character)
        if self.animal.canBeAlive then
            local item = G.item(T, "Base.Animal", {weight = 3})
            T.add(character.inventory, item)
            character.primary, character.secondary = item, item
            if self.player == character:getUsername() then addXp(character, Perks.Trapping, 10) end
        else
            local size = W.size or self.animal.minSize or 30
            local xp = size / 3
            if xp < 3 then xp = 3 end
            if self.player == character:getUsername() then addXp(character, Perks.Trapping, xp) end
            T.add(character.inventory, G.item(T, self.animal.item or "Base.DeadRabbit", {weight = 1}))
        end
        self.animal = {}
    end
    function trap:addBait(bait, age, multi, character)
        self.bait, self.trapBait, self.player = bait, bait, character:getUsername()
    end
    W.traps[#W.traps + 1] = trap
    return trap
end

-- ------------------------------------------------------------------ the transcriptions

function G.transcribe(T, W)
    -- server/Fishing/BuildingObjects/FishingNet.lua, as the net actions reach it.
    fishingNet = {}
    function fishingNet.doTimestamp(net) net:getSquare():getModData().fishingNetTS = W.clock end
    function fishingNet.setBait(net, force)
        if force and force > 200 then force = 200 end
        net:getSquare():getModData().fishingNetBait = force
    end
    function fishingNet.checkTrap(p, net, hours)
        if isClient() then return end
        if hours > 15 and ZombRand(5) == 0 then
            net:getSquare():transmitRemoveItemFromSquare(net)
            T.add(p.inventory, G.item(T, "Base.BrokenFishingNet", {}))
            return
        end
        if hours > 20 then hours = 20 end
        local caught = false
        for _ = 1, hours do
            if ZombRand(8) == 0 then T.add(p.inventory, G.item(T, Fishing.fishNet[1], {})); caught = true end
        end
        if caught then addXp(p, Perks.Fishing, 1) end
        fishingNet.doTimestamp(net)
    end
    ISCheckFishingNetAction = ISBaseTimedAction:derive("ISCheckFishingNetAction")
    function ISCheckFishingNetAction:isValid()
        return self.trap ~= nil and self.trap:getSquare() ~= nil
            and math.abs(math.floor(((W.clock - self.trap:getSquare():getModData().fishingNetTS) / 60000) / 60) - self.hours) < 2
    end
    function ISCheckFishingNetAction:complete() fishingNet.checkTrap(self.character, self.trap, self.hours); addXp(self.character, Perks.Fishing, 1); return true end
    function ISCheckFishingNetAction:new(p, net, hours) local o = ISBaseTimedAction.new(self, p); o.trap, o.hours = net, hours; return o end
    ISAddBaitToFishNetAction = ISBaseTimedAction:derive("ISAddBaitToFishNetAction")
    function ISAddBaitToFishNetAction:isValid() return self.character:getInventory():contains(self.bait) end
    function ISAddBaitToFishNetAction:complete()
        fishingNet.setBait(self.fishNet, self.bait:getHungChange() * -100)
        T.remove(self.character:getInventory(), self.bait)
        return true
    end
    function ISAddBaitToFishNetAction:new(p, net, bait) local o = ISBaseTimedAction.new(self, p); o.fishNet, o.bait = net, bait; return o end
    ISPlaceFishingNetAction = ISBaseTimedAction:derive("ISPlaceFishingNetAction")
    function ISPlaceFishingNetAction:isValid() return self.item ~= nil and self.character:getInventory():contains(self.item) end
    function ISPlaceFishingNetAction:complete()
        local net = IsoObject.new(self.square, self.sprite, "FishingNet")
        self.square:AddTileObject(net)
        fishingNet.doTimestamp(net)
        T.remove(self.character:getInventory(), self.item)
        return true
    end
    function ISPlaceFishingNetAction:new(p, item, square, sprite) local o = ISBaseTimedAction.new(self, p); o.item, o.square, o.sprite = item, square, sprite; return o end
    -- The trap actions: their complete() reaches the server's trap object by place (STrapSystem.instance:getLuaObjectAt).
    ISCheckTrapAction = ISBaseTimedAction:derive("ISCheckTrapAction")
    function ISCheckTrapAction:isValid() return self.trap:getIsoObject() ~= nil end
    function ISCheckTrapAction:complete()
        local trap = STrapSystem.instance:getLuaObjectAt(self.trap.x, self.trap.y, self.trap.z)
        if trap and trap.animal.type then trap:removeAnimal(self.character) end
        return true
    end
    function ISCheckTrapAction:new(p, trap) local o = ISBaseTimedAction.new(self, p); o.trap = trap; return o end
    ISAddBaitAction = ISBaseTimedAction:derive("ISAddBaitAction")
    function ISAddBaitAction:isValid() return self.trap:getIsoObject() ~= nil and self.character:getInventory():contains(self.bait) end
    function ISAddBaitAction:complete()
        local bait = self.bait
        bait:multiplyFoodValues(1.0 - math.min(-0.05 / bait:getHungChange(), 1.0))
        local use = bait:getHungChange() > -0.01
        local trap = STrapSystem.instance:getLuaObjectAt(self.trap.x, self.trap.y, self.trap.z)
        if trap then trap:addBait(bait:getFullType(), 0, 0, self.character) end
        if use then bait:UseAndSync() end
        return true
    end
    function ISAddBaitAction:new(p, bait, trap) local o = ISBaseTimedAction.new(self, p); o.trap, o.bait = trap, bait; return o end
    -- server/Traps/TrapDefinition.lua: the two animals the tests use, with the baits and chances they read.
    TrapAnimals = {
        {type = "rabbit", traps = {["Base.TrapCage"] = 40, ["Base.TrapBox"] = 30}, baits = {["Base.Carrots"] = 45, ["Base.Apple"] = 35},
            minSize = 30, maxSize = 100, canBeAlive = true, item = "Base.DeadRabbit"},
        {type = "squirrel", traps = {["Base.TrapBox"] = 25, ["Base.TrapCage"] = 40}, baits = {["Base.PeanutButter"] = 45, ["Base.Apple"] = 40},
            minSize = 10, maxSize = 60, item = "Base.DeadSquirrel"},
    }
end

return G
