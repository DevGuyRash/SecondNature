-- What Reloading assumes of the installed game, read from its own files and run on its own actions
-- over item and character doubles. Pass the game's media directory. Nothing here comes from Second Nature's
-- code except what is compared: the odds, the rack-free rule, and the effects the doubles in
-- tests/autopilot/reloading.lua stand in for.
package.path = "mods/SecondNature/common/media/lua/client/?.lua;" .. package.path
next = nil
local media = assert(arg and arg[1], "Pass the installed game media directory")
package.loaded["SecondNature/Autopilot/Grid"] = {favorite = function() return false end}
package.loaded["SecondNature/Core/World/Memory/Hints"] = {storageSuffix = function() return nil end}
local Firearms = require "SecondNature/Autopilot/Firearms"
local Runner

local function read(path)
    local file = assert(io.open(media .. "/lua/" .. path, "rb"), path)
    local text = file:read("*a")
    file:close()
    return text
end
local passes = 0
local function test(name, fn) fn(); passes = passes + 1; print("PASS " .. name) end

-- The chance and XP an animation event rolls: "chance = 5; local xp = 1; if level < 5 then chance = 2; xp = 4".
local function odds(path)
    local text = read(path)
    local high = text:match("local chance = (%d+)")  or text:match("local chance = (%d+);")
    local highXp = text:match("local xp = (%d+)")
    local low, lowXp = text:match("< 5 then%s*chance = (%d+);?%s*xp = (%d+)")
    return {highChance = tonumber(high), highXp = tonumber(highXp), lowChance = tonumber(low), lowXp = tonumber(lowXp)}
end

test("the XP odds the mod uses are the ones the game's three reloading actions roll", function()
    local load = odds("shared/TimedActions/ISLoadBulletsInMagazine.lua")
    local insert = odds("shared/TimedActions/ISInsertMagazine.lua")
    local reload = odds("shared/TimedActions/ISReloadWeaponAction.lua")
    for name, rolled in pairs({load = load, insert = insert, reload = reload}) do
        assert(rolled.highChance and rolled.highXp and rolled.lowChance and rolled.lowXp, name .. " read from the game's file")
    end
    local function same(method, rolled)
        local lowChance, lowXp = Firearms.odds(method, 4)
        local highChance, highXp = Firearms.odds(method, 5)
        assert(lowChance == 1 / rolled.lowChance and lowXp == rolled.lowXp, method .. " below 5: " .. lowChance .. "/" .. lowXp)
        assert(math.abs(highChance - 1 / rolled.highChance) < 1e-9 and highXp == rolled.highXp, method .. " from 5")
    end
    same("fill", load)
    same("insert", insert)
    same("loose", reload)
end)

test("a seated magazine racks only when nothing is chambered and it holds a shot: the rule the mod uses is the game's", function()
    local text = read("shared/TimedActions/ISInsertMagazine.lua")
    assert(text:find("not self.gun:isRoundChambered() and self.gun:getCurrentAmmoCount() >= self.gun:getAmmoPerShoot()", 1, true),
        "ISInsertMagazine still racks on exactly that condition")
    assert(Firearms.quiet({chambered = true, perShot = 1}, 15) and Firearms.quiet({chambered = false, perShot = 1}, 0))
    assert(not Firearms.quiet({chambered = false, perShot = 1}, 1))
end)

test("loading stops when the MAIN inventory holds no more rounds, and starts only if it holds one: rounds in a bag do not count", function()
    local text = read("shared/TimedActions/ISLoadBulletsInMagazine.lua")
    assert(text:find("containsWithModule(itemKey)", 1, true) and text:find("getCurrentAmmoCount() >= self.magazine:getMaxAmmo()", 1, true))
    -- ItemContainer.containsWithModule looks at this container's own items only (checked in the bytecode of the installed jar).
    assert(not text:find("Recurse", 1, true), "the load never looks in bags")
end)

