-- The real controller update over the real threat picture, with a clock double: the frame's one allowance (issue 264).
if not clock and os then clock = os.clock end
local S = (loadTest and loadTest("core/support.lua")) or assert(loadfile("tests/core/support.lua"))()
local D = (loadTest and loadTest("core/safety/double.lua")) or assert(loadfile("tests/core/safety/double.lua"))()
local eq, check = S.eq, S.check
local say = print
S.game()
local game = S.clock(1000)
-- The clock moves 17 ms a frame (60 fps) and by the real time the code takes: what is measured is what it costs.
getTimestampMs = function() return game.ms + clock() * 1000 end
package.preload["ISUI/ISUIElement"] = function() return true end
ISUIElement = ISUIElement or { derive = function(self, name) return setmetatable({ Type = name }, { __index = self }) end }
Keyboard = { KEY_INSERT = 210 }
S.fresh "SecondNature/Core/Runtime/Log"
local Work = S.fresh "SecondNature/Core/Runtime/Work"
local Body = S.fresh "SecondNature/Core/Body/Body"
local Control = S.fresh "SecondNature/Core/Body/Control"
local Threat = S.fresh "SecondNature/Core/Safety/Threat"
local Controller = S.fresh "SecondNature/Defense/Controller"
getGameSpeed = function() return 1 end
setGameSpeed = function() end
local w = D.world()
for i = 1, 200 do w.zombies[#w.zombies + 1] = D.zombie({ x = 14 + (i * 7) % 40, y = ((i * 13) % 50) - 25, state = "ZombieIdleState" }) end
w.zombies[1] = D.zombie({ x = 8, y = 0, target = w.player })
local missing = {}
local function permissive(object, label)
    local mt = getmetatable(object)
    mt.__index = function(_, key)
        missing[label .. ":" .. tostring(key)] = true
        return function() return false end
    end
end
local inventory = { getItems = function() return D.list({}) end, contains = function() return false end,
    getFirstTagEvalRecurse = function() return nil end, getFirstTypeRecurse = function() return nil end }
for name, value in pairs({ getMeleeDelay = 0, getPrimaryHandItem = false, getSecondaryHandItem = false, getInventory = inventory,
    getLastBump = false, isPlayerMoving = false, getVariableFloat = 0 }) do
    w.player[name] = function() return value end
end
w.player.getPrimaryHandItem, w.player.getSecondaryHandItem, w.player.getLastBump = function() return nil end, function() return nil end, function() return nil end
permissive(w.player, "player")
permissive(w.cell, "cell")
local ground = D.square()
ground.getDoorTo = function() return nil end
ground.isFree = function() return true end
ground.isVehicleIntersecting = function() return false end
ground.isWindowTo = function() return false end
ground.getZ = function() return 0 end
ground.getX = function() return 0 end
ground.getY = function() return 0 end
w.cell.getGridSquare = function() return ground end
w.player.getCurrentSquare = function() return ground end
local damage = w.player:getBodyDamage()
damage.getBodyParts = function() return D.list({}) end
w.player.getBodyDamage = function() return damage end
-- What reads a weapon out of the item scripts and the ground out of squares is served by fixtures (the weapon suite has the
-- item doubles); everything between the controller and those readers is the real code.
local T = (loadTest and loadTest("defense/helper.lua")) or assert(loadfile("tests/defense/helper.lua"))()
local Fight = require "SecondNature/Defense/Fight"
local Readers = require "SecondNature/Defense/Readers"
local Tactics = require "SecondNature/Defense/Tactics"
local axe = { name = "Axe", range = 1.2, minRange = 0.61, swing = 0.95, damage = 0.35, hits = 2, angle = 0.72, endurance = 0.01,
    weaponType = "2handed", maxRange = 1.2 }
Fight.profile = function() return axe, nil end
Readers.character = function() return { strength = 5, fitness = 5, nimble = 0, weaponLevel = 0, endurance = 0, heavy = 0 } end
Readers.world = function() return T.world() end
Readers.lore = function() return { toughness = 0, easyClimbing = false } end
Readers.climber = function() return { strength = 5, fitness = 5, nimble = 0 } end
Readers.climbs = function() return {} end
Readers.sight = function() return 8 end
SafeHouse = { hasSafehouse = function() return nil end }
local body = Body.of(w.player)
local ctl = Controller.of(w.player)
local Clock = require "SecondNature/Core/Runtime/Clock"
local Budget = require "SecondNature/Defense/Budget"
local Log = require "SecondNature/Core/Runtime/Log"
local Options = require "SecondNature/Defense/Options"

-- What the core costs (the picture's refresh and the work scheduler) is not Defense's: timed apart.
local core = 0
local picture = Threat.picture
Threat.picture = function(...)
    local t0 = clock()
    local a, b = picture(...)
    core = core + (clock() - t0) * 1000
    return a, b
end
local chose = 0
local choose = Tactics.choose
Tactics.choose = function(...) chose = chose + 1; return choose(...) end

local worst, plans, slices, times = 0, 0, {}, nil
local function frames(n, each)
    for _ = 1, n do
        game.ms = game.ms + 17
        Clock.tick()
        local t0 = clock()
        Work.tick(10, 4)
        local worked = (clock() - t0) * 1000
        core = 0
        t0 = clock()
        local ok, err = pcall(Controller.step, ctl, w.player)
        if not ok then error("step: " .. tostring(err), 0) end
        local took = (clock() - t0) * 1000 - core
        worst = math.max(worst, took)
        if times then times[#times + 1] = took end
        if ctl.planSlice then slices[#slices + 1] = ctl.planSlice; ctl.planSlice = nil end
        if each then each(took) end
    end
end

-- Armed, 200 known zombies, one coming: no plan is made, and what Defense costs a frame is a fraction of a millisecond ------------
Options.override("autoLevel", 0)       -- (no automatic takeover: armed means armed)
frames(10)                             -- (the first frames read the settings page and load what is lazily loaded: not a steady state)
worst = 0
frames(40)
eq(chose, 0, "no planning while not engaged")
local armedWorst = worst
check(armedWorst < Budget.MAX_MS, string.format("armed, a frame costs Defense %.2f ms at most", armedWorst))
eq(ctl.mode, "armed", "still armed")

-- Engaged: plans in slices, every frame within the one allowance --------------------------------------------------------------
worst = 0
Controller.engage(ctl, w.player, "test")
frames(20)                             -- (the first engaged frames warm the interpreter: Kahlua compiles as it goes)
worst, times = 0, {}
frames(120)
eq(ctl.mode, "engaged", "engaged")
check(chose >= 1, "a plan was asked for")
check(ctl.lastPlan ~= nil, "and made")
check(ctl.lastPlan.zombies <= 32, "over the zombies that matter: " .. tostring(ctl.lastPlan.zombies))
local overs = {}
for _, sl in ipairs(slices) do
    check(sl.budget <= Budget.URGENT_MAX_MS, "a slice's budget is within the cap for a plan in a hurry")
    overs[#overs + 1] = sl.ms - sl.budget
end
table.sort(overs)
local most, p95over = overs[#overs], overs[math.ceil(#overs * 0.95)]
local allowance = Budget.slice(ctl.frameMs, true)
say(string.format("frame: 200 known; armed worst %.2f ms; engaged worst frame %.2f ms (allowance %.2f ms, cap %d ms, %d ms in a hurry); %d slices, over their budget by %.2f ms at p95 and %.2f ms at most",
    armedWorst, worst, allowance, Budget.MAX_MS, Budget.URGENT_MAX_MS, #slices, p95over, most))
-- (A slice runs past its budget by the stretch between two pause points: one granule. The rare worse one is a pause of the
-- machine's own, a collection, not a stage of the plan: bounded by four granules.)
check(p95over <= Budget.GRANULARITY_MS, string.format("a slice runs past its budget by no more than a pause granule (p95): %.2f > %.2f", p95over, Budget.GRANULARITY_MS))
check(most <= 4 * Budget.GRANULARITY_MS + Budget.URGENT_MAX_MS, string.format("and none by a plan's stage: %.2f ms", most))
table.sort(times)
local p95 = times[math.ceil(#times * 0.95)]
say(string.format("frame: p95 %.2f ms of %d engaged frames", p95, #times))
check(p95 <= Budget.URGENT_MAX_MS + Budget.GRANULARITY_MS, string.format("95 frames in a hundred of Defense stay within the cap and a granule: %.2f ms", p95))
check(worst <= 2 * (Budget.URGENT_MAX_MS + Budget.GRANULARITY_MS), string.format("and none is twice that (a collection, a cold branch): %.2f ms", worst))

-- An urgent re-plan is honoured: the next picture is asked for now, not when the interval is up -------------------------------------
do
    local before = ctl.lastSnap
    Threat.hurry(body)
    local n = 0
    repeat frames(1); n = n + 1 until ctl.lastSnap ~= before or n > 30
    check(ctl.lastSnap ~= before, "a new picture came")
    check(n * 17 < Threat.INTERVAL * 1000 - 20, "within the interval's own wait: " .. n .. " frames")
end

-- A picture that stops coming is not acted on: the plan goes, then Defense lets go --------------------------------------------------
do
    local real = Threat.picture
    local frozen = ctl.lastSnap
    Threat.picture = function(b) return ctl.summary, frozen end
    ctl.plan = { kind = "hold", why = "test", madeT = Readers.now() }
    frames(100)       -- 1.7 s
    eq(ctl.plan, nil, "a plan made on a picture that is 1.5 s old is dropped")
    eq(ctl.mode, "engaged", "still holding")
    frames(150)       -- 4.2 s
    eq(ctl.mode, "armed", "and given back when the picture is four seconds old")
    Threat.picture = real
end

-- Options turned back on take effect (not only inside a think) ---------------------------------------------------------------------
do
    Options.override("autoLevel", 0); Options.override("assist", false); Options.override("hud", false); Options.override("threatRing", false)
    frames(40)
    local before = ctl.lastSnap
    Options.override("hud", true)
    frames(60)
    check(ctl.lastSnap ~= before, "the picture is asked for again once the status line is on")
end

S.pass("defense/frame")
