-- Sprinting and the aimed walk (Nimble) as plan entries, end to end: the real Controller, Runner, Movement and Registry over the
-- contract doubles. The game's side is a double that behaves as the real game measured (Build 42.22.2, stagehand loopback and
-- single player, and the bytecode of IsoPlayer and XpUpdate): an auto-walking survivor moves at 1.9 tiles a second, runs at 3.3
-- with `setForceRun` (IsRunning() true on every frame for three minutes) and is aimed on one frame in six with `setForceAim`;
-- running costs Endurance at 0.0025 a second (1.0 to 0.57 in 183 s); XP rolls once a real second at 1 in 20 while Endurance is above
-- the game's warning of 0.5 (XpUpdate, IsoPlayer.isRandXp). The double pays the expected XP, not a dice roll. Every expectation
-- below is worked out from those numbers or from the plan's section 5.2 (legs of 6 to 10 tiles), never read back from the code
-- under test.
SecondNatureContractHarnessOnly = true
if loadTest then loadTest("autopilot/contracts.lua") else assert(loadfile("tests/autopilot/contracts.lua"))() end
SecondNatureContractHarnessOnly = nil
local T, C, Q = SecondNatureTest, SecondNatureTest.controller, ISTimedActionQueue
local Options = require "SecondNature/Autopilot/Options"
local Presence = SecondNatureTest.presence
local Recovery = require "SecondNature/Autopilot/Recovery"
local Receipt = require "SecondNature/Autopilot/Receipt"
local Registry = require "SecondNature/Autopilot/Registry"
local Runner = require "SecondNature/Autopilot/Runner"
local Movement = require "SecondNature/Autopilot/Movement"
local IdleTraining = require "SecondNature/Autopilot/IdleTraining"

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
for _, name in ipairs({"Sprinting", "Nimble", "Fitness", "Strength", "Reloading"}) do Perks[name] = perk(name) end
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
local RUN, WALK, AIMED = 3.3, 1.9, 1 / 6
local DRAIN = 0.0025
local XP_PER_SECOND = 0.05

-- The world: indoor squares at a given set of (x, y) ---------------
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
        function square:TreatAsSolidFloor() return not (world.noFloor and world.noFloor[self.x .. "," .. self.y]) end
        function square:haveFire() return world.fire ~= nil and world.fire[self.x .. "," .. self.y] == true end
        function square:getRoom() return world.indoor(self.x, self.y) and {} or nil end
        world.squares[key] = square
    end
    return world.squares[key]
end
local function buildWorld(indoor)
    world = {squares = {}, blocked = {}, indoor = indoor}
    local old = getCell
    function getCell()
        return {getGridSquare = function(_, x, y, z)
                if z == 0 and (indoor(x, y) or world.outside) then return squareOf(x, y) end
                return old().getGridSquare(_, x, y, z)
            end,
            }
    end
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
Vector2 = {new = function(x, y)
    return {x = x, y = y, set = function(self, nx, ny) self.x, self.y = nx, ny return self end}
end}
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
    p.xpOf = {Sprinting = 0, Nimble = 0, Fitness = 0, Strength = 0}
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
    function p:setAutoWalk(value) self.autoWalk = value end
    function p:setAutoWalkDirection(v) self.autoDirection = v end
    function p:setForceRun(value) self.forceRun = value end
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
    p.autoWalkRan, p.running, p.aiming = false, false, false
    if a and a.Type == "SNMoveAction" and a.action then
        local ok = a.isValid == nil or a:isValid()
        if ok then a:update() end
        if p.autoWalk and p.autoDirection and not a.stopped and head(p) == a then
            local speed = p.forceRun and RUN or WALK
            if p.forceAim then speed = 1.1 end
            -- The auto-walk direction is an input vector: the engine walks the world direction (in.y + in.x, in.y - in.x)
            -- (IsoPlayer, as Core/Body/Control documents), normalised.
            local ix, iy = p.autoDirection.x, p.autoDirection.y
            local wx, wy = iy + ix, iy - ix
            local length = math.sqrt(wx * wx + wy * wy)
            if length > 0 then wx, wy = wx / length, wy / length end
            p.x, p.y = p.x + wx * speed * seconds, p.y + wy * speed * seconds
            p.running = p.forceRun == true
            p.aiming = p.forceAim == true and (a.frames or 0) % 6 == 0
            a.frames = (a.frames or 0) + 1
            if p.running then p.values.ENDURANCE = math.max(0, p.values.ENDURANCE - DRAIN * seconds) end
            -- The game's rolls, paid as their expectation: 1 XP at 5% a second to each skill the state earns.
            local function pay(name)
                p.credit[name] = (p.credit[name] or 0) + XP_PER_SECOND * seconds * (name == "Nimble" and AIMED or 1)
                while p.credit[name] >= 1 do p.credit[name] = p.credit[name] - 1; p.xpOf[name] = p.xpOf[name] + 1 end
            end
            if p.running and p.values.ENDURANCE > 0.5 and not p.noXp then pay("Sprinting"); pay("Fitness") end
            if p.forceAim then pay("Nimble") end
            p.autoWalk = false
        end
    elseif a and a.Type ~= "ISQueueActionsAction" then
        a:perform()
    end
    if not p.running and a and a.Type ~= "SNMoveAction" then p.values.ENDURANCE = math.min(1, p.values.ENDURANCE + 0.003 * seconds) end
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