test("ejecting makes a new item of the magazine type with the gun's count, and unloading makes new rounds: both are stock", function()
    local eject = read("shared/TimedActions/ISEjectMagazine.lua")
    assert(eject:find("instanceItem(self.gun:getMagazineType())", 1, true) and eject:find("newMag:setCurrentAmmoCount(self.gun:getCurrentAmmoCount())", 1, true))
    assert(read("shared/TimedActions/ISUnloadBulletsFromMagazine.lua"):find("instanceItem(itemKey)", 1, true))
    assert(read("shared/TimedActions/ISUnloadBulletsFromFirearm.lua"):find("instanceItem(itemKey)", 1, true))
    local insert = read("shared/TimedActions/ISInsertMagazine.lua")
    assert(insert:find("self.character:getInventory():Remove(self.magazine)", 1, true), "inserting takes the item away")
end)

test("a rack with a round chambered gives it back and chambers none from an empty tube; racking an empty non-chambered gun gives nothing", function()
    local text = read("shared/TimedActions/ISRackFirearm.lua")
    assert(text:find("if not self.gun:isJammed() and self.gun:isRoundChambered() then", 1, true))
    assert(text:find("if self.gun:getCurrentAmmoCount() >= self.gun:getAmmoPerShoot() then", 1, true))
    assert(text:find("self.gun:setRoundChambered(false)", 1, true))
end)

test("the loose-round reload uses rounds from the main inventory only, and racks a gun with a chamber afterwards", function()
    local text = read("shared/TimedActions/ISReloadWeaponAction.lua")
    assert(text:find("self.character:getInventory():getSomeType(itemKey, ammoCount)", 1, true), "getSomeType, not getSomeTypeRecurse")
    assert(text:find("if self.gun:haveChamber() and not self.gun:isRoundChambered() then", 1, true))
end)

test("the stock timings the seeds come from: reload speed 0.8 + 0.1 per level, minus 0.05 per panic level", function()
    local text = read("shared/TimedActions/ISReloadWeaponAction.lua")
    assert(text:find("local baseReloadSpeed = 0.8;", 1, true) and text:find("character:getPerkLevel(Perks.Reloading) * 0.10", 1, true)
        and text:find("getMoodleLevel(MoodleType.PANIC) * 0.05", 1, true))
    assert(read("shared/TimedActions/ISInsertMagazine.lua"):find("getReloadTime(self.character, 1500)", 1, true))
    assert(read("shared/TimedActions/ISEjectMagazine.lua"):find("getReloadTime(self.character, 1200)", 1, true))
end)

