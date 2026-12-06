-- Fitness and Strength as plan entries, end to end: the real Controller, Recovery, Runner, Exercise and Receipt over the
-- contract doubles. The exercise action is a double of the installed ISFitnessAction (tests/autopilot/stock_exercise.lua runs the
-- installed one): it starts, ends and costs endurance by the game's rules, which tests/autopilot/exercise_game.lua holds as numbers
-- read from the game's files and bytecode. Every expectation is worked out from those numbers, from the plan's R7 section
-- or by hand, never read back from the code under test.
SecondNatureContractHarnessOnly = true
if loadTest then loadTest("autopilot/contracts.lua") else assert(loadfile("tests/autopilot/contracts.lua"))() end
SecondNatureContractHarnessOnly = nil
local G = loadTest and loadTest("autopilot/exercise_game.lua") or assert(loadfile("tests/autopilot/exercise_game.lua"))()
local T, C, Q = SecondNatureTest, SecondNatureTest.controller, ISTimedActionQueue
local Options = require "SecondNature/Autopilot/Options"
local Presence = SecondNatureTest.presence
local Recovery = require "SecondNature/Autopilot/Recovery"
local Receipt = require "SecondNature/Autopilot/Receipt"
local Registry = require "SecondNature/Autopilot/Registry"
local IdleTraining = require "SecondNature/Autopilot/IdleTraining"
local Theme = require "SecondNature/Core/UI/Theme"

Options.practiceCare = function() return false end
Options.strictRecoveryTier = function() return false end
function getGameSpeed() return 1 end
Presence.policy.idle, Recovery.dangerQuietMs = 0, 0
CharacterStat.STRESS, CharacterStat.UNHAPPINESS = "STRESS", "UNHAPPINESS"
local function perk(name)
    return {name = name, getName = function() return name end, getXpForLevel = function() return 100 end,
        getTotalXpForLevel = function(_, level) return level * 100 end}
end
Perks.Reloading, Perks.Fitness, Perks.Strength, Perks.Nimble = perk("Reloading"), perk("Fitness"), perk("Strength"), perk("Nimble")
Perks.Sprinting = perk("Sprinting")
-- Meditation fills the rests only in the tests that turn it on (the setting is on by default).
local restOn = false
Options.restMeditation = function() return restOn end
MoodleType.ENDURANCE, MoodleType.HEAVY_LOAD = "endurance", "heavyload"
Metabolics = {Fitness = "Fitness", FitnessHeavy = "FitnessHeavy"}
FitnessExercises = {exercisesType = G.exercises}
ISFitnessUI = {enduranceLevelThreshold = G.threshold}
local passes = 0
local function test(name, fn) fn(); passes = passes + 1; print("PASS " .. name) end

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

-- The world ------------------------------------------------------------------------------------------------------------
local W = {xpPerRound = 1}
local function head(p) return Q.getTimedActionQueue(p).queue[1] end
local function act(a)
    if a.isValid and a:isValid() == false then a:stop() return end
    a:perform()
end
local function step(p, ms) T.now = T.now + (ms or 1000); C.update(p) end
local function loose(container, key)
    local n = 0
    for _, item in ipairs(container.items) do if item.fullType == key and item.kind == "InventoryItem" then n = n + 1 end end
    return n
end
local function addRounds(container, key, n)
    for _ = 1, n do T.add(container, T.item("InventoryItem", {fullType = key})) end
end
local function removeRound(p, key)
    for _, item in ipairs(p.inventory.items) do
        if item.fullType == key and item.kind == "InventoryItem" then T.remove(p.inventory, item); return item end
    end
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
    a.effect = function() while gun.count < gun.max and removeRound(p, gun.key) do gun.count = gun.count + 1; p.rxp = p.rxp + W.xpPerRound end end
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

-- ISFitnessAction as the game runs it: made with the panel's arguments, a rep on every ActiveAnimLooped event, and an update
-- every frame that ends it (forceStop, which resets the queue) at an endurance moodle above the threshold.
ISFitnessAction = {}
function ISFitnessAction:new(p, exercise, minutes, exeData, exeDataType)
    local a = T.action(p, "ISFitnessAction")
    a.exercise, a.minutes, a.exeData, a.exeDataType, a.reps = exercise, minutes, exeData, exeDataType, 0
    a.fitness = p:getFitness()
    a.fitness:setCurrentExercise(exeDataType)
    function a:isValidStart() return G.moodle(p.values.ENDURANCE) <= ISFitnessUI.enduranceLevelThreshold end
    function a:rep() self.reps = self.reps + 1; self.fitness:exerciseRepeat() end
    function a:update()
        if G.moodle(p.values.ENDURANCE) > ISFitnessUI.enduranceLevelThreshold or p.movementInput then self:forceStop() end
    end
    return a
end