test("Sprinting: runs a 6 to 10 tile line indoors with the game's run, stops at Endurance 0.5, rests to 0.6, goes on", function()
    reset()
    buildWorld(hallway)
    local p = survivor({x = 2.5})
    start(p, "sprinting")
    local first
    assert(until_(p, function() first = head(p); return first and first.Type == "SNMoveAction" and first.action end, 60), "the run began: " .. tostring(C.status(p).message))
    -- The line is straight, indoors, open, 6 to 10 tiles, and the survivor stands on it (a hall of 10 squares).
    local line = first.line
    assert(line.length >= 6 and line.length <= 10 and line.a:getY() == 0 and line.b:getY() == 0, "a hallway line of 6 to 10 tiles: " .. line.length)
    assert(line.a:getX() <= 2 and line.b:getX() >= 2, "through the survivor's own square")
    assert(first.want == "run" and first.maxTime == -1 and first.stopOnWalk == false, "the run action is made as a path action is")
    -- Running while Endurance is above 0.5: the game's 3.3 tiles a second, and it never leaves the hall.
    -- A batch is about a minute, so it takes several batches of running to reach 0.5.
    local running, farthest = 0, 0
    assert(until_(p, function()
        if p.running then running = running + 0.2 end
        farthest = math.max(farthest, p.x)
        return p.values.ENDURANCE <= 0.5
    end, 3000), "Endurance fell to 0.5")
    assert(p.values.ENDURANCE > 0.45, "ended at Endurance 0.5, not long after: " .. p.values.ENDURANCE)
    assert(until_(p, function() return not p.running end, 50), "the run stopped")
    assert(farthest <= 10 and p.x >= -1, "inside the hall: " .. farthest)
    -- 1.0 to 0.5 at 0.0025 a second takes 200 s of running, and a little more for the Endurance won back between batches.
    assert(running >= 199 and running < 215, "about 200 seconds of running: " .. running)
    assert(p.xpOf.Sprinting >= 1 and p.xpOf.Fitness >= 1, "Sprinting and Fitness XP came: " .. p.xpOf.Sprinting .. " " .. p.xpOf.Fitness)
    -- It rests: no new run until Endurance is 0.6 (0.1 at 0.003 a second is 33 s), and the row says why.
    local resting = true
    until_(p, function()
        local a = head(p)
        if a and a.Type == "SNMoveAction" and a.action then
            if p.values.ENDURANCE < 0.6 - 0.01 then resting = false end
            return true
        end
    end, 2000)
    assert(resting, "no run before Endurance is back at 0.6: " .. p.values.ENDURANCE)
    assert(p.values.ENDURANCE >= 0.58, "and it went on once it was: " .. p.values.ENDURANCE)
    stopAll(p)
    assert(p.autoWalk == false and not p.forceRun, "the survivor is left walking normally")
end)

-- The former walk never touched sneaking: a survivor the player left crouched runs its line crouched (Control.gait's
-- keepSneak), and is still crouched when the walk ends.
test("a crouching survivor stays crouched through the run", function()
    reset()
    buildWorld(hallway)
    local p = survivor({x = 2.5})
    p.sneaking = true
    function p:isSneaking() return self.sneaking == true end
    function p:setSneaking(value) self.sneaking = value end
    start(p, "sprinting")
    local legs = 0
    assert(until_(p, function()
        local a = head(p)
        if a and a.Type == "SNMoveAction" and a.action and p.running then legs = legs + 1 end
        return legs >= 10
    end, 200), "it ran: " .. tostring(C.status(p).message))
    assert(p.sneaking == true, "still crouched while running the line")
    stopAll(p)
    assert(p.sneaking == true, "and when the walk is over")
end)