-- ===================================================================================================================
-- The installed timed actions, run: ISLoadBulletsInMagazine, ISUnloadBulletsFromMagazine, ISInsertMagazine,
-- ISEjectMagazine, ISReloadWeaponAction, ISUnloadBulletsFromFirearm and ISRackFirearm are the game's own files,
-- loaded unchanged, over item, container and character doubles. The doubles only hold state and answer the calls
-- the actions make; every rule (what a load takes, when an insert racks, what a rack gives back) is the game's.
-- ===================================================================================================================
local world = {xp = 0, queued = {}, nextId = 100, trace = false}
local function noop() end
local function list(values)
    return {size = function() return #values end, get = function(_, index) return values[index + 1] end,
        isEmpty = function() return #values == 0 end}
end

-- Containers --------------------------------------------------------------------------------------------------------
local function newContainer(main)
    local c = {items = {}}
    function c:getItems() return list(self.items) end
    function c:contains(item) for _, entry in ipairs(self.items) do if entry == item then return true end end return false end
    -- ItemContainer.containsWithModule: this container's own items only (read from the jar's bytecode).
    function c:containsWithModule(key)
        for _, item in ipairs(self.items) do if item:getFullType() == key then return true end end
        return false
    end
    function c:AddItem(item) self.items[#self.items + 1] = item; item.container = self; return item end
    function c:Remove(item)
        for index, entry in ipairs(self.items) do if entry == item then table.remove(self.items, index); item.container = nil; return end end
    end
    -- ItemContainer.RemoveOneOf: this container's items first, then bags.
    function c:RemoveOneOf(key)
        for _, item in ipairs(self.items) do
            if item:getFullType() == key then self:Remove(item); return item end
        end
        for _, item in ipairs(self.items) do
            if item.inner then
                local found = item.inner:RemoveOneOf(key)
                if found then return found end
            end
        end
    end
    function c:getItemCountRecurse(key)
        local n = 0
        for _, item in ipairs(self.items) do
            if item:getFullType() == key then n = n + 1 end
            if item.inner then n = n + item.inner:getItemCountRecurse(key) end
        end
        return n
    end
    -- getSomeType: this container only (the reload action loads what it holds itself).
    function c:getSomeType(key, count)
        local found = {}
        for _, item in ipairs(self.items) do
            if item:getFullType() == key and #found < count then found[#found + 1] = item end
        end
        local result = list(found)
        function result:remove(item) for index, entry in ipairs(found) do if entry == item then table.remove(found, index); return end end end
        return result
    end
    function c:getOutermostContainer() return self.root or self end
    function c:getSourceGrid() return nil end
    function c:hasRoomFor() return true end
    function c:getType() return "container" end
    return c
end

local function newItem(fullType, extra)
    world.nextId = world.nextId + 1
    local item = {id = world.nextId, fullType = fullType}
    for key, value in pairs(extra or {}) do item[key] = value end
    function item:getID() return self.id end
    function item:getFullType() return self.fullType end
    function item:getContainer() return self.container end
    function item:getWorldItem() return nil end
    function item:setJobDelta() end
    function item:setJobType() end
    function item:getDisplayName() return self.fullType end
    return item
end

local function newRound(key) return newItem(key, {kind = "round"}) end

local function ammoOf(key) return {getItemKey = function() return key end} end

local function newMagazine(fullType, key, max, count)
    local m = newItem(fullType, {kind = "magazine", key = key, max = max, count = count or 0})
    function m:getAmmoType() return ammoOf(self.key) end
    function m:getMaxAmmo() return self.max end
    function m:getCurrentAmmoCount() return self.count end
    function m:setCurrentAmmoCount(n) self.count = n end
    function m:getInsertAmmoStartSound() return nil end
    return m
end

-- A gun, with the fields the installed script gives it (media/scripts/generated/items/weapon.txt).
local function newGun(fullType, spec)
    local g = newItem(fullType, {kind = "gun", key = spec.key, magType = spec.magType, max = spec.max, count = spec.count or 0,
        clip = spec.clip or false, chambered = spec.chambered or false, chamber = spec.chamber ~= false, jammed = false,
        perShot = 1, insertAll = spec.insertAll or false, reloadType = spec.reloadType or "handgun"})
    function g:isRanged() return true end
    function g:getAmmoType() return ammoOf(self.key) end
    function g:getMagazineType() return self.magType end
    function g:getMaxAmmo() return self.max end
    function g:getCurrentAmmoCount() return self.count end
    function g:setCurrentAmmoCount(n) self.count = n end
    function g:isContainsClip() return self.clip end
    function g:setContainsClip(v) self.clip = v end
    function g:isRoundChambered() return self.chambered end
    function g:setRoundChambered(v) self.chambered = v end
    function g:haveChamber() return self.chamber end
    function g:isJammed() return self.jammed end
    function g:setJammed(v) self.jammed = v end
    function g:getAmmoPerShoot() return self.perShot end
    -- JamGunChance = 2 on the installed Shotgun: racking a round into the chamber may jam it. checkUnJam answers true
    -- when the clearing FAILED (ISRackFirearm:rackBullet returns then); here it always succeeds.
    function g:getJamGunChance() return spec.jamChance or 0 end
    function g:checkJam() if world.jamNext then self.jammed = true; world.jamNext = false end end
    function g:checkUnJam() return false end
    function g:getSpentRoundCount() return 0 end
    function g:setSpentRoundCount() end
    function g:isSpentRoundChambered() return false end
    function g:setSpentRoundChambered() end
    function g:getShellFallSound() return nil end
    function g:getWeaponReloadType() return self.reloadType end
    function g:isInsertAllBulletsReload() return self.insertAll end
    function g:needToBeClosedOnceReload() return false end
    function g:getInsertAmmoStopSound() return nil end
    function g:getInsertAmmoSound() return nil end
    function g:getEjectAmmoStopSound() return nil end
    function g:getEjectAmmoSound() return nil end
    function g:getEjectAmmoStartSound() return nil end
    function g:getAttachedSlot() return -1 end
    return g
end

local function newBag()
    local inner = newContainer()
    local bag = newItem("Base.Bag_Test", {kind = "bag", inner = inner})
    function bag:getInventory() return inner end
    return bag, inner
end

local function newCharacter(level)
    local inventory = newContainer()
    local ch = {inventory = inventory, level = level or 0, hands = {}, variables = {}}
    function ch:getInventory() return inventory end
    function ch:getPrimaryHandItem() return self.primary end
    function ch:getSecondaryHandItem() return self.secondary end
    function ch:removeFromHands(item) if self.primary == item then self.primary = nil end end
    function ch:getPerkLevel() return self.level end
    function ch:getMoodles() return {getMoodleLevel = function() return 0 end} end
    function ch:setVariable(name, value) self.variables[name] = value end
    function ch:getVariableFloat(name, default) return self.variables[name] or default end
    function ch:clearVariable(name) self.variables[name] = nil end
    function ch:getAnimationTimeDelta() return 0 end
    function ch:setMetabolicTarget() end
    function ch:playSound() end
    function ch:getEmitter() return {playSound = noop} end
    function ch:reportEvent() end
    function ch:getWornItem() return nil end
    function ch:hasEquippedTag() return false end
    function ch:hasWornTag() return false end
    function ch:getVehicle() return nil end
    function ch:isAiming() return false end
    function ch:getPlayerNum() return 0 end
    function ch:isLocalPlayer() return true end
    return ch
end

-- Globals the game's Lua expects ---------------------------------------------------------------------------------------
Perks = {Reloading = {}}
MoodleType = {PANIC = "panic"}
ItemTag = {RELOAD_FAST_SHELLS = 1, RELOAD_FAST_BULLETS = 2, RELOAD_FAST_MAGAZINES = 3}
ItemBodyLocation = {AMMO_STRAP = "strap"}
Metabolics = {LightDomestic = 1}
CharacterActionAnims = {InsertBullets = 1, RemoveBullets = 2, Reload = 3}
WeaponReloadType = {SHOTGUN = "shotgun", REVOLVER = "revolver", BOLT_ACTION_NO_MAG = "bolt", DOUBLE_BARREL_SHOTGUN = "double"}
Events = setmetatable({}, {__index = function() return {Add = noop} end})
Hook = {Attack = {Add = noop}}
function isClient() return false end
function isServer() return false end
function isMultiplayer() return false end
function getText(key) return key end
function ZombRand() return 0 end
function addXp(_, _, amount) world.xp = world.xp + amount end
function sendRemoveItemFromContainer() end
function sendAddItemToContainer() end
function syncItemFields() end
function syncHandWeaponFields() end
function instanceItem(key)
    if world.make[key] then return world.make[key]() end
    return newRound(key)
end
world.make = {}
ISTimedActionQueue = {add = function(action) world.queued[#world.queued + 1] = action end,
    addAfter = function(_, action) world.after = world.after or {}; world.after[#world.after + 1] = action end}
-- The base class of every timed action: only what the actions call.
ISBaseTimedAction = {}
function ISBaseTimedAction:derive(name)
    local class = {Type = name}
    class.__index = class
    return setmetatable(class, {__index = self})
end
function ISBaseTimedAction.new(self, character)
    return setmetatable({character = character}, self)
end
function ISBaseTimedAction:beginAddingActions() self.addedFrom = #world.queued end
function ISBaseTimedAction:endAddingActions() return #world.queued > (self.addedFrom or 0) end
function ISBaseTimedAction:setActionAnim() end
function ISBaseTimedAction:setAnimVariable() end
function ISBaseTimedAction:setOverrideHandModels() end
function ISBaseTimedAction:forceComplete() self.completed = true end
function ISBaseTimedAction:forceStop() self.stopped = true end
function ISBaseTimedAction:perform() end
function ISBaseTimedAction:stop() end
function instanceof(item, kind)
    if kind == "HandWeapon" then return item and item.kind == "gun" end
    if kind == "InventoryContainer" then return item and item.kind == "bag" end
    return false
end
package.loaded["TimedActions/ISBaseTimedAction"] = true
assert(loadfile(media .. "/lua/client/TimedActions/ISQueueActionsAction.lua"))()
for _, name in ipairs({"ISReloadWeaponAction", "ISRackFirearm", "ISInsertMagazine", "ISEjectMagazine", "ISLoadBulletsInMagazine",
        "ISUnloadBulletsFromMagazine", "ISUnloadBulletsFromFirearm"}) do
    assert(loadfile(media .. "/lua/shared/TimedActions/" .. name .. ".lua"))()
end

-- Driving the actions the way the animation does ----------------------------------------------------------------------------
local function drain()
    local actions = world.queued
    world.queued = {}
    return actions
end
local function runLoad(ch, mag, amount)
    local a = ISLoadBulletsInMagazine:new(ch, mag, amount)
    a:start()
    if a.stopped then return a end
    for _ = 1, 5000 do
        a.loadedThisLoop = false
        a:animEvent("InsertBullet")
        a:animEvent("loadFinished")
        a:update()
        if a.completed then break end
    end
    a:perform()
    return a
end
local function runUnload(ch, mag)
    local a = ISUnloadBulletsFromMagazine:new(ch, mag)
    a:start()
    for _ = 1, 5000 do
        if a.completed then break end
        a.unloadedThisLoop = false
        a:animEvent("RemoveBullet")
        a:animEvent("unloadFinished")
        a:update()
    end
    a:perform()
    return a
end
local function runRack(ch, gun)
    local a = ISRackFirearm:new(ch, gun)
    a:start()
    if not a.completed then
        a:animEvent("rackBullet")
        a:animEvent("rackingFinished")
    end
    a:perform()
end
local function runInsert(ch, gun, mag)
    world.after = {}
    local a = ISInsertMagazine:new(ch, gun, mag)
    a:start()
    a:animEvent("loadFinished")
    a:perform()
    local racks = world.after
    for _, queued in ipairs(racks) do runRack(ch, queued.gun) end
    return #racks
end
local function runEject(ch, gun)
    local a = ISEjectMagazine:new(ch, gun)
    a:start()
    a:animEvent("unloadFinished")
    a:perform()
end
local function runReload(ch, gun)
    world.after = {}
    local a = ISReloadWeaponAction:new(ch, gun)
    a:start()
    if a.stopped then return a end
    for _ = 1, 100 do
        if a.completed then break end
        a:animEvent("loadFinished")
    end
    a:perform()
    for _, queued in ipairs(world.after) do runRack(ch, queued.gun) end
    return a
end
local function runUnloadGun(ch, gun)
    local a = ISUnloadBulletsFromFirearm:new(ch, gun)
    a:start()
    for _ = 1, 100 do
        if a.completed then break end
        a:animEvent("playReloadSound", "eject")
        a:animEvent("unloadFinished")
        a:update()
    end
    a:perform()
end
local function loose(container, key)
    local n = 0
    for _, item in ipairs(container.items) do if item.fullType == key and item.kind == "round" then n = n + 1 end end
    return n
end
local function fill(container, key, n) for _ = 1, n do container:AddItem(newRound(key)) end end
local M9, CLIP, PISTOL = "Base.Bullets9mm", "Base.9mmClip", "Base.Pistol"
world.make[CLIP] = function() return newMagazine(CLIP, M9, 15, 0) end
local function resetXp() world.xp = 0 end

test("installed: a 100-round load takes a round at a time, ends full, and conserves every round", function()
    local ch = newCharacter(0)
    local drum = newMagazine("Base.Drum100", M9, 100, 0)
    ch.inventory:AddItem(drum)
    fill(ch.inventory, M9, 150)
    resetXp()
    local last, gaps = 0, 0
    local a = ISLoadBulletsInMagazine:new(ch, drum, 100)
    a:start()
    for _ = 1, 1000 do
        a.loadedThisLoop = false
        a:animEvent("InsertBullet")
        a:animEvent("loadFinished")
        a:update()
        if drum.count - last > 1 then gaps = gaps + 1 end
        last = drum.count
        if a.completed then break end
    end
    assert(drum.count == 100 and loose(ch.inventory, M9) == 50, "full, with 50 left: " .. drum.count .. "/" .. loose(ch.inventory, M9))
    assert(gaps == 0, "the count rose by one on every round: it is never a stall")
    assert(world.xp == 400, "4 raw XP a round at level 0, ZombRand rolling 0: " .. world.xp)
end)

test("installed: from level 5 a round pays 1 XP, and loading stops when the main inventory holds no more rounds", function()
    local ch = newCharacter(5)
    local mag = newMagazine(CLIP, M9, 30, 0)
    ch.inventory:AddItem(mag)
    fill(ch.inventory, M9, 7)
    resetXp()
    runLoad(ch, mag, 7)
    assert(mag.count == 7 and loose(ch.inventory, M9) == 0 and world.xp == 7, "7 rounds loaded and 7 XP: " .. mag.count .. " " .. world.xp)
end)

test("installed: rounds in a bag are not loaded: the action will not even start", function()
    local ch = newCharacter(0)
    local mag = newMagazine(CLIP, M9, 30, 0)
    ch.inventory:AddItem(mag)
    local bag, inner = newBag()
    ch.inventory:AddItem(bag)
    fill(inner, M9, 12)
    local a = runLoad(ch, mag, 12)
    assert(a.stopped and mag.count == 0 and loose(inner, M9) == 12, "forceStop at start, nothing moved")
    -- Main holds one: the load takes it, then stops with the main inventory empty although the bag still holds some.
    fill(ch.inventory, M9, 1)
    runLoad(ch, mag, 12)
    assert(mag.count == 1 and loose(inner, M9) == 12, "one round loaded: " .. mag.count)
end)

test("installed: unloading makes new rounds, each a new item, and ejecting makes a new magazine with the gun's count", function()
    local ch = newCharacter(0)
    local mag = newMagazine(CLIP, M9, 15, 15)
    ch.inventory:AddItem(mag)
    runUnload(ch, mag)
    assert(mag.count == 0 and loose(ch.inventory, M9) == 15, "15 loose rounds")
    local gun = newGun(PISTOL, {key = M9, magType = CLIP, max = 15, count = 12, clip = true, chambered = true})
    ch.inventory:AddItem(gun)
    ch.primary = gun
    runEject(ch, gun)
    local made
    for _, item in ipairs(ch.inventory.items) do if item.kind == "magazine" and item ~= mag then made = item end end
    assert(made and made.count == 12 and made.fullType == CLIP and not gun.clip and gun.count == 0, "a new 12-round magazine")
end)

test("installed: an insert racks exactly when nothing is chambered and the magazine holds a shot: the mod's rack-free rule agrees in every case", function()
    for _, chambered in ipairs({false, true}) do
        for _, count in ipairs({0, 1, 15}) do
            local ch = newCharacter(0)
            local gun = newGun(PISTOL, {key = M9, magType = CLIP, max = 15, count = 0, chambered = chambered})
            local mag = newMagazine(CLIP, M9, 15, count)
            ch.inventory:AddItem(gun)
            ch.inventory:AddItem(mag)
            ch.primary = gun
            local quiet = Firearms.quiet(Firearms.gunState(gun), count)
            local racks = runInsert(ch, gun, mag)
            assert((racks == 0) == quiet, "chambered " .. tostring(chambered) .. " count " .. count .. ": racks " .. racks .. " quiet " .. tostring(quiet))
            assert(gun.clip and not ch.inventory:contains(mag), "the magazine item is consumed")
        end
    end
end)

test("installed: a pump shotgun (tube 5) loaded with 2 shells ends with 1 in the tube and 1 chambered: the load racks", function()
    local ch = newCharacter(0)
    local gun = newGun("Base.Shotgun", {key = "Base.ShotgunShells", max = 5, count = 0, reloadType = "shotgun"})
    ch.inventory:AddItem(gun)
    ch.primary = gun
    fill(ch.inventory, "Base.ShotgunShells", 2)
    runReload(ch, gun)
    assert(gun.chambered and gun.count == 1, "tube " .. gun.count .. " chambered " .. tostring(gun.chambered))
    -- The mod therefore never loads a pump that held shells with nothing chambered:
    local held = newGun("Base.Shotgun", {key = "Base.ShotgunShells", max = 5, count = 3, reloadType = "shotgun", chambered = false})
    ch.inventory:AddItem(held)
    local setup, why = Firearms.looseSetup({player = ch, level = 0, cache = {}, plan = {}})
    assert(setup == nil or setup.gun ~= held, "the loaded pump is not chosen: " .. tostring(why))
end)

test("installed: the planner puts a pump shotgun back, through the game's own unload and rack, unchambered with an empty tube", function()
    local ch = newCharacter(0)
    local gun = newGun("Base.Shotgun", {key = "Base.ShotgunShells", max = 5, count = 0, reloadType = "shotgun"})
    ch.inventory:AddItem(gun)
    ch.primary = gun
    fill(ch.inventory, "Base.ShotgunShells", 8)
    local ctx = {player = ch, now = 0, cache = {}, level = 0}
    local record = Firearms.capture(ctx, {gun = gun, key = "Base.ShotgunShells"}, nil)
    runReload(ch, gun)                       -- practice: loads 5, racks one: tube 4, chambered
    runUnloadGun(ch, gun)                    -- practice: unload the tube
    runReload(ch, gun)
    assert(gun.chambered and gun.count == 5, "practised: the second load finds a round chambered, so it does not rack: tube " .. gun.count)
    local seen = {}
    for _ = 1, 10 do
        local step = Firearms.plan(record, Firearms.live(ch, record))
        if not step then break end
        seen[#seen + 1] = step.kind
        if step.kind == "unload-gun" then runUnloadGun(ch, gun)
        elseif step.kind == "rack" then runRack(ch, gun)
        else error("unexpected step " .. step.kind) end
    end
    assert(table.concat(seen, ",") == "unload-gun,rack", table.concat(seen, ","))
    assert(gun.count == 0 and not gun.chambered and loose(ch.inventory, "Base.ShotgunShells") == 8, "as it started")
end)

test("installed: a partial magazine is given back its count with the game's own load, rounds set aside in a bag", function()
    local ch = newCharacter(0)
    local bag, inner = newBag()
    ch.inventory:AddItem(bag)
    bag.root = nil
    inner.root = ch.inventory
    local spare = newMagazine(CLIP, M9, 15, 4)
    ch.inventory:AddItem(spare)
    fill(ch.inventory, M9, 16)
    local ctx = {player = ch, now = 0, cache = {}, level = 0}
    local record = Firearms.capture(ctx, {mag = spare, key = M9}, nil)
    -- Practice: unload, load to full, unload.
    runUnload(ch, spare); runLoad(ch, spare, 15); runUnload(ch, spare)
    assert(spare.count == 0 and loose(ch.inventory, M9) == 20)
    local seen = {}
    for _ = 1, 12 do
        local live = Firearms.live(ch, record)
        local step = Firearms.plan(record, live)
        if not step then break end
        seen[#seen + 1] = step.kind
        if step.kind == "park" or step.kind == "unpark" then
            local from, to = ch.inventory, inner
            if step.kind == "unpark" then from, to = inner, ch.inventory end
            local moved = 0
            local count = step.kind == "park" and step.count or (record.parked[M9] or 0)
            local snapshot = {}
            for _, item in ipairs(from.items) do snapshot[#snapshot + 1] = item end
            for _, item in ipairs(snapshot) do
                if item.fullType == M9 and item.kind == "round" and moved < count then from:Remove(item); to:AddItem(item); moved = moved + 1 end
            end
            record.parked = record.parked or {}
            if step.kind == "park" then
                -- What the restore step writes down as it sets rounds aside.
                record.parks = {[M9] = {where = "bag", ids = {}}}
                for _, item in ipairs(to.items) do if item.fullType == M9 then local ids = record.parks[M9].ids; ids[#ids + 1] = item.id end end
            end
            Firearms.reconcile(ch, record)
        elseif step.kind == "load-mag" then runLoad(ch, spare, step.amount)
        elseif step.kind == "unload-mag" then runUnload(ch, spare)
        else error("unexpected step " .. step.kind) end
    end
    assert(table.concat(seen, ",") == "park,load-mag,unpark", table.concat(seen, ","))
    assert(spare.count == 4 and loose(ch.inventory, M9) == 16 and #inner.items == 0, "4 in the magazine and 16 loose: " .. spare.count .. "/" .. loose(ch.inventory, M9))
end)

test("installed: ISQueueActionsAction is stopped when its function adds nothing, and completed when it adds something", function()
    -- The terminal link of an insert chain adds nothing: the game stops it, which is the end of the chain, not a cut.
    local ch = newCharacter(0)
    local ended = ISQueueActionsAction:new(ch, function() end)
    ended:start()
    assert(ended.stopped and not ended.completed, "nothing added: forceStop")
    local added = ISQueueActionsAction:new(ch, function() ISTimedActionQueue.add({}) end)
    added:start()
    assert(added.completed and not added.stopped, "something added: forceComplete")
    world.queued = {}
end)

test("installed: a jam on the first rack of an empty pump drops a shell, and the planner puts the rest back in the order that loses no more", function()
    local ch = newCharacter(0)
    local gun = newGun("Base.Shotgun", {key = "Base.ShotgunShells", max = 5, count = 0, reloadType = "shotgun", jamChance = 2})
    ch.inventory:AddItem(gun)
    ch.primary = gun
    fill(ch.inventory, "Base.ShotgunShells", 8)
    local ctx = {player = ch, now = 0, cache = {}, level = 0}
    local record = Firearms.capture(ctx, {gun = gun, key = "Base.ShotgunShells"}, nil)
    assert(record.totals["Base.ShotgunShells"].sum == 8, "8 shells in all at the start")
    world.jamNext = true
    runReload(ch, gun)
    assert(gun.count == 4 and gun.chambered and gun.jammed and loose(ch.inventory, "Base.ShotgunShells") == 3,
        "loaded 5, racked one into the chamber, and it jammed: " .. gun.count)
    local seen = {}
    for _ = 1, 10 do
        local step = Firearms.plan(record, Firearms.live(ch, record))
        if not step then break end
        seen[#seen + 1] = step.kind
        if step.kind == "unload-gun" then runUnloadGun(ch, gun)
        elseif step.kind == "rack" then runRack(ch, gun)
        else error("unexpected step " .. step.kind) end
    end
    assert(table.concat(seen, ",") == "unload-gun,rack", "the tube first, so the rack cannot chamber another: " .. table.concat(seen, ","))
    assert(gun.count == 0 and not gun.chambered and not gun.jammed and loose(ch.inventory, "Base.ShotgunShells") == 7,
        "7 shells loose: the jammed one is gone (ISRackFirearm gives back nothing when jammed)")
    local notes = Firearms.differences(record, Firearms.live(ch, record))
    assert(#notes == 1 and notes[1]:find("1 round", 1, true) and notes[1]:find("missing", 1, true), "and it is reported: " .. tostring(notes[1]))
end)

print("STOCK RELOAD PASS " .. passes .. " cases")
