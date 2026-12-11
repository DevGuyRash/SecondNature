-- Which zombies a plan plays (issue 264: planning cost grew with every known zombie, about 200 of them mostly far and not
-- after the survivor, times every option and window offer times the rollout). A zombie matters when it is near, coming at
-- the survivor, targeting it, or doing something about it; the nearest MAX of those are played. The rest are summarised, not
-- simulated: counted by bearing in `unplayed` (for the log), as the threat picture (Core/Safety/Sense) already counts the far
-- ones it never read in full. A zombie that could see the survivor where it stands is played whatever its state, and the cap keeps
-- the soonest two of every bearing before it fills. Pure Lua over the summary Assess made.
--   Relevance.matters(z)   whether one zombie entry is played
--   Relevance.limit(s)     the summary to plan with: `s` itself when every zombie in it matters and fits, else a copy with
--                          `all`, `population`, `idle` and `engaged` cut to those, and `unplayed` = { count, nearest, sectors }
local Geom = require "SecondNature/Core/Lang/Geom"
local Assess = require "SecondNature/Core/Safety/Assess"
local Sort = require "SecondNature/Core/Lang/Sort"
local Tables = require "SecondNature/Core/Lang/Tables"

local Relevance = {}

Relevance.NEAR = 12     -- tiles: a standing zombie this near is played whatever it is doing
Relevance.MAX = 32      -- zombies played at most (the nearest by time to contact)
Relevance.SECTORS = 16  -- the bearings the unplayed are counted in (Assess.SECTORS)

local DOING = { attack = true, chase = true, closing = true, noise = true, search = true }

-- A zombie matters when it is near, after the survivor, doing something about it, or could see it where it stands (inside the
-- sight radius the survivor's surroundings give: an unaware zombie in view is one that may notice, and where it stands is
-- where a way out must not lead).
function Relevance.matters(z, me)
    if z.engaged or z.hunting or z.targetsMe or z.pathToMe or z.hears or z.sees then return true end
    if DOING[z.activity] then return true end
    if (z.dist or math.huge) <= Relevance.NEAR then return true end
    local sight = me and me.seeRadius and me.seeRadius.normal
    return sight ~= nil and Assess.mightSee(z, me, sight) == true
end

local function soonest(a, b)
    local ea, eb = a.engaged and 0 or 1, b.engaged and 0 or 1
    if ea ~= eb then return ea < eb end
    local ta, tb = a.ttc or math.huge, b.ttc or math.huge
    if ta ~= tb then return ta < tb end
    return (a.dist or 0) < (b.dist or 0)
end

-- At most MAX of `list`, chosen so that no bearing the survivor might leave by is left unrepresented: the soonest two of each of
-- the SECTORS bearings first (a crowd on one side must not push out the one zombie waiting on the other), then the soonest of
-- what is left to the cap. `dropped` gets what is cut.
local function cap(list, me, dropped)
    if #list <= Relevance.MAX then return list end
    Sort.sort(list, soonest)
    local by, take, chosen = {}, {}, 0
    for _, z in ipairs(list) do
        local k = Geom.sector((z.x or 0) - (me and me.x or 0), (z.y or 0) - (me and me.y or 0), Relevance.SECTORS)
        by[k] = (by[k] or 0) + 1
        if by[k] <= 2 and chosen < Relevance.MAX then take[z], chosen = true, chosen + 1 end
    end
    for _, z in ipairs(list) do
        if chosen >= Relevance.MAX then break end
        if not take[z] then take[z], chosen = true, chosen + 1 end
    end
    local kept = {}
    for _, z in ipairs(list) do
        if take[z] then kept[#kept + 1] = z elseif dropped then dropped[#dropped + 1] = z end
    end
    return kept
end

-- The entries of a list of zombie readings (the snapshot's) that matter, at most MAX of them.
function Relevance.filter(list, me)
    local kept = {}
    for _, z in ipairs(list or {}) do
        if Relevance.matters(z, me) then kept[#kept + 1] = z end
    end
    return cap(kept, me)
end

function Relevance.limit(s, me)
    local pool = s.population or s.all
    local kept, dropped = {}, nil
    for _, z in ipairs(pool) do
        if Relevance.matters(z, me) then kept[#kept + 1] = z else dropped = dropped or {}; dropped[#dropped + 1] = z end
    end
    if #kept > Relevance.MAX then dropped = dropped or {} end
    kept = cap(kept, me, dropped)
    if not dropped and #(s.engaged or {}) <= Relevance.MAX and #s.all == #pool then return s end
    local playing = {}
    for _, z in ipairs(kept) do playing[z] = true end
    local out = {}
    Tables.assign(out, s)
    out.all, out.population = kept, kept
    out.idle = {}
    for _, z in ipairs(s.idle or {}) do if playing[z] then out.idle[#out.idle + 1] = z end end
    if #(s.engaged or {}) > 0 then
        local engaged = {}
        for _, z in ipairs(s.engaged) do if playing[z] or not dropped then engaged[#engaged + 1] = z end end
        out.engaged = engaged
    end
    -- What is not played is counted by bearing, for the log: the far ones the picture read in full and cut here.
    local unplayed = { count = 0, nearest = math.huge, sectors = {} }
    for k = 1, Relevance.SECTORS do unplayed.sectors[k] = 0 end
    local px, py = me and me.x or 0, me and me.y or 0
    for _, z in ipairs(dropped or {}) do
        unplayed.count = unplayed.count + 1
        if (z.dist or math.huge) < unplayed.nearest then unplayed.nearest = z.dist end
        local k = Geom.sector((z.x or px) - px, (z.y or py) - py, Relevance.SECTORS)
        unplayed.sectors[k] = unplayed.sectors[k] + 1
    end
    out.unplayed = unplayed
    return out
end

return Relevance
