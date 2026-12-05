-- The one zombie picture per body. See docs/core/index.md, "Safety".
--   Threat.picture(body[, opts])   -> summary, snapshot: the current picture, refreshed at most every Threat.INTERVAL s
--                                     (the former Defense think step, 0.2 s) however many callers ask
--   Threat.level(body)             -> level (0..4), its name: calm, aware, threat, danger, critical
--   Threat.spotted(body)           -> the zombies the character has in sight now (`entry.spotted`), from the picture
--   Threat.memory(body)            -> the per-body record the sensing keeps between refreshes (engaged memory, the
--                                     previous positions, the learned speeds): body.threat, dropped with the body
--   Threat.forget(body)            -> start that memory afresh (a new character, a respawn)
-- The summary is the former `ctl.summary` (Assess.assess: engaged, idle, all, nearest, minTtc, level, coverage, horde,
-- sectors, shut, carFor ...) and the snapshot the former `ctl.snap` (me, zeds, allZeds, nearby, forget). Each zombie
-- entry carries what Sense.snapshot reads of it, `spotted` (the character has it in sight; `seen` is how long the zombie
-- has watched its target) and what Assess adds (activity, hunting, engaged, ttc ...).
-- `opts` (the Defense module's own think step): `force` refreshes now; `arming` and `proof` are Assess.assess's arming
-- arguments; `refuge` is a floor number: zombies on other floors are left out of the summary (the snapshot keeps them
-- all in `allZeds`). The refresh a caller asked for with them is the picture the others get until the interval is out.
-- Time is wall-clock milliseconds (Clock.wallMs). Nothing here runs at load: no event is subscribed.
local Log = require "SecondNature/Core/Runtime/Log"
local Clock = require "SecondNature/Core/Runtime/Clock"
local Safe = require "SecondNature/Core/Lang/Safe"
local Model = require "SecondNature/Core/Safety/Model"
local Assess = require "SecondNature/Core/Safety/Assess"
local Sense = require "SecondNature/Core/Safety/Sense"

local Threat = {}

Threat.INTERVAL = 0.2 -- seconds between refreshes (the former Controller.THINK_INTERVAL)

Threat.CALM, Threat.AWARE, Threat.THREAT, Threat.DANGER, Threat.CRITICAL =
    Assess.CALM, Assess.AWARE, Assess.THREAT, Assess.DANGER, Assess.CRITICAL
Threat.LEVEL_NAME = Assess.LEVEL_NAME

-- The record Sense.snapshot calls `ctl`. `fight` is the Defense controller's count of its own blows (Sense reads
-- fight.struck to tell a zombie the survivor struck); nil until a module sets it.
local function fresh()
    return { model = Model.new(), memory = Assess.newMemory(), watched = {}, prevZeds = {}, at = -1e12 }
end

function Threat.memory(body)
    if not body then return nil end
    local rec = body.threat
    if not rec then
        rec = fresh()
        body.threat = rec
    end
    return rec
end

function Threat.forget(body)
    if body then body.threat = nil end
end

local function paused()
    return type(isGamePaused) == "function" and Safe.try(isGamePaused) == true
end

local function refresh(body, rec, at, opts)
    local snap = Sense.snapshot(body.character, rec)
    -- Every zombie on every floor: a climb must know who waits where it ends.
    snap.allZeds = snap.zeds
    if opts and opts.refuge ~= nil then
        local kept = {}
        for _, z in ipairs(snap.zeds) do
            if z.z == snap.me.z then kept[#kept + 1] = z end
        end
        snap.zeds = kept
    end
    local summary = Assess.assess(snap, rec.model, rec.memory, opts and opts.proof or nil, opts and opts.arming or nil)
    rec.snap, rec.summary, rec.at = snap, summary, at
end

function Threat.picture(body, opts)
    local rec = Threat.memory(body)
    if not rec then return nil end
    local character = body.character
    if Safe.call(character, "isDead") == true then return nil end
    local at = Clock.wallMs()
    local due = at - rec.at >= Threat.INTERVAL * 1000 or at < rec.at -- a clock that went back: a new session
    if (due or (opts and opts.force)) and not (paused() and rec.summary) then
        -- A failure is logged (once per message) and the last picture stays; the next try waits out the interval.
        rec.at = at
        Log.guardSteady("safety:threat", refresh, body, rec, at, opts)
    end
    return rec.summary, rec.snap
end

function Threat.level(body)
    local summary = Threat.picture(body)
    local level = summary and summary.level or Assess.CALM
    return level, Assess.LEVEL_NAME[level]
end

function Threat.spotted(body)
    local _, snap = Threat.picture(body)
    local out = {}
    for _, z in ipairs(snap and snap.allZeds or {}) do
        if z.spotted then out[#out + 1] = z end
    end
    return out
end

return Threat
