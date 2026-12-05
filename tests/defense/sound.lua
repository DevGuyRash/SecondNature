-- The Rollout cases of the former sound suite (what zombies hear of a fight and of a broken window, and which zombies a crowd
-- keeps in the play); the engine's own sounds are in tests/core/safety/sound.lua.
local S = (loadTest and loadTest("core/support.lua")) or assert(loadfile("tests/core/support.lua"))()
local T = (loadTest and loadTest("defense/helper.lua")) or assert(loadfile("tests/defense/helper.lua"))()
local Rules = require "SecondNature/Core/Safety/Rules"
local Rollout = require "SecondNature/Defense/Rollout"

local axe = { range = 1.2, minRange = 0.61, swing = 0.95, damage = 0.35, hits = 2, angle = 0.72, endurance = 0.01, weaponType = "2handed" }

local function zed(id, x, y, speed, extra)
    local z = { id = id, x = x, y = y, z = 0, dist = math.sqrt(x * x + y * y), speed = speed, lunge = math.max(speed, 2),
        engaged = true, targetsMe = true, seen = 1, approach = speed, health = 1 }
    for k, v in pairs(extra or {}) do z[k] = v end
    return z
end

T.case("a fight is heard: one that had not noticed the survivor, within a blow's 8 tiles, comes to it", function()
    -- One shambler on the survivor and one 7.5 tiles behind it that has not noticed it: as usual it stays where it is
    -- (nothing it sees or hears of the survivor otherwise: footsteps carry 7 at a walk), but the first blow's 8 tiles
    -- reach it, and it comes and is fought too. Deaf, it stays.
    local function play(hearing)
        local zs = { zed(1, 1.5, 0, 0.6), zed(2, -7.5, 0, 0.6, { engaged = false, targetsMe = false, seen = 0, approach = 0, hearing = hearing }) }
        local me = { x = 0, y = 0, z = 0, fx = 1, fy = 0, endurance = 1 }
        return Rollout.play(Rollout.cast({ me = me, summary = { all = zs }, prof = axe, walk = 1.9, run = 3.7, sprint = 4.6 }, Rules.normal), { fight = true })
    end
    local heard, deaf = play(1), play(0)
    T.eq(deaf.kills, 1, "deaf, the one behind stays where it is")
    T.eq(heard.kills, 2, "hearing the fight, it comes and is killed too")
end)

T.case("a window broken calls in what hears its 20 tiles as the survivor gets there", function()
    -- At the window the survivor takes 2 s; the pane breaks 1 s in. One that has not noticed it, 15 tiles off, hears it
    -- and comes: before the survivor is through, so it is there when it lands.
    local z = zed(1, 15, 0, 1.5, { engaged = false, targetsMe = false, seen = 0, approach = 0 })
    local me = { x = 0, y = 0, z = 0, fx = 1, fy = 0, endurance = 1 }
    local c = Rollout.cast({ me = me, summary = { all = { z } }, prof = axe, walk = 1.9, run = 3.7, sprint = 4.6 }, Rules.normal)
    local quiet = Rollout.play(c, { act = { seconds = 2 }, horizon = 30 })
    local loud = Rollout.play(c, { act = { seconds = 2, sound = { radius = 20, at = 1 } }, horizon = 30 })
    T.eq(quiet.slack, math.huge, "unheard, it stays where it is")
    T.truthy(loud.slack < math.huge, "heard, it comes: " .. tostring(loud.slack))
end)

T.case("at the worst too, a broken window starts what hears it at once, not once noticing would take", function()
    -- Under doom one that has not noticed the survivor comes anyway, once noticing takes (Assess.NOTICE). A pane broken
    -- 0.2 s into the act within its 20 tiles has it come from then: its slack is shorter by the notice less that 0.2 s.
    local Assess = require "SecondNature/Core/Safety/Assess"
    local z = zed(1, 15, 0, 1.5, { engaged = false, targetsMe = false, seen = 0, approach = 0 })
    local me = { x = 0, y = 0, z = 0, fx = 1, fy = 0, endurance = 1 }
    local c = Rollout.cast({ me = me, summary = { all = { z } }, prof = axe, walk = 1.9, run = 3.7, sprint = 4.6 }, Rules.doom)
    local quiet = Rollout.play(c, { act = { seconds = 2 }, horizon = 30 })
    local loud = Rollout.play(c, { act = { seconds = 2, sound = { radius = 20, at = 0.2 } }, horizon = 30 })
    T.near(quiet.slack - loud.slack, Assess.NOTICE - 0.2, 0.3, "sooner by the notice less the moment before the pane broke")
    local again = Rollout.play(c, { act = { seconds = 2 }, horizon = 30 })
    T.eq(again.slack, quiet.slack, "the cast is left as it was for the next play")
end)

T.case("a sprinter behind two dozen nearer shamblers on the same bearing is still played", function()
    -- 24 shamblers within 6 tiles east reach the survivor within some 12 s at 0.5 tiles/s; a sprinter 60 tiles east at
    -- 4 tiles/s takes 15 s, so it is not among the 24 soonest. As its bearing's fastest it is kept.
    local zs = {}
    for k = 1, 24 do zs[k] = zed(k, 1 + k * 0.2, 0, 0.5) end
    zs[25] = zed(25, 60, 0, 4)
    local me = { x = 0, y = 0, z = 0, fx = 1, fy = 0, endurance = 1 }
    local c = Rollout.cast({ me = me, summary = { all = zs }, prof = axe, walk = 1.9, run = 3.7, sprint = 4.6 }, Rules.doom)
    local kept = false
    for i = 1, c.n do kept = kept or c.ref[i] == zs[25] end
    T.truthy(kept, "the sprinter is in the play")
end)

T.case("of two sprinters behind the shamblers, the nearer is played as well as the faster", function()
    -- Two dozen shamblers within 2 tiles (all at it within some 3 s), a sprinter 40 tiles east at 4 tiles/s (10 s) and
    -- one 80 tiles east at 4.2 (19 s): neither is among the 24 soonest; the nearer comes first, so keeping only the
    -- fastest would miss what catches the survivor soonest.
    local zs = {}
    for k = 1, 24 do zs[k] = zed(k, 1 + k * 0.04, 0, 0.5) end
    zs[25], zs[26] = zed(25, 40, 0, 4), zed(26, 80, 0, 4.2)
    local me = { x = 0, y = 0, z = 0, fx = 1, fy = 0, endurance = 1 }
    local c = Rollout.cast({ me = me, summary = { all = zs }, prof = axe, walk = 1.9, run = 3.7, sprint = 4.6 }, Rules.doom)
    local near, far = false, false
    for i = 1, c.n do near, far = near or c.ref[i] == zs[25], far or c.ref[i] == zs[26] end
    T.truthy(near, "the nearer sprinter is in the play")
    T.truthy(far, "and the faster")
end)

print("PASS defense/sound")