test("the player at the controls ends the run and the aimed walk, as the stock path action does", function()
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

test("a batch is about a minute of legs and ends on the square it began on; a walk never crosses a missing floor or a fire", function()
    reset()
    buildWorld(hallway)
    local p = survivor({x = 4.5})
    start(p, "aimwalk")
    local walk
    assert(until_(p, function() walk = head(p); return walk and walk.Type == "SNMoveAction" and walk.action end, 60), "the walk began")
    -- A leg of at most 8 tiles at 1.1 tiles a second: a minute is at most 11 legs, not the 60 of a fixed batch.
    assert(walk.legs <= 11 and walk.legs >= 8, "about a minute of legs: " .. walk.legs)
    assert(until_(p, function() return head(p) ~= walk end, 3000), "the batch ended by itself")
    assert(not walk.stopped and math.abs(p.x - 4.5) < 0.6 and math.abs(p.y - 0.5) < 0.6, "back where it began: " .. p.x .. "," .. p.y)
    stopAll(p)
    for _, case in ipairs({{"noFloor", "a stairwell opening"}, {"fire", "a fire"}}) do
        reset()
        buildWorld(hallway)
        world[case[1]] = {["8,0"] = true}
        local q = survivor({x = 2.5})
        start(q, "sprinting")
        local first
        assert(until_(q, function() first = head(q); return first and first.Type == "SNMoveAction" and first.action end, 60), "it began")
        assert(first.line.b:getX() <= 7 and first.line.a:getX() <= 7, case[2] .. " at x = 8 ends the line before it: " .. first.line.b:getX())
        stopAll(q)
    end
end)

test("the survivor's own forced aim is not the player at the controls, and a run rests until 0.6 whatever was saved", function()
    reset()
    buildWorld(hallway)
    local p = survivor({x = 4.5})
    start(p, "aimwalk")
    until_(p, function() local a = head(p); return a and a.Type == "SNMoveAction" and a.action end, 60)
    local quiet = Presence.aloneMs(p, T.now)
    p.aiming = true
    Presence.observe(p, T.now)
    assert(Presence.aloneMs(p, T.now) >= quiet, "aim forced by the walk leaves the away clock alone")
    stopAll(p)
    Presence.touch(p, T.now - 100000)
    p.aiming = true
    Presence.observe(p, T.now)
    assert(Presence.aloneMs(p, T.now) == 0, "the player's own aim still counts")
    -- A new plan (a load) at Endurance 0.55: no run until 0.6; at 0.65 it runs.
    reset()
    local q = survivor({x = 2.5, endurance = 0.55})
    start(q, "sprinting")
    for _ = 1, 20 do frame(q, 0.2) end
    for _, name in ipairs(q.history) do assert(name ~= "SNMoveAction", "no run at 0.55 after a load") end
    assert(C.status(q).plan.entries[1].status == "waiting", "waiting for Endurance")
    stopAll(q)
    local r = survivor({x = 2.5, endurance = 0.65})
    start(r, "sprinting")
    assert(until_(r, function() local a = head(r); return a and a.Type == "SNMoveAction" and a.action end, 60), "it runs from 0.65")
    stopAll(r)
end)

test("the Endurance stop holds with a menu or map open", function()
    reset()
    buildWorld(hallway)
    local p = survivor({x = 2.5})
    start(p, "sprinting")
    local walk
    assert(until_(p, function() walk = head(p); return walk and walk.Type == "SNMoveAction" and walk.action end, 60), "the run began")
    p.contextOpen = true
    p.values.ENDURANCE = 0.45
    assert(until_(p, function() return head(p) ~= walk end, 20), "stopped at 0.5 although a menu is open")
    p.contextOpen = false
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

test("a run is only for single player: on a server the row and the plan refuse it, and Body and mind leaves it out", function()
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
    assert(until_(p, function() return (T.now - t0) / 1000 >= 240 end, 4000), "four minutes of walking")
    -- Aimed one frame in six: 0.05 a second x 1/6 x 240 s = 2 Nimble XP (a batch's walk home is not aimed).
    assert(p.xpOf.Nimble >= 1 and p.xpOf.Nimble <= 3, "Nimble XP at a sixth of the rolls: " .. p.xpOf.Nimble)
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

test("a run that never earns XP is set aside once a thousand-to-one run of misses has passed, and the plan says so", function()
    reset()
    buildWorld(hallway)
    local p = survivor()
    p.noXp = true
    start(p, "sprinting")
    local said
    -- A leg of 6 tiles at 3.3 tiles a second is 1.82 s: 1 - 0.95^1.82 = 8.9% a leg, so a thousand-to-one miss is 74 legs
    -- (ln 0.001 / ln 0.911), about 4 minutes of running and the rests between.
    assert(until_(p, function()
        local status = C.status(p).plan
        for _, line in ipairs(status and status.notes or {}) do if line:find("never awards", 1, true) then said = line end end
        return said ~= nil
    end, 20000, 0.2), "set aside")
    assert(said:find("running", 1, true) and said:find("Sprinting", 1, true), said)
    stopAll(p)
end)

test("following a visible player matches gait, recovers, and cedes control to input or danger", function()
    local Follow = require "SecondNature/Autopilot/Follow"
    local Body = require "SecondNature/Core/Body/Body"
    local Control = require "SecondNature/Core/Body/Control"
    local Threat = require "SecondNature/Core/Safety/Threat"
    buildWorld(function() return true end)
    local p = survivor()
    local leader = survivor({x = 5.5})
    function getSpecificPlayer(i) if i == 0 then return p end end
    function getNumActivePlayers() return 1 end
    function isClient() return true end
    local connected = true
    function getOnlinePlayers()
        return {size = function() return connected and 1 or 0 end, get = function() return leader end}
    end
    function p:getPlayerNum() return 0 end
    function p:getX() return self.x end
    function p:getY() return self.y end
    function p:setForceSprint(on) self.sprinting = on end
    function p:isSneaking() return false end
    function p:checkCanSeeClient(other) return other == leader end
    function leader:isLocalPlayer() return false end
    function leader:isInvisible() return self.hidden end
    function leader:isGhostMode() return false end
    function leader:getDisplayName() return "Sam" end
    function leader:getX() return self.x end
    function leader:getY() return self.y end
    function leader:isRunning() return self.run end
    function leader:isSprinting() return self.sprint end
    for x = 0, 20 do squareOf(x, 0).isCanSee = function() return true end end
    local danger = 0
    function Threat.level() return danger end
    local body = Body.of(p)
    leader.hidden = true
    assert(#Follow.targets(p) == 0 and not Follow.start(p, leader))
    leader.hidden = false
    assert(Follow.start(p, leader))
    Follow.update(p)
    assert(Follow.active(p) == "Sam" and p.autoWalk and not p.forceRun and not p.sprinting)
    leader.run = true
    Follow.update(p)
    assert(p.forceRun)
    leader.run, leader.sprint = false, true
    Follow.update(p)
    assert(not p.forceRun and p.sprinting)
    p.values.ENDURANCE = 0.4
    Follow.update(p)
    assert(p.autoWalk and not p.sprinting and not p.forceRun)
    leader.x, leader.sprint = 10.5, false
    p.values.ENDURANCE = 0.55
    Follow.update(p)
    assert(not p.forceRun)
    p.values.ENDURANCE = 0.8
    Follow.update(p)
    assert(p.forceRun)
    leader.x = 3.5
    Follow.update(p)
    assert(not p.autoWalk and not p.forceRun and Follow.active(p))
    leader.x, p.aimInput = 8.5, true
    Follow.update(p)
    assert(not Follow.active(p) and not Control.owner(body))
    p.aimInput = false
    assert(Control.claim(body, "autopilot", "care", "finished"))
    assert(Follow.start(p, leader))
    p.cancelInput = true
    Follow.update(p)
    assert(not Follow.active(p) and not Control.owner(body))
    p.cancelInput = false
    assert(Follow.start(p, leader))
    Follow.update(p)
    danger = 2
    Follow.update(p)
    assert(not p.autoWalk and not Control.owner(body))
    danger = 0
    assert(Follow.start(p, leader))
    Follow.update(p)
    assert(Control.claim(body, "defense", "defense", "danger"))
    Follow.update(p)
    assert(not Follow.active(p) and Control.owner(body).module == "defense")
    Control.release(body, "defense")
    assert(Follow.start(p, leader))
    world.fire = {["3,0"] = true}
    Follow.update(p)
    assert(not Follow.active(p) and not p.autoWalk)
end)

print("MOVEMENT PASS " .. passes .. " cases")