-- A survivor: standing nowhere in particular, rested, at the given levels.
local function survivor(spec)
    spec = spec or {}
    Presence.policy.idle = 0
    local p = T.playerNew()
    T.now = T.now + 200000
    Presence.touch(p, T.now - 200000)
    p.reload, p.rxp, p.primary, p.sitting = spec.reload or 0, 0, nil, spec.sitting ~= false
    p.noXP = true
    p.meditation, p.yoga = 0, {0, 0, 100}
    p.levels, p.xpOf = {Fitness = spec.fitness or 0, Strength = spec.strength or 0}, {Fitness = 0, Strength = 0}
    p.values.ENDURANCE = spec.endurance or 1
    local levelOf, moodles = p.getPerkLevel, p.getMoodles
    function p:getPerkLevel(which)
        if which == Perks.Reloading then return self.reload end
        return which and which.name and self.levels[which.name] or levelOf(self, which)
    end
    function p:getXp()
        return {getXP = function(_, which) return which == Perks.Reloading and p.rxp or which.name and p.xpOf[which.name] or p.xp end,
            getMultiplier = function() return 0.25 end}
    end
    function p:getMoodles()
        local base = moodles(self)
        return {getMoodleLevel = function(_, kind)
            if kind == MoodleType.ENDURANCE then return G.moodle(p.values.ENDURANCE) end
            if kind == MoodleType.HEAVY_LOAD then return p.heavy or 0 end
            return base:getMoodleLevel(kind)
        end}
    end
    local nutrition = p.getNutrition
    function p:getNutrition()
        local n = nutrition(self)
        n.canAddFitnessXp = function() return not p.weightBlocked end
        return n
    end
    p.fitnessJava = G.fitness{
        endurance = {get = function() return p.values.ENDURANCE end, set = function(value) p.values.ENDURANCE = value end},
        addXp = function(which, amount) p.xpOf[which] = p.xpOf[which] + amount end,
        level = function(which) return p.levels[which] end,
        weightBlocked = function() return p.weightBlocked end}
    function p:getFitness() return self.fitnessJava end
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
-- One game frame of the exercise, and the quiet frames between: a rep and the action's update while an exercise is the
-- head; every other action finishes as soon as it starts; the survivor recovers `regen` endurance a frame otherwise.
local function frame(p, regen)
    step(p)
    local a = head(p)
    if a and a.Type == "ISFitnessAction" then
        if a.action then a:rep(); a:update() end
        return a
    end
    if regen then p.values.ENDURANCE = math.min(1, p.values.ENDURANCE + regen) end
    if a and a.Type ~= "ISQueueActionsAction" then act(a) end
end
local function until_(p, done, limit, regen)
    for _ = 1, limit or 400 do
        frame(p, regen)
        if done() then return true end
    end
    return false
