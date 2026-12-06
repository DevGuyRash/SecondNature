-- Reloading end to end: the real Controller, Recovery, Runner, Firearms, Receipt and loans over the
-- contract doubles. The guns, magazines and the stock reload actions are doubles written from the
-- game's own code (ISLoadBulletsInMagazine, ISUnloadBulletsFromMagazine, ISInsertMagazine,
-- ISEjectMagazine, ISReloadWeaponAction, ISUnloadBulletsFromFirearm, ISRackFirearm: what each
-- changes, read from the installed Lua; tests/autopilot/stock_reload.lua runs the real ones). Every
-- expectation is a count worked out by hand from the start state, not from the mod's code.
SecondNatureContractHarnessOnly = true
if loadTest then loadTest("autopilot/contracts.lua") else assert(loadfile("tests/autopilot/contracts.lua"))() end
SecondNatureContractHarnessOnly = nil
local T, C, Q = SecondNatureTest, SecondNatureTest.controller, ISTimedActionQueue
local Options = require "SecondNature/Autopilot/Options"
local Presence = SecondNatureTest.presence
local Recovery = require "SecondNature/Autopilot/Recovery"
local Receipt = require "SecondNature/Autopilot/Receipt"
local Runner = require "SecondNature/Autopilot/Runner"
local Firearms = require "SecondNature/Autopilot/Firearms"
local Wants = require "SecondNature/Core/Items/Wants"
local Nearby = require "SecondNature/Autopilot/Nearby"

Options.practiceCare = function() return false end
Options.strictRecoveryTier = function() return false end
function getGameSpeed() return 1 end
Presence.policy.idle, Recovery.dangerQuietMs = 0, 0
CharacterStat.STRESS, CharacterStat.UNHAPPINESS = "STRESS", "UNHAPPINESS"
Perks.Reloading = {name = "Reloading", getName = function() return "Reloading" end,
    getXpForLevel = function() return 100 end, getTotalXpForLevel = function(_, level) return level * 100 end}
local passes = 0
local function test(name, fn) fn(); passes = passes + 1; print("PASS " .. name) end

-- The world --------------------------------------------------------------------------------------------
local W = {xpPerRound = 0.5, xpPerInsert = 1.0}
local function number(value) return value end
local function head(p) return Q.getTimedActionQueue(p).queue[1] end
-- The game checks an action is valid as it runs: an invalid one is stopped, never performed.
local function act(a)
    if a.isValid and a:isValid() == false then a:stop() return end
    a:perform()
end
local function step(p, ms) T.now = T.now + (ms or 250); C.update(p) end
-- Every queued action finishes as soon as it starts.
local function live(p, n) for _ = 1, n do step(p); local a = head(p); if a then act(a) end end end
local function count(p, kind) local n = 0; for _, entry in ipairs(p.history) do if entry == kind then n = n + 1 end end; return n end

local function loose(container, key)
    local n = 0
    for _, item in ipairs(container.items) do if item.fullType == key and item.kind == "InventoryItem" then n = n + 1 end end
    return n
end
local function removeRound(p, key)
    for _, container in ipairs({p.inventory}) do
        for _, item in ipairs(container.items) do
            if item.fullType == key and item.kind == "InventoryItem" then T.remove(container, item); return item end
        end
    end
end
local function addRounds(container, key, n)
    for _ = 1, n do T.add(container, T.item("InventoryItem", {fullType = key})) end
end

local function ammo(key) return {getItemKey = function() return key end} end
local function makeGun(p, spec)
    local g = T.item("HandWeapon", {fullType = spec.type})
    g.max, g.count, g.clip, g.chambered, g.jammed = spec.max, spec.count or 0, spec.clip or false, spec.chambered or false, false
    g.key, g.magType, g.chamber, g.perShot = spec.key, spec.magType, spec.chamber ~= false, 1
    g.together = spec.together
    function g:isInsertAllBulletsReload() return self.together == true end
    function g:isRanged() return true end
    function g:getAmmoType() return ammo(self.key) end
    function g:getMagazineType() return self.magType end
    function g:getMaxAmmo() return self.max end
    function g:getCurrentAmmoCount() return self.count end
    function g:isContainsClip() return self.clip end
    function g:isRoundChambered() return self.chambered end
    function g:haveChamber() return self.chamber end
    function g:isJammed() return self.jammed end
    function g:getAmmoPerShoot() return self.perShot end
    function g:getAttachedSlot() return -1 end
    function g:getDisplayName() return self.fullType end
    T.add(spec.holder or p.inventory, g)
    return g
end
local function makeMag(p, spec)
    local m = T.item("InventoryItem", {fullType = spec.type})
    m.max, m.count, m.key = spec.max, spec.count or 0, spec.key
    function m:getMaxAmmo() return self.max end
    function m:getCurrentAmmoCount() return self.count end
    function m:getAmmoType() return ammo(self.key) end
    function m:setCurrentAmmoCount(n) self.count = n end
    T.add(spec.holder or p.inventory, m)
    return m
end

-- The stock actions' effects, as the installed Lua has them (each round is its own animation event;
-- here an action does its whole job when it finishes, or a round at a time through a:round()).
local function rack(p, gun)
    -- ISRackFirearm:rackBullet
    if gun.chamber then
        if gun.chambered then addRounds(p.inventory, gun.key, 1) end
        gun.chambered = false
        if gun.count >= gun.perShot then gun.chambered = true; gun.count = gun.count - gun.perShot end
    elseif gun.count > 0 then
        addRounds(p.inventory, gun.key, 1)
        gun.count = gun.count - gun.perShot
    end
end
local function award(p, xp) p.rxp = p.rxp + xp end
local function action(p, kind, effect) local a = T.action(p, kind, effect); return a end

ISLoadBulletsInMagazine = {new = function(_, p, mag)
    local a = action(p, "ISLoadBulletsInMagazine")
    a.magazine = mag
    function a:round()
        if mag.count < mag.max and removeRound(p, mag.key) then mag.count = mag.count + 1; mag.loads = (mag.loads or 0) + 1; award(p, W.xpPerRound); return true end
    end
    a.effect = function() while a:round() do end end
    function a:isValid() return p.inventory:contains(mag) end
    return a
end}
ISUnloadBulletsFromMagazine = {new = function(_, p, mag)
    local a = action(p, "ISUnloadBulletsFromMagazine")
    a.magazine = mag
    function a:round()
        if mag.count > 0 then mag.count = mag.count - 1; addRounds(p.inventory, mag.key, 1); return true end
    end
    a.effect = function() while a:round() do end end
    function a:isValid() return p.inventory:contains(mag) end
    return a
end}
ISInsertMagazine = {new = function(_, p, gun, mag)
    local a = action(p, "ISInsertMagazine", function()
        T.remove(p.inventory, mag)
        gun.count, gun.clip = mag.count, true
        award(p, W.xpPerInsert)
        -- ISInsertMagazine:loadAmmo: rack only when nothing is chambered and a shot is in the magazine.
        if not gun.chambered and gun.count >= gun.perShot then
            W.racked = (W.racked or 0) + 1
            rack(p, gun)
        end
    end)
    function a:isValid() return p.primary == gun and not gun.clip and p.inventory:contains(mag) end
    return a
end}
ISEjectMagazine = {new = function(_, p, gun)
    local a = action(p, "ISEjectMagazine", function()
        if gun.clip then
            local fresh = makeMag(p, {type = gun.magType, max = gun.max, count = gun.count, key = gun.key})
            gun.clip, gun.count = false, 0
        end
    end)
    function a:isValid() return p.primary == gun end
    return a
end}
ISReloadWeaponAction = {new = function(_, p, gun)
    local a = action(p, "ISReloadWeaponAction")
    function a:round()
        if gun.count < gun.max and removeRound(p, gun.key) then
            gun.count = gun.count + 1
            award(p, W.xpPerRound * 2)
            return true
        end
    end
    a.effect = function()
        while a:round() do end
        -- ISReloadWeaponAction:loadAmmo: a gun with a chamber racks once it is loaded, if nothing is chambered.
        if gun.chamber and not gun.chambered then rack(p, gun) end
    end
    function a:isValid() return p.primary == gun end
    return a
end}
ISUnloadBulletsFromFirearm = {new = function(_, p, gun)
    return action(p, "ISUnloadBulletsFromFirearm", function()
        while gun.count > 0 do gun.count = gun.count - 1; addRounds(p.inventory, gun.key, 1) end
    end)
end}
ISRackFirearm = {new = function(_, p, gun) return action(p, "ISRackFirearm", function() rack(p, gun) end) end}
ISUnequipAction = {new = function(_, p, item) return action(p, "ISUnequipAction", function()
    if p.primary == item then p.primary = nil end
    if p.secondary == item then p.secondary = nil end
end) end}
-- ISEquipWeaponAction:perform, as installed: a two-handed item in either hand is put away from both when something
-- else is equipped; a two-handed equip fills both.
ISInventoryPaneContextMenu.equipWeapon = function(item, primary, twoHands, num)
    local p = T.player
    if item:getContainer() ~= p.inventory then
        ISTimedActionQueue.add(ISInventoryTransferUtil.newInventoryTransferAction(p, item, item:getContainer(), p.inventory))
    end
    if (primary and p.primary ~= item) or (not primary and p.secondary ~= item) or (twoHands and p.secondary ~= item) then
        ISTimedActionQueue.add(action(p, "equip", function()
            if p.primary == p.secondary then p.primary, p.secondary = nil, nil end
            if primary then p.primary = item else p.secondary = item end
            if twoHands then p.primary, p.secondary = item, item end
        end))
    end
end
ISInventoryPaneContextMenu.transferIfNeeded = function(player, item)
    if item:getContainer() ~= player:getInventory() then
        ISTimedActionQueue.add(ISInventoryTransferUtil.newInventoryTransferAction(player, item, item:getContainer(), player:getInventory()))
    end
end
-- ISQueueActionsAction, as installed: when it comes to the head it runs the function; if that added nothing the action
-- is stopped (forceStop), else it is complete. The terminal link of an insert chain adds nothing, so it is stopped.
ISQueueActionsAction = {new = function(_, character, fn, ...)
    local args = {...}
    local a = T.action(character, "ISQueueActionsAction")
    function a:start()
        local before = #Q.getTimedActionQueue(character).queue
        fn(character, unpack(args))
        if #Q.getTimedActionQueue(character).queue > before then self:perform() else self:forceStop() end
    end
    return a
end}

local function survivor(level)
    Presence.policy.idle = 0
    local p = T.playerNew()
    p.reload, p.rxp, p.primary = level or 0, 0, nil
    p.noXP = true
    local perk = p.getPerkLevel
    function p:getPerkLevel(which) if which == Perks.Reloading then return self.reload end return perk(self, which) end
    function p:getXp() return {getXP = function(_, which) return which == Perks.Reloading and p.rxp or p.xp end,
        getMultiplier = function() return p.mult or 0.25 end, getPerkBoost = p.boost and function() return p.boost end or nil} end
    function p:getPrimaryHandItem() return self.primary end
    function p:getSecondaryHandItem() return self.secondary end
    function p:getAlreadyReadPages() return 0 end
    function p:getPainEffect() return 0 end
    function p:getPainDelta() return 0 end
    W.racked = 0
    return p
end
local function bag(p, name)
    local container = T.container(0, 0)
    container.root = p.inventory
    local item = T.item("InventoryContainer", {fullType = "Base.Bag_" .. name, inventory = container})
    container.containingItem = item
    T.add(p.inventory, item)
    return container, item
end
local function start(p, options)
    local ok, why = C.start(p, "reloading", false)
    assert(ok, why)
end
local function plan(p) return C.stateFor(p).plan end
-- Stop: the game clears the queue (the doubles keep a started head until it is told, so say so).
local function stop(p)
    C.stop(p)
    ISTimedActionQueue.clear(p)
end
function head_queue(p) return Q.getTimedActionQueue(p).queue end
local function until_(p, done, limit, ms)
    for _ = 1, limit or 200 do
        step(p, ms or 1000)
        local a = head(p)
        if done() then return true end
        if a and a.Type ~= "ISQueueActionsAction" then act(a) end
    end
    return false
end

local M9, CLIP, PISTOL = "Base.Bullets9mm", "Base.9mmClip", "Base.Pistol"

-- Scenarios --------------------------------------------------------------------------------------------

test("a plan of Reloading is Autopilot with the activity chosen, and remembers itself as a plan", function()
    local p = survivor(0)
    start(p)
    local status = C.status(p)
    assert(status.active and status.mode == "recovery" and status.plan.ids[1] == "reloading", "Autopilot running Reloading")
    assert(p:getModData().SecondNatureResume == "plan:reloading|alternate", tostring(p:getModData().SecondNatureResume))
    C.stop(p)
    assert(p:getModData().SecondNatureResume == nil, "Stop forgets it")
end)

