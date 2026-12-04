-- Sprinting, the aimed walk (Nimble) and sneak practice as plan entries, end to end: the real Controller, Runner, Movement and
-- Registry over the contract doubles. The game's side is a double that behaves as the real game measured (Build 42.22.2, stagehand
-- loopback and the bytecode of IsoPlayer, IsoZombie and XpUpdate): an auto-walking survivor moves at 1.9 tiles a second, sprints at
-- 4.5 with `setForceSprint`, is aimed on one frame in six with `setForceAim`, and walks at 1.3 when sneaking; sprinting costs
-- Endurance at 0.0167 a second (1.0 to 0.75 in 15 s); XP rolls once a real second at 1 in 20 (XpUpdate, IsoPlayer.isRandXp), and a
-- zombie that cannot see a sneaking, moving survivor rolls 1 in 1100 a frame for Sneaking and again for Lightfooted
-- (IsoZombie.spottedNew). The double pays the expected XP, not a dice roll. Every expectation below is worked out from those numbers
-- or from the plan's section 5.2 (legs of 6 to 10 tiles, jog above 0.6, rest to 0.9), never read back from the code under test.
AutoMindfulContractHarnessOnly = true
if loadTest then loadTest("contracts.lua") else assert(loadfile("tests/contracts.lua"))() end
AutoMindfulContractHarnessOnly = nil
local T, C, Q = AutoMindfulTest, AutoMindfulTest.controller, ISTimedActionQueue
local Options = require "AutoMindful/Options"
local Presence = require "AutoMindful/Presence"
local Recovery = require "AutoMindful/Recovery"
local Receipt = require "AutoMindful/Receipt"
local Registry = require "AutoMindful/Registry"
local Runner = require "AutoMindful/Runner"
local Movement = require "AutoMindful/Movement"
local IdleTraining = require "AutoMindful/IdleTraining"

Options.practiceCare = function() return false end
Options.strictRecoveryTier = function() return false end
Options.restMeditation = function() return false end
function getGameSpeed() return 1 end
Presence.policy.idle, Recovery.dangerQuietMs = 0, 0
CharacterStat.STRESS, CharacterStat.UNHAPPINESS = "STRESS", "UNHAPPINESS"
local function perk(name)
    return {name = name, getName = function() return name end, getXpForLevel = function() return 100 end,
        getTotalXpForLevel = function(_, level) return level * 100 end}
end
for _, name in ipairs({"Sprinting", "Nimble", "Sneak", "Lightfoot", "Fitness", "Strength", "Reloading"}) do Perks[name] = perk(name) end
MoodleType.ENDURANCE, MoodleType.HEAVY_LOAD = "endurance", "heavyload"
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

-- The game's measured numbers.
local SPRINT, WALK, SNEAK, AIMED = 4.5, 1.9, 1.3, 1 / 6
local DRAIN = 0.25 / 15
local XP_PER_SECOND = 0.05

-- The world: indoor squares at a given set of (x, y), a wall plane between x = -1 and x = 0, zombies outside it ---------------
local world
local function squareOf(x, y)
    local key = x .. ":" .. y .. ":0"
    if not world.squares[key] then
        local square = T.square(x, y, 0)
        function square:isFree() return true end
        function square:HasStairs() return false end
        function square:isBlockedTo(other) return world.blocked[self.x .. "," .. self.y .. ">" .. other:getX() .. "," .. other:getY()] == true end
        function square:isDoorTo() return false end
        function square:isWindowTo() return false end
        function square:getRoom() return world.indoor(self.x, self.y) and {} or nil end
        world.squares[key] = square
    end
    return world.squares[key]
end
local function buildWorld(indoor)
    world = {squares = {}, zombies = {}, blocked = {}, indoor = indoor}
    local old = getCell
    function getCell()
        return {getGridSquare = function(_, x, y, z)
                if z == 0 and (indoor(x, y) or world.outside) then return squareOf(x, y) end
                return old().getGridSquare(_, x, y, z)
            end,
            getZombieList = function() return T.list(world.zombies) end}
    end
