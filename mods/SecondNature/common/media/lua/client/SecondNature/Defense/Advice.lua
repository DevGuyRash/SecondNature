-- The direction the status line shows while Defense does not hold the survivor (it only warns), labelled "away from them":
-- a bearing, not a route (it knows nothing of walls and does not look at zombies that have not noticed the survivor). A cheap estimate from the
-- zombies after the survivor, never a plan (issue 264: the former Controller built a whole plan every think step for it, up
-- to 280 ms in one frame). The direction, of the sixteen about the survivor, that the soonest pursuers' pull lies least on;
-- a point a few tiles out that way. Pure Lua: a bounded loop over the pursuers and the bearings.
--   Advice.estimate(me, s)  -> { x, y, z, kind = "estimate" } or nil when nothing is after the survivor
local Geom = require "SecondNature/Core/Lang/Geom"
local hypot = Geom.hypot -- the core's one implementation, bound once for the hot loops

local Advice = {}

Advice.BEARINGS = 16
Advice.REACH = 8     -- tiles out along the chosen bearing
Advice.MAX = 32      -- pursuers looked at

function Advice.estimate(me, s)
    local engaged = s and s.engaged
    if not engaged or #engaged == 0 or not me then return nil end
    local pull = {}
    for i = 1, math.min(#engaged, Advice.MAX) do
        local z = engaged[i]
        local dx, dy = (z.x or me.x) - me.x, (z.y or me.y) - me.y
        local d = hypot(dx, dy)
        if d > 0.01 then pull[#pull + 1] = { dx / d, dy / d, 1 / ((z.ttc or d) + 1) } end
    end
    if #pull == 0 then return nil end
    local best, bestLoad
    for k = 0, Advice.BEARINGS - 1 do
        local a = k * 2 * math.pi / Advice.BEARINGS
        local ux, uy, load = math.cos(a), math.sin(a), 0
        for _, p in ipairs(pull) do load = load + p[3] * (1 + ux * p[1] + uy * p[2]) / 2 end
        if not bestLoad or load < bestLoad then best, bestLoad = a, load end
    end
    return { x = me.x + math.cos(best) * Advice.REACH, y = me.y + math.sin(best) * Advice.REACH, z = me.z, kind = "estimate" }
end

return Advice