test("a pistol with a loaded unchambered magazine in it trains a spare: the seated one is never touched, and Stop puts the spare back", function()
    local p = survivor(0)
    local gun = makeGun(p, {type = PISTOL, key = M9, magType = CLIP, max = 15, count = 15, clip = true, chambered = false})
    local spare = makeMag(p, {type = CLIP, max = 15, count = 0, key = M9})
    addRounds(p.inventory, M9, 30)
    start(p)
    assert(until_(p, function() return p.rxp >= 30 end, 120), "it trained: " .. tostring(C.status(p).message))
    assert(plan(p).current == nil or plan(p).current.method == "fill", "the spare magazine is filled and emptied")
    assert(gun.clip and gun.count == 15 and not gun.chambered and W.racked == 0, "the loaded magazine in the unchambered gun was never ejected or racked")
    assert(Receipt.owed(p), "everything changed so far is written down")
    C.stop(p)
    assert(until_(p, function() return not Receipt.owed(p) end, 60), "Stop leaves the restore running until it is done")
    assert(spare.count == 0 and loose(p.inventory, M9) == 30, "the spare is empty again and the 30 rounds are all in the main inventory: " .. spare.count .. "/" .. loose(p.inventory, M9))
    assert(gun.clip and gun.count == 15 and not gun.chambered and p.primary == nil, "the pistol is as it was")
end)

test("the only magazine seated in a chambered pistol is trained out of the gun and seated again by Stop, count and chamber unchanged", function()
    local p = survivor(0)
    local gun = makeGun(p, {type = PISTOL, key = M9, magType = CLIP, max = 15, count = 15, clip = true, chambered = true})
    start(p)
    assert(until_(p, function() return p.rxp >= 20 and not gun.clip end, 160), "it took the magazine out and filled and emptied it")
    local state = Receipt.get(p, "reloading")
    assert(state.guns[1].clip == true and state.guns[1].clipCount == 15 and state.guns[1].chambered == true, "the receipt has how the pistol started")
    C.stop(p)
    assert(until_(p, function() return not Receipt.owed(p) end, 80), "restored")
    assert(gun.clip and gun.count == 15 and gun.chambered and W.racked == 0, "the original 15-round magazine is back, the round is still chambered, nothing racked")
    assert(loose(p.inventory, M9) == 0, "no round is loose: the rounds went back into the magazine")
    local spares = 0
    for _, item in ipairs(p.inventory.items) do if item.fullType == CLIP then spares = spares + 1 end end
    assert(spares == 0, "the magazine item is the one in the gun, not an extra")
end)