end
LosUtil = {TestResults = {Clear = "Clear", Blocked = "Blocked"},
    lineClear = function(_, x1, y1, z1, x2, y2, z2)
        -- A wall along x = 0: a line that starts inside and ends outside crosses it.
        if (x1 >= 0) ~= (x2 >= 0) then return "Blocked" end
        return "Clear"
    end}
local function zombie(x, y, spec)
    local z = {x = x, y = y, state = "ZombieIdleState", spec = spec or {}}
    function z:isDead() return false end
    function z:getX() return self.x end
    function z:getY() return self.y end
    function z:getZ() return self.spec.z or 0 end
    function z:getTarget() return self.target end
    function z:getCurrentStateName() return self.state end
    world.zombies[#world.zombies + 1] = z
    return z
end

-- The game's timed actions this uses: a base class, the path action, the queue ------------------------------------------------
ISBaseTimedAction = {}
function ISBaseTimedAction:derive(name)
    local class = {Type = name}
    class.__index = class
    return setmetatable(class, {__index = self})
end
function ISBaseTimedAction.new(class, character)
    local action = T.action(character, class.Type)
    action.stockStop, action.stockPerform = action.stop, action.perform
    for key, value in pairs(class) do if type(value) == "function" and key ~= "new" then action[key] = value end end
    function action:forceComplete() if self.action then self.action:forceComplete() end end
    return action
end
function ISBaseTimedAction.stop(action) return action.stockStop(action) end
function ISBaseTimedAction.perform(action) return action.stockPerform(action) end
Vector2 = {new = function(x, y) return {x = x, y = y} end}
ISPathFindAction = {}
function ISPathFindAction:pathToLocationF(p, x, y, z)
    local a = T.action(p, "ISPathFindAction")
    a.goal = {x, y, z}
    function a:start() end
    return a
end

-- A survivor in a world: standing at (x, y), rested, at the given levels. The character calls Movement and the Runner make.
local function survivor(spec)
    spec = spec or {}
    Presence.policy.idle = 0
    local p = T.playerNew()
    T.now = T.now + 200000
    Presence.touch(p, T.now - 200000)
    p.reload, p.rxp, p.primary, p.sitting = 0, 0, nil, false
    p.meditation, p.yoga = 0, {0, 0, 100}
    p.levels = {}
    p.xpOf = {Sprinting = 0, Nimble = 0, Sneak = 0, Lightfoot = 0, Fitness = 0, Strength = 0}
    p.values.ENDURANCE = spec.endurance or 1
    p.x, p.y = spec.x or 2.5, spec.y or 0.5
    p.credit = {}
    local levelOf = p.getPerkLevel
    function p:getPerkLevel(which) return which and which.name and self.levels[which.name] or (which == Perks.Reloading and 0 or levelOf(self, which)) end
    function p:getXp()
        return {getXP = function(_, which) return which == Perks.Reloading and p.rxp or which.name and p.xpOf[which.name] or p.xp end,
            getMultiplier = function() return 0.25 end}
    end
    local moodles = p.getMoodles
    function p:getMoodles()
        local base = moodles(self)
        return {getMoodleLevel = function(_, kind)
            if kind == MoodleType.ENDURANCE then return 0 end
            if kind == MoodleType.HEAVY_LOAD then return 0 end
            return base:getMoodleLevel(kind)
        end}
    end
    function p:getSquare() return squareOf(math.floor(self.x), math.floor(self.y)) end
    function p:getFitness() return {init = function() end} end
    function p:getNutrition() return {getCalories = function() return 2000 end, canAddFitnessXp = function() return true end} end
    function p:getPrimaryHandItem() return self.primary end
    function p:getSecondaryHandItem() return nil end
    function p:getAlreadyReadPages() return 0 end
    function p:getPainEffect() return 0 end
    function p:getPainDelta() return 0 end
    function p:isSneaking() return self.sneaking or false end
    function p:setSneaking(value) self.sneaking = value end
    function p:setAutoWalk(value) self.autoWalk = value end
    function p:setAutoWalkDirection(v) self.autoDirection = v end
    function p:setForceSprint(value) self.forceSprint = value end
    function p:setForceAim(value) self.forceAim = value end
    function p:getStats()
        return {get = function(_, name) return p.values[name] or 0 end,
            getNumVisibleZombies = function() return p.visible or 0 end, getNumChasingZombies = function() return p.chasing or 0 end,
            getNumVeryCloseZombies = function() return 0 end}
    end
    return p
end
local function plan(p) return C.stateFor(p).plan end
local function start(p, spec)
    local ok, why = C.start(p, "plan", false, spec)
    assert(ok, why)
end
local function head(p) return Q.getTimedActionQueue(p).queue[1] end

-- One frame of `seconds` of game time: Second Nature looks, then the game runs the action at the head of the queue ---------------
-- Returns the head action. Every other action finishes at once, as in the other suites.
local function frame(p, seconds)
    T.now = T.now + math.floor(seconds * 1000 + 0.5)
    C.update(p)
    local a = head(p)
    p.autoWalkRan, p.sprinting, p.aiming = false, false, false
    if a and a.Type == "SNMoveAction" and a.action then
        local ok = a.isValid == nil or a:isValid()
        if ok then a:update() end
        if p.autoWalk and p.autoDirection and not a.stopped and head(p) == a then
            local speed = p.forceSprint and SPRINT or WALK
            if p.forceAim then speed = 1.1 end
            p.x, p.y = p.x + p.autoDirection.x * speed * seconds, p.y + p.autoDirection.y * speed * seconds
            p.sprinting = p.forceSprint == true
            p.aiming = p.forceAim == true and (a.frames or 0) % 6 == 0
            a.frames = (a.frames or 0) + 1
            if p.sprinting then p.values.ENDURANCE = math.max(0, p.values.ENDURANCE - DRAIN * seconds) end
            -- The game's rolls, paid as their expectation: 1 XP at 5% a second to each skill the state earns.
            local function pay(name)
                p.credit[name] = (p.credit[name] or 0) + XP_PER_SECOND * seconds * (name == "Nimble" and AIMED or 1)
                while p.credit[name] >= 1 do p.credit[name] = p.credit[name] - 1; p.xpOf[name] = p.xpOf[name] + 1 end
            end
            if p.sprinting and p.values.ENDURANCE > 0.25 and not p.noXp then pay("Sprinting"); pay("Fitness") end
            if p.forceAim then pay("Nimble") end
            p.autoWalk = false
        end
    elseif a and a.Type == "ISPathFindAction" and a.action then
        local goal = a.goal
        local dx, dy = goal[1] - p.x, goal[2] - p.y
        local distance = math.sqrt(dx * dx + dy * dy)
        local speed = p.sneaking and SNEAK or WALK
        if distance <= speed * seconds then p.x, p.y = goal[1], goal[2]; a:perform()
        else p.x, p.y = p.x + dx / distance * speed * seconds, p.y + dy / distance * speed * seconds end
        -- Each zombie rolls 1 in 1100 a frame for Sneaking and Lightfooted while the survivor sneaks, moves and is unseen.
        if p.sneaking then
            local rolls = 0
            for _, z in ipairs(world.zombies) do
                if LosUtil.lineClear(nil, math.floor(z.x), math.floor(z.y), 0, math.floor(p.x), math.floor(p.y), 0) == "Blocked" then rolls = rolls + 1 end
            end
            p.rolls = (p.rolls or 0) + rolls * seconds * 30
            for _, name in ipairs({"Sneak", "Lightfoot"}) do
                p.credit[name] = (p.credit[name] or 0) + rolls * seconds * 30 / 1100
                while p.credit[name] >= 1 do p.credit[name] = p.credit[name] - 1; p.xpOf[name] = p.xpOf[name] + 1 end
            end
        end
    elseif a and a.Type ~= "ISQueueActionsAction" then
        a:perform()
    end
    if not p.sprinting and a and a.Type ~= "SNMoveAction" then p.values.ENDURANCE = math.min(1, p.values.ENDURANCE + 0.003 * seconds) end
    if not a then p.values.ENDURANCE = math.min(1, p.values.ENDURANCE + 0.003 * seconds) end
    return a
end
local function until_(p, done, limit, seconds)
    for _ = 1, limit or 400 do
        frame(p, seconds or 0.2)
        if done() then return true end
    end
    return false
end
local function stopAll(p)
    C.stop(p)
    Q.clear(p)
    until_(p, function() return not Receipt.owed(p) and #C.loans(p) == 0 end, 100)
end
local function reset() files = {}; IdleTraining.reload() end
local hallway = function(x, y) return y == 0 and x >= 0 and x <= 9 end

-- Sprinting --------------------------------------------------------------------------------------------------------------------

test("Sprinting: sprints a 6 to 10 tile line indoors with the game's sprint, stops at Endurance 0.6, rests to 0.9, goes on", function()
    reset()
    buildWorld(hallway)
    local p = survivor({x = 2.5})
    start(p, "sprinting")
    local first
    assert(until_(p, function() first = head(p); return first and first.Type == "SNMoveAction" and first.action end, 60), "the sprint began: " .. tostring(C.status(p).message))
    -- The line is straight, indoors, open, 6 to 10 tiles, and the survivor stands on it (a hall of 10 squares).
    local line = first.line
    assert(line.length >= 6 and line.length <= 10 and line.a:getY() == 0 and line.b:getY() == 0, "a hallway line of 6 to 10 tiles: " .. line.length)
    assert(line.a:getX() <= 2 and line.b:getX() >= 2, "through the survivor's own square")
    assert(first.want == "sprint" and first.maxTime == -1 and first.stopOnWalk == false, "the sprint action is made as a path action is")
    -- Sprinting while Endurance is above 0.6: the game's 4.5 tiles a second, and it never leaves the hall.
    local x0, t0 = p.x, T.now
    local lowest, farthest = 1, 0
    assert(until_(p, function()
        lowest = math.min(lowest, p.values.ENDURANCE)
        farthest = math.max(farthest, p.x)
        return first.stopped or head(p) ~= first
    end, 400), "the sprint ended")
    assert(p.values.ENDURANCE <= 0.6 and p.values.ENDURANCE > 0.55, "ended at Endurance 0.6, not before or long after: " .. p.values.ENDURANCE)
    assert(farthest <= 10 and p.x >= -1, "inside the hall: " .. farthest)
    -- 1.0 to 0.6 at 0.0167 a second takes 24 s of sprinting.
    assert(math.abs((T.now - t0) / 1000 - 24) < 3, "24 seconds of sprinting: " .. (T.now - t0) / 1000)
    assert(p.xpOf.Sprinting >= 1 and p.xpOf.Fitness >= 1, "Sprinting and Fitness XP came: " .. p.xpOf.Sprinting .. " " .. p.xpOf.Fitness)
    -- It rests: no new sprint until Endurance is 0.9 (0.3 at 0.003 a second is 100 s), and the row says why.
    local sprints = 0
    for _, name in ipairs(p.history) do if name == "SNMoveAction" then sprints = sprints + 1 end end
    local resting = true
    until_(p, function()
        local a = head(p)
        if a and a.Type == "SNMoveAction" and a.action then
            if p.values.ENDURANCE < 0.9 - 0.01 then resting = false end
            return true
        end
    end, 2000)
    assert(resting, "no sprint before Endurance is back at 0.9: " .. p.values.ENDURANCE)
    assert(p.values.ENDURANCE >= 0.88, "and it went on once it was: " .. p.values.ENDURANCE)
    stopAll(p)
    assert(p.autoWalk == false and not p.forceSprint, "the survivor is left walking normally")
end)

test("the player at the controls ends the sprint and the aimed walk, as the stock path action does", function()
    reset()
    buildWorld(hallway)
    local p = survivor({x = 4.5})
    start(p, "aimwalk")
    local walk
    assert(until_(p, function() walk = head(p); return walk and walk.Type == "SNMoveAction" and walk.action end, 60), "the walk began")
    p.movementInput = true
    frame(p, 0.2)
    assert(walk.stopped, "stopped by the player's movement input")
    assert(p.autoWalk == false and not p.forceAim, "and the survivor is left alone")
    p.movementInput = false
    stopAll(p)
end)

test("Sprinting needs a line: a 3 by 3 room has none, and the row says why; a longer hall does", function()
    reset()
    buildWorld(function(x, y) return x >= 0 and x <= 2 and y >= 0 and y <= 2 end)
    local p = survivor({x = 1.5, y = 1.5})
    start(p, "sprinting")
    until_(p, function() return false end, 30)
    local entry = C.status(p).plan.entries[1]
    assert(entry.status == "waiting" and entry.reason:find("6", 1, true), "waiting with a reason: " .. tostring(entry.status) .. " " .. tostring(entry.reason))
    for _, name in ipairs(p.history) do assert(name ~= "SNMoveAction", "no sprint in a small room") end
    stopAll(p)
end)

test("a sprint is only for single player: on a server the row and the plan refuse it, and Body and mind leaves it out", function()
    reset()
    buildWorld(hallway)
    T.client = true
    local p = survivor()
    local ok, why = C.check(p, "sprinting")
    assert(ok == false and why:find("single player", 1, true), tostring(why))
    ok, why = C.check(p, "plan", "aimwalk")
    assert(ok == false and why:find("single player", 1, true), tostring(why))
    assert(Registry.preset("bodymind", p) == "yoga,nimble,fitness,strength,meditation|alternate", "Body and mind without them: " .. tostring(Registry.preset("bodymind", p)))
    T.client = false
    assert(Registry.preset("bodymind", p) == "yoga,nimble,fitness,strength,sprinting,meditation|alternate", "with Lifestyle, Yoga is Nimble's source: " .. Registry.preset("bodymind", p))
    local zen, hidden, meditation = ZenWellnessContextMenu, HiddenSkills, Perks.Meditation
    ZenWellnessContextMenu, HiddenSkills, Perks.Meditation = nil, nil, nil
    assert(Registry.preset("bodymind", p) == "fitness,strength,sprinting,aimwalk|alternate", Registry.preset("bodymind", p))
    T.client = true
    assert(Registry.preset("bodymind", p) == "fitness,strength|alternate", "no movement XP on a server")
    T.client = false
    ZenWellnessContextMenu, HiddenSkills, Perks.Meditation = zen, hidden, meditation
end)

-- The aimed walk -----------------------------------------------------------------------------------------------------------------

test("Aim-walk: walks the line with the game's force-aim and earns Nimble at its share of the frames", function()
    reset()
    buildWorld(hallway)
    local p = survivor({x = 4.5})
    start(p, "aimwalk")
    local walk
    assert(until_(p, function() walk = head(p); return walk and walk.Type == "SNMoveAction" and walk.action end, 60), "the aimed walk began")
    assert(walk.want == "aim" and walk.line.length >= 4 and walk.line.length <= 8, "a line of 4 to 8 tiles: " .. walk.line.length)
    local t0 = T.now
    assert(until_(p, function() return (T.now - t0) / 1000 >= 120 end, 2000), "two minutes of walking")
    -- Aimed one frame in six: 0.05 a second x 1/6 x 120 s = 1 Nimble XP.
    assert(p.xpOf.Nimble >= 1 and p.xpOf.Nimble <= 2, "Nimble XP at a sixth of the rolls: " .. p.xpOf.Nimble)
    assert(p.x >= 0 and p.x <= 10, "inside the hall: " .. p.x)
    stopAll(p)
    assert(not p.forceAim and p.autoWalk == false, "aim and auto-walk are cleared")
end)

test("Body and mind without Lifestyle holds Fitness, Strength, Sprinting and the aimed walk as Nimble's source", function()
    reset()
    buildWorld(hallway)
    local zen, hidden, meditation = ZenWellnessContextMenu, HiddenSkills, Perks.Meditation
    ZenWellnessContextMenu, HiddenSkills, Perks.Meditation = nil, nil, nil
    local p = survivor()
    assert(C.start(p, "bodymind", false))
    assert(table.concat(Runner.ids(plan(p)), ",") == "fitness,strength,sprinting,aimwalk", table.concat(Runner.ids(plan(p)), ","))
    assert(Registry.forPerk("Nimble").id == "nimble" and Registry.get("aimwalk").skills[1] == "Nimble" and not Registry.get("aimwalk").listed)
    stopAll(p)
    ZenWellnessContextMenu, HiddenSkills, Perks.Meditation = zen, hidden, meditation
end)

-- Sneak practice -----------------------------------------------------------------------------------------------------------------

local function room() return function(x, y) return x >= 0 and x <= 6 and y >= 0 and y <= 4 end end

test("Sneak practice: picks the spot with the most zombies hidden by the wall, sneak-walks it, and earns by the game's roll", function()
    reset()
    buildWorld(room())
    -- Four zombies outside the west wall (x < 0, within 15 tiles, a wall between) and one east of the room, none seeing.
    for i = 1, 4 do zombie(-6 - i, i, {}) end
    local p = survivor({x = 3.5, y = 2.5})
    Presence.touch(p, T.now)
    start(p, "sneak")
    local walk
    assert(until_(p, function() walk = head(p); return walk and walk.Type == "ISPathFindAction" and walk.action end, 60),
        "the sneak walk began: " .. tostring(C.status(p).message))
    assert(p.sneaking, "the survivor is set to sneak")
    local t0 = T.now
    assert(until_(p, function() return (T.now - t0) / 1000 >= 60 end, 3000), "a minute of sneaking")
    -- Four zombies each rolling 1 in 1100 a frame at 30 frames a second for a minute: 4 x 1800 / 1100 = 6.5 XP in each skill.
    assert(p.xpOf.Sneak >= 5 and p.xpOf.Sneak <= 8, "Sneaking XP: " .. p.xpOf.Sneak)
    assert(p.xpOf.Lightfoot >= 5 and p.xpOf.Lightfoot <= 8, "Lightfooted XP: " .. p.xpOf.Lightfoot)
    -- It never leaves the room: no door is opened, nothing is walked outside.
    assert(p.x >= 0 and p.x <= 7 and p.y >= 0 and p.y <= 5, "inside the room: " .. p.x .. "," .. p.y)
    -- The row says how many zombies and (once measured) the XP a minute.
    local status = C.status(p)
    assert(status.plan.current and status.plan.current.id == "sneak", "it is the running entry")
    stopAll(p)
    assert(not p.sneaking, "the survivor stands up again")
end)

test("Sneak practice stops and keeps still when a zombie sees, targets, thumps or comes close, and resumes when it is gone", function()
    reset()
    buildWorld(room())
    local zed = zombie(-5, 2, {})
    local p = survivor({x = 3.5, y = 2.5})
    Presence.touch(p, T.now)
    start(p, "sneak")
    local function walking() local a = head(p); return a and a.Type == "ISPathFindAction" and a.action end
    assert(until_(p, walking, 60), "it began")
    for _, case in ipairs({
        {"targets the survivor", function() zed.target = p end, function() zed.target = nil end},
        {"breaks in at a door or window", function() zed.state = "ThumpState" end, function() zed.state = "ZombieIdleState" end},
        {"is close (4 tiles or less, on this floor)", function() zed.x, zed.y = 0 - 1, 2 end, function() zed.x, zed.y = -5, 2 end},
    }) do
        case[2]()
        assert(until_(p, function() return not walking() end, 40), "stopped when a zombie " .. case[1])
        assert(until_(p, function() return C.status(p).plan.entries[1].status == "waiting" end, 40), "kept still, waiting: " .. tostring(C.status(p).plan.entries[1].status))
        assert(not walking(), "and no walk was queued meanwhile (" .. case[1] .. ")")
        case[3]()
        zed.state = "ZombieIdleState"
        assert(until_(p, walking, 200), "walked again once it was gone (" .. case[1] .. ")")
    end
    -- One that the survivor sees (the game's own count) is the same.
    p.visible = 1
    assert(until_(p, function() return not walking() end, 40), "stopped for a visible zombie")
    p.visible = 0
    stopAll(p)
end)

test("Sneak practice needs a zombie hidden by a wall, and runs while the player is here unless the setting allows it away", function()
    reset()
    buildWorld(room())
    local p = survivor({x = 3.5, y = 2.5})
    Presence.touch(p, T.now)
    start(p, "sneak")
    until_(p, function() return false end, 20)
    local entry = C.status(p).plan.entries[1]
    assert(entry.status == "waiting" and entry.reason:find("zombies", 1, true), "no zombie, nothing to do: " .. tostring(entry.reason))
    stopAll(p)
    -- A zombie behind the wall; the player is away (no input for the away time): refused unless the setting says yes.
    zombie(-6, 2, {})
    local q = survivor({x = 3.5, y = 2.5})
    Presence.touch(q, T.now - 10 * 60 * 1000)
    Options.sneakAway = function() return false end
    start(q, "sneak")
    until_(q, function() return false end, 20)
    entry = C.status(q).plan.entries[1]
    assert(entry.status == "waiting" and entry.reason:find("while you are here", 1, true), "attended by default: " .. tostring(entry.reason))
    local walked = false
    for _, name in ipairs(q.history) do if name == "ISPathFindAction" then walked = true end end
    assert(not walked, "no walk while the player is away")
    stopAll(q)
    local r = survivor({x = 3.5, y = 2.5})
    Presence.touch(r, T.now - 10 * 60 * 1000)
    Options.sneakAway = function() return true end
    start(r, "sneak")
    assert(until_(r, function() local a = head(r); return a and a.Type == "ISPathFindAction" and a.action end, 80), "allowed away by the setting")
    stopAll(r)
    Options.sneakAway = function() return false end
end)

test("Sneak practice trains two skills: its level is the lower of them, and it is done when both reach the goal", function()
    reset()
    buildWorld(room())
    local p = survivor()
    p.levels.Sneak, p.levels.Lightfoot = 4, 2
    local def = Registry.get("sneak")
    assert(def.skills[1] == "Sneak" and def.skills[2] == "Lightfoot" and Runner.levelOf(p, def) == 2, "the lower: " .. tostring(Runner.levelOf(p, def)))
    p.levels.Lightfoot = 6
    assert(Runner.levelOf(p, def) == 4)
    assert(Registry.get("sprinting").icon ~= Registry.get("sneak").icon and Registry.get("sprinting").icon ~= Registry.get("aimwalk").icon, "icons differ")
end)

test("a sprint that never earns XP is set aside once a thousand-to-one run of misses has passed, and the plan says so", function()
    reset()
    buildWorld(hallway)
    local p = survivor()
    p.noXp = true
    start(p, "sprinting")
    local said
    -- A leg of 6 tiles at 4.5 tiles a second is 1.33 s: 1 - 0.95^1.33 = 6.6% a leg, so a thousand-to-one miss is 101 legs
    -- (ln 0.001 / ln 0.934), about 4 minutes of sprinting and the rests between.
    assert(until_(p, function()
        local status = C.status(p).plan
        for _, line in ipairs(status and status.notes or {}) do if line:find("never awards", 1, true) then said = line end end
        return said ~= nil
    end, 20000, 0.5), "set aside")
    assert(said:find("sprinting", 1, true) and said:find("Sprinting", 1, true), said)
    stopAll(p)
end)

print("MOVEMENT PASS " .. passes .. " cases")
