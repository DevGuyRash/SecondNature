-- What Fitness and Strength assume of the installed game, read from its own files and run on its own action: the
-- installed FitnessExercises.lua, ISFitnessUI.lua's rules and ISFitnessAction.lua (loaded unchanged) over character and clock
-- doubles that behave as the game does where the action touches them (the endurance moodle levels of MoodleStat.ENDURANCE,
-- the game clock, the queue reset of ISBaseTimedAction:stop, Fitness:init()). Pass the game's media directory.
package.path = "mods/SecondNature/common/media/lua/client/?.lua;" .. package.path
next = nil
local media = assert(arg and arg[1], "Pass the installed game media directory")
local G = assert(loadfile("tests/exercise_game.lua"))()
local Exercise = require "AutoMindful/Exercise"
local Wants = require "AutoMindful/Wants"

local function read(path)
    local file = assert(io.open(media .. "/lua/" .. path, "rb"), path)
    local text = file:read("*a")
    file:close()
    return text
end
local passes = 0
local function test(name, fn) fn(); passes = passes + 1; print("PASS " .. name) end

-- Globals the game's Lua expects ---------------------------------------------------------------------------------------
local world = {queued = {}, resets = 0, clock = 1000000000, endurance = 1}
local function noop() end
MoodleType = {ENDURANCE = "endurance", HEAVY_LOAD = "heavyload", PAIN = "pain"}
Metabolics = {Fitness = "Fitness", FitnessHeavy = "FitnessHeavy"}
CharacterStat = {ENDURANCE = "ENDURANCE"}
function getText(key) return key end
function isClient() return false end
function isServer() return false end
function setGameSpeed() end
function emulateAnimEventOnce() end
function emulateAnimEvent() end
function getGameTime() return {getCalender = function() return {getTimeInMillis = function() return world.clock end} end} end
IdleState = {instance = function() return "idle" end}
FitnessState = {instance = function() return "fitness" end}
function instanceof(item, kind) return kind == "InventoryContainer" and item.inner ~= nil end
ISTimedActionQueue = {add = function(action) world.queued[#world.queued + 1] = action end,
    getTimedActionQueue = function() return {resetQueue = function() world.resets = world.resets + 1 end} end}
ISBaseTimedAction = {}
function ISBaseTimedAction:derive(name)
    local class = {Type = name}
    class.__index = class
    return setmetatable(class, {__index = self})
end
function ISBaseTimedAction.new(self, character) return setmetatable({character = character}, self) end
function ISBaseTimedAction:isStarted() return self.action and self.action:isStarted() end
function ISBaseTimedAction:stop() ISTimedActionQueue.getTimedActionQueue(self.character):resetQueue() end
function ISBaseTimedAction:perform() end
package.loaded["TimedActions/ISBaseTimedAction"] = true
ISUnequipAction = {new = function(_, p, item) return {Type = "ISUnequipAction", item = item} end}
ISWaitWhileGettingUp = {new = function() return {Type = "ISWaitWhileGettingUp"} end}
ISInventoryPaneContextMenu = {equipWeapon = function(item, primary, twoHands) world.queued[#world.queued + 1] = {Type = "equip", item = item, primary = primary, twoHands = twoHands} end}

-- The game's files, loaded unchanged ------------------------------------------------------------------------------------
local uiText = read("client/ISUI/ISFitnessUI.lua")
ISFitnessUI = {enduranceLevelThreshold = tonumber(uiText:match("ISFitnessUI%.enduranceLevelThreshold = (%d+)"))}
local actionText = read("shared/TimedActions/ISFitnessAction.lua")
assert(loadfile(media .. "/lua/shared/Definitions/FitnessExercises.lua"))()
assert(loadfile(media .. "/lua/shared/TimedActions/ISFitnessAction.lua"))()

local function character()
    local ch = {inventory = {items = {}}, variables = {}, state = "idle"}
    ch.fitness = G.fitness{
        endurance = {get = function() return world.endurance end, set = function(value) world.endurance = value end},
        addXp = function(perk, amount) world.xp[perk] = (world.xp[perk] or 0) + amount end,
        level = function() return 0 end}
    function ch:getFitness() return self.fitness end
    function ch:getMoodles() return {getMoodleLevel = function(_, kind) return kind == MoodleType.ENDURANCE and G.moodle(world.endurance) or 0 end} end
    function ch:getInventory()
        local list = self.inventory
        function list:getItems() return {size = function() return #list.items end, get = function(_, index) return list.items[index + 1] end} end
        return list
    end
    function ch:getPrimaryHandItem() return self.primary end
    function ch:getSecondaryHandItem() return self.secondary end
    function ch:getPlayerNum() return 0 end
    function ch:getStats() return {get = function() return world.endurance end} end
    function ch:getVehicle() return nil end
    function ch:isSitting() return self.sitting or false end
    function ch:isSittingOnFurniture() return false end
    function ch:isClimbing() return false end
    function ch:isAiming() return false end
    function ch:isSneaking() return false end
    function ch:pressedMovement() return self.moving or false end
    function ch:isCurrentState(state) return self.state == state end
    function ch:getCurrentState() return self.state end
    function ch:setVariable(name, value) self.variables[name] = value end
    function ch:SetVariable(name, value) self.variables[name] = value end
    function ch:clearVariable(name) self.variables[name] = nil end
    function ch:reportEvent() end
    function ch:setFitnessSpeed() end
    function ch:setMetabolicTarget() end
    function ch:updateHandEquips() end
    function ch:getModData() return {} end
    return ch
end
local function fresh(endurance)
    world.queued, world.resets, world.xp, world.endurance, world.clock = {}, 0, {}, endurance or 1, 1000000000
    return character()
end
-- The native side of an action: started once its start ran, stopped through the Lua stop.
local function begin(action)
    action.action = {started = true, isStarted = function(self) return self.started end, setUseProgressBar = noop,
        forceStop = function() action:stop(); action.stopped = true end}
    action:start()
end

-- The game's numbers, checked against its files ----------------------------------------------------------------------------

test("the exercises, rep periods and endurance rules the tests and the mod use are the installed game's", function()
    -- ISFitnessUI.enduranceLevelThreshold and the other start rules the panel enforces.
    assert(ISFitnessUI.enduranceLevelThreshold == G.threshold, tostring(ISFitnessUI.enduranceLevelThreshold))
    assert(uiText:find("getMoodleLevel(MoodleType.HEAVY_LOAD) > 2", 1, true), "heavy load above 2 stops it")
    assert(uiText:find("getMoodleLevel(MoodleType.PAIN) > 3", 1, true), "pain above 3 stops it")
    assert(actionText:find("getMoodleLevel(MoodleType.ENDURANCE) > ISFitnessUI.enduranceLevelThreshold", 1, true), "the action ends above the threshold")
    for kind, def in pairs(G.exercises) do
        local game = FitnessExercises.exercisesType[kind]
        assert(game, kind .. " is in the game")
        assert(game.stiffness == def.stiffness and game.item == def.item and game.prop == def.prop and game.xpMod == def.xpMod
            and game.metabolics == Metabolics[def.metabolics], kind .. " as the game declares it")
    end
    -- serverStart's periods, read from the file: "if self.exeDataType == "squats" then period = 3000;".
    local periods = {}
    for kind, period in actionText:gmatch('exeDataType == "(%w+)" then%s*period = (%d+)') do periods[kind] = tonumber(period) end
    for kind, period in pairs(G.period) do assert(periods[kind] == period, kind .. " period " .. tostring(periods[kind])) end
    for kind, period in pairs(periods) do assert(Exercise.period[kind] == period, "the mod knows " .. kind) end
    -- What the mod computes from the installed definitions is the hand-worked XP and endurance of a rep.
    for kind, perks in pairs(G.xpPerRep) do
        local def = FitnessExercises.exercisesType[kind]
        for perk, xp in pairs(perks) do assert(math.abs(Exercise.xpPerRep(def, perk) - xp) < 1e-9, kind .. " " .. perk) end
        assert(math.abs(Exercise.costPerRep(def) - G.enduranceCost(kind)) < 1e-12, kind .. " endurance")
    end
    assert(Exercise.xpPerRep(FitnessExercises.exercisesType.squats, "Strength") == 0, "squats give no Strength")
    -- Weights are found by the type the game's exercise names.
    assert(Wants.get("dumbbell").match(nil, {getFullType = function() return FitnessExercises.exercisesType.dumbbellpress.item end})
        and Wants.get("barbell").match(nil, {getFullType = function() return FitnessExercises.exercisesType.barbellcurl.item end}))
end)

-- The installed action, made and run by the mod's own queue ---------------------------------------------------------------------

local function squatsSet(ch)
    local spec = {entry = "fitness", perk = "Fitness", kind = "squats", label = "Squats"}
    local method = Exercise.method(spec)
    local ctx = {player = ch, level = 0, cache = {}}
    local setup = method.choose(ctx)
    assert(setup, "squats need nothing")
    local step = method.step(ctx, setup)
    step.queue()
    return step
end

test("the mod queues the game's own action, which starts at moodle 2 or less and ends itself at 3", function()
    local ch = fresh(1)
    local step = squatsSet(ch)
    assert(step.phase == "fitness" and step.unitMs == 3000, "its phase is the entry, its unit a squat's period: " .. tostring(step.phase) .. " " .. tostring(step.unitMs))
    assert(#world.queued == 1 and world.queued[1].Type == "ISFitnessAction", "nothing but the action: " .. #world.queued)
    local action = world.queued[1]
    assert(ch.fitness.inited, "Fitness:init() ran before the action was made: the panel does it when it opens")
    assert(action.exercise == "squats" and action.exeData == FitnessExercises.exercisesType.squats and action.exeDataType == "squats")
    -- startMS and endMS: 60 in-game minutes.
    assert(action.endMS - action.startMS == 60 * 60000, "timeToExe is in game minutes: " .. (action.endMS - action.startMS))
    -- The game's start rule: moodle 2 or less. (The plan itself starts at 1 or less.)
    for _, row in ipairs({{1, true}, {0.6, true}, {0.5, true}, {0.26, true}, {0.25, false}, {0.1, false}}) do
        world.endurance = row[1]
        assert(action:isValidStart() == row[2], "endurance " .. row[1] .. " moodle " .. G.moodle(row[1]))
    end
    world.endurance = 1
    begin(action)
    local reps = 0
    while not action.stopped and reps < 200 do
        reps = reps + 1
        action:animEvent("ActiveAnimLooped", "")
        action:update()
    end
    assert(action.stopped and world.resets == 1, "the action ended itself and reset the queue")
    assert(reps == 50 or reps == 51, "0.75 of the bar at 0.015 a rep: " .. reps)
    assert(G.moodle(world.endurance) == 3 and world.endurance <= 0.25, "ended at moodle 3: " .. world.endurance)
    assert(world.xp.Fitness == reps * 4 and world.xp.Strength == nil, "4 Fitness XP a squat, no Strength: " .. tostring(world.xp.Fitness))
    assert(ch.variables.ExerciseEnded == true, "the game marks the exercise ended")
    -- What the mod saw of it, for the Runner: progress moves each rep, the units are reps, and it counts as having run.
    assert(step.progress() == math.floor(0.015 * reps * 1000 + 0.5) and step.units() == reps and step.settled(), "progress " .. step.progress() .. " units " .. step.units())
end)

test("with endurance never running out the action ends at its 60 in-game minutes, and a movement key ends it too", function()
    local ch = fresh(1)
    squatsSet(ch)
    local action = world.queued[1]
    begin(action)
    world.clock = action.startMS + 59 * 60000
    action:update()
    assert(not action.stopped, "59 minutes in: still going")
    world.clock = action.startMS + 60 * 60000 + 1
    action:update()
    assert(action.stopped, "past 60 minutes: ended")
    ch = fresh(1)
    squatsSet(ch)
    action = world.queued[1]
    begin(action)
    ch.moving = true
    action:update()
    assert(action.stopped, "the player's movement key ends it")
end)

test("without Fitness:init() the game has no exercise to run: the double fails as the game would, so the mod must call it", function()
    local ch = fresh(1)
    ch.fitness.inited = false
    local action = ISFitnessAction:new(ch, "squats", 60, FitnessExercises.exercisesType.squats, "squats")
    begin(action)
    assert(not pcall(function() action:animEvent("ActiveAnimLooped", "") end), "no current exercise without init()")
end)

test("a weight exercise equips the weight as the panel does, and the unarmed ones put the hands away first", function()
    local ch = fresh(1)
    local bell = {fullType = "Base.DumbBell", getFullType = function() return "Base.DumbBell" end, getID = function() return 7 end}
    ch.inventory.items[1] = bell
    function bell:getContainer() return ch.inventory end
    local method = Exercise.method{entry = "strength", perk = "Strength", kind = "dumbbellpress", label = "Dumbbell press", weight = "dumbbell"}
    local ctx = {player = ch, level = 0, cache = {}}
    local setup = method.choose(ctx)
    assert(setup and setup.item == bell and #setup.gather == 0, "the dumbbell in the main inventory is used as it lies")
    method.step(ctx, setup).queue()
    assert(world.queued[1].Type == "equip" and world.queued[1].item == bell and world.queued[1].primary and not world.queued[1].twoHands,
        "a dumbbell goes in the primary hand (prop switch)")
    assert(world.queued[#world.queued].Type == "ISFitnessAction" and world.queued[#world.queued].exercise == "dumbbellpress")
    local barbell = Exercise.method{entry = "strength", perk = "Strength", kind = "barbellcurl", label = "Barbell curl", weight = "barbell"}
    world.queued = {}
    ch.inventory.items[1] = {fullType = "Base.BarBell", getFullType = function() return "Base.BarBell" end, getID = function() return 8 end}
    ch.inventory.items[1].getContainer = function() return ch.inventory end
    local barSetup = barbell.choose(ctx)
    barbell.step(ctx, barSetup).queue()
    assert(world.queued[1].Type == "equip" and world.queued[1].twoHands == true, "a barbell is held in both hands (prop twohands)")
    -- Empty hands for push-ups: what is held is unequipped, once for a two-handed item.
    world.queued = {}
    local axe = {getID = function() return 9 end}
    ch.primary, ch.secondary = axe, axe
    local pushups = Exercise.method{entry = "strength", perk = "Strength", kind = "pushups", label = "Push-ups"}
    pushups.step(ctx, pushups.choose(ctx)).queue()
    assert(world.queued[1].Type == "ISUnequipAction" and world.queued[2].Type == "ISFitnessAction", "the axe is put away once, then the set")
end)

print("PASS " .. passes .. " stock exercise cases")
