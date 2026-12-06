-- Plans of several entries end to end: the real Controller, Recovery, Runner, Firearms, Receipt and Idle over the
-- contract doubles (Lifestyle's Meditation and Yoga, the stock reload actions as in tests/autopilot/reloading.lua). Every
-- expectation is worked out from the roadmap's R5 section, the plan's scheduling rules (section 4.2), the five-minute
-- turn (section 3.3, minTurnMs) or the game's own rules, never read back from the code under test.
SecondNatureContractHarnessOnly = true
if loadTest then loadTest("autopilot/contracts.lua") else assert(loadfile("tests/autopilot/contracts.lua"))() end
SecondNatureContractHarnessOnly = nil
local T, C, Q = SecondNatureTest, SecondNatureTest.controller, ISTimedActionQueue
local Options = require "SecondNature/Autopilot/Options"
local Presence = SecondNatureTest.presence
local Recovery = require "SecondNature/Autopilot/Recovery"
local Receipt = require "SecondNature/Autopilot/Receipt"
local Runner = require "SecondNature/Autopilot/Runner"
local Registry = require "SecondNature/Autopilot/Registry"
local Idle = require "SecondNature/Autopilot/Idle"
local IdleTraining = require "SecondNature/Autopilot/IdleTraining"

Options.practiceCare = function() return false end
Options.strictRecoveryTier = function() return false end
function getGameSpeed() return 1 end
Presence.policy.idle, Recovery.dangerQuietMs = 0, 0
CharacterStat.STRESS, CharacterStat.UNHAPPINESS = "STRESS", "UNHAPPINESS"
Perks.Reloading = {name = "Reloading", getName = function() return "Reloading" end,
    getXpForLevel = function() return 100 end, getTotalXpForLevel = function(_, level) return level * 100 end}
local passes = 0
local function test(name, fn) fn(); passes = passes + 1; print("PASS " .. name) end

local Store = require "SecondNature/Core/Data/Store"
-- The client file the idle list lives in: a table of lines, read back as the game's reader does (nil at the end).
local files = {}
function getFileReader(name)
    if not files[name] then return nil end
    local lines = {}
    for line in files[name]:gmatch("[^\n]+") do lines[#lines + 1] = line end
    local at = 0
    return {readLine = function() at = at + 1; return lines[at] end, close = function() end}
end
function getFileWriter(name)
    files[name] = ""
    return {write = function(_, text) files[name] = files[name] .. text end, close = function() end}
end

-- The world: a revolver and the stock actions that load and unload it (ISReloadWeaponAction and
-- ISUnloadBulletsFromFirearm, as in tests/autopilot/reloading.lua, which runs the installed ones in tests/autopilot/stock_reload.lua) -------------
local W = {xpPerRound = 1}
local function head(p) return Q.getTimedActionQueue(p).queue[1] end
local function act(a)
    if a.isValid and a:isValid() == false then a:stop() return end
    a:perform()
end
local function step(p, ms) T.now = T.now + (ms or 1000); C.update(p) end
-- Every queued action finishes as soon as it starts (a link that only runs a function is left to the game's own order).
local function run(p, ticks, ms)
    for _ = 1, ticks do
        step(p, ms)
        local a = head(p)
        if a and a.Type ~= "ISQueueActionsAction" then act(a) end
    end
end
local function until_(p, done, limit, ms)
    for _ = 1, limit or 200 do
        step(p, ms)
        local a = head(p)
        if done() then return true end
        if a and a.Type ~= "ISQueueActionsAction" then act(a) end
    end
    return false
end
local function loose(container, key)
    local n = 0
    for _, item in ipairs(container.items) do if item.fullType == key and item.kind == "InventoryItem" then n = n + 1 end end
    return n
end
local function removeRound(p, key)
    for _, item in ipairs(p.inventory.items) do
        if item.fullType == key and item.kind == "InventoryItem" then T.remove(p.inventory, item); return item end
    end
end
local function addRounds(container, key, n)
    for _ = 1, n do T.add(container, T.item("InventoryItem", {fullType = key})) end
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
local function makeRevolver(p, count)
    floorOf(p)
    local g = T.item("HandWeapon", {fullType = "Base.Revolver"})
    g.max, g.count, g.key = 6, count, "Base.Bullets38"
    function g:isInsertAllBulletsReload() return false end
    function g:isRanged() return true end
    function g:getAmmoType() return {getItemKey = function() return g.key end} end
    function g:getMagazineType() return nil end
    function g:getMaxAmmo() return self.max end
    function g:getCurrentAmmoCount() return self.count end
    function g:isContainsClip() return false end
    function g:isRoundChambered() return false end
    function g:haveChamber() return false end
    function g:isJammed() return false end
    function g:getAmmoPerShoot() return 1 end
    function g:getAttachedSlot() return -1 end
    function g:getDisplayName() return self.fullType end
    T.add(p.inventory, g)
    return g
end
ISReloadWeaponAction = {new = function(_, p, gun)
    local a = T.action(p, "ISReloadWeaponAction")
    function a:round()
        if gun.count < gun.max and removeRound(p, gun.key) then gun.count = gun.count + 1; p.rxp = p.rxp + W.xpPerRound; return true end
    end
    a.effect = function() while a:round() do end end
    function a:isValid() return p.primary == gun end
    return a
end}
ISUnloadBulletsFromFirearm = {new = function(_, p, gun)
    return T.action(p, "ISUnloadBulletsFromFirearm", function()
        while gun.count > 0 do gun.count = gun.count - 1; addRounds(p.inventory, gun.key, 1) end
    end)
end}
ISUnequipAction = {new = function(_, p, item) return T.action(p, "ISUnequipAction", function()
    if p.primary == item then p.primary = nil end
    if p.secondary == item then p.secondary = nil end
end) end}
ISInventoryPaneContextMenu.equipWeapon = function(item, primary, twoHands)
    local p = T.player
    if item:getContainer() ~= p.inventory then
        ISTimedActionQueue.add(ISInventoryTransferUtil.newInventoryTransferAction(p, item, item:getContainer(), p.inventory))
    end
    if (primary and p.primary ~= item) or (not primary and p.secondary ~= item) or (twoHands and p.secondary ~= item) then
        ISTimedActionQueue.add(T.action(p, "equip", function()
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

-- A survivor who has not touched the controls (Presence.policy.idle is 0, so Autopilot's idle time starts at once).
-- noXP: a Meditation or Yoga session changes no level, so a test sets the levels itself.
local function survivor(spec)
    spec = spec or {}
    Presence.policy.idle = 0
    local p = T.playerNew()
    -- Nobody has touched the controls for longer than the Away time (the doubles' 180 s).
    T.now = T.now + 200000
    Presence.touch(p, T.now - 200000)
    p.reload, p.rxp, p.primary, p.sitting = spec.reload or 0, 0, nil, true
    p.noXP = spec.noXP ~= false
    p.meditation = spec.meditation or 0
    p.yoga = {spec.yoga or 0, 0, 100}
    local perk = p.getPerkLevel
    function p:getPerkLevel(which) if which == Perks.Reloading then return self.reload end return perk(self, which) end
    function p:getXp() return {getXP = function(_, which) return which == Perks.Reloading and p.rxp or p.xp end,
        getMultiplier = function() return 0.25 end} end
    function p:getPrimaryHandItem() return self.primary end
    function p:getSecondaryHandItem() return self.secondary end
    function p:getAlreadyReadPages() return 0 end
    function p:getPainEffect() return 0 end
    function p:getPainDelta() return 0 end
    return p
end
local function plan(p) return C.stateFor(p).plan end
local function start(p, spec)
    local ok, why = C.start(p, "plan", false, spec)
    assert(ok, why)
end
-- Which native practice is the head of the queue, once it comes.
local function session(p, limit)
    for _ = 1, limit or 60 do
        step(p)
        local a = head(p)
        if a and (a.Type == "Meditation" or a.Type == "Yoga") then return a end
        if a and a.Type ~= "ISQueueActionsAction" then act(a) end
    end
end
local function native(p) local a = head(p); return a and (a.Type == "Meditation" or a.Type == "Yoga") and a.Type or nil end
local function cards(p) return p.cards end
local function reset()
    files = {}
    IdleTraining.reload()
end

-- The shape of a plan: its resume string, parsing and who may be in one ---------------------------------------------

test("a plan is remembered with its goal levels and policy, and parsed back to the same", function()
    reset()
    -- Section 3.2: "plan:reloading,meditation|alternate"; an entry's goal follows it as =level when it is not 10.
    local ids, policy, _, goals = Runner.parse("meditation=7,reloading|sequential")
    assert(#ids == 2 and ids[1] == "meditation" and ids[2] == "reloading" and policy == "sequential" and goals.meditation == 7 and goals.reloading == nil)
    ids, policy = Runner.parse("both,recovery,nonsense,yoga=0,yoga=11|unknown")
    assert(#ids == 1 and ids[1] == "yoga" and policy == "alternate", "only entries a plan can hold, a bad policy is alternate")
    local p = survivor()
    start(p, "reloading=7,meditation|lowest")
    assert(p:getModData().SecondNatureResume == "plan:reloading=7,meditation|lowest", tostring(p:getModData().SecondNatureResume))
    local status = C.status(p)
    assert(status.mode == "recovery" and status.plan.entries[1].goal == 7 and status.plan.entries[2].goal == 10)
    C.stop(p)
end)

test("Meditation and Yoga can be in a plan; Train Both, tier goals and Autopilot cannot, and Train Both stays its own mode", function()
    assert(Registry.isPlannable("reloading") and Registry.isPlannable("meditation") and Registry.isPlannable("yoga"))
    for _, id in ipairs({"both", "meditateTo", "yogaTo", "recovery", "cooking", "treat"}) do assert(not Registry.isPlannable(id), id) end
    local p = survivor()
    assert(C.start(p, "both", false))
    local status = C.status(p)
    assert(status.mode == "both" and status.plan == nil, "Train Both runs through its own cycle, not as a plan")
    C.stop(p)
end)

test("without Lifestyle a plan with Meditation is refused with Lifestyle's reason, and one of Reloading alone is not", function()
    local p = survivor()
    local upstream = ZenWellnessContextMenu
    ZenWellnessContextMenu = nil
    local ok, why = C.check(p, "plan", "reloading,meditation")
    ZenWellnessContextMenu = upstream
    assert(ok == false and why:find("Lifestyle", 1, true), tostring(why))
    ZenWellnessContextMenu = nil
    assert(C.check(p, "plan", "reloading") == true)
    ZenWellnessContextMenu = upstream
end)

-- A plan of Reloading and Meditation --------------------------------------------------------------------------------

test("Reloading and Meditation rotate: five minutes of one, everything put back, a session of the other, and back", function()
    reset()
    local p = survivor()
    local gun = makeRevolver(p, 3)
    addRounds(p.inventory, "Base.Bullets38", 3)
    local startedAt = T.now
    start(p, "reloading,meditation|alternate")
    local first = session(p, 3000)
    assert(first and first.Type == "Meditation", "Meditation had its turn: " .. tostring(C.status(p).message) .. " " .. tostring(C.status(p).phase) .. " " .. tostring(plan(p).turn and plan(p).turn.id) .. " " .. tostring(plan(p).entries[2].reason) .. " " .. tostring(plan(p).entries[2].status))
    local waited = T.now - startedAt
    -- A turn is five minutes (minTurnMs 300000), ended at the next unit of work.
    assert(waited >= 300000, "Reloading ran its five minutes first: " .. waited .. " ms")
    assert(p.rxp > 0, "and it trained")
    assert(not Receipt.owed(p) and gun.count == 3 and p.primary == nil and loose(p.inventory, "Base.Bullets38") == 3,
        "the revolver is as it was before the session starts: " .. gun.count .. " rounds, owed " .. tostring(Receipt.owed(p)))
    act(first)
    local xp = p.rxp
    -- After the session's turn, Reloading again.
    assert(until_(p, function() return p.rxp > xp end, 120), "Reloading resumed after the session")
    assert(plan(p).lastCompleted == "meditation", tostring(plan(p).lastCompleted))
    C.stop(p)
    assert(until_(p, function() return not Receipt.owed(p) end, 100))
    assert(gun.count == 3 and loose(p.inventory, "Base.Bullets38") == 3)
end)

test("a need breaks a Meditation session off, is seen to, and the same entry's turn carries on", function()
    reset()
    local p = survivor()
    start(p, "meditation,reloading|alternate")
    local first = session(p, 60)
    assert(first and first.Type == "Meditation", "Meditation runs first, as the first entry")
    -- Pressing hunger (the second moodle) with food in the bag: Autopilot breaks the session off and eats.
    T.add(p.inventory, T.item("Food", {hunger = -.9, baseHunger = -.9}))
    p.values.HUNGER, p.hungerMoodle = .6, 2
    local ate
    for _ = 1, 60 do
        step(p)
        local a = head(p)
        if a and a.Type == "Meditation" and a.stopped then break end
        if a and a.Type ~= "Meditation" and a.Type ~= "ISQueueActionsAction" then
            ate = ate or a.Type
            act(a)
            p.hungerMoodle, p.values.HUNGER = 0, 0.05
        end
    end
    assert(first.stopped or first.cancelled or ate, "the session was broken off for the need")
    assert(ate, "and it ate: " .. tostring(C.status(p).message))
    assert(plan(p).lastCompleted == nil, "a session cut by a need is not a completed turn")
    local again = session(p, 60)
    assert(again and again.Type == "Meditation", "Meditation resumes: its turn was not spent, so Reloading did not take it")
    C.stop(p)
end)

test("Reloading's turn is broken off by a need too, and restored before anything else", function()
    reset()
    local p = survivor()
    local gun = makeRevolver(p, 3)
    addRounds(p.inventory, "Base.Bullets38", 3)
    start(p, "reloading,meditation")
    assert(until_(p, function() return p.rxp >= 3 end, 120), "Reloading is training")
    T.add(p.inventory, T.item("Food", {hunger = -.9, baseHunger = -.9}))
    p.values.HUNGER, p.hungerMoodle = .8, 4
    local ate = false
    for _ = 1, 80 do
        step(p)
        local a = head(p)
        if a and a.Type ~= "ISQueueActionsAction" then
            if a.Type ~= "ISReloadWeaponAction" and a.Type ~= "ISUnloadBulletsFromFirearm" and a.Type ~= "equip" and a.Type ~= "ISUnequipAction" then
                ate = true
                p.hungerMoodle, p.values.HUNGER = 0, 0.05
            end
            act(a)
        end
        if ate then break end
    end
    assert(ate, "it ate: " .. tostring(C.status(p).message))
    C.stop(p)
    assert(until_(p, function() return not Receipt.owed(p) end, 100), "stopped, and everything goes back")
    assert(gun.count == 3 and loose(p.inventory, "Base.Bullets38") == 3)
end)

-- The four policies, one session each ------------------------------------------------------------------------------

test("each policy picks as section 4.2 says: behind first, nearest to done, one after another, take turns", function()
    for _, row in ipairs({
        {policy = "lowest", expect = "Yoga"},       -- Yoga is at level 2, Meditation at 5
        {policy = "closest", expect = "Meditation"},
        {policy = "sequential", expect = "Meditation"}, -- the first ticked
        {policy = "alternate", expect = "Meditation"},  -- no turn yet: the first ticked
    }) do
        reset()
        local p = survivor({meditation = 5, yoga = 2})
        start(p, "meditation,yoga|" .. row.policy)
        local first = session(p, 60)
        assert(first and first.Type == row.expect, row.policy .. " first: " .. tostring(first and first.Type))
        C.stop(p)
    end
    -- Take turns goes on to the other after a completed session.
    reset()
    local p = survivor({meditation = 5, yoga = 2})
    start(p, "meditation,yoga|alternate")
    act(session(p, 60))
    local second = session(p, 60)
    assert(second and second.Type == "Yoga", "after Meditation, Yoga: " .. tostring(second and second.Type))
    act(second)
    local third = session(p, 60)
    assert(third and third.Type == "Meditation", "and round to Meditation again")
    C.stop(p)
end)

test("one after another finishes the first entry's goal before the second starts, and the card lists both", function()
    reset()
    -- Each session of the doubles earns one level.
    local p = survivor({noXP = false, meditation = 0, yoga = 0})
    start(p, "meditation=2,yoga=1|sequential")
    act(session(p, 60))
    local second = session(p, 60)
    assert(second and second.Type == "Meditation" and p.meditation == 1, "Meditation again: its goal is 2, it is at 1")
    act(second)
    assert(p.meditation == 2)
    local third = session(p, 60)
    assert(third and third.Type == "Yoga", "then Yoga")
    act(third)
    assert(p.yoga[1] == 1)
    for _ = 1, 30 do step(p) end
    local card = cards(p)[#cards(p)]
    assert(card and card.title == "Meditation and Yoga session complete", tostring(card and card.title))
    assert(plan(p) == nil and C.status(p).active, "the plan is over and Autopilot carries on")
    C.stop(p)
end)

test("an entry whose gate is closed keeps its turn while another runs, and gets it when the gate opens", function()
    reset()
    local p = survivor({meditation = 3, yoga = 3})
    p.yogaBlocked = "Too exhausted"
    start(p, "yoga,meditation|alternate")
    local first = session(p, 60)
    assert(first and first.Type == "Meditation", "Yoga is blocked, Meditation runs in its place")
    assert(plan(p).owed == "yoga", "Yoga is owed its turn: " .. tostring(plan(p).owed))
    act(first)
    local second = session(p, 60)
    assert(second and second.Type == "Meditation", "still blocked: Meditation again, and Yoga is still owed")
    assert(plan(p).owed == "yoga")
    act(second)
    p.yogaBlocked = nil
    local third = session(p, 60)
    assert(third and third.Type == "Yoga", "Yoga's turn, now that it can run")
    act(third)
    assert(until_(p, function() return plan(p).owed == nil end, 20), "and it is no longer owed")
    C.stop(p)
end)

-- Idle training -----------------------------------------------------------------------------------------------------

test("idle time is only used for what the player ticked: with nothing ticked Autopilot trains nothing", function()
    reset()
    local p = survivor()
    makeRevolver(p, 3)
    addRounds(p.inventory, "Base.Bullets38", 3)
    assert(C.start(p, "recovery", false))
    run(p, 120)
    assert(plan(p) == nil and p.rxp == 0 and native(p) == nil, "Autopilot alone does not train")
    C.stop(p)
end)

test("idle training runs after everything else Autopilot does with idle time, and keeps its list in a client file", function()
    local ids = {}
    for _, activity in ipairs(Idle.activities) do ids[#ids + 1] = activity.id end
    assert(table.concat(ids, ",") == "evening,prepare,bottles,study,train", table.concat(ids, ","))
    reset()
    IdleTraining.set("yoga", 4)
    IdleTraining.set("reloading", 6)
    local kept = Store.load("autopilot/idle-training")
    assert(kept.reloading == 6 and kept.yoga == 4, "the goals are in the client file")
    IdleTraining.reload()
    assert(IdleTraining.goal("yoga") == 4 and IdleTraining.goal("reloading") == 6 and IdleTraining.goal("meditation") == 0)
    local chosen = IdleTraining.chosen()
    assert(#chosen == 2 and chosen[1].id == "yoga" and chosen[2].id == "reloading", "in the registry's order, not the file's")
    IdleTraining.set("yoga", 0)
    local left = Store.load("autopilot/idle-training")
    assert(left.reloading == 6 and left.yoga == nil, "off removes the line")
end)

test("a survivor who is away with everything met trains the skill ticked for idle time up to its own goal, then it stops quietly", function()
    reset()
    IdleTraining.set("meditation", 2)
    local p = survivor({noXP = false, meditation = 0})
    assert(C.start(p, "recovery", false))
    local first = session(p, 80)
    assert(first and first.Type == "Meditation", "idle time trained Meditation: " .. tostring(C.status(p).message))
    local status = C.status(p)
    assert(status.plan and status.plan.explicit == false and status.plan.entries[1].goal == 2, "an idle plan with the goal from the list")
    assert(p:getModData().SecondNatureResume == "recovery", "it is not remembered as a plan the player chose: " .. tostring(p:getModData().SecondNatureResume))
    act(first)
    local second = session(p, 80)
    assert(second and p.meditation == 1, "the level it started at is 0, goal 2: another session")
    act(second)
    assert(p.meditation == 2)
    for _ = 1, 40 do step(p) end
    assert(plan(p) == nil and #cards(p) == 0, "at its goal the idle plan is gone and shows no completion card")
    local before = #p.history
    run(p, 60)
    assert(native(p) == nil and plan(p) == nil, "and nothing more is trained")
    C.stop(p)
end)

test("the first thing at the controls ends idle training and everything is put back", function()
    reset()
    IdleTraining.set("reloading", 10)
    local p = survivor()
    local gun = makeRevolver(p, 3)
    addRounds(p.inventory, "Base.Bullets38", 3)
    assert(C.start(p, "recovery", false))
    assert(until_(p, function() return p.rxp >= 3 end, 200), "idle time trained Reloading: " .. tostring(C.status(p).message))
    assert(plan(p) and plan(p).explicit == false)
    -- The player comes back and uses the controls: their input is the end of idle time.
    Presence.policy.idle = 600000
    Presence.touch(p, T.now)
    assert(until_(p, function() return plan(p) == nil and not Receipt.owed(p) end, 200), "ended and restored: " .. tostring(C.status(p).message))
    assert(gun.count == 3 and loose(p.inventory, "Base.Bullets38") == 3 and p.primary == nil)
    local xp = p.rxp
    run(p, 60)
    assert(p.rxp == xp and plan(p) == nil, "it does not start again while they are here")
    Presence.policy.idle = 0
    C.stop(p)
end)

test("idle training starts only what is at hand: a gun on a shelf is not fetched, and an unready skill is left", function()
    reset()
    IdleTraining.set("reloading", 10)
    local p = survivor()
    assert(C.start(p, "recovery", false))
    run(p, 200)
    assert(plan(p) == nil and p.rxp == 0, "no gun, no plan")
    C.stop(p)
    -- A plan the player chose is not replaced by an idle one.
    local q = survivor()
    start(q, "meditation,yoga")
    assert(plan(q).explicit ~= false)
    IdleTraining.set("meditation", 5)
    run(q, 3)
    assert(plan(q).explicit ~= false, "the explicit plan stays")
    C.stop(q)
end)

test("a skill already at level 10 does not block the rest of a plan, and a plan of only such skills is refused", function()
    reset()
    local p = survivor({meditation = 10})
    makeRevolver(p, 3)
    assert(C.check(p, "plan", "meditation,reloading") == true, "the rest of the plan can run")
    local ok, why = C.check(p, "plan", "meditation")
    assert(ok == false and why:find("level 10", 1, true), tostring(why))
    start(p, "meditation,reloading")
    local status = C.status(p)
    assert(status.plan and #status.plan.ids == 2, "the saved plan resumes")
    addRounds(p.inventory, "Base.Bullets38", 3)
    assert(until_(p, function() return p.rxp > 0 end, 120), "and Reloading trains while Meditation is done")
    assert(native(p) == nil and plan(p).entries[1].status == "done")
    C.stop(p)
end)

test("idle training waits for the configured Away time, not the shorter idle wait", function()
    reset()
    IdleTraining.set("meditation", 2)
    local p = survivor()
    Presence.touch(p, T.now)
    assert(C.start(p, "recovery", false))
    run(p, 60)
    assert(plan(p) == nil and native(p) == nil, "a minute after input the survivor is not away")
    local trained
    for _ = 1, 200 do
        step(p)
        if native(p) then trained = true end
        local a = head(p)
        if a and a.Type ~= "ISQueueActionsAction" then act(a) end
    end
    assert(trained, "after the Away time it trains")
    C.stop(p)
end)

test("idle training never walks or fetches: with the gun gone its plan ends and rests", function()
    reset()
    IdleTraining.set("reloading", 10)
    local p = survivor()
    local gun = makeRevolver(p, 3)
    addRounds(p.inventory, "Base.Bullets38", 3)
    assert(C.start(p, "recovery", false))
    assert(until_(p, function() return p.rxp >= 1 end, 200), "idle Reloading trains")
    -- The gun is taken away and one lies on a shelf to be fetched by a plan the player chose.
    C.stop(p)
    assert(until_(p, function() return not Receipt.owed(p) end, 100))
    T.remove(p.inventory, gun)
    local shelf = T.container(1, 0)
    p.available = {shelf}
    T.add(shelf, gun)
    local q = C.stateFor(p)
    assert(C.start(p, "recovery", false))
    run(p, 200) -- starting a job counts as input: this is past the Away time
    assert(plan(p) == nil and gun:getContainer() == shelf and not C.stateFor(p).excursion, "no gun at hand: nothing is fetched")
    local state = C.stateFor(p)
    state.idleTrainNext = nil
    local started, why = Idle.activities[#Idle.activities].run(p, state, T.now)
    assert(started == false and why == "nothing-ready" and state.idleTrainNext > T.now, "nothing ready: " .. tostring(why) .. ", and it rests")
    C.stop(p)
end)

test("choosing the activity while idle training runs makes it the player's own plan, remembered as one", function()
    reset()
    IdleTraining.set("reloading", 10)
    local p = survivor()
    makeRevolver(p, 3)
    addRounds(p.inventory, "Base.Bullets38", 3)
    assert(C.start(p, "recovery", false))
    assert(until_(p, function() return plan(p) and plan(p).explicit == false end, 200))
    local ok, why = C.launch(p, "reloading", false)
    assert(ok, tostring(why))
    assert(plan(p).explicit == true and p:getModData().SecondNatureResume == "plan:reloading|alternate", tostring(p:getModData().SecondNatureResume))
    C.stop(p)
end)

print("PASS " .. passes .. " plan cases")