end
-- The last exercise action begun, whatever has since become of it.
local function exercises(p)
    local list = {}
    for _, name in ipairs(p.history) do if name == "ISFitnessAction" then list[#list + 1] = name end end
    return #list
end
local function stopAll(p)
    C.stop(p)
    ISTimedActionQueue.clear(p)
    until_(p, function() return not Receipt.owed(p) and #C.loans(p) == 0 end, 400)
end
local function reset()
    files = {}
    IdleTraining.reload()
end

-- A plan of Fitness and Reloading: the plan's real-game case ---------------------------------------------------------------

test("Fitness and Reloading: squats until the game says tired, Reloading while Endurance recovers, squats again when it has", function()
    reset()
    local p = survivor()
    local gun = makeRevolver(p, 3)
    addRounds(p.inventory, "Base.Bullets38", 3)
    start(p, "fitness,reloading|alternate")
    local first
    assert(until_(p, function() first = head(p); return first and first.Type == "ISFitnessAction" and first.action end, 60, 0), "the first set began")
    -- Queued as the panel queues it: the exercise's name, the longest the panel allows (60 in-game minutes), the game's own table.
    assert(first.exercise == "squats" and first.exeDataType == "squats" and first.minutes == 60 and first.exeData == G.exercises.squats,
        "squats, 60 minutes, the game's exercise table: " .. tostring(first.exercise) .. " " .. tostring(first.minutes))
    assert(p.fitnessJava.inited, "the game's exercise table was filled first (the panel does it when it opens)")
    assert(p.sitting == false, "a sitting survivor is got up first")
    local reps = 0
    assert(until_(p, function() return first.stopped end, 200, 0), "the game ended the set itself")
    reps = first.reps
    -- 0.015 endurance a rep from 1.0: the 50th brings it to 0.25, where the moodle is 3 (above 0.25 it is 2); rounding may leave a 51st.
    assert(reps == 50 or reps == 51, "reps until Endurance moodle 3: " .. reps)
    assert(G.moodle(p.values.ENDURANCE) == 3, "ended at Endurance moodle 3, not before: " .. p.values.ENDURANCE)
    assert(p.xpOf.Fitness == reps * 4, "4 Fitness XP a squat (legs 4, xpMod 1): " .. p.xpOf.Fitness .. " for " .. reps)
    -- The set is over: Reloading trains while Fitness waits for Endurance, and says why.
    local xp = p.rxp
    assert(until_(p, function() return p.rxp > xp end, 200, 0), "Reloading trained in the rest window: " .. tostring(C.status(p).message))
    local status = C.status(p).plan
    assert(status.entries[1].status == "waiting" and status.entries[1].reason:find("Endurance", 1, true), tostring(status.entries[1].reason))
    -- Recovery to moodle 1 (above 0.5) and Fitness is back, with Reloading's changes put back first.
    local sets = exercises(p)
    local second
    assert(until_(p, function() second = head(p); return second and second.Type == "ISFitnessAction" and second.action end, 900, 0.003),
        "Fitness exercised again: " .. tostring(C.status(p).message))
    assert(exercises(p) == sets + 1 and G.moodle(second.character.values.ENDURANCE) <= 1, "a new set, begun at Endurance moodle 1 or less: " .. p.values.ENDURANCE)
    assert(not Receipt.owed(p, "reloading") and gun.count == 3 and p.primary == nil and loose(p.inventory, "Base.Bullets38") == 3,
        "the revolver and its rounds were as they were when the set began")
    stopAll(p)
    assert(gun.count == 3 and loose(p.inventory, "Base.Bullets38") == 3 and p.primary == nil)
end)

test("what was in hand goes back after the exercise: stopped mid-set, or with the set already ended by the game", function()
    reset()
    local p = survivor({sitting = false})
    local bat = T.item("HandWeapon", {fullType = "Base.BaseballBat"})
    T.add(p.inventory, bat)
    p.primary = bat
    start(p, "fitness")
    local set
    assert(until_(p, function() set = head(p); return set and set.Type == "ISFitnessAction" and set.action end, 60, 0))
    assert(p.primary == nil, "the exercise is done with empty hands, as the panel does it")
    assert(Receipt.owed(p, "fitness"), "and what was held is written down before it was put away")
    stopAll(p)
    assert(p.primary == bat and not Receipt.owed(p), "the bat is back in hand")
    -- A set the game ended by itself: the hands are put back when the plan is stopped.
    local q = survivor({sitting = false, fitness = 9})
    local axe = T.item("HandWeapon", {fullType = "Base.Axe"})
    T.add(q.inventory, axe)
    q.primary, q.secondary = axe, axe
    start(q, "fitness=10")
    assert(until_(q, function() local a = head(q); return a and a.Type == "ISFitnessAction" and a.stopped end, 400, 0))
    stopAll(q)
    assert(q.primary == axe and q.secondary == axe, "held in both hands again")
end)

test("a bat in hand is put away for the set and held again after Reloading's turn and the plan's end, with no receipt left owed", function()
    reset()
    local p = survivor({sitting = false})
    local gun = makeRevolver(p, 3)
    addRounds(p.inventory, "Base.Bullets38", 3)
    local bat = T.item("HandWeapon", {fullType = "Base.BaseballBat"})
    T.add(p.inventory, bat)
    p.primary = bat
    start(p, "fitness,reloading|alternate")
    local set
    assert(until_(p, function() set = head(p); return set and set.Type == "ISFitnessAction" and set.action end, 80, 0))
    assert(p.primary == nil, "hands empty for the set")
    assert(until_(p, function() return set.stopped end, 200, 0))
    local xp = p.rxp
    assert(until_(p, function() return p.rxp > xp end, 200, 0), "Reloading ran in the rest window")
    -- Fitness's change went back before Reloading began (two receipts never overlap): the bat was in hand again, and is what Reloading wrote down.
    assert(Receipt.owed(p, "reloading") and not Receipt.owed(p, "fitness"), "only Reloading's receipt is owed now")
    -- The next set: Reloading's changes, the bat among them, were put back before it.
    local second
    assert(until_(p, function() second = head(p); return second and second.Type == "ISFitnessAction" and second.action end, 900, 0.003))
    assert(not Receipt.owed(p, "reloading") and gun.count == 3 and p.primary == nil and Receipt.owed(p, "fitness"))
    stopAll(p)
    assert(p.primary == bat and gun.count == 3 and loose(p.inventory, "Base.Bullets38") == 3 and not Receipt.owed(p), "the bat in hand, the revolver as it was")
end)

test("a set the game ends is not a failure: set after set carries on, however many", function()
    reset()
    local p = survivor({sitting = false})
    start(p, "strength")
    local sets = 0
    local last
    assert(until_(p, function()
        local a = head(p)
        if a and a.Type == "ISFitnessAction" and a ~= last and a.action then last = a; sets = sets + 1 end
        return sets >= 5 and last.stopped
    end, 2000, 0.01), "five sets: " .. sets .. " " .. tostring(C.status(p).message))
    local state = C.stateFor(p)
    assert(state.active and state.failures == 0 and plan(p), "still running, no interruption counted (three would end the job): " .. tostring(state.failures))
    stopAll(p)
end)

test("hunger breaks a set off for a meal, as it breaks off Reloading, and the exercise carries on after", function()
    reset()
    local p = survivor({sitting = false})
    start(p, "fitness")
    local set
    assert(until_(p, function() set = head(p); return set and set.Type == "ISFitnessAction" and set.action end, 60, 0))
    for _ = 1, 10 do frame(p, 0) end
    assert(set.reps >= 10 and not set.stopped)
    T.add(p.inventory, T.item("Food", {hunger = -.9, baseHunger = -.9}))
    p.values.HUNGER, p.hungerMoodle = .8, 4
    local ate = false
    for _ = 1, 20 do
        frame(p, 0)
        for _, name in ipairs(p.history) do if name == "eat" then ate = true end end
        if ate then p.hungerMoodle, p.values.HUNGER = 0, 0.05; break end
    end
    assert(ate, "it ate: " .. tostring(C.status(p).message))
    assert(set.stopped and set.reps < 40, "the set was cut short for the meal, not run to the end: " .. set.reps .. " reps")
    p.values.ENDURANCE = 1
    local again
    assert(until_(p, function() again = head(p); return again and again ~= set and again.Type == "ISFitnessAction" and again.action end, 200, 0), "and Fitness goes on")
    stopAll(p)
end)

test("a zombie coming into view does not queue the hands restore under the magazine's message", function()
    reset()
    local p = survivor({sitting = false})
    local bat = T.item("HandWeapon", {fullType = "Base.BaseballBat"})
    T.add(p.inventory, bat)
    p.primary = bat
    start(p, "fitness")
    assert(until_(p, function() local a = head(p); return a and a.Type == "ISFitnessAction" and a.action end, 60, 0))
    assert(Receipt.owed(p, "fitness"))
    assert(require("SecondNature/Autopilot/Runner").reseat(p, C.stateFor(p), T.now) == false, "nothing is queued: the hands are not urgent")
    stopAll(p)
end)

-- The gates -----------------------------------------------------------------------------------------------------------------

test("it waits with the reason while Endurance, pain or load stop the game from starting it, and starts when they pass", function()
    reset()
    local p = survivor({sitting = false, endurance = 0.6})
    -- Moodle 1 (above 0.5): the plan starts there; moodle 2 (0.5 or less) is the game's own limit, which the plan leaves a margin from.
    p.values.ENDURANCE = 0.5
    assert(G.moodle(0.5) == 2)
    start(p, "fitness")
    local reasons = {}
    for _ = 1, 20 do frame(p, 0) end
    assert(exercises(p) == 0, "Endurance moodle 2: not started")
    reasons.endurance = plan(p).entries[1].reason
    assert(reasons.endurance:find("Endurance", 1, true) and reasons.endurance:find("level 1", 1, true), tostring(reasons.endurance))
    p.values.ENDURANCE = 0.6
    p.heavyMoodle = nil
    p.heavy = 3
    for _ = 1, 20 do frame(p, 0) end
    assert(exercises(p) == 0 and plan(p).entries[1].reason:find("Carrying", 1, true), tostring(plan(p).entries[1].reason))
    p.heavy = 2
    p.painMoodle = 4
    for _ = 1, 20 do frame(p, 0) end
    assert(exercises(p) == 0 and plan(p).entries[1].reason:find("pain", 1, true), tostring(plan(p).entries[1].reason))
    p.painMoodle = 3
    assert(until_(p, function() local a = head(p); return a and a.Type == "ISFitnessAction" end, 60, 0), "pain moodle 3 and load 2 are the game's limits: it starts")
    stopAll(p)
end)

test("weight that stops Fitness XP blocks Fitness with the reason, in the Start list and in a plan; Strength is not blocked", function()
    reset()
    local p = survivor({sitting = false})
    assert(C.check(p, "fitness") == true)
    p.weightBlocked = true
    local ok, why = C.check(p, "fitness")
    assert(ok == false and why:find("weight", 1, true), tostring(why))
    ok, why = C.check(p, "plan", "strength,fitness")
    assert(ok == false and why:find("weight", 1, true), "a plan with Fitness in it is refused with the reason: " .. tostring(why))
    assert(C.check(p, "strength") == true, "Strength has no weight rule")
    start(p, "strength")
    assert(until_(p, function() local a = head(p); return a and a.Type == "ISFitnessAction" end, 60, 0))
    stopAll(p)
    -- It turns up in the middle of a plan: the entry waits with the reason instead.
    local q = survivor({sitting = false})
    start(q, "fitness,strength")
    q.weightBlocked = true
    local set
    assert(until_(q, function() set = head(q); return set and set.Type == "ISFitnessAction" end, 60, 0))
    assert(set.exercise == "pushups", "the Strength set runs, not the squats: " .. tostring(set.exercise))
    assert(plan(q).entries[1].status == "waiting" and plan(q).entries[1].reason:find("weight", 1, true), tostring(plan(q).entries[1].reason))
    stopAll(q)
end)

-- Strength -----------------------------------------------------------------------------------------------------------------

test("Strength does push-ups: 6 XP a rep", function()
    reset()
    local p = survivor({sitting = false})
    start(p, "strength")
    local set
    assert(until_(p, function() set = head(p); return set and set.Type == "ISFitnessAction" and set.action end, 80, 0))
    assert(set.exercise == "pushups")
    assert(until_(p, function() return set.stopped end, 200, 0))
    assert(p.xpOf.Strength == set.reps * 6, "6 Strength XP a push-up (arms 4, chest 2): " .. p.xpOf.Strength .. " for " .. set.reps)
    assert(p.xpOf.Fitness == 0, "no Fitness XP from push-ups")
    stopAll(p)
end)

test("pain reaching moodle 4 ends a set in progress, and the exercise waits for it", function()
    reset()
    local p = survivor({sitting = false})
    start(p, "fitness")
    local set
    assert(until_(p, function() set = head(p); return set and set.Type == "ISFitnessAction" and set.action end, 60, 0))
    for _ = 1, 5 do frame(p, 0) end
    assert(not set.stopped)
    p.painMoodle = 4
    assert(until_(p, function() return set.stopped end, 20, 0), "stopped")
    assert(set.reps < 20, "within a few frames, not at the end of the set: " .. set.reps)
    for _ = 1, 20 do frame(p, 0) end
    assert(plan(p).entries[1].reason:find("pain", 1, true), tostring(plan(p).entries[1].reason))
    stopAll(p)
end)

test("low health ends a set in progress like other optional work", function()
    reset()
    local p = survivor({sitting = false})
    start(p, "fitness")
    local set
    assert(until_(p, function() set = head(p); return set and set.Type == "ISFitnessAction" and set.action end, 60, 0))
    for _ = 1, 3 do frame(p, 0) end
    function p:getBodyDamage() return {getOverallBodyHealth = function() return 40 end, getNumPartsBleeding = function() return 0 end} end
    assert(until_(p, function() return set.stopped end, 20, 0), "stopped for low health: " .. tostring(C.status(p).message))
    assert(set.reps < 20, "at once: " .. set.reps)
    stopAll(p)
end)

test("idle exercise ends at once when the player is back at the controls", function()
    reset()
    IdleTraining.set("strength", 10)
    local p = survivor({sitting = false})
    assert(C.start(p, "recovery", false))
    local set
    assert(until_(p, function() set = head(p); return set and set.Type == "ISFitnessAction" and set.action end, 300, 0), tostring(C.status(p).message))
    assert(plan(p).explicit == false)
    for _ = 1, 3 do frame(p, 0) end
    Presence.policy.idle = 600000
    Presence.touch(p, T.now)
    assert(until_(p, function() return set.stopped end, 20, 0), "the set ended")
    assert(set.reps < 20, "within a few frames: " .. set.reps)
    Presence.policy.idle = 0
    C.stop(p)
end)

test("hands go back after each set, in the rest window, not only when the plan ends", function()
    reset()
    local p = survivor({sitting = false})
    local bat = T.item("HandWeapon", {fullType = "Base.BaseballBat"})
    T.add(p.inventory, bat)
    p.primary = bat
    start(p, "fitness")
    local set
    assert(until_(p, function() set = head(p); return set and set.Type == "ISFitnessAction" and set.action end, 60, 0))
    assert(p.primary == nil)
    assert(until_(p, function() return set.stopped end, 200, 0))
    assert(until_(p, function() return p.primary == bat and not Receipt.owed(p) end, 60, 0), "the bat is back while Fitness waits for Endurance")
    assert(exercises(p) == 1)
    stopAll(p)
end)

-- Idle training, and the level decay takes -----------------------------------------------------------------------------------

test("idle training: at level 10 there is nothing to train, and a level lost to decay is trained back", function()
    reset()
    IdleTraining.set("fitness", 10)
    local p = survivor({sitting = false, fitness = 10})
    assert(C.start(p, "recovery", false))
    for _ = 1, 200 do frame(p, 0) end
    assert(exercises(p) == 0 and plan(p) == nil, "at level 10 the game adds no Fitness XP: nothing to do")
    -- Decay takes the level (XpUpdate.checkForLosingLevel): level 9, and the idle plan trains it back once its ten minutes' rest
    -- after finding nothing to do (600000 ms, a frame is 1000) is over.
    p.levels.Fitness = 9
    assert(until_(p, function() local a = head(p); return a and a.Type == "ISFitnessAction" end, 800, 0), "trained again: " .. tostring(C.status(p).message))
    assert(plan(p) and plan(p).explicit == false, "as idle training, not a plan the player chose")
    C.stop(p)
end)

test("an exercise that never awards XP is set aside with its reason after one set, not repeated", function()
    reset()
    local p = survivor({sitting = false})
    p.levels.Fitness = 0
    -- The game awards nothing (here: the survivor's XP is held), so the XP watch ends the method.
    p.fitnessJava = G.fitness{
        endurance = {get = function() return p.values.ENDURANCE end, set = function(value) p.values.ENDURANCE = value end},
        addXp = function() end, level = function() return 0 end}
    start(p, "fitness")
    assert(until_(p, function() local a = head(p); return a and a.Type == "ISFitnessAction" and a.stopped end, 400, 0))
    for _ = 1, 10 do frame(p, 0) end
    local blocked = plan(p).blocked["fitness:squats"]
    assert(blocked and blocked.reason:find("this exercise never awards Fitness XP", 1, true), tostring(blocked and blocked.reason))
    stopAll(p)
end)

-- Menus --------------------------------------------------------------------------------------------------------------------

test("Fitness and Strength have icons of their own, so no menu that lists every activity shows one twice", function()
    local seen = {}
    for _, row in ipairs(Registry.startable(survivor())) do
        local texture = Theme.stock[row.entry.icon] or row.entry.icon
        assert(not seen[texture], row.entry.id .. " shares " .. tostring(texture) .. " with " .. tostring(seen[texture]))
        seen[texture] = row.entry.id
    end
    assert(seen["Item_Rope"] == "fitness" and seen["Item_Barbell"] == "strength" and seen["Item_Whistle"] == "bodymind", "their own pictures")
end)

-- Burpees, the rest, Nimble and Body and mind ------------------------------------------------------------------------------
-- What the game and Lifestyle say, worked by hand. Burpees (FitnessExercises): legs 4 -> Fitness, arms 4 and chest 2 -> Strength,
-- xpMod 0.8: 3.2 Fitness and 4.8 Strength a rep, FitnessHeavy so 0.015 x 1.3 = 0.0195 Endurance a rep, 2400 ms a rep
-- (ISFitnessAction). From Endurance 1.0 the moodle is above 2 once Endurance is 0.25 or less: 38.46 reps, so the 39th ends it.
-- Yoga is refused at Endurance 0.6 or less at the default Yoga.Exhaustion (ZenWellnessContextMenu getIsExhausted, key 3).
local function count(p, name)
    local n = 0
    for _, entry in ipairs(p.history) do if entry == name then n = n + 1 end end
    return n
end
local function lifestyleSurvivor(spec)
    local p = survivor(spec)
    p.nativeMeditationBoredomLimit, p.nativeYogaLimit = 1000, 0.6
    p.levels.Nimble = spec and spec.nimble or 0
    p.yoga = {spec and spec.yoga or 0, 0, 100}
    return p
end
local function firstSet(p, limit)
    local set
    assert(until_(p, function() set = head(p); return set and set.Type == "ISFitnessAction" and set.action end, limit or 80, 0), "a set began")
    return set
end

test("a plan that trains Fitness and Strength does burpees, which credit both; either alone keeps squats or push-ups", function()
    reset()
    local p = survivor({sitting = false})
    start(p, "fitness,strength|alternate")
    local set = firstSet(p)
    assert(set.exercise == "burpees" and set.exeData == G.exercises.burpees, "burpees: " .. tostring(set.exercise))
    assert(until_(p, function() return set.stopped end, 200, 0), "the game ended the set")
    assert(set.reps == 39 and G.moodle(p.values.ENDURANCE) == 3, "39 reps at 0.0195: " .. set.reps .. " " .. p.values.ENDURANCE)
    assert(math.abs(p.xpOf.Fitness - 39 * 3.2) < 1e-6 and math.abs(p.xpOf.Strength - 39 * 4.8) < 1e-6,
        "3.2 Fitness and 4.8 Strength a rep: " .. p.xpOf.Fitness .. " " .. p.xpOf.Strength)
    stopAll(p)
    -- One of them already at its goal: the other's own exercise.
    local q = survivor({sitting = false, strength = 3})
    start(q, "fitness,strength=2|alternate")
    assert(firstSet(q).exercise == "squats", "Strength is already at its goal: squats")
    stopAll(q)
    local r = survivor({sitting = false, fitness = 3})
    start(r, "fitness=2,strength|alternate")
    assert(firstSet(r).exercise == "pushups", "Fitness is already at its goal: push-ups")
    stopAll(r)
end)

test("when Fitness reaches its goal in the middle of a plan the exercise goes back to push-ups", function()
    reset()
    local p = survivor({sitting = false, fitness = 1})
    start(p, "fitness=2,strength|alternate")
    local set = firstSet(p)
    assert(set.exercise == "burpees")
    p.levels.Fitness = 2
    assert(until_(p, function() return set.stopped end, 200, 0))
    local again
    p.values.ENDURANCE = 1
    assert(until_(p, function() again = head(p); return again and again ~= set and again.Type == "ISFitnessAction" and again.action end, 200, 0))
    assert(again.exercise == "pushups", "Fitness is done: " .. tostring(again.exercise))
    stopAll(p)
end)

test("while the exercise waits for Endurance and nothing else in the plan can run, Meditation fills the wait", function()
    reset()
    restOn = true
    local p = lifestyleSurvivor({sitting = false})
    start(p, "fitness")
    local set = firstSet(p)
    assert(count(p, "Meditation") == 0, "no rest while exercising")
    assert(until_(p, function() return set.stopped end, 200, 0))
    assert(until_(p, function() return count(p, "Meditation") >= 1 end, 100, 0), "Meditation ran in the wait: " .. tostring(C.status(p).message))
    assert(G.moodle(p.values.ENDURANCE) == 3 and plan(p).lastCompleted ~= "meditation", "Endurance was still out, and a rest is no entry's turn")
    -- Recovered: the exercise is back.
    p.values.ENDURANCE = 1
    assert(until_(p, function() local a = head(p); return a and a ~= set and a.Type == "ISFitnessAction" and a.action end, 200, 0))
    stopAll(p)
    -- Meditation at level 10 is not a rest (nothing to gain), and the setting turns it off.
    local q = lifestyleSurvivor({sitting = false})
    q.meditation = 10
    start(q, "fitness")
    local second = firstSet(q)
    assert(until_(q, function() return second.stopped end, 200, 0))
    for _ = 1, 40 do frame(q, 0) end
    assert(count(q, "Meditation") == 0, "Meditation 10 is not a rest")
    stopAll(q)
    restOn = false
    local off = lifestyleSurvivor({sitting = false})
    start(off, "fitness")
    local third = firstSet(off)
    assert(until_(off, function() return third.stopped end, 200, 0))
    for _ = 1, 40 do frame(off, 0) end
    assert(count(off, "Meditation") == 0, "off: no Meditation")
    stopAll(off)
end)

test("a plan's Reloading fills the wait before Meditation does, and without Lifestyle nothing meditates", function()
    reset()
    restOn = true
    local p = lifestyleSurvivor({sitting = false})
    makeRevolver(p, 3)
    addRounds(p.inventory, "Base.Bullets38", 3)
    start(p, "fitness,reloading|alternate")
    local set = firstSet(p)
    assert(until_(p, function() return set.stopped end, 200, 0))
    local xp = p.rxp
    assert(until_(p, function() return p.rxp > xp end, 200, 0), "Reloading ran in the wait")
    assert(count(p, "Meditation") == 0, "an entry of the plan that can run is the wait's work, not Meditation")
    stopAll(p)
    -- No Lifestyle: Meditation is not there to rest with.
    local zen, hidden, meditation = ZenWellnessContextMenu, HiddenSkills, Perks.Meditation
    ZenWellnessContextMenu, HiddenSkills, Perks.Meditation = nil, nil, nil
    local q = survivor({sitting = false})
    start(q, "fitness")
    local second = firstSet(q)
    assert(until_(q, function() return second.stopped end, 200, 0))
    for _ = 1, 40 do frame(q, 0) end
    assert(count(q, "Meditation") == 0 and C.stateFor(q).active, "no Lifestyle, no Meditation, and the plan carries on")
    stopAll(q)
    ZenWellnessContextMenu, HiddenSkills, Perks.Meditation = zen, hidden, meditation
    restOn = false
end)

test("Nimble is trained through Yoga: its entry runs Yoga sessions, one session is the turn of Yoga and Nimble both", function()
    reset()
    local p = lifestyleSurvivor({sitting = false, nimble = 0})
    start(p, "nimble")
    assert(until_(p, function() return count(p, "Yoga") >= 1 end, 100, 0), "a Yoga session ran for the Nimble goal: " .. tostring(C.status(p).message))
    assert(count(p, "Meditation") == 0)
    p.levels.Nimble = 10
    assert(until_(p, function() return not plan(p) or plan(p).ending or not C.stateFor(p).active end, 100, 0), "Nimble reached its goal and the plan ended")
    C.stop(p)
    -- Together: one session is both entries' turn, so the next turn is the next entry's, not a second Yoga session.
    local q = lifestyleSurvivor({sitting = false})
    start(q, "yoga,nimble,meditation|alternate")
    assert(until_(q, function() return count(q, "Yoga") >= 1 end, 100, 0))
    assert(until_(q, function() return count(q, "Meditation") >= 1 end, 100, 0), "the turn went on to Meditation")
    assert(count(q, "Yoga") == 1, "not a second Yoga session for Nimble: " .. count(q, "Yoga"))
    C.stop(q)
    ISTimedActionQueue.clear(q)
end)

test("Body and mind: the plan it starts, by what the survivor has", function()
    reset()
    local Runner = require "SecondNature/Autopilot/Runner"
    local p = lifestyleSurvivor({sitting = false})
    assert(Registry.preset("bodymind", p) == "yoga,nimble,fitness,strength,sprinting,meditation|alternate", Registry.preset("bodymind", p))
    p.yoga = {9, 0, 100}
    assert(Registry.preset("bodymind", p) == "yoga,nimble,fitness,strength,sprinting,meditation|alternate", "one order, whatever Yoga's rank")
    assert(C.check(p, "bodymind") == true and Registry.get("bodymind").listed and not Registry.get("nimble").listed)
    p.yoga = {0, 0, 100}
    assert(C.start(p, "bodymind", false))
    assert(table.concat(Runner.ids(plan(p)), ",") == "yoga,nimble,fitness,strength,sprinting,meditation", "the plan is the preset's")
    assert(p:getModData().SecondNatureResume == "plan:yoga,nimble,fitness,strength,sprinting,meditation|alternate", "remembered as the plan it is: " .. tostring(p:getModData().SecondNatureResume))
    stopAll(p)
    -- Weight that stops Fitness XP leaves Fitness out instead of refusing the whole plan; Strength trains with push-ups.
    local w = lifestyleSurvivor({sitting = false})
    w.weightBlocked = true
    assert(Registry.preset("bodymind", w) == "yoga,nimble,strength,sprinting,meditation|alternate", Registry.preset("bodymind", w))
    assert(C.check(w, "bodymind") == true, "the preset still starts")
    assert(C.start(w, "bodymind", false))
    assert(table.concat(Runner.ids(plan(w)), ",") == "yoga,nimble,strength,sprinting,meditation")
    stopAll(w)
    local zen, hidden, meditation = ZenWellnessContextMenu, HiddenSkills, Perks.Meditation
    ZenWellnessContextMenu, HiddenSkills, Perks.Meditation = nil, nil, nil
    local q = survivor({sitting = false})
    assert(Registry.preset("bodymind", q) == "fitness,strength,sprinting,aimwalk|alternate", "without Lifestyle: Fitness, Strength, Sprinting and the aimed walk")
    assert(C.start(q, "bodymind", false))
    assert(table.concat(Runner.ids(plan(q)), ",") == "fitness,strength,sprinting,aimwalk")
    stopAll(q)
    q.weightBlocked = true
    assert(Registry.preset("bodymind", q) == "strength,sprinting,aimwalk|alternate", "and no Fitness while weight holds it")
    ZenWellnessContextMenu, HiddenSkills, Perks.Meditation = zen, hidden, meditation
end)

test("Body and mind end to end: Yoga first, a set once Endurance is above Yoga's limit, Meditation while it recovers", function()
    reset()
    restOn = true
    local p = lifestyleSurvivor({sitting = false})
    assert(C.start(p, "bodymind", false))
    local trail, yogaAt, seen = {}, {}, {}
    local function note(kind) if trail[#trail] ~= kind then trail[#trail + 1] = kind end end
    local ok = until_(p, function()
        local a = head(p)
        if a and a.Type == "ISFitnessAction" and a.action then note("set") end
        if count(p, "Meditation") > (seen.Meditation or 0) then seen.Meditation = count(p, "Meditation"); note("meditation") end
        if count(p, "Yoga") > (seen.Yoga or 0) then
            seen.Yoga = count(p, "Yoga"); note("yoga"); yogaAt[#yogaAt + 1] = p.values.ENDURANCE
        end
        return #yogaAt >= 2
    end, 3000, 0.03)
    assert(ok, "two Yoga sessions: " .. table.concat(trail, ",") .. " " .. tostring(C.status(p).message))
    assert(trail[1] == "yoga" and trail[2] == "set", "Yoga first, then the exercise: " .. table.concat(trail, ","))
    for _, endurance in ipairs(yogaAt) do assert(endurance > 0.6, "Yoga only above 0.6 (the game refuses it below): " .. endurance) end
    stopAll(p)
    restOn = false
end)

test("a set waits for Yoga's limit while Yoga or Nimble is behind, so Yoga is never starved (Meditation at 10, nothing else to do)", function()
    reset()
    local p = lifestyleSurvivor({sitting = false})
    p.meditation = 10
    start(p, "yoga,nimble,fitness,strength|alternate")
    local starts, yoga, last = {}, 0, nil
    assert(until_(p, function()
        local a = head(p)
        if a and a.Type == "ISFitnessAction" and a.action and a ~= last then last = a; starts[#starts + 1] = p.values.ENDURANCE end
        return count(p, "Yoga") >= 3 and #starts >= 3
    end, 6000, 0.003), "three Yoga sessions and three sets: " .. count(p, "Yoga") .. " " .. #starts .. " " .. tostring(C.status(p).message))
    -- A set begins above Yoga's 0.6 (one rep is already done when it is first seen: 0.0195).
    for _, endurance in ipairs(starts) do assert(endurance > 0.6 - 0.0195, "a set began at " .. endurance) end
    stopAll(p)
    -- With Yoga done the exercise starts at the game's own limit again.
    local q = lifestyleSurvivor({sitting = false, yoga = 10, nimble = 10})
    q.levels.Nimble = 10
    q.values.ENDURANCE = 0.55
    start(q, "yoga=10,nimble=10,fitness|alternate")
    assert(until_(q, function() local a = head(q); return a and a.Type == "ISFitnessAction" end, 40, 0), "no Yoga to wait for: a set starts at 0.55")
    stopAll(q)
end)

test("one Yoga session is the turn of Yoga and Nimble, and the entry between them still has its turn", function()
    reset()
    local p = lifestyleSurvivor({sitting = false})
    makeRevolver(p, 3)
    addRounds(p.inventory, "Base.Bullets38", 3)
    start(p, "yoga,reloading,nimble|alternate")
    assert(until_(p, function() return plan(p).lastCompleted ~= nil end, 100, 0))
    assert(plan(p).lastCompleted == "yoga", "the cursor is past the entry whose turn it was: " .. tostring(plan(p).lastCompleted))
    assert(until_(p, function() return p.rxp > 0 end, 100, 0), "Reloading had its turn")
    assert(count(p, "Yoga") == 1, "before a second Yoga session: " .. count(p, "Yoga"))
    stopAll(p)
end)

test("the rest Meditation waits for the player to be away, stops at the plan's own goal for it, and ends when Endurance is back", function()
    reset()
    restOn = true
    local p = lifestyleSurvivor({sitting = false})
    start(p, "fitness")
    local set = firstSet(p)
    assert(until_(p, function() return set.stopped end, 200, 0))
    -- The player is at the controls: no rest yet.
    local idle = Presence.policy.idle
    Presence.policy.idle = 1e9
    for _ = 1, 20 do Presence.touch(p, T.now); frame(p, 0) end
    assert(count(p, "Meditation") == 0, "not while the player is present")
    Presence.policy.idle = 0
    Presence.touch(p, T.now - 200000)
    local course
    assert(until_(p, function() course = plan(p) and plan(p).course; return course and course.rest end, 100, 0), "away: the rest starts")
    assert(course.restOver(T.now) == false, "Endurance is still out: it goes on")
    p.values.ENDURANCE = 1
    assert(course.restOver(T.now) == true, "Endurance is back: it ends")
    p.values.ENDURANCE = 0.3
    Presence.policy.idle = 1e9
    Presence.touch(p, T.now)
    assert(course.restOver(T.now) == true, "the player is back: it ends")
    Presence.policy.idle = idle
    stopAll(p)
    -- A plan that has Meditation as a goal rests with it only up to that goal.
    local q = lifestyleSurvivor({sitting = false})
    q.meditation = 3
    start(q, "fitness,meditation=3|alternate")
    local second = firstSet(q)
    assert(until_(q, function() return second.stopped end, 200, 0))
    for _ = 1, 40 do frame(q, 0) end
    assert(count(q, "Meditation") == 0, "Meditation 3 is the plan's goal: no more as a rest")
    stopAll(q)
    restOn = false
end)

test("a retained Yoga turn does not put Meditation ahead of a Reloading entry that can run", function()
    reset()
    restOn = true
    local p = lifestyleSurvivor({sitting = false, endurance = 0.3})
    makeRevolver(p, 3)
    addRounds(p.inventory, "Base.Bullets38", 3)
    start(p, "yoga,fitness,reloading|alternate")
    plan(p).turn = {id = "yoga", startedAt = T.now}
    assert(until_(p, function() return p.rxp > 0 or count(p, "Meditation") > 0 end, 100, 0))
    assert(p.rxp > 0 and count(p, "Meditation") == 0, "Reloading, not Meditation")
    stopAll(p)
    restOn = false
end)

print("PASS " .. passes .. " exercise cases")