test("a revolver started with 3 of 6 rounds is loaded and unloaded, and restored to exactly 3 with the rest set aside and carried back", function()
    local p = survivor(0)
    local carried = bag(p, "pack")
    local gun = makeGun(p, {type = "Base.Revolver", key = "Base.Bullets38", max = 6, count = 3, chamber = false})
    addRounds(p.inventory, "Base.Bullets38", 12)
    start(p)
    assert(until_(p, function() return p.rxp >= 12 end, 160), "trained by loading and unloading the revolver")
    assert(plan(p).current == nil or plan(p).current.method == "loose")
    C.stop(p)
    assert(until_(p, function() return not Receipt.owed(p) end, 120), "restored: " .. tostring(C.status(p).message))
    assert(gun.count == 3, "exactly its 3 rounds again, not full and not empty: " .. gun.count)
    assert(loose(p.inventory, "Base.Bullets38") == 12 and #carried.items == 0, "the other 12 are in the main inventory, none left in the bag")
end)

test("a pump shotgun that started unchambered with an empty tube is cleared again: tube empty, nothing chambered", function()
    local p = survivor(0)
    local gun = makeGun(p, {type = "Base.Shotgun", key = "Base.ShotgunShells", max = 6, count = 0, chamber = true, chambered = false})
    addRounds(p.inventory, "Base.ShotgunShells", 8)
    start(p)
    assert(until_(p, function() return p.rxp >= 12 end, 160))
    C.stop(p)
    assert(until_(p, function() return not Receipt.owed(p) end, 120), "restored: " .. tostring(C.status(p).message))
    assert(gun.count == 0 and not gun.chambered, "unchambered with an empty tube: " .. gun.count .. tostring(gun.chambered))
    assert(loose(p.inventory, "Base.ShotgunShells") == 8, "all 8 shells are loose in the main inventory again")
end)

-- Rounds and a magazine in a worn bag: brought to the main inventory under loans, put back ---------------------
test("rounds and a magazine in a worn bag are borrowed, used, and returned to the bag by type and count", function()
    local p = survivor(0)
    local pack = bag(p, "pack")
    local mag = makeMag(p, {type = CLIP, max = 15, count = 0, key = M9, holder = pack})
    addRounds(pack, M9, 20)
    start(p)
    assert(until_(p, function() return p.rxp >= 7 end, 160), "trained: " .. tostring(C.status(p).message))
    assert(mag:getContainer() == p.inventory and loose(pack, M9) == 20 - 15, "15 rounds and the magazine came out of the bag, no more than the magazine holds")
    assert(#C.loans(p) >= 1, "what is borrowed is listed")
    C.stop(p)
    assert(until_(p, function() return not Receipt.owed(p) and #C.loans(p) == 0 end, 160), "restored and returned: " .. tostring(C.status(p).message))
    assert(mag:getContainer() == pack and loose(pack, M9) == 20 and loose(p.inventory, M9) == 0, "the magazine and all 20 rounds are in the bag again")
end)

-- The 100-round drum -----------------------------------------------------------------------------------------
test("a 100-round drum loads one round every 625 ms for over a minute without ever being called stalled", function()
    local p = survivor(0)
    local drum = makeMag(p, {type = "Base.Drum100", max = 100, count = 0, key = M9})
    addRounds(p.inventory, M9, 150)
    start(p)
    local load
    for _ = 1, 40 do
        step(p)
        if head(p) and head(p).Type == "ISLoadBulletsInMagazine" then load = head(p); break end
    end
    assert(load, "the load began")
    -- Level 0: a round takes 500 / 0.8 = 625 ms (ISReloadWeaponAction.setReloadSpeed, the load event).
    for _ = 1, 100 do
        T.now = T.now + 625
        assert(load:round(), "a round went in")
        C.update(p)
        assert(head(p) == load and plan(p).current and not plan(p).current.stalled, "a round every 625 ms is progress: never a stall: round " .. drum.count .. " " .. tostring(head(p) and head(p).Type) .. " " .. tostring(C.status(p).phase) .. " " .. tostring(C.status(p).message))
    end
    assert(drum.count == 100, "all 100 are in: " .. drum.count)
    assert(Runner.stallBudgetFor(plan(p).current.gap) >= 15000, "and the budget never shrinks below 15 s")
    -- Then it stops changing (the magazine left the inventory, say): budget 15 s here, since a round is 625 ms.
    for _ = 1, 20 do
        T.now = T.now + 1000
        C.update(p)
    end
    assert(plan(p).current == nil or plan(p).current.stalled or head(p) == nil or head(p) ~= load, "a standstill past the budget ends the batch")
    C.stop(p)
end)

-- Writing it down ---------------------------------------------------------------------------------------------
local function primitive(value, where)
    local kind = type(value)
    assert(kind == "number" or kind == "string" or kind == "boolean" or kind == "table", where .. " is a " .. kind)
    if kind == "table" then
        for key, item in pairs(value) do
            assert(type(key) == "string" or type(key) == "number", where .. " has a key that is a " .. type(key))
            primitive(item, where .. "." .. tostring(key))
        end
    end
    return value
end
local function copy(value)
    if type(value) ~= "table" then return value end
    local result = {}
    for key, item in pairs(value) do result[key] = copy(item) end
    return result
end

test("the receipt holds only numbers, strings and booleans, and names every borrowed thing by where it came from", function()
    local p = survivor(0)
    local pack = bag(p, "pack")
    makeMag(p, {type = CLIP, max = 15, count = 0, key = M9, holder = pack})
    addRounds(pack, M9, 20)
    start(p)
    assert(until_(p, function() return p.rxp >= 7 end, 160))
    local saved = primitive(p:getModData().SecondNatureReceipt, "receipt")
    assert(saved.v == 1 and saved.receipts.reloading and saved.receipts.reloading.hands, "the receipt has the hands")
    assert(#saved.loans == 2, "two loans: the magazine and the rounds, got " .. #saved.loans)
    local kinds = {}
    for _, loan in ipairs(saved.loans) do
        assert(loan.activity == "reloading" and loan.origin.bag, "each says it came out of the carried bag")
        kinds[loan.fullType == M9 and "rounds" or "magazine"] = loan
    end
    assert(kinds.rounds.count == 15 and kinds.magazine.fullType == CLIP and kinds.magazine.count == 1 and kinds.magazine.ammo == 0,
        "rounds by type and count; a magazine by type, count and what it held (the game recreates it, so never by item)")
    C.stop(p)
end)

-- Quit and load in the middle of a load --------------------------------------------------------------------------
test("quitting in the middle of a load and loading again restores the start state before anything else, through the receipt", function()
    local p = survivor(0)
    local pack = bag(p, "pack")
    local gun = makeGun(p, {type = "Base.Revolver", key = "Base.Bullets38", max = 6, count = 3, chamber = false})
    addRounds(pack, "Base.Bullets38", 12)
    start(p)
    local halfway
    for _ = 1, 200 do
        step(p, 1000)
        local a = head(p)
        if a and a.Type == "ISReloadWeaponAction" then act(a); halfway = true; break end
        if a then act(a) end
    end
    assert(halfway and gun.count == 6, "the gun is full: the load happened, the unload did not")
    local saved = copy(primitive(p:getModData().SecondNatureReceipt, "receipt"))
    -- The game goes away. The survivor and the world are saved; nothing of the Controller is.
    local after = survivor(0)
    after.inventory = p.inventory
    T.player = after
    after.data.SecondNatureReceipt = saved
    Options.resumeRecovery = function() return false end
    for _ = 1, 400 do
        T.now = T.now + 250
        Events.OnPlayerUpdate.callback(after)
        local a = head(after)
        if a then act(a) end
        if not Receipt.owed(after) and #C.loans(after) == 0 and not C.status(after).active then break end
    end
    Options.resumeRecovery = function() return true end
    local left = after:getModData().SecondNatureReceipt
    local st = C.stateFor(after)
    for _, loan in ipairs(st.loans) do print("LOAN", loan.fungible, loan.fullType, loan.count, loan.held, loan.defer, loan.plan, loan.notice) end
    print("STATE", st.active, st.phase, st.pending and #st.pending, st.restoreStep, st.returnNotice, #head_queue(after))
    assert(not Receipt.owed(after), "nothing is owed any more: " .. tostring(left and #left.loans) .. " loans, receipts " .. tostring(left and left.receipts.reloading ~= nil) .. " " .. tostring(C.status(after).phase) .. " " .. tostring(C.status(after).message) .. " active=" .. tostring(C.status(after).active))
    assert(gun.count == 3, "the revolver holds the 3 it held: " .. gun.count)
    assert(loose(pack, "Base.Bullets38") == 12 and loose(after.inventory, "Base.Bullets38") == 0, "the rounds are back in the bag by type and count")
end)

-- Stop at every phase --------------------------------------------------------------------------------------------
test("a stop after any number of steps of a chambered pistol's only magazine leaves the pistol as it started", function()
    for stopAt = 1, 48 do
        local p = survivor(0)
        local gun = makeGun(p, {type = PISTOL, key = M9, magType = CLIP, max = 15, count = 15, clip = true, chambered = true})
        start(p)
        for _ = 1, stopAt do
            step(p, 1000)
            local a = head(p)
            if a and a.Type ~= "ISQueueActionsAction" then act(a) end
        end
        stop(p)
        assert(until_(p, function() return not Receipt.owed(p) end, 100), "restored after " .. stopAt .. " steps: " .. tostring(C.status(p).message))
        assert(gun.clip and gun.count == 15 and gun.chambered and loose(p.inventory, M9) == 0 and W.racked == 0,
            "stopped after " .. stopAt .. ": clip " .. tostring(gun.clip) .. " count " .. gun.count .. " chambered " .. tostring(gun.chambered)
            .. " loose " .. loose(p.inventory, M9) .. " racked " .. W.racked)
        for _, item in ipairs(p.inventory.items) do
            assert(item.fullType ~= CLIP, "no stray magazine after " .. stopAt .. " steps")
        end
    end
end)

test("a stop after any number of steps of a revolver in a bag-carrying survivor leaves it, its rounds and the bag as they started", function()
    for stopAt = 1, 40 do
        local p = survivor(0)
        local pack = bag(p, "pack")
        local gun = makeGun(p, {type = "Base.Revolver", key = "Base.Bullets38", max = 6, count = 2, chamber = false})
        addRounds(pack, "Base.Bullets38", 9)
        addRounds(p.inventory, "Base.Bullets38", 1)
        start(p)
        for _ = 1, stopAt do
            step(p, 1000)
            local a = head(p)
            if a and a.Type ~= "ISQueueActionsAction" then act(a) end
        end
        stop(p)
        assert(until_(p, function() return not Receipt.owed(p) and #C.loans(p) == 0 end, 160),
            "restored after " .. stopAt .. " steps: " .. tostring(C.status(p).message) .. " owed=" .. tostring(Receipt.owed(p)) .. " loans=" .. #C.loans(p)
            .. " gun=" .. gun.count .. " bag=" .. loose(pack, "Base.Bullets38") .. " main=" .. loose(p.inventory, "Base.Bullets38"))
        assert(gun.count == 2 and loose(pack, "Base.Bullets38") == 9 and loose(p.inventory, "Base.Bullets38") == 1,
            "stopped after " .. stopAt .. ": gun " .. gun.count .. " bag " .. loose(pack, "Base.Bullets38") .. " main " .. loose(p.inventory, "Base.Bullets38"))
    end
end)

-- A zombie comes into view ------------------------------------------------------------------------------------------
test("a zombie in view while the magazine is out of the gun puts the original magazine back in place, then keeps still", function()
    local p = survivor(0)
    local gun = makeGun(p, {type = PISTOL, key = M9, magType = CLIP, max = 15, count = 15, clip = true, chambered = true})
    start(p)
    assert(until_(p, function() return not gun.clip and p.rxp > 0 end, 120), "the magazine is out for practice")
    p.zombies = 1
    local seated = false
    for _ = 1, 80 do
        step(p, 1000)
        local a = head(p)
        if a then act(a) end
        if gun.clip then seated = true; break end
    end
    assert(seated and gun.count == 15 and gun.chambered, "back in the gun with its 15 rounds, nothing racked: " .. tostring(C.status(p).message))
    assert(W.racked == 0)
    p.zombies = 0
    C.stop(p)
end)

-- Another automation holds the survivor -----------------------------------------------------------------------------
test("while Auto All runs its own job the plan waits: Second Nature's trainer never queues beside it", function()
    local p = survivor(0)
    makeMag(p, {type = CLIP, max = 15, count = 0, key = M9})
    addRounds(p.inventory, M9, 15)
    AutoAll = {isRunning = function() return true end, tasks = {[0] = {active = true, kind = "exercise"}}}
    start(p)
    for _ = 1, 40 do step(p, 1000); local a = head(p); if a then act(a) end end
    AutoAll = nil
    assert(count(p, "ISLoadBulletsInMagazine") == 0 and p.rxp == 0, "nothing of ours ran beside it")
    assert(until_(p, function() return p.rxp > 0 end, 80), "once it is gone, the plan trains")
    C.stop(p)
    until_(p, function() return not Receipt.owed(p) end, 60)
end)

-- A method that never pays is set aside ---------------------------------------------------------------------------------
test("a magazine whose loads pay no XP is set aside after ten rounds, the number chance alone would take under 1 in 1000 to produce", function()
    -- Below level 5 a round pays 4 XP at 1 in 2 (ISLoadBulletsInMagazine), so ten rounds without any is 1/1024.
    local p = survivor(0)
    makeMag(p, {type = CLIP, max = 15, count = 0, key = M9})
    addRounds(p.inventory, M9, 15)
    W.xpPerRound = 0
    start(p)
    local blocked
    for _ = 1, 120 do
        step(p, 1000)
        local a = head(p)
        if a then act(a) end
        if plan(p) and plan(p).blocked["reloading:fill"] then blocked = plan(p).blocked["reloading:fill"]; break end
    end
    W.xpPerRound = 0.5
    assert(blocked and blocked.reason:find("never awards", 1, true), "set aside with its reason")
    assert(plan(p).notes[1]:find("Set aside", 1, true), "the player is told: " .. tostring(plan(p).notes[1]))
    for _ = 1, 8 do step(p, 1000); local a = head(p); if a then act(a) end end
    assert(C.status(p).plan.entries[1].status == "waiting", "and the entry waits for something else to train with")
    C.stop(p)
    until_(p, function() return not Receipt.owed(p) end, 60)
end)

-- From a shelf in reach -------------------------------------------------------------------------------------------------------
test("a magazine and rounds on the shelf beside the survivor are borrowed for the practice and put back on it by type and count", function()
    local p = survivor(0)
    makeGun(p, {type = PISTOL, key = M9, magType = CLIP, max = 15, count = 0, clip = false, chambered = true})
    local shelf = T.container(1, 0)
    p.available = {shelf}
    p.nearby = {shelf}
    makeMag(p, {type = CLIP, max = 15, count = 0, key = M9, holder = shelf})
    addRounds(shelf, M9, 20)
    local ok, why = C.start(p, "reloading", true)
    assert(ok, why)
    assert(until_(p, function() return p.rxp >= 7 end, 200), "it fetched what it needed and trained: " .. tostring(C.status(p).message))
    assert(#C.loans(p) >= 1, "what was borrowed is listed")
    stop(p)
    assert(until_(p, function() return not Receipt.owed(p) and #C.loans(p) == 0 end, 200), "returned: " .. tostring(C.status(p).message))
    local mags = 0
    for _, item in ipairs(shelf.items) do if item.fullType == CLIP then mags = mags + 1 end end
    assert(mags == 1 and loose(shelf, M9) == 20 and loose(p.inventory, M9) == 0, "one magazine and all 20 rounds are on the shelf: " .. mags .. "/" .. loose(shelf, M9))
    for _, item in ipairs(p.inventory.items) do assert(item.fullType ~= CLIP, "no magazine is left with the survivor") end
end)

-- ===================================================================================================================
-- Review findings: each of these failed on the first commit of the branch.
-- ===================================================================================================================

local function run(p, ticks, ms)
    for _ = 1, ticks do
        step(p, ms or 1000)
        local a = head(p)
        if a then act(a) end
    end
end
local function countOf(container, fullType)
    local n = 0
    for _, item in ipairs(container.items) do if item.fullType == fullType then n = n + 1 end end
    return n
end
-- The game's floor: a dropped item has no container (getContainer() is nil; it is a world object), so a transfer
-- from it is invalid, and the one way to pick it up is ISGrabItemAction on item:getWorldItem().
do
    local drop = ISDropWorldItemAction.new
    ISDropWorldItemAction.new = function(self, p, item, square)
        local action = drop(self, p, item, square)
        local perform = action.perform
        function action:perform()
            perform(self)
            if not isClient() then item.container = nil end
            local world = item.world
            world.getItem = function() return item end
            item.floorSquare = square
        end
        return action
    end
    local transfer = ISInventoryTransferUtil.newInventoryTransferAction
    ISInventoryTransferUtil.newInventoryTransferAction = function(p, item, source, target)
        assert(source, "ISInventoryTransferAction needs a source container: a dropped item has none")
        return transfer(p, item, source, target)
    end
    ISGrabItemAction = {new = function(_, p, world, time)
        assert(world and world.getItem, "ISGrabItemAction needs the world object")
        -- Installed ISGrabItemAction merges the grabs queued after the first and, on a client, opens a server transaction
        -- for the first world object only: the stock world menu queues transfers there instead.
        assert(not isClient(), "the stock client never queues ISGrabItemAction: it transfers from the floor container")
        local item = world:getItem()
        local action = T.action(p, "ISGrabItemAction", function()
            local floor = world:getSquare().floorContainer
            T.remove(floor, item)
            T.add(p.inventory, item)
        end)
        function action:isValid() return item.world == world and p:getSquare():canReachTo(world:getSquare()) end
        return action
    end}
end
local function floorOf(p)
    local floor = T.container(0, 0)
    floor.floor, floor.square = true, p:getSquare()
    function p:getSquare() return self.inventory:getSourceGrid() end
    floor.square.floorContainer = floor
    function floor.square:getWorldObjects()
        local objects = {}
        for _, item in ipairs(floor.items) do objects[#objects + 1] = item.world end
        return T.list(objects)
    end
    return floor
end

test("the insert set never consumes a favourite magazine: the one chosen goes in, and the one the eject made comes back", function()
    -- ISInsertMagazine removes the item it is given; ISEjectMagazine makes a new one with the count. Two empty magazines, the first a favourite.
    local p = survivor(0)
    local gun = makeGun(p, {type = PISTOL, key = M9, magType = CLIP, max = 15, count = 0, clip = false, chambered = true})
    local favourite = makeMag(p, {type = CLIP, max = 15, count = 0, key = M9})
    function favourite:isFavorite() return true end
    makeMag(p, {type = CLIP, max = 15, count = 0, key = M9})
    start(p)
    run(p, 40)
    assert(favourite:getContainer() == p.inventory, "the favourite is still in the inventory")
    assert(plan(p).current == nil or plan(p).current.method == "insert", "it practised by inserting")
    assert(p.rxp > 0, "and it did practise")
    stop(p)
    until_(p, function() return not Receipt.owed(p) end, 60)
    assert(favourite:getContainer() == p.inventory and countOf(p.inventory, CLIP) == 2 and not gun.clip, "two magazines, the favourite one of them, and the gun as it was")
end)

test("everything the insert set queues is the plan's own, so Stop and care breaks reach it", function()
    local p = survivor(0)
    makeGun(p, {type = PISTOL, key = M9, magType = CLIP, max = 15, count = 0, clip = true, chambered = false})
    start(p)
    local seen = 0
    for _ = 1, 30 do
        step(p, 1000)
        local a = head(p)
        if a and (a.Type == "ISEjectMagazine" or a.Type == "ISInsertMagazine" or a.Type == "ISQueueActionsAction") then
            seen = seen + 1
            assert(a.secondNatureOwner ~= nil, a.Type .. " is owned")
        end
        if a then act(a) end
    end
    assert(seen >= 4, "the chain ran: " .. seen)
    C.stop(p)
end)

test("a pump shotgun with shells in the tube and nothing chambered is not loaded at all: the load would chamber one, which cannot be undone", function()
    -- The installed script's tube is 5 (weapon.txt). ISReloadWeaponAction racks a gun with a chamber once the staged rounds run out.
    local p = survivor(0)
    local gun = makeGun(p, {type = "Base.Shotgun", key = "Base.ShotgunShells", max = 5, count = 3, chamber = true, chambered = false})
    addRounds(p.inventory, "Base.ShotgunShells", 8)
    start(p)
    run(p, 40)
    assert(p.rxp == 0 and gun.count == 3 and not gun.chambered and loose(p.inventory, "Base.ShotgunShells") == 8, "nothing changed")
    assert(not Receipt.owed(p), "nothing to put back, because nothing was changed")
    local entry = C.status(p).plan.entries[1]
    assert(entry.status == "waiting" and entry.reason:find("chamber", 1, true), "and it says why: " .. tostring(entry.reason))
    C.stop(p)
end)

test("a pump shotgun that started chambered with 3 in the tube ends chambered with 3 in the tube", function()
    local p = survivor(0)
    local gun = makeGun(p, {type = "Base.Shotgun", key = "Base.ShotgunShells", max = 5, count = 3, chamber = true, chambered = true})
    addRounds(p.inventory, "Base.ShotgunShells", 8)
    local floor = floorOf(p)
    start(p)
    assert(until_(p, function() return p.rxp >= 8 end, 120))
    stop(p)
    assert(until_(p, function() return not Receipt.owed(p) end, 200), "restored: " .. tostring(C.status(p).message))
    assert(gun.count == 3 and gun.chambered and loose(p.inventory, "Base.ShotgunShells") == 8 and #floor.items == 0,
        "tube " .. gun.count .. " chambered " .. tostring(gun.chambered) .. " floor " .. #floor.items)
end)

test("with no bag the extra rounds are set down beside the survivor and picked up again, and the magazine still comes back with its 7", function()
    -- Seven rounds in the only magazine, chambered gun, 20 loose rounds, no bag anywhere.
    local p = survivor(0)
    local gun = makeGun(p, {type = PISTOL, key = M9, magType = CLIP, max = 15, count = 7, clip = true, chambered = true})
    addRounds(p.inventory, M9, 20)
    local floor = floorOf(p)
    start(p)
    assert(until_(p, function() return p.rxp >= 10 end, 120))
    stop(p)
    assert(until_(p, function() return not Receipt.owed(p) end, 200), "restored: " .. tostring(C.status(p).message))
    assert(gun.clip and gun.count == 7 and gun.chambered, "the magazine is back with its 7: clip " .. tostring(gun.clip) .. " count " .. gun.count)
    assert(loose(p.inventory, M9) == 20 and #floor.items == 0, "all 20 loose rounds are in the inventory and none left on the floor: " .. loose(p.inventory, M9) .. "/" .. #floor.items)
end)

test("two calibres with no bag: 3 and 4 rounds started, 12 loose of each, are set down as separate records and each comes back from its own", function()
    local p = survivor(0)
    local revolver = makeGun(p, {type = "Base.Revolver", key = "Base.Bullets38", max = 6, count = 3, chamber = false})
    local spare = makeMag(p, {type = CLIP, max = 15, count = 4, key = M9})
    addRounds(p.inventory, "Base.Bullets38", 12)
    addRounds(p.inventory, M9, 12)
    local floor = floorOf(p)
    -- Both calibres were practised (the receipt names both), then the game went away with every gun and magazine emptied:
    -- 15 .38 and 16 9mm lie loose.
    local ctx = {player = p, now = 0, cache = {}, level = 0}
    local record = Firearms.capture(ctx, {gun = revolver, key = "Base.Bullets38"}, nil)
    record = Firearms.capture(ctx, {mag = spare, key = M9}, record)
    Receipt.save(p, "reloading", record)
    while revolver.count > 0 do revolver.count = revolver.count - 1; addRounds(p.inventory, "Base.Bullets38", 1) end
    while spare.count > 0 do spare.count = spare.count - 1; addRounds(p.inventory, M9, 1) end
    local saved = copy(primitive(p:getModData().SecondNatureReceipt, "receipt"))
    local after = survivor(0)
    after.inventory = p.inventory
    T.player = after
    T.loadSquare(after, floor.square)
    after.data.SecondNatureReceipt = saved
    Options.resumeRecovery = function() return false end
    local sawFloor, together = {}, false
    for _ = 1, 500 do
        T.now = T.now + 250
        Events.OnPlayerUpdate.callback(after)
        local a = head(after)
        if a then act(a) end
        for _, item in ipairs(floor.items) do sawFloor[item.fullType] = true end
        local both = 0
        for key in pairs({["Base.Bullets38"] = 1, [M9] = 1}) do
            local n = 0
            for _, item in ipairs(floor.items) do if item.fullType == key then n = n + 1 end end
            if n > 0 then both = both + 1 end
        end
        if both == 2 then together = true end
        if not Receipt.owed(after) and #C.loans(after) == 0 and not C.status(after).active then break end
    end
    Options.resumeRecovery = function() return true end
    assert(not Receipt.owed(after), "restored")
    assert(sawFloor["Base.Bullets38"] and sawFloor[M9], "both calibres were set down")
    assert(together, "both lay there at once: each its own record, neither overwriting the other")
    assert(revolver.count == 3 and spare.count == 4, "3 and 4 again: " .. revolver.count .. "/" .. spare.count)
    assert(loose(p.inventory, "Base.Bullets38") == 12 and loose(p.inventory, M9) == 12 and #floor.items == 0,
        "12 loose of each, nothing left lying: " .. loose(p.inventory, "Base.Bullets38") .. "/" .. loose(p.inventory, M9) .. "/" .. #floor.items)
end)

test("a magazine in a bag does not take another magazine's starting count", function()
    -- Main: a 5-round magazine and 10 rounds. Bag: an empty magazine. The practised one must end with 5, the bagged one with 0.
    local p = survivor(0)
    local pack = bag(p, "pack")
    local bagged = makeMag(p, {type = CLIP, max = 15, count = 0, key = M9, holder = pack})
    local main = makeMag(p, {type = CLIP, max = 15, count = 5, key = M9})
    addRounds(p.inventory, M9, 10)
    start(p)
    assert(until_(p, function() return p.rxp >= 8 end, 120))
    stop(p)
    assert(until_(p, function() return not Receipt.owed(p) and #C.loans(p) == 0 end, 200), "restored: " .. tostring(C.status(p).message))
    assert(main.count == 5 and bagged.count == 0 and loose(p.inventory, M9) == 10, "main " .. main.count .. " bagged " .. bagged.count .. " loose " .. loose(p.inventory, M9))
end)

test("two partial magazines are each given back their own count, however many times rounds are set aside and carried back", function()
    local p = survivor(0)
    local pack = bag(p, "pack")
    local a = makeMag(p, {type = CLIP, max = 15, count = 4, key = M9})
    local b = makeMag(p, {type = CLIP, max = 15, count = 6, key = M9})
    addRounds(p.inventory, M9, 10)
    start(p)
    assert(until_(p, function() return p.rxp >= 10 end, 160))
    stop(p)
    assert(until_(p, function() return not Receipt.owed(p) end, 300), "restored: " .. tostring(C.status(p).message))
    local counts = {a.count, b.count}
    table.sort(counts)
    assert(counts[1] == 4 and counts[2] == 6 and loose(p.inventory, M9) == 10 and #pack.items == 0, "4 and 6 in the magazines, 10 loose, none in the bag: " .. counts[1] .. "," .. counts[2] .. "," .. loose(p.inventory, M9))
end)

test("switching from Reloading to Meditation puts the pistol's magazine back before the new job does anything else", function()
    local p = survivor(0)
    local gun = makeGun(p, {type = PISTOL, key = M9, magType = CLIP, max = 15, count = 15, clip = true, chambered = true})
    start(p)
    assert(until_(p, function() return not gun.clip and p.rxp > 0 end, 120))
    local started = C.launch(p, "meditation", false)
    assert(started ~= false, "the switch is admitted")
    for _ = 1, 120 do
        step(p, 1000)
        local a = head(p)
        if a and a.Type ~= "Meditation" then act(a) end
        if not Receipt.owed(p) then break end
    end
    assert(gun.clip and gun.count == 15 and gun.chambered and not Receipt.owed(p), "restored while the other job runs: clip " .. tostring(gun.clip) .. " " .. tostring(C.status(p).mode))
    assert(C.status(p).active and C.status(p).mode == "meditation", "and the new job is the one running")
    C.stop(p)
end)

test("a zombie in view seats a magazine in the gun even when its count is no longer the starting one", function()
    local p = survivor(0)
    local gun = makeGun(p, {type = PISTOL, key = M9, magType = CLIP, max = 15, count = 15, clip = true, chambered = true})
    start(p)
    assert(until_(p, function() return not gun.clip and p.rxp > 0 end, 120))
    -- Part-way through a fill: 14 rounds in the magazine.
    local spare
    for _, item in ipairs(p.inventory.items) do if item.fullType == CLIP then spare = item end end
    spare.count = 14
    p.zombies = 1
    local seated
    for _ = 1, 60 do
        step(p, 1000)
        local a = head(p)
        if a then act(a) end
        if gun.clip then seated = true; break end
    end
    assert(seated and gun.count == 14 and W.racked == 0, "seated, nothing racked: " .. tostring(C.status(p).message))
    p.zombies = 0
    C.stop(p)
end)

test("a chased survivor is told the state of the gun: the magazine is out", function()
    local p = survivor(0)
    local gun = makeGun(p, {type = PISTOL, key = M9, magType = CLIP, max = 15, count = 15, clip = true, chambered = true})
    start(p)
    assert(until_(p, function() return not gun.clip and p.rxp > 0 end, 120))
    p.chasing, p.zombies = 2, 2
    local said
    for _ = 1, 40 do
        step(p, 1000)
        for _, alert in ipairs(C.status(p).alerts or {}) do
            if tostring(alert.text):find("Mid-practice", 1, true) then said = alert.text end
        end
        if said then break end
    end
    p.chasing, p.zombies = 0, 0
    assert(said and said:find("no magazine", 1, true), "the alert names what is out of place: " .. tostring(said))
    C.stop(p)
end)

test("a gun carried in a bag goes back into the bag, and both hands go back as they were", function()
    local p = survivor(0)
    local pack = bag(p, "pack")
    local gun = makeGun(p, {type = PISTOL, key = M9, magType = CLIP, max = 15, count = 15, clip = true, chambered = true, holder = pack})
    local rifle = T.item("HandWeapon", {fullType = "Base.Rifle"})
    T.add(p.inventory, rifle)
    p.primary, p.secondary = rifle, rifle
    start(p)
    assert(until_(p, function() return p.rxp >= 8 end, 160))
    assert(p.primary ~= rifle, "the pistol took the hand")
    stop(p)
    assert(until_(p, function() return not Receipt.owed(p) and #C.loans(p) == 0 end, 300), "restored: " .. tostring(C.status(p).message))
    assert(gun:getContainer() == pack and gun.clip and gun.count == 15, "the pistol is in the bag with its magazine")
    assert(p.primary == rifle and p.secondary == rifle, "the rifle is held in both hands again")
end)

test("a shotgun and shells on a shelf, with nothing carried, are both asked for and used", function()
    local p = survivor(0)
    local shelf = T.container(1, 0)
    p.available, p.nearby = {shelf}, {shelf}
    local gun = makeGun(p, {type = "Base.Revolver", key = "Base.Bullets38", max = 6, count = 0, chamber = false, holder = shelf})
    addRounds(shelf, "Base.Bullets38", 6)
    assert(C.start(p, "reloading", true))
    assert(until_(p, function() return p.rxp >= 6 end, 300), "fetched a gun, then rounds, and trained: " .. tostring(C.status(p).message))
    stop(p)
    assert(until_(p, function() return not Receipt.owed(p) and #C.loans(p) == 0 end, 300), "returned: " .. tostring(C.status(p).message))
    assert(gun:getContainer() == shelf and loose(shelf, "Base.Bullets38") == 6 and loose(p.inventory, "Base.Bullets38") == 0, "gun and 6 rounds are back on the shelf")
end)

test("rounds lying on the floor beside the survivor are picked up for the practice and set down again", function()
    local p = survivor(0)
    local gun = makeGun(p, {type = "Base.Revolver", key = "Base.Bullets38", max = 6, count = 0, chamber = false})
    local floor = floorOf(p)
    p.available, p.nearby = {floor}, {floor}
    addRounds(floor, "Base.Bullets38", 6)
    assert(C.start(p, "reloading", true))
    assert(until_(p, function() return p.rxp >= 6 end, 200), "trained: " .. tostring(C.status(p).message))
    stop(p)
    assert(until_(p, function() return not Receipt.owed(p) and #C.loans(p) == 0 end, 300), "returned: " .. tostring(C.status(p).message))
    assert(#floor.items == 6 and loose(p.inventory, "Base.Bullets38") == 0 and gun.count == 0, "the 6 are on the floor again: " .. #floor.items)
end)

test("a saved loan is written before anything moves, and never charged twice", function()
    local p = survivor(0)
    local pack = bag(p, "pack")
    makeGun(p, {type = "Base.Revolver", key = "Base.Bullets38", max = 6, count = 0, chamber = false})
    addRounds(pack, "Base.Bullets38", 6)
    start(p)
    local sawSaved
    for _ = 1, 20 do
        step(p, 1000)
        local data = p:getModData().SecondNatureReceipt
        if data and #data.loans > 0 and loose(pack, "Base.Bullets38") == 6 then sawSaved = true end
        local a = head(p)
        if a then act(a) end
        if sawSaved then break end
    end
    assert(sawSaved, "the loan is on record while the rounds are still in the bag")
    stop(p)
    until_(p, function() return not Receipt.owed(p) and #C.loans(p) == 0 end, 200)
    -- Stale saved count: the survivor owns 2 loose rounds of her own and the loan says 3, keep 2: nothing is sent.
    local Supplies = require "SecondNature/Autopilot/Supplies"
    local own = survivor(0)
    addRounds(own.inventory, "Base.Bullets38", 2)
    local shelf = T.container(1, 0)
    own.nearby = {shelf}
    local loan = {fungible = true, fullType = "Base.Bullets38", count = 3, keep = 2, origin = shelf, items = {}, expected = {}}
    local sent = Supplies.returnAction(own, loan)
    assert(sent == nil and loose(own.inventory, "Base.Bullets38") == 2, "her own rounds are never the loan's")
end)

test("a load with one shelf loan not yet in the world keeps both records for the next quit", function()
    local p = survivor(0)
    local pack = bag(p, "pack")
    addRounds(p.inventory, "Base.Bullets38", 3)
    local saved = {v = 1, receipts = {}, loans = {
        {activity = "reloading", fungible = true, fullType = "Base.Bullets38", count = 3, keep = 0, want = "rounds:Base.Bullets38", origin = {bag = pack.containingItem:getID()}},
        {activity = "reloading", fungible = true, fullType = "Base.Bullets38", count = 2, keep = 0, want = "rounds:Base.Bullets38", origin = {x = 90, y = 90, z = 0, suffix = ":storage:0:x"}},
    }}
    local after = survivor(0)
    after.inventory = p.inventory
    T.player = after
    after.data.SecondNatureReceipt = copy(saved)
    Options.resumeRecovery = function() return false end
    for _ = 1, 30 do
        T.now = T.now + 1000
        Events.OnPlayerUpdate.callback(after)
        local a = head(after)
        if a then act(a) end
    end
    Options.resumeRecovery = function() return true end
    local left = after:getModData().SecondNatureReceipt
    assert(left and #left.loans == 1 and left.loans[1].origin.x == 90, "the shelf loan that could not be found yet is still on record")
end)

test("the XP and stall checks do not accept a batch that moved nothing, and a double barrel counts a load once", function()
    local p = survivor(0)
    local gun = makeGun(p, {type = PISTOL, key = M9, magType = CLIP, max = 15, count = 0, clip = true, chambered = true})
    local step = Firearms.insertStep({player = p, level = 0, adopt = function() return true end}, {gun = gun, key = M9, count = 0, label = "x"})
    local ok = step.settled()
    assert(ok == false, "an insert batch with no insert is not a success")
    local mag = makeMag(p, {type = CLIP, max = 15, count = 0, key = M9})
    local fill = Firearms.fillStep({player = p, level = 0}, {mag = mag, key = M9, amount = 5, label = "y"})
    assert(fill.settled() == false, "a fill batch that loaded nothing is not a success")
    local barrel = makeGun(p, {type = "Base.DoubleBarrelShotgun", key = "Base.ShotgunShells", max = 2, count = 0, chamber = false, together = true})
    local two = Firearms.looseStep({player = p, level = 5}, {gun = barrel, key = "Base.ShotgunShells", amount = 2, label = "z"})
    two.sample(0); two.sample(2)
    assert(two.units() == 1, "both shells go in on one roll")
    local single = makeGun(p, {type = "Base.Revolver", key = "Base.Bullets38", max = 6, count = 0, chamber = false})
    local six = Firearms.looseStep({player = p, level = 5}, {gun = single, key = "Base.Bullets38", amount = 6, label = "z"})
    six.sample(0); six.sample(6)
    assert(six.units() == 6, "a revolver rolls for each round")
end)

test("cleanup waits while Auto All's trainer holds the survivor, and goes on after", function()
    local p = survivor(0)
    local gun = makeGun(p, {type = PISTOL, key = M9, magType = CLIP, max = 15, count = 15, clip = true, chambered = true})
    start(p)
    assert(until_(p, function() return not gun.clip and p.rxp > 0 end, 120))
    stop(p)
    AutoAll = {isRunning = function() return true end, tasks = {[0] = {active = true, kind = "reload"}}}
    local inserts = count(p, "ISInsertMagazine")
    run(p, 30)
    assert(count(p, "ISInsertMagazine") == inserts and not gun.clip, "nothing of ours queued beside it")
    AutoAll = nil
    assert(until_(p, function() return not Receipt.owed(p) end, 80), "put back once it is gone")
    assert(gun.clip and gun.count == 15)
end)

test("what the player pinned is kept by type, fetched when it is not carried, and survives a load", function()
    local p = survivor(0)
    local ctx = {player = p, level = 0, cache = {}, plan = {pin = {magazineId = 99999, magazineType = CLIP}}}
    local want, why = Firearms.need(ctx)
    assert(want == "item:99999" and why:find("you chose", 1, true), "a pinned magazine that is not carried is asked for as that very item: " .. tostring(want))
    ctx = {player = p, level = 0, cache = {}, plan = {}}
    local first = Firearms.need(ctx)
    ctx.cache = {}
    local second = Firearms.need(ctx)
    assert(first ~= second and (first == "gun" or second == "gun") and (first == "magazine" or second == "magazine"), "with nothing carried a gun and a magazine are asked for in turn")
    local ids, policy, pin = Runner.parse("reloading|alternate|gun=Base.Pistol")
    assert(ids[1] == "reloading" and policy == "alternate" and pin.gunType == "Base.Pistol")
    local made = Runner.new({"reloading"}, "alternate", {pin = {gunId = 5, gunType = "Base.Pistol"}})
    assert(Runner.spec(made) == "reloading|alternate|gun=Base.Pistol:5", Runner.spec(made))
    local _, again = Runner.parse("reloading|nonsense")
    assert(again == "alternate", "an unknown policy is the default")
end)

-- ===================================================================================================================
-- Second-round review findings.
-- ===================================================================================================================

test("restore never seats a favourite magazine: the ordinary one goes in, the favourite is still carried", function()
    -- A chambered pistol holding 7, a favourite loose magazine also holding 7, 20 rounds, no bag.
    local p = survivor(0)
    local gun = makeGun(p, {type = PISTOL, key = M9, magType = CLIP, max = 15, count = 7, clip = true, chambered = true})
    local favourite = makeMag(p, {type = CLIP, max = 15, count = 7, key = M9})
    function favourite:isFavorite() return true end
    addRounds(p.inventory, M9, 20)
    local floor = floorOf(p)
    start(p)
    assert(until_(p, function() return not gun.clip and p.rxp >= 8 end, 160))
    stop(p)
    assert(until_(p, function() return not Receipt.owed(p) end, 300), "restored: " .. tostring(C.status(p).message))
    assert(favourite:getContainer() == p.inventory and favourite.count == 7, "the favourite is untouched")
    assert(gun.clip and gun.count == 7 and #floor.items == 0, "the gun has a 7-round magazine again, and the floor is clear")
end)

test("a save in the middle of setting rounds down on the floor leaves nothing behind, and the square's own rounds stay", function()
    local p = survivor(0)
    local gun = makeGun(p, {type = PISTOL, key = M9, magType = CLIP, max = 15, count = 7, clip = true, chambered = true})
    addRounds(p.inventory, M9, 20)
    local floor = floorOf(p)
    addRounds(floor, M9, 3)           -- someone's own rounds already on the square
    start(p)
    assert(until_(p, function() return not gun.clip and p.rxp >= 8 end, 160))
    stop(p)
    local dropped
    for _ = 1, 200 do
        step(p, 1000)
        local a = head(p)
        if a and a.Type == "ISDropWorldItemAction" then act(a); dropped = true; break end
        if a then act(a) end
    end
    assert(dropped and #floor.items >= 4, "the first of the extra rounds is down")
    local saved = copy(primitive(p:getModData().SecondNatureReceipt, "receipt"))
    local after = survivor(0)
    after.inventory = p.inventory
    T.player = after
    function after:getSquare() return self.inventory:getSourceGrid() end
    T.loadSquare(after, floor.square)
    after.data.SecondNatureReceipt = saved
    Options.resumeRecovery = function() return false end
    ISTimedActionQueue.clear(p)
    for _ = 1, 400 do
        T.now = T.now + 1000
        Events.OnPlayerUpdate.callback(after)
        local a = head(after)
        if a then act(a) end
        if not Receipt.owed(after) then break end
    end
    Options.resumeRecovery = function() return true end
    assert(not Receipt.owed(after), "restored")
    assert(#floor.items == 3, "only the 3 that were there remain on the floor: " .. #floor.items)
    assert(loose(after.inventory, M9) == 20 and gun.clip and gun.count == 7, "the 20 are back and the magazine holds 7")
end)

test("rounds set down on the floor are waited for when the survivor is out of reach: the receipt stays owed, and the restore finishes on return", function()
    local p = survivor(0)
    local gun = makeGun(p, {type = PISTOL, key = M9, magType = CLIP, max = 15, count = 7, clip = true, chambered = true})
    addRounds(p.inventory, M9, 20)
    local floor = floorOf(p)
    start(p)
    assert(until_(p, function() return not gun.clip and p.rxp >= 8 end, 160))
    stop(p)
    local home = p.inventory.square
    for _ = 1, 300 do
        step(p, 1000)
        local a = head(p)
        if a then act(a) end
        if #floor.items >= 20 then break end
    end
    assert(#floor.items == 20, "all 20 are down")
    p.inventory.square = T.square(9, 0)        -- walked away: no longer next to them
    for _ = 1, 40 do
        step(p, 1000)
        local a = head(p)
        if a then act(a) end
    end
    assert(Receipt.owed(p) and #floor.items == 20, "the receipt is kept and the rounds wait where they are")
    p.inventory.square = home
    assert(until_(p, function() return not Receipt.owed(p) end, 200), "back next to them, it finishes")
    assert(#floor.items == 0 and loose(p.inventory, M9) == 20 and gun.clip and gun.count == 7)
end)

test("two bags of the same ammunition: a save after one round has moved returns each round to its own bag", function()
    local p = survivor(0)
    local bagA = bag(p, "a")
    local bagB = bag(p, "b")
    local gun = makeGun(p, {type = "Base.Revolver", key = "Base.Bullets38", max = 6, count = 0, chamber = false})
    addRounds(bagA, "Base.Bullets38", 2)
    addRounds(bagB, "Base.Bullets38", 4)
    start(p)
    local moved
    for _ = 1, 60 do
        step(p, 1000)
        local a = head(p)
        if a and a.Type == "ISInventoryTransferAction" then act(a); moved = true; break end
        if a then act(a) end
    end
    assert(moved and (loose(bagA, "Base.Bullets38") + loose(bagB, "Base.Bullets38")) == 5, "one round has moved")
    local saved = copy(primitive(p:getModData().SecondNatureReceipt, "receipt"))
    local after = survivor(0)
    after.inventory = p.inventory
    T.player = after
    after.data.SecondNatureReceipt = saved
    Options.resumeRecovery = function() return false end
    ISTimedActionQueue.clear(p)
    for _ = 1, 300 do
        T.now = T.now + 1000
        Events.OnPlayerUpdate.callback(after)
        local a = head(after)
        if a then act(a) end
        if not Receipt.owed(after) and #C.loans(after) == 0 then break end
    end
    Options.resumeRecovery = function() return true end
    assert(loose(bagA, "Base.Bullets38") == 2 and loose(bagB, "Base.Bullets38") == 4 and loose(after.inventory, "Base.Bullets38") == 0,
        "bag A " .. loose(bagA, "Base.Bullets38") .. ", bag B " .. loose(bagB, "Base.Bullets38"))
    assert(gun.count == 0 and not Receipt.owed(after))
end)

test("fresh work after a load keeps the loan whose shelf is not in the world yet", function()
    local p = survivor(0)
    local pack = bag(p, "pack")
    makeGun(p, {type = "Base.Revolver", key = "Base.Bullets38", max = 6, count = 0, chamber = false})
    addRounds(pack, "Base.Bullets38", 6)
    p.data.SecondNatureReceipt = {v = 1, receipts = {}, loans = {
        {activity = "reloading", fungible = true, fullType = "Base.Bullets38", count = 2, keep = 0, want = "rounds:Base.Bullets38",
            origin = {x = 90, y = 90, z = 0, suffix = ":storage:0:x"}}}}
    Options.resumeRecovery = function() return false end
    local ok = C.start(p, "reloading", false)
    Options.resumeRecovery = function() return true end
    assert(ok)
    Events.OnPlayerUpdate.callback(p)
    assert(until_(p, function() return p.rxp >= 4 end, 200))
    local saved = p:getModData().SecondNatureReceipt
    local shelf, bagLoan = false, false
    for _, loan in ipairs(saved.loans) do
        if loan.origin.x == 90 then shelf = true end
        if loan.origin.bag then bagLoan = true end
    end
    assert(shelf and bagLoan, "both the bag loan just made and the shelf loan from before are on record")
    C.stop(p)
end)

test("while danger lasts the magazine is seated once and stays: it is never ejected and seated in turn", function()
    local p = survivor(0)
    local gun = makeGun(p, {type = PISTOL, key = M9, magType = CLIP, max = 15, count = 15, clip = true, chambered = true})
    start(p)
    assert(until_(p, function() return not gun.clip and p.rxp > 0 end, 120))
    local spare
    for _, item in ipairs(p.inventory.items) do if item.fullType == CLIP then spare = item end end
    spare.count = 14
    p.zombies = 1
    run(p, 10)
    assert(gun.clip, "seated")
    local ejects, inserts = count(p, "ISEjectMagazine"), count(p, "ISInsertMagazine")
    run(p, 60)
    assert(gun.clip and count(p, "ISEjectMagazine") == ejects and count(p, "ISInsertMagazine") == inserts,
        "no more actions while the zombie stays in view: ejects " .. (count(p, "ISEjectMagazine") - ejects))
    p.zombies = 0
    C.stop(p)
end)

test("Auto All holds the survivor: a switch to Meditation waits for the restore, and borrowed rounds are not returned during its job", function()
    local p = survivor(0)
    local gun = makeGun(p, {type = PISTOL, key = M9, magType = CLIP, max = 15, count = 15, clip = true, chambered = true})
    start(p)
    assert(until_(p, function() return not gun.clip and p.rxp > 0 end, 120))
    AutoAll = {isRunning = function() return true end, tasks = {[0] = {active = true, kind = "reload"}}}
    C.launch(p, "meditation", false)
    run(p, 30)
    assert(count(p, "Meditation") == 0 and not gun.clip and Receipt.owed(p), "nothing queued while the other automation holds the survivor")
    AutoAll = nil
    assert(until_(p, function() return gun.clip and not Receipt.owed(p) end, 120), "then the gun is put back")
    C.stop(p)

    local q = survivor(0)
    local pack = bag(q, "pack")
    makeMag(q, {type = CLIP, max = 15, count = 0, key = M9, holder = pack})
    addRounds(pack, M9, 6)
    start(q)
    assert(until_(q, function() return q.rxp >= 3 end, 160))
    stop(q)
    local released
    for _ = 1, 200 do
        step(q, 1000)
        local a = head(q)
        if a then act(a) end
        local open = false
        for _ in pairs(Receipt.read(q).receipts) do open = true end
        if not open then released = true; break end
    end
    assert(released, "the receipt is cleared")
    AutoAll = {isRunning = function() return true end, tasks = {[0] = {active = true, kind = "reload"}}}
    local before = loose(pack, M9)
    run(q, 30)
    assert(loose(pack, M9) == before, "nothing went back to the bag while Auto All's job held the survivor")
    AutoAll = nil
    assert(until_(q, function() return #C.loans(q) == 0 end, 100))
    assert(loose(pack, M9) == 6)
end)

test("a game that takes the insert set's actions off the queue unperformed is counted as failing, and the method is set aside", function()
    -- ISTimedActionQueue.onCompleted can drain a stalled head without calling perform (installed ISTimedActionQueue.lua).
    local p = survivor(0)
    makeGun(p, {type = PISTOL, key = M9, magType = CLIP, max = 15, count = 0, clip = true, chambered = false})
    start(p)
    local timed = Q.getTimedActionQueue(p)
    for _ = 1, 300 do
        step(p, 1000)
        local a = head(p)
        if a then timed:onCompleted(a) end
        if plan(p) and plan(p).blocked["reloading:insert"] then break end
    end
    assert(plan(p).blocked["reloading:insert"], "three batches that did nothing set the method aside")
    assert(p.rxp == 0)
    C.stop(p)
end)

test("a started head stopped from outside with unstarted siblings behind it is a cut, never a strike: three of them block nothing", function()
    -- The game's stop resets the queue, so the siblings that never started are dropped with it.
    local p = survivor(0)
    local magazine = makeMag(p, {type = CLIP, max = 15, count = 0, key = M9})
    addRounds(p.inventory, M9, 30)
    start(p)
    local cuts = 0
    for _ = 1, 300 do
        step(p, 1000)
        local queue = Q.getTimedActionQueue(p).queue
        local a = queue[1]
        if a and a.Type ~= "ISQueueActionsAction" and #queue >= 2 and a.action then
            a:stop()
            ISTimedActionQueue.clear(p)
            cuts = cuts + 1
            if cuts == 3 then step(p, 1000) break end
        elseif a then act(a) end
    end
    assert(cuts == 3, "three interruptions: " .. cuts)
    local work = plan(p)
    for key, count in pairs(work.strikes) do assert(count == 0, "no strike on " .. key) end
    for key, v in pairs(work.blocked) do error("blocked: " .. key .. " " .. tostring(v.reason)) end
    C.stop(p)
end)

test("a plan that resumes after a load starts no practice until the rounds it borrowed before are back", function()
    local p = survivor(0)
    local pack = bag(p, "pack")
    local gun = makeGun(p, {type = "Base.Revolver", key = "Base.Bullets38", max = 6, count = 3, chamber = false})
    addRounds(pack, "Base.Bullets38", 12)
    start(p)
    local halfway
    for _ = 1, 200 do
        step(p, 1000)
        local a = head(p)
        if a and a.Type == "ISReloadWeaponAction" then act(a); halfway = true; break end
        if a then act(a) end
    end
    assert(halfway and #C.loans(p) >= 1, "borrowed and loaded")
    local saved = copy(primitive(p:getModData().SecondNatureReceipt, "receipt"))
    local resume = p:getModData().SecondNatureResume
    local after = survivor(0)
    after.inventory = p.inventory
    T.player = after
    after.data.SecondNatureReceipt = saved
    after.data.SecondNatureResume = resume
    local old, worked, ordered = nil, false, true
    for _ = 1, 400 do
        T.now = T.now + 250
        Events.OnPlayerUpdate.callback(after)
        local st = C.stateFor(after)
        if st and not old then
            old = {}
            for _, loan in ipairs(st.loans) do old[#old + 1] = loan end
        end
        if st and st.plan and st.plan.current and not worked then
            worked = true
            for _, loan in ipairs(st.loans) do
                for _, before in ipairs(old or {}) do
                    if loan == before then ordered = false end
                end
            end
        end
        local a = head(after)
        if a then act(a) end
        if worked then break end
    end
    assert(old and #old >= 1, "the borrowed rounds were rebuilt as loans after the load")
    assert(worked, "practice started after the resume")
    assert(ordered, "practice began while a loan from before the load was still open")
    C.stop(after)
    until_(after, function() return not Receipt.owed(after) end, 100)
end)

test("an insert chain stops at its next link when Auto All takes the survivor mid-batch: nothing more is queued beside it", function()
    local p = survivor(0)
    makeGun(p, {type = PISTOL, key = M9, magType = CLIP, max = 15, count = 0, clip = true, chambered = false})
    start(p)
    local took
    for _ = 1, 200 do
        step(p, 1000)
        local a = head(p)
        if a and a.Type == "ISEjectMagazine" and not took then
            AutoAll = {isRunning = function() return true end, tasks = {[0] = {active = true, kind = "exercise"}}}
            took = true
        end
        if a then act(a) end
        if took and count(p, "ISInsertMagazine") > 0 then break end
    end
    local inserts = count(p, "ISInsertMagazine")
    AutoAll = nil
    assert(took, "the chain started")
    assert(inserts == 0, "no seat was queued after Auto All took over: " .. inserts)
    C.stop(p)
    until_(p, function() return not Receipt.owed(p) end, 120)
end)

test("a Stop with nothing borrowed still says how it ended: the restore notice is shown", function()
    local p = survivor(0)
    local gun = makeGun(p, {type = PISTOL, key = M9, magType = CLIP, max = 15, count = 15, clip = true, chambered = true})
    start(p)
    assert(until_(p, function() return not gun.clip and p.rxp > 0 end, 120))
    stop(p)
    assert(until_(p, function() return not Receipt.owed(p) end, 120), "restored")
    run(p, 5)
    local seen
    for _, card in ipairs(p.cards) do if card.title:find("put back", 1, true) then seen = card end end
    assert(seen, "a notice said it was put back, though nothing was ever borrowed")
end)

test("a plan that reaches its goal does not say everything is back while a loan is still unresolved", function()
    local p = survivor(0)
    local pack = bag(p, "pack")
    makeMag(p, {type = CLIP, max = 15, count = 0, key = M9, holder = pack})
    addRounds(pack, M9, 20)
    start(p)
    assert(until_(p, function() return p.rxp >= 7 end, 160))
    local st = C.stateFor(p)
    st.waitingLoans = st.waitingLoans or {}
    st.waitingLoans[#st.waitingLoans + 1] = {record = {activity = "reloading", fungible = true, fullType = M9, count = 4, keep = 0,
        origin = {x = 90, y = 90, z = 0, suffix = ":storage:0:x"}}}
    p.reload = 10
    local at
    for _ = 1, 200 do
        step(p, 1000)
        local a = head(p)
        if a then act(a) end
        for _, card in ipairs(p.cards) do if card.title:find("session complete", 1, true) then at = card end end
        if at then break end
    end
    assert(at, "the plan ended with a card")
    assert(at.detail:find("could not be found yet", 1, true), "the card names the unresolved loan: " .. tostring(at.detail))
    assert(not at.detail:find("Everything is back", 1, true))
    C.stop(p)
end)

test("the wait for rounds set down out of reach is on the status the Now tab reads, and the receipt is kept", function()
    local p = survivor(0)
    local revolver = makeGun(p, {type = "Base.Revolver", key = "Base.Bullets38", max = 6, count = 3, chamber = false})
    addRounds(p.inventory, "Base.Bullets38", 12)
    local floor = floorOf(p)
    start(p)
    assert(until_(p, function() return p.rxp >= 3 end, 200))
    stop(p)
    -- Walk away as soon as rounds lie on the floor.
    local waited
    for _ = 1, 400 do
        step(p, 1000)
        local a = head(p)
        if a then act(a) end
        if #floor.items > 0 and not waited then
            local far = T.square(50, 50)
            local farFloor = T.container(50, 50)
            farFloor.floor, farFloor.square, far.floorContainer = true, far, farFloor
            p.getSquare = function() return far end
            waited = true
        end
        if waited and C.status(p).restoreWaiting then break end
    end
    assert(waited, "rounds were set down")
    local text = C.status(p).restoreWaiting
    assert(text and text:find("ten minutes", 1, true), "the status says it waits, and for how long: " .. tostring(text))
    assert(Receipt.owed(p), "the receipt is kept")
end)

test("a magazine that cannot have its count put right is still seated: a failed park does not leave the gun without its magazine", function()
    local p = survivor(0)
    local gun = makeGun(p, {type = PISTOL, key = M9, magType = CLIP, max = 15, count = 7, clip = true, chambered = true})
    addRounds(p.inventory, M9, 20)
    floorOf(p)
    start(p)
    assert(until_(p, function() return not gun.clip and p.rxp > 0 end, 120))
    -- Setting rounds down never works: the floor refuses everything.
    local drop = ISDropWorldItemAction.new
    ISDropWorldItemAction.new = function(self, pl, item, square)
        local action = drop(self, pl, item, square)
        function action:isValid() return false end
        return action
    end
    stop(p)
    local ok = until_(p, function() return not Receipt.owed(p) end, 600)
    ISDropWorldItemAction.new = drop
    assert(ok, "the restore ended: " .. tostring(C.status(p).message))
    assert(gun.clip, "the original magazine is back in the gun though its exact count could not be arranged")
    assert(count(p, "ISEjectMagazine") <= 4, "the magazine was not ejected and seated in turn: " .. count(p, "ISEjectMagazine") .. " ejects")
end)

test("rounds borrowed one at a time and cut by a Stop after the first: the one carried goes back, the rest never left", function()
    local p = survivor(0)
    local pack = bag(p, "pack")
    makeGun(p, {type = "Base.Revolver", key = "Base.Bullets38", max = 6, count = 0, chamber = false})
    addRounds(pack, "Base.Bullets38", 6)
    start(p)
    local moved
    for _ = 1, 60 do
        step(p, 1000)
        local a = head(p)
        if a and a.Type == "ISInventoryTransferAction" then act(a); moved = true; break end
        if a then act(a) end
    end
    assert(moved and loose(p.inventory, "Base.Bullets38") == 1 and loose(pack, "Base.Bullets38") == 5, "one round is carried")
    step(p, 1000)
    stop(p)
    assert(until_(p, function() return not Receipt.owed(p) and #C.loans(p) == 0 end, 200), "returned: " .. tostring(C.status(p).message))
    assert(loose(pack, "Base.Bullets38") == 6 and loose(p.inventory, "Base.Bullets38") == 0,
        "6 in the bag, none loose: " .. loose(pack, "Base.Bullets38") .. "/" .. loose(p.inventory, "Base.Bullets38"))
end)

test("a return with only the survivor's own spare magazine loose queues nothing and does not fail", function()
    local Supplies = require "SecondNature/Autopilot/Supplies"
    local p = survivor(0)
    local own = makeMag(p, {type = CLIP, max = 15, count = 0, key = M9})
    local shelf = T.container(1, 0)
    local borrowed = makeMag(p, {type = CLIP, max = 15, count = 0, key = M9, holder = shelf})
    local loan = Supplies.loanStock(p, {borrowed}, shelf, 0)
    loan.count, loan.fetching = 1, nil
    T.remove(shelf, borrowed)                                 -- consumed by an insert; no new one is loose
    p.nearby = {shelf}
    local ok, action = pcall(Supplies.returnAction, p, loan)
    assert(ok, "no error: " .. tostring(action))
    assert(action == nil and own:getContainer() == p.inventory, "nothing sent, the survivor's own kept")
end)

test("a loan of rounds lying on the floor keeps the survivor's own magazines through a save", function()
    local p = survivor(0)
    local square = T.square(0, 0)
    T.loadSquare(p, square)
    local loan = {fungible = true, fullType = CLIP, count = 1, ammo = 0, keep = 0, ownIds = {7, 8}, plan = true, activity = "reloading",
        items = {}, floor = {square = square, x = 0.4, y = 0.6, z = 0}}
    local record = Receipt.loanRecord(p, loan, "reloading")
    assert(record and record.ownIds and #record.ownIds == 2 and record.ownIds[1] == 7, "saved with the floor loan")
    local Supplies = require "SecondNature/Autopilot/Supplies"
    local back = Receipt.liveLoan(p, copy(record), Supplies)
    assert(back and back.ownIds and back.ownIds[2] == 8 and back.count == 1, "and read back")
end)

test("a magazine that hung on the hotbar is hung again as the hotbar's own menu does it, and checked afterwards", function()
    local p = survivor(0)
    local gun = makeGun(p, {type = PISTOL, key = M9, magType = CLIP, max = 15, count = 15, clip = true, chambered = true})
    gun.slot = 2
    function gun:getAttachedSlot() return self.slot or -1 end
    function gun:getAttachedToModel() return "Holster" end
    function gun:getAttachedSlotType() return "HolsterRight" end
    function gun:getAttachmentType() return "Pistol" end
    local equip = ISInventoryPaneContextMenu.equipWeapon
    ISInventoryPaneContextMenu.equipWeapon = function(item, ...) if item == gun then gun.slot = nil end return equip(item, ...) end
    local def = {name = "Holster", attachments = {Pistol = "Holster Right"}}
    local calls = {}
    getPlayerHotbar = function()
        return {availableSlot = {[2] = {def = def}}, attachItem = function(self, item, model, index, slotDef, anim)
            calls[#calls + 1] = {item = item, model = model, index = index, def = slotDef, anim = anim}
            -- The first attempt does not take; the second does.
            if #calls >= 2 then item.slot = index end
        end}
    end
    start(p)
    assert(until_(p, function() return p.rxp > 0 and gun.slot == nil end, 160), "practised, the gun off its hook")
    stop(p)
    local ok = until_(p, function() return not Receipt.owed(p) end, 200)
    getPlayerHotbar, ISInventoryPaneContextMenu.equipWeapon = nil, equip
    assert(ok, "restored: " .. tostring(C.status(p).message))
    assert(#calls == 2, "asked again when the first did not hang it: " .. #calls)
    local c = calls[1]
    assert(c.item == gun and c.model == "Holster Right" and c.index == 2 and c.def == def and c.anim == true,
        "as ISHotbar's menu calls it: slot model, index, the slot's definition, animated")
    assert(gun.slot == 2, "and it hangs")
end)

test("a magazine borrowed from a shelf and consumed by the insert goes back as the new one, never the survivor's own, even with the lower id", function()
    local Supplies = require "SecondNature/Autopilot/Supplies"
    local p = survivor(0)
    local own = makeMag(p, {type = CLIP, max = 15, count = 0, key = M9})
    local shelf = T.container(1, 0)
    local borrowed = makeMag(p, {type = CLIP, max = 15, count = 0, key = M9, holder = shelf})
    local loan = Supplies.loanStock(p, {borrowed}, shelf, 0)
    loan.count, loan.fetching = 1, nil                          -- it arrived: one owed
    T.remove(shelf, borrowed)                                 -- inserted: the game removes the item ...
    local fresh = makeMag(p, {type = CLIP, max = 15, count = 0, key = M9})   -- ... and the eject makes a new one
    p.nearby = {shelf}
    local sent
    local make = ISInventoryTransferUtil.newInventoryTransferAction
    ISInventoryTransferUtil.newInventoryTransferAction = function(pl, item, from, to) sent = item; return make(pl, item, from, to) end
    Supplies.returnAction(p, loan)
    ISInventoryTransferUtil.newInventoryTransferAction = make
    assert(own.id < fresh.id and sent == fresh, "the new magazine is returned, not the survivor's own")
end)

test("Train Reloading with this: the clicked magazine on a shelf is fetched and trained, not the one already carried", function()
    local p = survivor(0)
    local carried = makeMag(p, {type = CLIP, max = 3, count = 0, key = M9})
    local shelf = T.container(1, 0)
    p.available, p.nearby = {shelf}, {shelf}
    local chosen = makeMag(p, {type = CLIP, max = 15, count = 0, key = M9, holder = shelf})
    addRounds(p.inventory, M9, 20)
    local offer = Firearms.menu(p, chosen)
    assert(offer and offer.pin.magazineId == chosen.id and offer.pin.magazineType == CLIP)
    assert(C.start(p, "reloading", true, nil, {pin = offer.pin}))
    assert(until_(p, function() return p.rxp >= 4 end, 200), "trained: " .. tostring(C.status(p).message))
    assert(chosen.loads and chosen.loads > 0, "the clicked magazine was loaded")
    assert(not carried.loads, "the carried one was not")
    stop(p)
    until_(p, function() return not Receipt.owed(p) and #C.loans(p) == 0 end, 200)
    assert(chosen:getContainer() == shelf or countOf(shelf, CLIP) == 1, "and it went back to the shelf")
    local ids, policy, pin = Runner.parse(Runner.spec(Runner.new({"reloading"}, "alternate", {pin = offer.pin})))
    assert(pin.magazineId == chosen.id and pin.magazineType == CLIP, "the id and the type are kept across a save")
end)

test("Train Reloading with this on a second magazine of a calibre already in the plan: it goes back to its shelf with its seven rounds", function()
    local p = survivor(0)
    local carried = makeMag(p, {type = CLIP, max = 15, count = 0, key = M9})
    local shelf = T.container(1, 0)
    p.available, p.nearby = {shelf}, {shelf}
    local chosen = makeMag(p, {type = CLIP, max = 15, count = 7, key = M9, holder = shelf})
    addRounds(p.inventory, M9, 20)
    floorOf(p)
    assert(C.start(p, "reloading", true))
    assert(until_(p, function() return p.rxp > 0 end, 100), "training the carried one")
    local offer = Firearms.menu(p, chosen)
    assert(C.launch(p, "reloading", true, nil, {pin = offer.pin}), "the menu joins the running plan")
    assert(until_(p, function() return chosen.loads and chosen.loads > 0 end, 300), "the second magazine was used")
    stop(p)
    assert(until_(p, function() return not Receipt.owed(p) and #C.loans(p) == 0 end, 400), "restored: " .. tostring(C.status(p).message))
    assert(countOf(shelf, CLIP) == 1, "back on the shelf")
    local back
    for _, item in ipairs(shelf.items) do if item.fullType == CLIP then back = item end end
    assert(back.count == 7, "with its seven rounds: " .. back.count)
    assert(loose(p.inventory, M9) == 20 and carried.count == 0, "the survivor has the rest as it was: " .. loose(p.inventory, M9))
end)

test("on a multiplayer client rounds set down are picked up by transfers from the floor container, as the stock menu does, all of them", function()
    local p = survivor(0)
    local revolver = makeGun(p, {type = "Base.Revolver", key = "Base.Bullets38", max = 6, count = 3, chamber = false})
    addRounds(p.inventory, "Base.Bullets38", 20)
    local floor = floorOf(p)
    local ctx = {player = p, now = 0, cache = {}, level = 0}
    Receipt.save(p, "reloading", Firearms.capture(ctx, {gun = revolver, key = "Base.Bullets38"}, nil))
    while revolver.count > 0 do revolver.count = revolver.count - 1; addRounds(p.inventory, "Base.Bullets38", 1) end
    local saved = copy(primitive(p:getModData().SecondNatureReceipt, "receipt"))
    local after = survivor(0)
    after.inventory = p.inventory
    T.player = after
    T.loadSquare(after, floor.square)
    after.data.SecondNatureReceipt = saved
    Options.resumeRecovery = function() return false end
    T.client = true
    local ok, why = pcall(function()
        for _ = 1, 500 do
            T.now = T.now + 250
            Events.OnPlayerUpdate.callback(after)
            local a = head(after)
            if a then act(a) end
            if not Receipt.owed(after) and #C.loans(after) == 0 and not C.status(after).active then break end
        end
    end)
    T.client = false
    Options.resumeRecovery = function() return true end
    assert(ok, tostring(why))
    assert(not Receipt.owed(after) and revolver.count == 3, "restored to 3: " .. revolver.count)
    assert(loose(p.inventory, "Base.Bullets38") == 20 and #floor.items == 0, "all 20 are back: " .. loose(p.inventory, "Base.Bullets38") .. "/" .. #floor.items)
end)

test("a drop interrupted after the first round and a step to the next tile: each drop has its own pile, and every pile is picked up", function()
    local p = survivor(0)
    local revolver = makeGun(p, {type = "Base.Revolver", key = "Base.Bullets38", max = 6, count = 3, chamber = false})
    addRounds(p.inventory, "Base.Bullets38", 20)
    local floor = floorOf(p)
    local beside = T.square(1, 0)
    local floor2 = T.container(1, 0)
    floor2.floor, floor2.square, beside.floorContainer = true, beside, floor2
    function beside:getWorldObjects()
        local objects = {}
        for _, item in ipairs(floor2.items) do objects[#objects + 1] = item.world end
        return T.list(objects)
    end
    local ctx = {player = p, now = 0, cache = {}, level = 0}
    Receipt.save(p, "reloading", Firearms.capture(ctx, {gun = revolver, key = "Base.Bullets38"}, nil))
    while revolver.count > 0 do revolver.count = revolver.count - 1; addRounds(p.inventory, "Base.Bullets38", 1) end
    local saved = copy(primitive(p:getModData().SecondNatureReceipt, "receipt"))
    local home = p:getSquare()
    local after = survivor(0)
    after.inventory = p.inventory
    after.getSquare = function() return home end
    T.player = after
    T.loadSquare(after, floor.square)
    T.loadSquare(after, beside)
    after.data.SecondNatureReceipt = saved
    Options.resumeRecovery = function() return false end
    local moved = false
    for _ = 1, 600 do
        T.now = T.now + 250
        Events.OnPlayerUpdate.callback(after)
        local a = head(after)
        if a then act(a) end
        if not moved and #floor.items == 1 then
            -- Cancelled after the first round landed, and the survivor steps to the next tile.
            local queue = Q.getTimedActionQueue(after).queue
            if queue[1] then queue[1]:stop() end
            ISTimedActionQueue.clear(after)
            after.getSquare = function() return beside end
            moved = true
        end
        if not Receipt.owed(after) and #C.loans(after) == 0 and not C.status(after).active then break end
    end
    Options.resumeRecovery = function() return true end
    assert(moved, "the drop was interrupted after one round")
    assert(not Receipt.owed(after) and revolver.count == 3, "restored to 3: " .. revolver.count)
    assert(loose(p.inventory, "Base.Bullets38") == 20 and #floor.items == 0 and #floor2.items == 0,
        "20 loose, none left on either tile: " .. loose(p.inventory, "Base.Bullets38") .. "/" .. #floor.items .. "/" .. #floor2.items)
end)

test("the completion card names a loan still owed after the time given, and never says everything is back", function()
    local p = survivor(0)
    local pack = bag(p, "pack")
    makeMag(p, {type = CLIP, max = 15, count = 0, key = M9, holder = pack})
    addRounds(pack, M9, 20)
    start(p)
    assert(until_(p, function() return p.rxp >= 7 end, 160))
    -- The rounds cannot be put back: every loan is held.
    p.reload = 10
    local at
    for _ = 1, 400 do
        T.now = T.now + 1000
        for _, loan in ipairs(C.stateFor(p).loans) do loan.defer = true end
        C.update(p)
        local a = head(p)
        if a then act(a) end
        for _, card in ipairs(p.cards) do if card.title:find("session complete", 1, true) then at = card end end
        if at then break end
    end
    assert(at, "the plan ended with a card after the time given")
    assert(not at.detail:find("Everything is back", 1, true), "never says so: " .. tostring(at.detail))
    assert(at.detail:find("Still to be returned", 1, true), "and names what is owed: " .. tostring(at.detail))
    C.stop(p)
end)

test("a save after each return transfer, 0 to 6 of them, ends with each bag's own count", function()
    for returned = 0, 6 do
        local p = survivor(0)
        local bagA = bag(p, "a")
        local bagB = bag(p, "b")
        makeGun(p, {type = "Base.Revolver", key = "Base.Bullets38", max = 6, count = 0, chamber = false})
        addRounds(bagA, "Base.Bullets38", 2)
        addRounds(bagB, "Base.Bullets38", 4)
        start(p)
        assert(until_(p, function() return p.rxp >= 6 end, 200), "trained")
        stop(p)
        local transfers = 0
        for _ = 1, 300 do
            step(p, 1000)
            local a = head(p)
            if a and a.Type == "ISInventoryTransferAction" then
                if transfers >= returned then break end
                act(a); transfers = transfers + 1
            elseif a then act(a) end
            if not Receipt.owed(p) and #C.loans(p) == 0 then break end
        end
        local raw = p:getModData().SecondNatureReceipt
        local saved = raw and copy(primitive(raw, "receipt"))
        local after = survivor(0)
        after.inventory = p.inventory
        T.player = after
        after.data.SecondNatureReceipt = saved
        Options.resumeRecovery = function() return false end
        ISTimedActionQueue.clear(p)
        for _ = 1, 300 do
            T.now = T.now + 1000
            Events.OnPlayerUpdate.callback(after)
            local a = head(after)
            if a then act(a) end
            if not Receipt.owed(after) and #C.loans(after) == 0 then break end
        end
        Options.resumeRecovery = function() return true end
        assert(loose(bagA, "Base.Bullets38") == 2 and loose(bagB, "Base.Bullets38") == 4 and loose(after.inventory, "Base.Bullets38") == 0,
            "saved after " .. returned .. " returns: bag A " .. loose(bagA, "Base.Bullets38") .. ", bag B " .. loose(bagB, "Base.Bullets38")
            .. ", loose " .. loose(after.inventory, "Base.Bullets38"))
    end
end)

test("a care loan goes back while Auto All holds the survivor and a firearm restore is owed", function()
    local p = survivor(0)
    local gun = makeGun(p, {type = PISTOL, key = M9, magType = CLIP, max = 15, count = 15, clip = true, chambered = true})
    start(p)
    assert(until_(p, function() return not gun.clip and p.rxp > 0 end, 120))
    local shelf = T.container(1, 0)
    local item = T.item("InventoryItem", {fullType = "Base.Bandage"})
    T.add(p.inventory, item)
    local st = C.stateFor(p)
    st.loans[#st.loans + 1] = {origin = shelf, items = {item}, original = item, before = {}, expected = {}}
    p.available, p.nearby = {shelf}, {shelf}
    AutoAll = {isRunning = function() return true end, tasks = {[0] = {active = true, kind = "reload"}}}
    stop(p)
    run(p, 40)
    AutoAll = nil
    assert(Receipt.owed(p) and not gun.clip, "the firearm restore is held while Auto All has the survivor")
    assert(item:getContainer() == shelf, "but the care loan went back to its shelf meanwhile")
    until_(p, function() return not Receipt.owed(p) end, 120)
end)

test("a floor that takes only some of the rounds: every reachable round set down is picked up and the gun is not left empty", function()
    local p = survivor(0)
    local revolver = makeGun(p, {type = "Base.Revolver", key = "Base.Bullets38", max = 6, count = 3, chamber = false})
    addRounds(p.inventory, "Base.Bullets38", 20)
    local floor = floorOf(p)
    local ctx = {player = p, now = 0, cache = {}, level = 0}
    Receipt.save(p, "reloading", Firearms.capture(ctx, {gun = revolver, key = "Base.Bullets38"}, nil))
    while revolver.count > 0 do revolver.count = revolver.count - 1; addRounds(p.inventory, "Base.Bullets38", 1) end
    local saved = copy(primitive(p:getModData().SecondNatureReceipt, "receipt"))
    local after = survivor(0)
    after.inventory = p.inventory
    T.player = after
    T.loadSquare(after, floor.square)
    after.data.SecondNatureReceipt = saved
    Options.resumeRecovery = function() return false end
    -- The tile takes one round and then refuses (the game's 50-weight limit on each drop).
    local drop = ISDropWorldItemAction.new
    ISDropWorldItemAction.new = function(self, pl, item, square, ...)
        local action = drop(self, pl, item, square, ...)
        function action:isValid() return #floor.items < 1 end
        return action
    end
    for _ = 1, 600 do
        T.now = T.now + 250
        Events.OnPlayerUpdate.callback(after)
        local a = head(after)
        if a then act(a) end
        if not Receipt.owed(after) and #C.loans(after) == 0 and not C.status(after).active then break end
    end
    ISDropWorldItemAction.new = drop
    Options.resumeRecovery = function() return true end
    assert(not Receipt.owed(after), "the restore ended")
    assert(revolver.count >= 3, "the gun is not left emptier than it started: " .. revolver.count)
    assert(#floor.items == 0, "nothing set down is left on the floor: " .. #floor.items)
    assert(revolver.count + loose(p.inventory, "Base.Bullets38") == 23, "no round lost")
end)

test("a magazine the player picked up and pinned with Train Reloading with this mid-plan goes back with its own count", function()
    local p = survivor(0)
    local carried = makeMag(p, {type = CLIP, max = 15, count = 0, key = M9})
    addRounds(p.inventory, M9, 20)
    floorOf(p)
    assert(C.start(p, "reloading", true))
    assert(until_(p, function() return p.rxp > 0 end, 100), "training the first")
    local second = makeMag(p, {type = CLIP, max = 15, count = 7, key = M9})
    assert(C.launch(p, "reloading", true, nil, {pin = {magazineId = second.id, magazineType = CLIP}}))
    assert(until_(p, function() return second.loads and second.loads > 0 end, 300), "the pinned one was used")
    stop(p)
    assert(until_(p, function() return not Receipt.owed(p) and #C.loans(p) == 0 end, 400), "restored: " .. tostring(C.status(p).message))
    assert(second.count == 7, "with its own seven: " .. second.count)
    assert(loose(p.inventory, M9) == 20 and carried.count == 0, "and the rest as it was: " .. loose(p.inventory, M9))
end)

test("a return that gives up after its tries is named on the completion card", function()
    local p = survivor(0)
    local pack = bag(p, "pack")
    makeMag(p, {type = CLIP, max = 15, count = 0, key = M9, holder = pack})
    addRounds(pack, M9, 20)
    start(p)
    assert(until_(p, function() return p.rxp >= 7 end, 160))
    local make = ISInventoryTransferUtil.newInventoryTransferAction
    ISInventoryTransferUtil.newInventoryTransferAction = function(pl, item, from, to)
        local action = make(pl, item, from, to)
        if to == pack then function action:isValid() return false end end
        return action
    end
    p.reload = 10
    local at
    for _ = 1, 600 do
        step(p, 1000)
        local a = head(p)
        if a then act(a) end
        for _, card in ipairs(p.cards) do if card.title:find("session complete", 1, true) then at = card end end
        if at then break end
    end
    ISInventoryTransferUtil.newInventoryTransferAction = make
    assert(at, "the plan ended with a card")
    assert(at.detail:find("Still with you", 1, true), "the card names what the bag did not take back: " .. tostring(at.detail))
    C.stop(p)
end)

test("the card waits for the loans after a long wait for rounds set down: the two minutes start when the restore is over", function()
    local p = survivor(0)
    local shelf = T.container(1, 0)
    p.available, p.nearby = {shelf}, {shelf}
    local borrowed = makeMag(p, {type = CLIP, max = 15, count = 7, key = M9, holder = shelf})
    addRounds(p.inventory, M9, 20)
    local floor = floorOf(p)
    local home = p:getSquare()
    assert(C.start(p, "reloading", true))
    assert(until_(p, function() return p.rxp >= 3 end, 200), "trained")
    p.reload = 10
    local far = T.square(50, 50)
    local farFloor = T.container(50, 50)
    farFloor.floor, farFloor.square, far.floorContainer = true, far, farFloor
    local away, back, at = false, false, nil
    for _ = 1, 900 do
        step(p, 1000)
        local a = head(p)
        if a then act(a) end
        if not away and #floor.items >= 20 then
            p.getSquare = function() return far end
            away = true
            -- away for two and a half minutes
            for _ = 1, 150 do step(p, 1000); local b = head(p); if b then act(b) end end
            p.getSquare = function() return home end
            back = true
        end
        for _, card in ipairs(p.cards) do if card.title:find("session complete", 1, true) then at = card end end
        if at then break end
    end
    assert(away and back, "it was away and came back")
    assert(at, "the plan ended with a card")
    assert(at.detail:find("Returned", 1, true) and not at.detail:find("Still to be returned", 1, true),
        "the magazine came back before the card, not named as still owed: " .. tostring(at.detail))
    assert(#C.loans(p) == 0 and countOf(shelf, CLIP) == 1 and borrowed.count == 7, "it is back on the shelf with its seven: " .. borrowed.count)
    C.stop(p)
end)

test("only as many rounds are fetched as the magazines can take", function()
    local p = survivor(0)
    makeMag(p, {type = CLIP, max = 15, count = 0, key = M9})
    local shelf = T.container(1, 0)
    p.available, p.nearby = {shelf}, {shelf}
    addRounds(shelf, M9, 100)
    assert(C.start(p, "reloading", true))
    assert(until_(p, function() return p.rxp >= 4 end, 200))
    assert(loose(shelf, M9) == 85, "15 taken from a shelf of 100: " .. loose(shelf, M9))
    stop(p)
    until_(p, function() return not Receipt.owed(p) and #C.loans(p) == 0 end, 200)
    assert(loose(shelf, M9) == 100)
end)

test("rounds taken from two floor squares go back each to its own square", function()
    local p = survivor(0)
    local gun = makeGun(p, {type = "Base.Revolver", key = "Base.Bullets38", max = 6, count = 0, chamber = false})
    local floor = floorOf(p)
    local here = floor.square
    local beside = T.square(1, 0)
    beside.floorContainer = floor
    T.loadSquare(p, beside)
    addRounds(floor, "Base.Bullets38", 2)
    for _ = 1, 4 do
        local round = T.add(floor, T.item("InventoryItem", {fullType = "Base.Bullets38"}))
        round.world = T.world(beside)
        round.world.getItem = function() return round end
    end
    p.available, p.nearby = {floor}, {floor}
    assert(C.start(p, "reloading", true))
    assert(until_(p, function() return p.rxp >= 4 end, 200), "trained: " .. tostring(C.status(p).message))
    stop(p)
    assert(until_(p, function() return not Receipt.owed(p) and #C.loans(p) == 0 end, 300), "returned: " .. tostring(C.status(p).message))
    local onHere, onBeside = 0, 0
    for _, item in ipairs(floor.items) do
        if item.world:getSquare() == beside then onBeside = onBeside + 1 elseif item.world:getSquare() == here then onHere = onHere + 1 end
    end
    assert(onHere == 2 and onBeside == 4, "2 and 4, each where it lay: " .. onHere .. "/" .. onBeside)
end)

test("the completion card is made after the borrowed things are back, and says what came back", function()
    local p = survivor(0)
    local pack = bag(p, "pack")
    makeMag(p, {type = CLIP, max = 15, count = 0, key = M9, holder = pack})
    addRounds(pack, M9, 20)
    start(p)
    assert(until_(p, function() return p.rxp >= 7 end, 160))
    p.reload = 10
    local at
    for _ = 1, 200 do
        step(p, 1000)
        local a = head(p)
        if a then act(a) end
        for _, card in ipairs(p.cards) do if card.title:find("session complete", 1, true) then at = card end end
        if at then break end
    end
    assert(at, "the plan ended with a card")
    assert(loose(pack, M9) == 20 and #C.loans(p) == 0, "everything was back before the card: " .. loose(pack, M9))
    assert(at.detail:find("Returned: ", 1, true) and at.detail:find("15", 1, true), "the card says what came back: " .. tostring(at.detail))
    C.stop(p)
end)

-- The user's multiplayer log (Reloading 9, an M9 and its magazine): fill batches earned 2.8 XP an award, and at the first
-- choice after fill had been measured for 60 s the plan switched to insert and stayed there.
test("a measured fill is not outranked by an unmeasured insert: no points in the skill (x0.25) and a multiplier of 11.2 make every award 2.8", function()
    local p = survivor(9)
    p.mult, p.boost = 11.2, 0
    local gun = makeGun(p, {type = PISTOL, key = M9, magType = CLIP, max = 15, count = 0, clip = false, chambered = false})
    makeMag(p, {type = CLIP, max = 15, count = 0, key = M9})
    addRounds(p.inventory, M9, 15)
    -- At level 5 and up a round awards 1 raw XP at 1 in 5, so a round is worth 0.2 x 2.8 = 0.56 XP on average.
    W.xpPerRound = 0.56
    start(p)
    local seen, held, since = {}, nil, 0
    for _ = 1, 600 do
        step(p, 1000)
        local a = head(p)
        if a ~= held then held, since = a, T.now end
        -- As in the log, the load and the unload each take 4.6 s, so a batch is 9.2 s of work.
        if a and T.now - since >= 4600 then act(a) end
        local rate = plan(p).rates["reloading:fill:9"]
        if plan(p).current then seen[plan(p).current.method] = true end
        -- Fill is measured after 60 s of work; four more batches after that must still be fill.
        if rate and rate.ms >= 60000 + 4 * 9200 then break end
    end
    W.xpPerRound = 0.5
    local rate = plan(p).rates["reloading:fill:9"]
    assert(rate and rate.ms >= 96800, "fill ran past its first measurement")
    -- Game's odds: a batch of 15 rounds is 8.4 XP in 9.2 s, 0.91 XP a second, and insert is 1/3 x 2.8 / 1588.2 ms = 0.59 XP a second.
    assert(seen.fill and not seen.insert and not plan(p).rates["reloading:insert:9"], "it never switched to insert")
    assert(math.abs(rate.xp / rate.units - 0.56) < 0.001, "each round paid 0.56 XP: " .. rate.xp / rate.units)
    stop(p)
    until_(p, function() return not Receipt.owed(p) end, 60)
    assert(not gun.clip and countOf(p.inventory, CLIP) == 1 and loose(p.inventory, M9) == 15, "everything back")
end)

test("on a multiplayer client one insert batch is five inserts, so the 1.35 s opening between batches is not 46% of the work", function()
    T.client = true
    local p = survivor(9)
    local gun = makeGun(p, {type = PISTOL, key = M9, magType = CLIP, max = 15, count = 0, clip = false, chambered = false})
    makeMag(p, {type = CLIP, max = 15, count = 0, key = M9})
    start(p)
    local units
    for _ = 1, 100 do
        step(p, 1000)
        local a = head(p)
        if a then act(a) end
        local rate = plan(p).rates["reloading:insert:9"]
        if rate and rate.units > 0 then units = rate.units; break end
    end
    T.client = nil
    assert(units == 5, "the first insert batch seated the magazine five times: " .. tostring(units))
    stop(p)
    until_(p, function() return not Receipt.owed(p) end, 60)
    assert(not gun.clip and countOf(p.inventory, CLIP) == 1, "the gun and its magazine as they were")
end)
