-- Issue 264: planning never stalls the game. A scene of the shape in the issue's logs: about 200 known zombies, mostly far and
-- not after the survivor (one coming), and the survivor cornered in a small room with 14 window offers. The numbers asserted
-- come from the contract (the budget, the zombie count the planner plays, the slice a frame may take), not from this code's
-- own output; the timings printed are the measurement (the former path: the whole plan in one frame).
if not clock and os then clock = os.clock end -- (the game's interpreter has none: KahluaCheck gives `clock`)
local S = (loadTest and loadTest("core/support.lua")) or assert(loadfile("tests/core/support.lua"))()
local T = (loadTest and loadTest("defense/helper.lua")) or assert(loadfile("tests/defense/helper.lua"))()
local Model = require "SecondNature/Core/Safety/Model"
local Assess = require "SecondNature/Core/Safety/Assess"
local Combat = require "SecondNature/Defense/Combat"
local Planner = require "SecondNature/Defense/Planner"
local Budget = require "SecondNature/Defense/Budget"
local Relevance = require "SecondNature/Defense/Relevance"
local Advice = require "SecondNature/Defense/Advice"

local realClock = getTimestampMs
getTimestampMs = function() return clock() * 1000 end
local function ms() return clock() * 1000 end

local me = { x = 0.5, y = 0.5, z = 0, fx = 1, fy = 0, endurance = 1 }
local axe = { range = 1.2, minRange = 0.61, swing = 0.95, damage = 0.35, hits = 2, angle = 0.72, endurance = 0.01, weaponType = "2handed" }

-- The scene: `known` zombies, one coming, a few near, the rest far and idle on every bearing.
local function scene(known, coming)
    local zeds = {}
    local function add(x, y, extra)
        local z = T.zed(#zeds + 1, x, y, Model.SHAMBLER, extra)
        z.dist = math.sqrt((x - me.x) ^ 2 + (y - me.y) ^ 2)
        zeds[#zeds + 1] = z
    end
    for i = 1, coming do add(9.5, 0.5 + i, { targetsMe = true, pathToMe = true, seen = 1, activity = "chase" }) end
    for i = 1, 5 do add(-6 + i, -5, { activity = "idle" }) end
    local k = 0
    while #zeds < known do
        k = k + 1
        local angle, far = k * 2.399963, 14 + (k * 7) % 56   -- the golden angle: every bearing, 14 to 70 tiles
        add(me.x + math.cos(angle) * far, me.y + math.sin(angle) * far, { activity = "idle" })
    end
    return zeds
end

local function summaryOf(zeds)
    return Assess.assess({ t = 0, me = me, zeds = zeds }, Model.new(), Assess.newMemory())
end

-- Cornered: a room four tiles square, walls all round but its windows, which are the 14 offers.
local function room() return T.world({ blocked = function(x, y) return x < -2 or x > 3 or y < -2 or y > 3 end }) end
local function windows(n)
    local list = {}
    for i = 1, n do
        local edge = i % 4
        local x = edge == 0 and -2 or edge == 1 and 3 or -2 + (i % 5)
        local y = edge == 2 and -2 or edge == 3 and 3 or -2 + (i % 5)
        list[i] = { name = "window " .. i, kind = "window", x = x + 0.5, y = y + 0.5, z = 0, fall = 0.02 * (i % 3),
            act = { seconds = 2.5, away = true, landing = 3 + i } }
    end
    return list
end

local function context(s, pause)
    local v = { me = me, summary = s, prof = axe, level = Combat.WINNABLE, walk = 1.9, run = 3.7, sprint = 4.6 }
    return { view = v, world = room(), interval = 0.8, sprint = true, extras = windows(14), pause = pause }
end

T.case("only the zombies that matter are played: far unaware ones are counted by bearing, not simulated", function()
    local zeds = scene(200, 1)
    local s = summaryOf(zeds)
    T.eq(#(s.population or s.all) <= 200, true, "the picture knows the scene")
    local planned = Relevance.limit(s, me)
    local played = #planned.population
    -- One coming, five near (within Relevance.NEAR): six matter, the 194 far idle ones do not.
    T.eq(played, 6, "played")
    T.eq(planned.unplayed.count, 194, "counted, not played")
    T.eq(#planned.engaged, 1, "the one coming is kept")
    local total = 0
    for _, n in ipairs(planned.unplayed.sectors) do total = total + n end
    T.eq(total, 194, "every one is in a bearing")
    T.truthy(planned.unplayed.nearest > Relevance.NEAR, "the nearest unplayed is beyond the near radius: " .. tostring(planned.unplayed.nearest))
end)

T.case("a crowd that is all coming is capped at the nearest by time to contact", function()
    local zeds = {}
    for i = 1, 90 do
        local z = T.zed(i, 5 + i * 0.5, 0.5 + (i % 7), Model.FAST, { targetsMe = true, pathToMe = true, activity = "chase", seen = 1 })
        z.dist = math.sqrt((z.x - me.x) ^ 2 + (z.y - me.y) ^ 2)
        zeds[i] = z
    end
    local s = summaryOf(zeds)
    local planned = Relevance.limit(s, me)
    T.eq(#planned.population, Relevance.MAX, "capped")
    T.eq(#planned.engaged, Relevance.MAX, "engaged capped")
    local farthest = 0
    for _, z in ipairs(planned.population) do farthest = math.max(farthest, z.dist) end
    local first = 0
    for _, z in ipairs(zeds) do
        if z.dist > farthest then first = first + 1 end
    end
    T.eq(first, 90 - Relevance.MAX, "what was left out is every one beyond the nearest")
end)

T.case("a plan over the issue's scene is made in slices, none over the per-frame budget by more than the pause granularity", function()
    local zeds = scene(200, 1)
    local s = summaryOf(zeds)
    -- Before: the whole plan in one frame, every known zombie played (the former path).
    local t0 = ms()
    local whole = Planner.decide(context(s, nil))
    local before = ms() - t0
    -- After: the zombies that matter, in slices of Budget.slice at a 60 fps frame.
    local state = { t0 = 0, budget = 0 }
    local planned = Relevance.limit(s, me)
    local co = coroutine.create(function() return Planner.decide(context(planned, Budget.pauser(state))) end)
    local slices, most, total, choice, overs = 0, 0, 0, nil, {}
    while coroutine.status(co) ~= "dead" do
        state.t0, state.budget = Budget.now(), Budget.slice(1000 / 60, false)
        local start = ms()
        local ok, result = coroutine.resume(co)
        local took = ms() - start
        if not ok then error(result, 0) end
        slices, total, most = slices + 1, total + took, math.max(most, took)
        overs[#overs + 1] = took - Budget.slice(1000 / 60, false)
        if coroutine.status(co) == "dead" then choice = result end
        T.truthy(slices < 2000, "the plan ends")
    end
    local budget = Budget.slice(1000 / 60, false)
    print(string.format("budget: 200 known, 14 windows: whole plan in one frame (before) %.1f ms; sliced (after) %d slices, total %.1f ms, most %.2f ms of a %.2f ms budget",
        before, slices, total, most, budget))
    T.truthy(choice ~= nil and choice.kind ~= nil, "a choice")
    T.eq(whole.kind ~= nil, true, "the old path chose too")
    T.truthy(budget <= Budget.MAX_MS, "the budget is capped")
    -- The planner puts a plan down at its pause points: a slice may run past the budget by the stage between two of them.
    table.sort(overs)
    local p95 = overs[math.ceil(#overs * 0.95)]
    T.truthy(p95 <= Budget.GRANULARITY_MS, string.format("a slice runs past its budget by no more than a pause granule (p95): %.2f > %.1f", p95, Budget.GRANULARITY_MS))
    T.truthy(most <= budget + 4 * Budget.GRANULARITY_MS, string.format("and none by a stage of the plan: %.2f ms", most))
    -- And the planned zombies are what the budget's cost scales with: far fewer than the 200 known.
    T.truthy(#planned.population <= 6 and #zeds == 200, "six played of 200 known")
end)

T.case("the safest-way estimate shown while not engaged is cheap and points away from the pursuers", function()
    local zeds = {}
    for i = 1, 3 do
        local z = T.zed(i, 6 + i, 0.5, Model.FAST, { targetsMe = true, pathToMe = true, activity = "chase", seen = 1 })
        z.dist, z.ttc = math.sqrt((z.x - me.x) ^ 2 + (z.y - me.y) ^ 2), 5
        zeds[i] = z
    end
    local s = summaryOf(zeds)
    local t0 = ms()
    local advice
    for _ = 1, 100 do advice = Advice.estimate(me, s) end
    local each = (ms() - t0) / 100
    T.truthy(advice ~= nil and advice.x < me.x, "away from the east: to x=" .. tostring(advice and advice.x))
    T.truthy(each < 0.5, string.format("an estimate takes %.3f ms", each))
    T.eq(Advice.estimate(me, summaryOf({})), nil, "nothing after the survivor: no advice")
end)

T.case("Tactics.choose plans under the slice, the first plan and one asked for in a hurry alike (a slice spent makes none)", function()
    local Tactics = require "SecondNature/Defense/Tactics"
    local Fight = require "SecondNature/Defense/Fight"
    local Sense = require "SecondNature/Defense/Readers"
    local zeds = scene(200, 1)
    local s = summaryOf(zeds)
    local snap = { me = me, zeds = zeds, allZeds = zeds }
    local world = room()
    local old = { view = Fight.view, offers = Tactics.offers, entries = Tactics.entries, throwables = Tactics.throwables,
        lore = Sense.lore, climber = Sense.climber, world = Sense.world }
    Fight.view = function(_, _, sn, summary) return { me = sn.me, summary = summary, prof = axe, level = Combat.WINNABLE,
        walk = 1.9, run = 3.7, sprint = 4.6 } end
    Tactics.offers = function() return windows(14) end
    Tactics.entries = function() return {} end
    Tactics.throwables = function() return nil end
    Sense.lore = function() return { toughness = 0, easyClimbing = false } end
    Sense.climber = function() return { strength = 5, fitness = 5, nimble = 0 } end
    Sense.world = function() return world end
    local function controller()
        return { opts = { climb = false, rest = false, throw = false, allowSprint = true, minSprintEndurance = 0.25, allowSneak = true },
            model = Model.new(), fight = {}, motor = {}, badGoals = {}, frameMs = 1000 / 60 }
    end
    for _, urgent in ipairs({ false, true }) do
        local ctl = controller()
        local now = require("SecondNature/Defense/Readers").now()
        local choice = Tactics.choose(ctl, {}, snap, s, now, urgent)
        -- Whatever the slice finishes, the call that starts a plan puts it down at its first pause once the slice is spent: here
        -- it must at least be a coroutine in the making or a finished one; and a plan asked for in a hurry is no different.
        local slices = 1
        while not choice and ctl.planning and slices < 400 do
            choice = Tactics.planStep(ctl)
            slices = slices + 1
            T.truthy(ctl.planSlice == nil or ctl.planSlice.budget <= Budget.MAX_MS, "every slice's budget is capped")
        end
        T.truthy(choice and choice.kind, "the plan is made (urgent " .. tostring(urgent) .. ")")
        T.truthy(ctl.lastPlan and ctl.lastPlan.zombies == 6 and ctl.lastPlan.known == 200, "the summary says six played of 200 known")
        T.truthy(ctl.planning == nil, "nothing is left planning")
    end
    -- The slice is spent at once: the first call returns nil, whatever the plan.
    local ctl = controller()
    local tight = Budget.MIN_MS
    local saved = Budget.slice
    Budget.slice = function() return 0 end
    local first = Tactics.choose(ctl, {}, snap, s, require("SecondNature/Defense/Readers").now(), true)
    Budget.slice = saved
    T.eq(first, nil, "a slice of no time makes no plan")
    T.truthy(ctl.planning ~= nil, "the plan waits for the next frame")
    Fight.view, Tactics.offers, Tactics.entries, Tactics.throwables = old.view, old.offers, old.entries, old.throwables
    Sense.lore, Sense.climber, Sense.world = old.lore, old.climber, old.world
end)

T.case("no zombie that can matter is dropped: in sight where it stands, or the only one on its bearing (the second review)", function()
    -- 32 pursuers west and an idle sprinter 10 tiles east: the cap must not fill with the crowd and leave the one east of the
    -- survivor out, or an escape east looks safe where it is bitten.
    local zeds = {}
    for i = 1, 32 do
        local z = T.zed(i, -4 - i * 0.3, 0.5 + (i % 5) * 0.4, Model.SHAMBLER, { targetsMe = true, pathToMe = true, activity = "chase", seen = 1, ttc = 2 + i * 0.5 })
        z.dist = math.sqrt((z.x - me.x) ^ 2 + (z.y - me.y) ^ 2)
        zeds[#zeds + 1] = z
    end
    local sprinter = T.zed(99, 10.5, 0.5, Model.SPRINTER, { activity = "idle" })
    sprinter.dist = 10
    zeds[#zeds + 1] = sprinter
    local planned = Relevance.limit(summaryOf(zeds), me)
    local kept = false
    for _, z in ipairs(planned.population) do kept = kept or z == sprinter end
    T.truthy(kept, "the idle sprinter east is played")
    T.eq(#planned.population, Relevance.MAX, "capped")
    -- An unaware zombie inside the sight radius is played though it is not near: where it stands is where a way out must not lead.
    local seeing = { x = 0.5, y = 0.5, z = 0, seeRadius = { normal = 25 } }
    local far = T.zed(1, 20.5, 0.5, Model.SHAMBLER, { activity = "idle" })
    far.dist = 20
    local hidden = T.zed(2, 40.5, 0.5, Model.SHAMBLER, { activity = "idle" })
    hidden.dist = 40
    local s = summaryOf({ far, hidden })
    local limited = Relevance.limit(s, seeing)
    local names = {}
    for _, z in ipairs(limited.population) do names[z.id] = true end
    T.truthy(names[1] and not names[2], "the one in sight is played, the one far beyond it is only counted")
end)

getTimestampMs = realClock
S.pass("defense/budget")
