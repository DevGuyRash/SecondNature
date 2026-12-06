-- What Mechanics and generator repair assume of the game: numbers worked out by hand from its files and bytecode, and doubles
-- that behave as the game does where the mod touches it (a car and its parts, the player's record of what it worked, a
-- generator). tests/autopilot/mechanics.lua runs the mod over these doubles end to end. Run with the game's media directory, the same
-- scenarios use the installed Vehicles.lua, ISVehiclePartMenu.lua and the installed install, uninstall, generator-repair and
-- generator-switch timed actions instead of the transcriptions below (tests/autopilot/mechanics.lua, as the "stock" check): the
-- transcriptions are then shown to match the game. Nothing here is read back from Second Nature's own code.
local G = {}

-- ------------------------------------------------------------------ numbers, by hand

-- VehicleUtils.calculateInstallationSuccess: a skill below the part's level costs 20 + 15 for each level short, from 100, which
-- stays within 0 and 100 (Vehicles.lua, read, not run).
function G.chance(required, level)
    if level >= required then return 100 end
    return math.max(0, 100 - (20 + (required - level) * 15))
end

-- IsoPlayer.addMechanicsItem (the jar's bytecode): the raw XP of an operation from the part's uninstall skill, rolled with
-- Rand.Next(min, max) (from min up to, not including, max): 6 and up 6 to 13, 4 and up 6 to 9, 2 and up 4 to 7, below 2 a roll of
-- one in three for 4 and else 2; 2 for a part with no Mechanics skill. The doubles roll the lowest (and Rand.Next(3) is never 0).
function G.award(required)
    if not required then return 2 end
    if required >= 6 then return 6 end
    if required >= 4 then return 6 end
    if required >= 2 then return 4 end
    return 2
end
-- The same ranges' means, for the seeds the mod ranks by.
function G.mean(required)
    if not required then return 2 end
    if required >= 6 then return 9.5 end
    if required >= 4 then return 7.5 end
    if required >= 2 then return 5.5 end
    return 8 / 3
end

-- An action's time at a level: its script's time less a fifteenth of it for each level (ISVehiclePartMenu.onInstallPart).
function G.ticks(time, level) return time - level * (time / 15) end

-- The parts of the test car, copied from media/scripts/generated/vehicles/template_*.txt (tests/autopilot/mechanics.lua, with the game's
-- media given, compares each to the file): required Mechanics level, time, tools, what must be in place.
local jack = {type = "Base.Jack", count = 1, keep = true}
local function tool(tag, equip) return {tags = tag, count = 1, keep = true, equip = equip} end
local function rows(...)
    local list = {}
    for index, row in ipairs({...}) do list[tostring(index)] = row end
    return list
end
local function both(spec)
    local install, uninstall = {}, {}
    for key, value in pairs(spec.shared) do install[key], uninstall[key] = value, value end
    for key, value in pairs(spec.install or {}) do install[key] = value end
    for key, value in pairs(spec.uninstall or {}) do uninstall[key] = value end
    install.test, uninstall.test = install.test or "Vehicles.InstallTest.Default", uninstall.test or "Vehicles.UninstallTest.Default"
    return {install = install, uninstall = uninstall, area = spec.area, itemType = spec.itemType, key = spec.key, door = spec.door, weight = spec.weight,
        repair = spec.repair}
end
G.parts = {
    TireFrontLeft = both{area = "TireFrontLeft", itemType = {"Base.NormalTire2"}, weight = 8, shared = {items = rows(jack, tool("base:lugwrench", "primary")),
        time = 400, skills = "Mechanics:1"}, install = {requireInstalled = "BrakeFrontLeft;SuspensionFrontLeft", complete = "Vehicles.InstallComplete.Tire"},
        uninstall = {complete = "Vehicles.UninstallComplete.Tire"}},
    BrakeFrontLeft = both{area = "TireFrontLeft", itemType = {"Base.OldBrake2"}, weight = 4, shared = {items = rows(jack, tool("base:wrench", "primary")),
        time = 300, skills = "Mechanics:3", recipes = "Basic Mechanics", requireUninstalled = "TireFrontLeft"}},
    SuspensionFrontLeft = both{area = "TireFrontLeft", itemType = {"Base.OldSuspension2"}, weight = 6, shared = {items = rows(jack, tool("base:wrench", "primary")),
        time = 300, skills = "Mechanics:3", recipes = "Basic Mechanics", requireUninstalled = "TireFrontLeft"}},
    Battery = both{area = "Engine", itemType = {"Base.CarBattery2"}, weight = 6, key = true, shared = {items = rows(tool("base:screwdriver", "primary")),
        time = 100}, install = {door = "EngineDoor"}, uninstall = {test = "Vehicles.UninstallTest.Battery"}},
    EngineDoor = both{area = "Engine", itemType = {"Base.EngineDoor2"}, weight = 10, key = true, repair = true, shared = {items = rows(tool("base:wrench", "primary")),
        time = 300, skills = "Mechanics:3", recipes = "Basic Mechanics"}},
    GasTank = both{area = "GasTank", itemType = {"Base.NormalGasTank2"}, weight = 12, key = true, shared = {items = rows(tool("base:screwdriver", "secondary"), tool("base:wrench", "primary")),
        time = 500, skills = "Mechanics:5", recipes = "Basic Mechanics"}, uninstall = {requireEmpty = true}},
    Muffler = both{area = "TruckBed", itemType = {"Base.NormalCarMuffler2"}, weight = 7, shared = {items = rows(tool("base:wrench", "primary")),
        time = 500, skills = "Mechanics:5", recipes = "Basic Mechanics"}, install = {door = "EngineDoor"}},
    DoorFrontLeft = both{area = "SeatFrontLeft", itemType = {"Base.FrontCarDoor2"}, weight = 9, key = true, shared = {items = rows(tool("base:wrench", "primary")),
        time = 300, skills = "Mechanics:4", recipes = "Basic Mechanics"}},
    HeadlightLeft = both{area = "Engine", itemType = {"Base.LightBulbCar"}, weight = 1, key = true, shared = {items = rows(tool("base:screwdriver", "primary")),
        time = 100}},
}
G.order = {"TireFrontLeft", "BrakeFrontLeft", "SuspensionFrontLeft", "Battery", "EngineDoor", "GasTank", "Muffler", "DoorFrontLeft", "HeadlightLeft"}

-- ------------------------------------------------------------------ strings the game's Lua calls as Java methods

-- Java's String.split takes a regular expression; the game's Lua splits only on a plain character, or on a backslash and a dot for a dot.
function string.split(text, pattern)
    if pattern == "\\." then pattern = "." end
    local list = {}
    local start = 1
    while true do
        local at = text:find(pattern, start, true)
        if not at then list[#list + 1] = text:sub(start); break end
        list[#list + 1] = text:sub(start, at - 1)
        start = at + #pattern
    end
    return list
end
function string.contains(text, part) return text:find(part, 1, true) ~= nil end

-- ------------------------------------------------------------------ containers the game's Lua walks

-- A container's own methods that VehicleUtils, the install and uninstall actions and the generator actions call.
function G.arm(T, container)
    function container:getAllEvalRecurse(test)
        local found = {}
        local function walk(from)
            for _, item in ipairs(from.items) do
                if test(item) then found[#found + 1] = item end
                if item.kind == "InventoryContainer" then walk(item:getInventory()) end
            end
        end
        walk(self)
        return T.list(found)
    end
    function container:containsID(id) return self:getItemById(id) ~= nil end
    local holds = container.contains
    function container:contains(what)
        if type(what) ~= "string" then return holds(self, what) end
        for _, item in ipairs(self.items) do
            local full = item:getFullType()
            if full == what or full:match("%.(.+)$") == what then return true end
        end
        return false
    end
    function container:AddItem(item) T.add(self, item); return item end
    function container:DoRemoveItem(item) T.remove(self, item) end
    function container:Remove(item) T.remove(self, item) end
    -- ItemContainer.getFirstRecurse (the jar's bytecode): its own items first, then each bag in turn.
    local function firstOfType(from, kind)
        for _, item in ipairs(from.items) do
            if item.kind ~= "InventoryContainer" and item:getFullType():match("%.(.+)$") == kind then return item end
        end
        for _, item in ipairs(from.items) do
            if item.kind == "InventoryContainer" then
                local inner = firstOfType(item:getInventory(), kind)
                if inner then return inner end
            end
        end
    end
    function container:getFirstTypeRecurse(kind) return firstOfType(self, kind) end
    function container:containsTypeRecurse(kind) return firstOfType(self, kind) ~= nil end
    function container:haveThisKeyId(id)
        local list = self:getAllEvalRecurse(function(candidate) return candidate.keyId == id end)
        return list:size() > 0 and list:get(0) or nil
    end
    return container
end

-- A part's item: what the game keeps in a part's slot.
local function partItem(T, id, spec)
    local item = T.item("InventoryItem", {fullType = spec.itemType[1], name = id .. " item", conditionNow = 80, weight = spec.weight or 5})
    function item:getCondition() return self.conditionNow end
    function item:setCondition(value) self.conditionNow = value end
    function item:getActualWeight() return self.weight end
    function item:getTags() return {toArray = function() local list = {} for tag in pairs(self.tags) do list[#list + 1] = tag end return list end} end
    function item:setJobType() end
    function item:setJobDelta() end
    function item:setItemCapacity() end
    function item:isBroken() return self.conditionNow <= 0 end
    function item:getConditionMax() return 100 end
    function item:getHaveBeenRepaired() return self.repaired or 0 end
    function item:setHaveBeenRepaired(value) self.repaired = value end
    function item:setConditionNoSound(value) self.conditionNow = value end
    function item:syncItemFields() end
    function item:getName() return self.name end
    return item
end

-- A carried tool with the tags the install tables ask for.
function G.tool(T, container, kind, fullType, tags)
    local item = T.item("InventoryItem", {fullType = fullType, name = kind, conditionNow = 10, weight = 1})
    for tag in pairs(tags or {}) do item.tags[tag] = true end
    function item:getCondition() return self.conditionNow end
    function item:getActualWeight() return self.weight end
    function item:getTags() return {toArray = function() local list = {} for tag in pairs(self.tags) do list[#list + 1] = tag end return list end} end
    function item:isBroken() return self.conditionNow <= 0 end
    return T.add(container, item)
end

-- A bag in the main inventory with its own container.
function G.bag(T, p, name)
    local inner = G.arm(T, T.container(0, 0))
    inner.root = p.inventory
    local bag = T.item("InventoryContainer", {fullType = "Base.Bag_Schoolbag", name = name or "Schoolbag", inventory = inner, conditionNow = 10, weight = 1})
    inner.containingItem = bag
    T.add(p.inventory, bag)
    function bag:getType() return "Bag_Schoolbag" end
    function bag:getInventory() return inner end
    function bag:getCondition() return self.conditionNow end
    function bag:getTags() return {toArray = function() return {} end} end
    function bag:getActualWeight() return self.weight end
    local function contents()
        local sum = 0
        for _, item in ipairs(inner.items) do sum = sum + (item.weight or 0) end
        return sum
    end
    function bag:getEquippedWeight() return self.weight + contents() end
    function bag:getUnequippedWeight() return self.weight + contents() end
    function bag:isEquipped() return false end
    return bag, inner
end

-- A car key, as the game's Lua reads items (condition, tags): it opens the car whose key id it carries.
function G.key(T, container, keyId, name)
    local key = G.tool(T, container, name or "Car key", "Base.CarKey", {})
    key.keyId = keyId
    return key
end

-- ------------------------------------------------------------------ the car

-- A car with the named parts all fitted: spec = {mech, keyId, alarmed, locked, x, y, parts = {ids}}. `world` is the test's world table.
function G.car(T, world, spec)
    local vehicle = {mech = spec.mech or 777, keyId = spec.keyId or 4242, alarmed = spec.alarmed or false, locked = spec.locked or false,
        x = spec.x or 10, y = spec.y or 10, z = 0, parts = {}, list = {}, running = false}
    vehicle.square = T.square(vehicle.x, vehicle.y, 0)
    function vehicle:getMechanicalID() return self.mech end
    function vehicle:getKeyId() return self.keyId end
    function vehicle:isAlarmed() return self.alarmed end
    function vehicle:isPreviouslyEntered() return false end
    function vehicle:getSquare() return self.square end
    function vehicle:getX() return self.x + 0.5 end
    function vehicle:getY() return self.y + 0.5 end
    function vehicle:getPartCount() return #self.list end
    function vehicle:getPartByIndex(index) return self.list[index + 1] end
    function vehicle:getPartById(id) return self.parts[id] end
    function vehicle:getScript() return {getName = function() return spec.script or "Base.CarNormal" end, getCarModelName = function() return spec.model or "Chevalier" end} end
    function vehicle:isEngineRunning() return self.running end
    function vehicle:isEngineStarted() return self.running end
    function vehicle:isSeatOccupied() return false end
    function vehicle:getSquareForArea() return self.square end
    function vehicle:transmitPartItem() end
    function vehicle:transmitPartCondition() end
    function vehicle:updatePartStats() end
    function vehicle:updateBulletStats() end
    function vehicle:setTireRemoved() end
    function vehicle:canInstallPart(chr, part)
        local tbl = part:getTable("install")
        if not (self.parts[part:getId()] == part and tbl and type(tbl.test) == "string") then return false end
        return VehicleUtils.callLua(tbl.test, self, part, chr) == true
    end
    function vehicle:canUninstallPart(chr, part)
        local tbl = part:getTable("uninstall")
        if not (self.parts[part:getId()] == part and tbl and type(tbl.test) == "string") then return false end
        return VehicleUtils.callLua(tbl.test, self, part, chr) == true
    end
    for _, id in ipairs(spec.parts or G.order) do
        local def = G.parts[id]
        local part = {id = id, def = def, vehicle = vehicle}
        function part:getId() return self.id end
        function part:getVehicle() return self.vehicle end
        function part:getInventoryItem() return self.item end
        function part:setInventoryItem(item)
            self.item = item
            if item then item.container = nil end
        end
        function part:getTable(name) return self.def[name] end
        function part:getArea() return self.def.area end
        function part:getItemType() local list = self.def.itemType; return {size = function() return #list end, get = function(_, i) return list[i + 1] end, isEmpty = function() return #list == 0 end} end
        function part:getScriptPart() return {isMechanicRequireKey = function() return self.def.key == true end,
            isRepairMechanic = function() return self.def.repair == true end} end
        function part:getWheelIndex() return id:find("^Tire") and 0 or -1 end
        function part:getContainerContentAmount() return self.content or 0 end
        function part:getContainerSeatNumber() return -1 end
        function part:getItemContainer() return nil end
        function part:getCondition() return self.condition or 80 end
        function part:setCondition(value) self.condition = math.max(0, math.min(100, value)) end
        function part:doInventoryItemStats() end
        function part:getMechanicSkillInstaller() return 0 end
        function part:isContainer() return false end
        function part:getDoor() return self.door end
        function part:getWindow() return nil end
        if id == "DoorFrontLeft" then
            part.door = {isOpen = function() return false end, isLocked = function() return vehicle.locked end}
        end
        part.item = partItem(T, id, def)
        vehicle.parts[id] = part
        vehicle.list[#vehicle.list + 1] = part
    end
    return vehicle
end

-- ------------------------------------------------------------------ the survivor

-- The player's mechanics record as IsoPlayer keeps it: addMechanicsItem fills it, and awards the XP, only where the game itself
-- does (single player, or the server): on a client the server does both, so the client's own map stays empty.
function G.equip(T, world, p)
    p.mech = {}
    p.server = {mech = {}}
    p.worn = {}
    function p:getWornItems()
        local list = self.worn
        return {size = function() return #list end, get = function(_, index)
            local entry = list[index + 1]
            return {getItem = function() return entry.item end, getLocation = function() return entry.slot end}
        end}
    end
    p.known = {["Basic Mechanics"] = true}
    function p:isMechanicsCheat() return false end
    function p:isTimedActionInstant() return false end
    function p:faceThisObject() end
    function p:isRecipeActuallyKnown(name) return self.known[name] == true end
    function p:getDescriptor() return {isCharacterProfession = function() return false end} end
    function p:hasTrait() return false end
    function p:sendObjectChange() end
    -- What the generator actions' start and perform ask of the character (looting animation, repair sound).
    function p:SetVariable() end
    function p:setMetabolicTarget() end
    function p:playSound() return 1 end
    function p:stopOrTriggerSound() end
    local report = p.reportEvent
    function p:reportEvent(event)
        if event == "EventLootItem" then return end
        return report(self, event)
    end
    function p:getCurrentSquare() return self:getSquare() end
    function p:removeFromHands(item)
        if self.primary == item then self.primary = nil end
        if self.secondary == item then self.secondary = nil end
    end
    -- IsoPlayer.updateMechanicsItems drops a record once the game clock is past it by a day.
    local function live(map, key)
        if map[key] and world.clock > map[key] + 86400000 then map[key] = nil end
        return map[key]
    end
    function p:getMechanicsItem(key) return live(self.mech, tonumber(key)) end
    function p:addMechanicsItem(key, part, at)
        local map = T.client and self.server.mech or self.mech
        local number = tonumber(key)
        if live(map, number) == nil then
            local xp
            for token in tostring(part:getTable("uninstall").skills or ""):gmatch("[^;]+") do
                if token:find("Mechanics", 1, true) then xp = G.award(tonumber(token:match(":(%d+)"))) end
            end
            self.xpOf.Mechanics = self.xpOf.Mechanics + (xp or G.award(nil))
            world.awards = (world.awards or 0) + 1
        end
        map[number] = at
    end
    -- The weight the survivor carries, and the most they can (IsoPlayer.getInventoryWeight and getMaxWeight).
    function p:getMaxWeight() return self.maxWeight or 100 end
    function p:getInventoryWeight()
        local function total(container)
            local sum = 0
            for _, item in ipairs(container.items) do
                sum = sum + (item.weight or 0)
                if item.kind == "InventoryContainer" then sum = sum + total(item:getInventory()) end
            end
            return sum
        end
        return total(self.inventory)
    end
    G.arm(T, p.inventory)
    p.inventoryPage = {inventoryPane = {inventoryPage = {backpacks = {{inventory = p.inventory}}}}}
    p.lootPage.inventoryPane = {inventoryPage = {backpacks = {}}}
    return p
end

-- ------------------------------------------------------------------ globals and rules

-- Everything the game's vehicle Lua expects around it. `media` is the game's media directory, or nil for the transcriptions.
function G.install(T, world, media)
    local function noop() end
    world.clock = world.clock or 1000000000
    world.attempted = {}
    Perks.Mechanics = {name = "Mechanics", getName = function() return "Mechanics" end, getXpForLevel = function() return 100 end,
        getTotalXpForLevel = function(_, level) return level * 100 end}
    Perks.Electricity = {name = "Electricity", getName = function() return "Electricity" end, getXpForLevel = function() return 100 end,
        getTotalXpForLevel = function(_, level) return level * 100 end}
    Perks.FromString = function(name) return Perks[name == "Electricity" and "Electricity" or name] end
    ItemTag.get = function(location) return location end
    ResourceLocation = {of = function(text) return text end}
    SandboxVars.VehicleEasyUse = false
    ISVehicleMechanics = {cheat = false}
    ISVehicleMenu = {onExit = noop}
    IsoObjectChange = {MECHANIC_ACTION_DONE = "mechanic"}
    function ZombRand() return 99 end
    function getPlayerData() return nil end
    function playServerSound() end
    function sendAddItemToContainer() end
    function sendRemoveItemFromContainer() end
    function addXp(p, perk, amount) p.xpOf[perk.name] = (p.xpOf[perk.name] or 0) + amount end
    function round(value, places) local scale = 10 ^ (places or 0) return math.floor(value * scale + 0.5) / scale end
    Rand = {Next = function(a, b) if b == nil then return 1 end return a end}
    LuaEventManager = {AddEvent = noop}
    Events.OnUseVehicle = {Add = noop}
    Events.OnVehicleHorn = {Add = noop}
    Metabolics = {MediumWork = 1, UsingTools = 2}
    ISTransferAction = {GetDropItemOffset = function() return 0, 0, 0 end}
    function getGameTime() return {getNightsSurvived = function() return T.nights end,
        getCalender = function() return {getTimeInMillis = function() return world.clock end} end} end
    -- The game's own clock of work: queue stand-ins for what the mod and the game queue beside the part actions.
    ISPathFindAction = {pathToVehicleArea = function(_, p, vehicle, area)
        local a = T.action(p, "ISPathFindAction", function() p.square = vehicle.square; world.at = area end)
        -- A route the path finder cannot find: the action fails when it starts (ISPathFindAction:update stops it).
        function a:isValid() return not (world.unreachable and world.unreachable[area]) end
        return a
    end}
    -- Items lying on the ground (a part dropped when the pack was full), seen from any square, and picking one up.
    world.floor = {}
    local square = T.square
    function T.square(x, y, z)
        local sq = square(x, y, z)
        function sq:getWorldObjects()
            local list = {}
            -- (An item a transfer has taken out of the floor's container is no longer lying there.)
            for index = #world.floor, 1, -1 do
                local lying = world.floor[index]
                if lying.container ~= nil and lying.container ~= world.floorBox then table.remove(world.floor, index) end
            end
            for _, item in ipairs(world.floor) do list[#list + 1] = {item = item, getItem = function(self) return self.item end, getSquare = function() return sq end} end
            return T.list(list)
        end
        function sq:isFree() return true end
        function sq:isBlockedTo() return false end
        function sq:isAdjacentTo(other) return math.abs(self.x - other:getX()) <= 1 and math.abs(self.y - other:getY()) <= 1 and self.z == other:getZ() end
        function sq:AddWorldInventoryItem(item) world.floor[#world.floor + 1] = item end
        return sq
    end
    ISInventoryPage = {}
    ISGrabItemAction = {new = function(_, p, object)
        return T.action(p, "ISGrabItemAction", function()
            for index, item in ipairs(world.floor) do
                if item == object:getItem() then table.remove(world.floor, index); T.add(p.inventory, item); break end
            end
        end)
    end}
    ISOpenVehicleDoor = {new = function(_, p, vehicle, part)
        local a = T.action(p, "ISOpenVehicleDoor", function() part.opened = true end)
        return a
    end}
    ISCloseVehicleDoor = {new = function(_, p, vehicle, part) return T.action(p, "ISCloseVehicleDoor", function() part.opened = false end) end}
    ISWorldObjectContextMenu = ISWorldObjectContextMenu or {}
    ISWorldObjectContextMenu.equip = function(p, current, item, primary)
        ISTimedActionQueue.add(T.action(p, "ISEquipWeaponAction", function()
            if primary then p.primary = item else p.secondary = item end
        end))
    end
    ISUnequipAction = {new = function(_, p, item, _, reason)
        local a = T.action(p, "ISUnequipAction", function()
            p:removeFromHands(item)
            for index, entry in ipairs(p.worn) do if entry.item == item then table.remove(p.worn, index); break end end
        end)
        a.item, a.reason = item, reason
        return a
    end}
    ISWearClothing = {new = function(_, p, item)
        local a = T.action(p, "ISWearClothing", function() p.worn[#p.worn + 1] = {item = item, slot = item.slot or "Back"} end)
        function a:isValid() return true end
        return a
    end}
    ISDropWorldItemAction = {new = function(_, p, item, sq)
        local a
        a = T.action(p, "ISDropWorldItemAction", function()
            T.remove(p.inventory, item)
            world.floor[#world.floor + 1] = item
            world.placed = world.placed or {}
            world.placed[#world.placed + 1] = {item = item, place = a.isPlaceItem == true, x = sq:getX(), y = sq:getY()}
        end)
        function a:isValid()
            if self.isPlaceItem and not sq:isAdjacentTo(p:getSquare()) then return false end
            return p.inventory:contains(item)
        end
        -- On a client the server places the item: it leaves the client's inventory, the client's action then fails its check and
        -- is stopped though it ran to the end, and a stopped head resets the queue (seen in the real game, 0.32.0).
        -- There the loot pane's refresh puts the placed item in the floor's container, which a pick-up transfers it from.
        local perform = a.perform
        function a:perform()
            if not T.client then return perform(self) end
            self.effect()
            world.floorBox = world.floorBox or T.container()
            world.floorBox.floor = true
            T.add(world.floorBox, item)
            self:stop()
        end
        return a
    end}
    ISInventoryPaneContextMenu = ISInventoryPaneContextMenu or {}
    ISInventoryPaneContextMenu.equipWeapon = function(item, primary, twoHands, playerNum)
        local p = getSpecificPlayer(playerNum)
        ISTimedActionQueue.add(T.action(p, "ISEquipWeaponAction", function()
            if primary then p.primary = item else p.secondary = item end
            if twoHands then p.primary, p.secondary = item, item end
        end))
    end
    -- The base of every timed action: the queue's begin and the game's stop and perform.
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
        self.begins = (self.begins or 0) + 1
        self.action = {forceStop = function() me.forceStopped = true; me:stop() end, forceComplete = function() me:perform() end,
            getJobDelta = function() return 0 end}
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
    function ISBaseTimedAction:getJobDelta() return 0 end
    package.loaded["TimedActions/ISBaseTimedAction"] = true
    package.preload["TimedActions/ISInventoryTransferUtil"] = function() return true end

    if not isServer then function isServer() return false end end
    luautils = luautils or {}
    function luautils.tableContains(list, value)
        for _, candidate in ipairs(list) do if candidate == value then return true end end
        return false
    end
    -- luautils.walkAdj with keepActions: a walk beside the square (the stock one clears the queue without it, which the mod never asks).
    function luautils.walkAdj(p, square, keepActions)
        assert(keepActions, "Do not clear standing or user actions when walking")
        local beside = T.square(square:getX() - 1, square:getY(), square:getZ())
        ISTimedActionQueue.add(T.action(p, "ISWalkToTimedAction", function() p.square = beside end))
        return true
    end
    if not ISTimedActionQueue.addAfter then
        function ISTimedActionQueue.addAfter(previous, action)
            local q = ISTimedActionQueue.getTimedActionQueue(action.character)
            for index, queued in ipairs(q.queue) do
                if queued == previous then
                    table.insert(q.queue, index + 1, action)
                    action.character.history[#action.character.history + 1] = action.Type
                    return action
                end
            end
        end
    end
    -- The script manager as VehicleUtils.getItemScripts asks it: an item by full type, the items carrying a tag.
    function getItem(full)
        if full == "Base.Jack" then return {getFullName = function() return full end} end
        for _, set in pairs(G.tagged) do if set[full] then return {getFullName = function() return full end} end end
        return nil
    end
    function getScriptManager()
        return {getItemsTag = function(_, tag)
            local list = {}
            for full in pairs(G.tagged[tag] or {}) do list[#list + 1] = {getFullName = function() return full end} end
            table.sort(list, function(a, b) return a.getFullName() < b.getFullName() end)
            return {isEmpty = function() return #list == 0 end, size = function() return #list end, get = function(_, index) return list[index + 1] end}
        end}
    end
    local function read(path)
        local file = assert(io.open(media .. "/lua/" .. path, "rb"), path)
        local text = file:read("*a")
        file:close()
        return text
    end
    if media then
        for _, path in ipairs({"server/Vehicles/Vehicles.lua", "shared/Vehicles/TimedActions/ISInstallVehiclePart.lua",
                "shared/Vehicles/TimedActions/ISUninstallVehiclePart.lua", "client/Vehicles/ISUI/ISVehiclePartMenu.lua",
                "shared/TimedActions/ISFixGenerator.lua", "shared/TimedActions/ISActivateGenerator.lua"}) do
            assert(loadstring(read(path), "@" .. path))()
        end
        world.rules = "installed"
    else
        G.transcribe(T, world)
        world.rules = "transcribed"
    end
    -- Whatever acts on a part is recorded (after the real or the transcribed class has been defined).
    for _, name in ipairs({"ISInstallVehiclePart", "ISUninstallVehiclePart"}) do
        local class = _G[name]
        local new = class.new
        class.new = function(self, character, part, ...)
            world.attempted[#world.attempted + 1] = {kind = name, part = part:getId(), level = character:getPerkLevel(Perks.Mechanics)}
            return new(self, character, part, ...)
        end
    end
    ISInventoryPaneContextMenu = ISInventoryPaneContextMenu or {}
    ISInventoryPaneContextMenu.transferIfNeeded = function(player, item)
        if item.size and item.get then
            for index = 0, item:size() - 1 do ISInventoryPaneContextMenu.transferIfNeeded(player, item:get(index)) end
            return
        end
        if item:getContainer() ~= player:getInventory() then
            ISTimedActionQueue.add(ISInventoryTransferUtil.newInventoryTransferAction(player, item, item:getContainer(), player:getInventory()))
        end
    end
    G.fixing(T, world, media)
end

-- The transcriptions: the parts of Vehicles.lua, ISVehiclePartMenu.lua and the install and uninstall actions the mod reaches,
-- short, kept to what those files do.
function G.transcribe(T, world)
    Vehicles = {InstallTest = {}, UninstallTest = {}, InstallComplete = {}, UninstallComplete = {}}
    VehicleUtils = {}
    function VehicleUtils.split(text, pattern) local list = text:split(pattern) return list[1], list[2], list[3], list[4] end
    function VehicleUtils.callLua(name, a, b, c, d)
        local at = _G
        local list = name:split(".")
        for index = 1, #list - 1 do at = at[list[index]] end
        return at[list[#list]](a, b, c, d)
    end
    function VehicleUtils.calculateInstallationSuccess(perks, chr, chrPerks)
        local success, failure = 100, 0
        if perks and perks ~= "" then
            for _, perk in ipairs(perks:split(";")) do
                local name, level = VehicleUtils.split(perk, ":")
                level = tonumber(level)
                local have = chrPerks and chrPerks[name] or chr:getPerkLevel(Perks.FromString(name))
                if have < level then
                    success = success - (20 + (level - have) * 15)
                    failure = failure + (20 + (level - have) * 15)
                end
            end
        end
        return math.min(math.max(success, 0), 100), math.min(math.max(failure, 0), 100)
    end
    function VehicleUtils.getPerksTableForChr(perks, chr)
        local result = {}
        if perks and perks ~= "" then
            for _, perk in ipairs(perks:split(";")) do
                local name = VehicleUtils.split(perk, ":")
                result[name] = chr:getPerkLevel(Perks.FromString(name))
            end
        end
        return result
    end
    function VehicleUtils.testProfession(chr, professions)
        if not professions or professions == "" then return true end
        for _, name in ipairs(professions:split(";")) do if chr:getDescriptor():isCharacterProfession(name) then return true end end
        return false
    end
    function VehicleUtils.testTraits(chr, traits)
        if not traits or traits == "" then return true end
        for _, name in ipairs(traits:split(";")) do if not chr:hasTrait(name) then return false end end
        return true
    end
    function VehicleUtils.testRecipes(chr, recipes)
        if not recipes or recipes == "" then return true end
        for _, name in ipairs(recipes:split(";")) do if not chr:isRecipeActuallyKnown(name) then return false end end
        return true
    end
    function VehicleUtils.getContainers(playerNum)
        local containers = {}
        local function walk(container)
            for _, known in ipairs(containers) do if known == container then return end end
            containers[#containers + 1] = container
            local bags = container:getAllEvalRecurse(function(item) return item.kind == "InventoryContainer" end)
            for index = 0, bags:size() - 1 do walk(bags:get(index):getInventory()) end
        end
        for _, pack in ipairs(getPlayerInventory(playerNum).inventoryPane.inventoryPage.backpacks) do walk(pack.inventory) end
        for _, pack in ipairs(getPlayerLoot(playerNum).inventoryPane.inventoryPage.backpacks) do containers[#containers + 1] = pack.inventory end
        return containers
    end
    function VehicleUtils.getItems(playerNum)
        local typeToItem, tagToItem = {}, {}
        for _, container in ipairs(VehicleUtils.getContainers(playerNum)) do
            for _, item in ipairs(container.items) do
                if item:getCondition() > 0 then
                    typeToItem[item:getFullType()] = typeToItem[item:getFullType()] or {}
                    table.insert(typeToItem[item:getFullType()], item)
                    for _, tag in ipairs(item:getTags():toArray()) do
                        tagToItem[tag] = tagToItem[tag] or {}
                        table.insert(tagToItem[tag], item)
                    end
                end
            end
        end
        return typeToItem, tagToItem
    end
    function VehicleUtils.testItems(chr, items, typeToItem, tagToItem)
        if not items then return true end
        for _, item in pairs(items) do
            local found = item.type ~= nil and typeToItem[item.type] ~= nil
            if tagToItem and item.tags then
                for _, tag in ipairs(item.tags:split(";")) do
                    if tagToItem[ItemTag.get(ResourceLocation.of(tag))] ~= nil then found = true; break end
                end
            end
            if not found then return false end
        end
        return true
    end
    function VehicleUtils.getItemScripts(items)
        local result = {}
        for _, item in pairs(items or {}) do
            local row = {item = item, scripts = {}}
            result[#result + 1] = row
            if item.type then row.scripts[#row.scripts + 1] = {script = {getFullName = function() return item.type end}} end
            for _, tag in ipairs(item.tags and item.tags:split(";") or {}) do
                for full in pairs(G.tagged[tag] or {}) do row.scripts[#row.scripts + 1] = {script = {getFullName = function() return full end}} end
            end
        end
        return result
    end
    function VehicleUtils.CheckForUnlockedDoorsWindows(vehicle)
        for index = 0, vehicle:getPartCount() do
            local part = vehicle:getPartByIndex(index)
            if not part then return false end
            if part:getId() ~= "EngineDoor" and part:getDoor() and (part:getDoor():isOpen() or not part:getDoor():isLocked() or not part:getInventoryItem()) then return true end
        end
        return false
    end
    function VehicleUtils.RequiredKeyNotFound(part, chr)
        if not part then return false end
        local vehicle = part:getVehicle()
        if not part:getScriptPart():isMechanicRequireKey() then return false end
        if SandboxVars.VehicleEasyUse then return false end
        if VehicleUtils.CheckForUnlockedDoorsWindows(vehicle) then return false end
        if chr and chr:getInventory():haveThisKeyId(vehicle:getKeyId()) then return false end
        return true
    end
    local function requirements(tbl, vehicle, part, chr, typeToItem, tagToItem)
        return VehicleUtils.testProfession(chr, tbl.professions) and VehicleUtils.testRecipes(chr, tbl.recipes)
            and VehicleUtils.testTraits(chr, tbl.traits) and VehicleUtils.testItems(chr, tbl.items, typeToItem, tagToItem)
            and not VehicleUtils.RequiredKeyNotFound(part, chr)
    end
    function Vehicles.InstallTest.Default(vehicle, part, chr)
        local tbl = part:getTable("install")
        if not tbl or part:getInventoryItem() or part:getItemType():isEmpty() then return false end
        local typeToItem, tagToItem = VehicleUtils.getItems(chr:getPlayerNum())
        for _, id in ipairs((tbl.requireInstalled or ""):split(";")) do
            if id ~= "" and (not vehicle:getPartById(id) or not vehicle:getPartById(id):getInventoryItem()) then return false end
        end
        return requirements(tbl, vehicle, part, chr, typeToItem, tagToItem)
    end
    function Vehicles.UninstallTest.Default(vehicle, part, chr)
        local tbl = part:getTable("uninstall")
        if not tbl or not part:getInventoryItem() or part:getItemType():isEmpty() then return false end
        local typeToItem, tagToItem = VehicleUtils.getItems(chr:getPlayerNum())
        if tbl.requireUninstalled and vehicle:getPartById(tbl.requireUninstalled) and vehicle:getPartById(tbl.requireUninstalled):getInventoryItem() then return false end
        if not requirements(tbl, vehicle, part, chr, typeToItem, tagToItem) then return false end
        if tbl.requireEmpty and round(part:getContainerContentAmount(), 3) > 0 then return false end
        return true
    end
    function Vehicles.UninstallTest.Battery(vehicle, part, chr)
        return Vehicles.UninstallTest.Default(vehicle, part, chr) and not vehicle:isEngineStarted() and not vehicle:isEngineRunning()
    end
    function Vehicles.InstallComplete.Tire(vehicle, part) vehicle:setTireRemoved(part:getWheelIndex(), false) end
    function Vehicles.UninstallComplete.Tire(vehicle, part) vehicle:setTireRemoved(part:getWheelIndex(), true) end

    -- The stock menu (ISVehiclePartMenu.onInstallPart and onUninstallPart): the walk, the tools, the hood, the action.
    ISVehiclePartMenu = {}
    function ISVehiclePartMenu.toPlayerInventory(p, item)
        if item and item:getContainer() and item:getContainer() ~= p:getInventory() then
            ISTimedActionQueue.add(ISInventoryTransferUtil.newInventoryTransferAction(p, item, item:getContainer(), p:getInventory()))
        end
    end
    local function toolItems(p, tbl)
        local typeToItem = VehicleUtils.getItems(p:getPlayerNum())
        local rows = {}
        for _, row in ipairs(VehicleUtils.getItemScripts(tbl.items)) do rows[#rows + 1] = {row = row, typeToItem = typeToItem} end
        return rows
    end
    function ISVehiclePartMenu.transferRequiredItems(p, part, tbl)
        if not tbl or not tbl.items then return end
        for _, entry in ipairs(toolItems(p, tbl)) do
            for _, thing in ipairs(entry.row.scripts) do
                local full = thing.script:getFullName()
                if entry.typeToItem[full] and #entry.typeToItem[full] > 0 and not entry.row.item.equip then
                    ISVehiclePartMenu.toPlayerInventory(p, table.remove(entry.typeToItem[full], 1))
                    break
                end
            end
        end
    end
    function ISVehiclePartMenu.equipRequiredItems(p, part, tbl)
        if not tbl or not tbl.items then return end
        for _, entry in ipairs(toolItems(p, tbl)) do
            for _, thing in ipairs(entry.row.scripts) do
                local full = thing.script:getFullName()
                if entry.typeToItem[full] then
                    if entry.row.item.equip == "primary" then ISWorldObjectContextMenu.equip(p, p:getPrimaryHandItem(), entry.typeToItem[full][1], true)
                    elseif entry.row.item.equip == "secondary" then ISWorldObjectContextMenu.equip(p, p:getSecondaryHandItem(), entry.typeToItem[full][1], false) end
                    break
                end
            end
        end
    end
    local function work(p, part, tbl, which, item)
        if p:getVehicle() then ISVehicleMenu.onExit(p) end
        if which == "install" then ISVehiclePartMenu.toPlayerInventory(p, item) end
        ISVehiclePartMenu.transferRequiredItems(p, part, tbl)
        ISTimedActionQueue.add(ISPathFindAction:pathToVehicleArea(p, part:getVehicle(), tbl.area or part:getArea()))
        ISVehiclePartMenu.equipRequiredItems(p, part, tbl)
    end
    local function hood(part)
        local keyvalues = part:getTable("install")
        if keyvalues.door then
            local door = part:getVehicle():getPartById(keyvalues.door)
            if door and door:getDoor() and door:getInventoryItem() and not door:getDoor():isOpen() then return door end
        end
    end
    function ISVehiclePartMenu.onInstallPart(p, part, item)
        work(p, part, part:getTable("install"), "install", item)
        local keyvalues, cover = part:getTable("install"), hood(part)
        local time = tonumber(keyvalues.time) or 50
        if cover then ISTimedActionQueue.add(ISOpenVehicleDoor:new(p, part:getVehicle(), cover)) end
        ISTimedActionQueue.add(ISInstallVehiclePart:new(p, part, item, time - (p:getPerkLevel(Perks.Mechanics) * (time / 15))))
        if cover then ISTimedActionQueue.add(ISCloseVehicleDoor:new(p, part:getVehicle(), cover)) end
    end
    function ISVehiclePartMenu.onUninstallPart(p, part)
        work(p, part, part:getTable("uninstall"), "uninstall")
        local keyvalues, cover = part:getTable("install"), hood(part)
        local time = tonumber(keyvalues.time) or 50
        if cover then ISTimedActionQueue.add(ISOpenVehicleDoor:new(p, part:getVehicle(), cover)) end
        ISTimedActionQueue.add(ISUninstallVehiclePart:new(p, part, time))
        if cover then ISTimedActionQueue.add(ISCloseVehicleDoor:new(p, part:getVehicle(), cover)) end
    end

    -- ISInstallVehiclePart and ISUninstallVehiclePart: isValid and complete, as the shared files have them.
    ISInstallVehiclePart = ISBaseTimedAction:derive("ISInstallVehiclePart")
    function ISInstallVehiclePart:isValid()
        return self.vehicle:canInstallPart(self.character, self.part) and self.character:getInventory():contains(self.item)
    end
    function ISInstallVehiclePart:complete()
        if self.item == nil or not self.vehicle then return false end
        self.character:removeFromHands(self.item)
        self.character:getInventory():DoRemoveItem(self.item)
        local perksTable = VehicleUtils.getPerksTableForChr(self.part:getTable("install").skills, self.character)
        local success, failure = VehicleUtils.calculateInstallationSuccess(self.part:getTable("install").skills, self.character, perksTable)
        if ZombRand(100) < success then
            self.part:setInventoryItem(self.item, self.character:getPerkLevel(Perks.Mechanics))
            local tbl = self.part:getTable("install")
            if tbl and tbl.complete then VehicleUtils.callLua(tbl.complete, self.vehicle, self.part) end
            self.character:addMechanicsItem(self.item:getID() .. self.vehicle:getMechanicalID() .. "1", self.part, getGameTime():getCalender():getTimeInMillis())
        elseif ZombRand(100) < failure then
            self.item:setCondition(self.item:getCondition() - ZombRand(5, 10))
            self.character:getInventory():AddItem(self.item)
            addXp(self.character, Perks.Mechanics, 1)
        else
            self.character:getInventory():AddItem(self.item)
            addXp(self.character, Perks.Mechanics, 1)
        end
        return true
    end
    function ISInstallVehiclePart:new(character, part, item, maxTime)
        local o = ISBaseTimedAction.new(self, character)
        o.part, o.vehicle, o.item, o.maxTime = part, part:getVehicle(), item, maxTime
        return o
    end
    ISUninstallVehiclePart = ISBaseTimedAction:derive("ISUninstallVehiclePart")
    function ISUninstallVehiclePart:isValid()
        return self.part:getInventoryItem() and self.vehicle:canUninstallPart(self.character, self.part)
    end
    function ISUninstallVehiclePart:complete()
        if not self.vehicle then return false end
        local perksTable = VehicleUtils.getPerksTableForChr(self.part:getTable("install").skills, self.character)
        local success, failure = VehicleUtils.calculateInstallationSuccess(self.part:getTable("install").skills, self.character, perksTable)
        local item = self.part:getInventoryItem()
        if not item then return false end
        if ZombRand(100) < success then
            self.part:setInventoryItem(nil)
            local tbl = self.part:getTable("uninstall")
            if tbl and tbl.complete then VehicleUtils.callLua(tbl.complete, self.vehicle, self.part, item) end
            if self.character:getInventory():hasRoomFor(self.character, item) then self.character:getInventory():AddItem(item)
            else world.dropped = (world.dropped or 0) + 1; self.character:getCurrentSquare():AddWorldInventoryItem(item) end
            self.character:addMechanicsItem(item:getID() .. self.vehicle:getMechanicalID() .. "0", self.part, getGameTime():getCalender():getTimeInMillis())
        elseif ZombRand(failure) < 100 then
            self.part:setCondition(self.part:getCondition() - ZombRand(5, 10))
            addXp(self.character, Perks.Mechanics, 1)
        end
        return true
    end
    function ISUninstallVehiclePart:new(character, part, workTime)
        local o = ISBaseTimedAction.new(self, character)
        o.part, o.vehicle, o.workTime = part, part:getVehicle(), workTime
        return o
    end

    -- ISFixGenerator and ISActivateGenerator (shared/TimedActions): the repair goes on by itself while scrap is carried.
    ISFixGenerator = ISBaseTimedAction:derive("ISFixGenerator")
    function ISFixGenerator:isValid()
        return self.generator:getObjectIndex() ~= -1 and not self.generator:isActivated() and self.generator:getCondition() < 100
            and self.character:getInventory():containsTypeRecurse("ElectronicsScrap")
    end
    function ISFixGenerator:continueFixing()
        if self.generator:getCondition() < 100 then
            local scrap = self.character:getInventory():getFirstTypeRecurse("ElectronicsScrap")
            if scrap then
                local after = self
                if scrap:getContainer() ~= self.character:getInventory() then
                    after = ISInventoryTransferUtil.newInventoryTransferAction(self.character, scrap, scrap:getContainer(), self.character:getInventory())
                    ISTimedActionQueue.addAfter(self, after)
                end
                ISTimedActionQueue.addAfter(after, ISFixGenerator:new(self.character, self.generator))
            end
        end
    end
    function ISFixGenerator:complete()
        local scrap = self.character:getInventory():getFirstTypeRecurse("ElectronicsScrap")
        if not scrap then return false end
        self.character:removeFromHands(scrap)
        self.character:getInventory():Remove(scrap)
        self.generator:setCondition(self.generator:getCondition() + 4 + (1 * (self.character:getPerkLevel(Perks.Electricity)) / 2))
        addXp(self.character, Perks.Electricity, 5)
        if not isClient() and not isServer() then self:continueFixing() end
        return true
    end
    function ISFixGenerator:new(character, generator)
        local o = ISBaseTimedAction.new(self, character)
        o.generator = generator
        return o
    end
    ISActivateGenerator = ISBaseTimedAction:derive("ISActivateGenerator")
    function ISActivateGenerator:isValid()
        if self.activate == self.generator:isActivated() then return false end
        if self.activate and not self.generator:isConnected() or self.generator:getFuel() <= 0 or self.generator:getCondition() <= 0 then return false end
        return self.generator:getObjectIndex() ~= -1
    end
    function ISActivateGenerator:complete()
        if self.activate and self.generator:getCondition() <= 50 and ZombRand(2) == 0 then self.generator:failToStart()
        else self.generator:setActivated(self.activate) end
        return true
    end
    function ISActivateGenerator:new(character, generator, activate)
        local o = ISBaseTimedAction.new(self, character)
        o.generator, o.activate = generator, activate
        return o
    end
end
G.tagged = {["base:wrench"] = {["Base.Wrench"] = true, ["Base.PipeWrench"] = true}, ["base:screwdriver"] = {["Base.Screwdriver"] = true},
    ["base:lugwrench"] = {["Base.LugWrench"] = true}}

-- ------------------------------------------------------------------ a generator

-- The game's IsoGenerator where the mod and the actions touch it (an int condition, as setCondition takes one).
function G.generator(T, p, spec)
    local square = T.square(spec.x, spec.y, spec.z or 0)
    local generator = {condition = spec.condition or 50, fuel = spec.fuel or 10, activated = spec.on or false, connected = spec.connected ~= false, square = square}
    function generator:getCondition() return self.condition end
    function generator:setCondition(value) self.condition = math.max(0, math.min(100, math.floor(value))) end
    function generator:isActivated() return self.activated end
    function generator:setActivated(value) self.activated = value end
    function generator:getFuel() return self.fuel end
    function generator:isConnected() return self.connected end
    function generator:failToStart() self.activated = false; self.failed = (self.failed or 0) + 1 end
    function generator:getObjectIndex() return 0 end
    function generator:getSquare() return self.square end
    function generator:sync() end
    square.getGenerator = function() return generator end
    T.loadSquare(p, square)
    return generator
end

-- ------------------------------------------------------------------ repairing a part

-- The hood's fixes as media/scripts/generated/vehicles/vehiclesfixing.txt has them, in its order (a fixer's name is bare: the
-- game's repair menu puts the fixing's module before it).
G.hoodFixes = {
    {name = "Fix Hood Welding", global = {name = "BlowTorch", uses = 2}, modifier = 1.2,
        fixers = {{name = "SheetMetal", uses = 1, skills = {{"MetalWelding", 1}, {"Mechanics", 2}}},
            {name = "SmallSheetMetal", uses = 2, skills = {{"MetalWelding", 1}, {"Mechanics", 2}}}}},
    {name = "Fix Hood", global = {name = "Screws", uses = 8}, modifier = 0.5, fixers = {{name = "SheetMetal", uses = 1, skills = {{"Mechanics", 2}}}}},
}

-- FixingManager and Fixing (the jar's bytecode): the repair's chance to fail is 3, plus 30 a level short of each fixer skill, less
-- 5 a level over it, plus 2 x (times repaired + 1), within 0 and 100; on success the item gains (max - condition) x the share
-- repaired, at least 1: the first fixer 50, the second 20, the rest 10, each over (times repaired + 1), plus 5 a level over each
-- skill (25 at most) or less 15 a level short, times the fixing's condition modifier, within 0 and 100; on failure it loses 1. Either
-- way the fixer and the global item are used up. Each fixer skill earns Rand.Next(3, 6) XP on success.
function G.fixing(T, world, media)
    Perks.MetalWelding = Perks.MetalWelding or {name = "MetalWelding", getName = function() return "Metalworking" end}
    local function list(items) return T.list(items) end
    local function full(name) return name:find(".", 1, true) and name or ("Base." .. name) end
    local function carried(player, name)
        local found = {}
        local function walk(container)
            for _, item in ipairs(container.items) do
                if item:getFullType() == full(name) then found[#found + 1] = item end
                if item.kind == "InventoryContainer" then walk(item:getInventory()) end
            end
        end
        walk(player:getInventory())
        return found
    end
    local function usesOf(item) return item.uses or 1 end
    local function row(spec)
        local skills = {}
        for _, pair in ipairs(spec.skills or {}) do
            skills[#skills + 1] = {getSkillName = function() return pair[1] end, getSkillLevel = function() return pair[2] end}
        end
        return {spec = spec, getFixerName = function() return spec.name end, getNumberOfUse = function() return spec.uses end,
            getFixerSkills = function() return #skills > 0 and list(skills) or nil end}
    end
    local fixings = {}
    for _, spec in ipairs(G.hoodFixes) do
        local rows = {}
        for _, fixer in ipairs(spec.fixers) do rows[#rows + 1] = row(fixer) end
        local fixing = {spec = spec, rows = rows, global = spec.global and row(spec.global)}
        function fixing:getFixers() return list(self.rows) end
        function fixing:getGlobalItem() return self.global end
        function fixing:getModule() return {getName = function() return "Base" end} end
        function fixing:getConditionModifier() return self.spec.modifier end
        -- Fixing.countUses counts through PredicateRequired, which stops taking items once the fixer's number of uses is met:
        -- it never says more than the repair needs (seen in the real game: 6 sheets of metal counted as 1).
        function fixing:countUses(player, fixer)
            local total = 0
            for _, item in ipairs(carried(player, fixer:getFixerName())) do
                if total < fixer:getNumberOfUse() then total = total + usesOf(item) end
            end
            return total
        end
        function fixing:getRequiredItems(player, fixer)
            local items = {}
            for _, which in ipairs({fixer, self.global}) do
                local need, have = which:getNumberOfUse(), 0
                for _, item in ipairs(carried(player, which:getFixerName())) do
                    if have < need then items[#items + 1] = item; have = have + usesOf(item) end
                end
                if have < need then return nil end
            end
            return list(items)
        end
        fixings[#fixings + 1] = fixing
    end
    local function level(chr, name) return chr:getPerkLevel(Perks.FromString(name)) end
    FixingManager = {}
    function FixingManager.getFixes(item)
        local hood = item and item:getFullType():find("^Base%.EngineDoor") ~= nil
        return list(hood and fixings or {})
    end
    function FixingManager.getChanceOfFail(item, chr, fixing, fixer)
        local chance = 3
        for _, pair in ipairs(fixer.spec.skills or {}) do
            local have = level(chr, pair[1])
            if have < pair[2] then chance = chance + (pair[2] - have) * 30 else chance = chance - (have - pair[2]) * 5 end
        end
        chance = chance + (item:getHaveBeenRepaired() + 1) * 2
        return math.max(0, math.min(100, chance))
    end
    function FixingManager.getCondRepaired(item, chr, fixing, fixer)
        local index = 0
        for at, candidate in ipairs(fixing.rows) do if candidate == fixer then index = at - 1 end end
        local share = (index == 0 and 50 or index == 1 and 20 or 10) * (1 / (item:getHaveBeenRepaired() + 1))
        for _, pair in ipairs(fixer.spec.skills or {}) do
            local have = level(chr, pair[1])
            if have > pair[2] then share = share + math.min((have - pair[2]) * 5, 25) else share = share - (pair[2] - have) * 15 end
        end
        return math.max(0, math.min(100, share * fixing:getConditionModifier()))
    end
    local function useUp(chr, which)
        local left = which:getNumberOfUse()
        for _, item in ipairs(carried(chr, which:getFixerName())) do
            if left <= 0 then break end
            if item.uses then
                local take = math.min(item.uses, left)
                item.uses, left = item.uses - take, left - take
            else
                T.remove(item:getContainer() or chr:getInventory(), item)
                left = left - 1
            end
        end
    end
    function FixingManager.fixItem(item, chr, fixing, fixer)
        if Rand.Next(100) >= FixingManager.getChanceOfFail(item, chr, fixing, fixer) then
            for _, pair in ipairs(fixer.spec.skills or {}) do addXp(chr, Perks.FromString(pair[1]), Rand.Next(3, 6)) end
            local repaired = math.floor((item:getConditionMax() - item:getCondition()) * (FixingManager.getCondRepaired(item, chr, fixing, fixer) / 100) + 0.5)
            if repaired == 0 then repaired = 1 end
            item:setConditionNoSound(item:getCondition() + repaired)
            item:setHaveBeenRepaired(item:getHaveBeenRepaired() + 1)
        elseif item:getCondition() > 0 then
            item:setCondition(item:getCondition() - 1)
        end
        useUp(chr, fixer)
        if fixing:getGlobalItem() then useUp(chr, fixing:getGlobalItem()) end
        world.fixed = (world.fixed or 0) + 1
        return item
    end
    -- ISInventoryPaneContextMenu.onFix (client/ISUI/ISInventoryPaneContextMenu.lua), transcribed: the items to the main inventory,
    -- then the vehicle part's own fix action.
    ISInventoryPaneContextMenu.onFix = function(brokenObject, player, fixingNum, fixerNum, vehiclePart)
        local playerObj = getSpecificPlayer(player)
        if not vehiclePart then ISInventoryPaneContextMenu.transferIfNeeded(playerObj, brokenObject) end
        local fixing = FixingManager.getFixes(brokenObject):get(fixingNum)
        local fixer = fixing:getFixers():get(fixerNum)
        local items = fixing:getRequiredItems(playerObj, fixer, brokenObject)
        if not items then return end
        ISInventoryPaneContextMenu.transferIfNeeded(playerObj, items)
        world.fixQueued = {fixing = fixingNum, fixer = fixerNum, part = vehiclePart and vehiclePart:getId()}
        ISTimedActionQueue.add(ISFixVehiclePartAction:new(playerObj, vehiclePart, fixingNum, fixerNum))
    end
    if media then
        local file = assert(io.open(media .. "/lua/shared/TimedActions/ISFixVehiclePartAction.lua", "rb"))
        local text = file:read("*a")
        file:close()
        assert(loadstring(text, "@shared/TimedActions/ISFixVehiclePartAction.lua"))()
        return
    end
    -- ISFixVehiclePartAction (shared/TimedActions), transcribed: the fixer carried by name, then the fix and the part's condition.
    ISFixVehiclePartAction = ISBaseTimedAction:derive("ISFixVehiclePartAction")
    function ISFixVehiclePartAction:isValid() return self.character:getInventory():contains(self.fixer:getFixerName()) end
    function ISFixVehiclePartAction:complete()
        FixingManager.fixItem(self.item, self.character, self.fixing, self.fixer)
        self.vehiclePart:setCondition(self.item:getCondition())
        self.vehiclePart:doInventoryItemStats(self.item, self.vehiclePart:getMechanicSkillInstaller())
        self.vehiclePart:getVehicle():updatePartStats()
        self.vehiclePart:getVehicle():transmitPartItem(self.vehiclePart)
        return true
    end
    function ISFixVehiclePartAction:new(character, vehiclePart, fixingNum, fixerNum)
        local o = ISBaseTimedAction.new(self, character)
        o.vehiclePart, o.item = vehiclePart, vehiclePart:getInventoryItem()
        o.fixing = FixingManager.getFixes(o.item):get(fixingNum)
        o.fixer = o.fixing:getFixers():get(fixerNum)
        return o
    end
end

return G
