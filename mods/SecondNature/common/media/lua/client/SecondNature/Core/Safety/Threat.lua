-- The one zombie picture per body. See docs/core/index.md, "Safety".
--   Threat.picture(body)       -> summary, snapshot: the last complete picture. A call that finds it older than
--                                 Threat.INTERVAL starts a refresh (nothing refreshes on a timer of its own); the
--                                 refresh is a job of a few zombies a frame (Runtime/Work), so the picture a caller gets
--                                 while one is under way is the last complete one, nil before the first
--   Threat.level(body)         -> level (0..4), its name: calm, aware, threat, danger, critical
--   Threat.spotted(body)       -> { id, x, y, z } for each zombie the character has in sight now: the engine's own
--                                 list read directly (Safety/Spotted), never a picture
--   Threat.age(body)           -> milliseconds since the last complete picture, nil before the first
--   Threat.hurry(body)         -> the next picture() starts a refresh now, not when the interval is up
--   Threat.options(body, opts) -> Defense's settings, kept on the body's memory and applied to every refresh whoever
--                                 triggers it: `arming` and `proof` (Assess.assess's arguments), `refuge` (a floor:
--                                 while the survivor is on it, zombies on other floors are left out of the summary but
--                                 kept in `allZeds`; on another floor it no longer applies), `fight` (the Defense
--                                 controller's own blows, which Sense reads as `fight.struck`)
--   Threat.memory(body)        -> the per-body record the sensing keeps between refreshes (engaged memory, previous
--                                 positions, learned speeds): body.threat, dropped with the body
--   Threat.forget(body)        -> start that memory afresh (a new character, a respawn)
-- The summary is the former `ctl.summary` (Assess.assess) and the snapshot the former `ctl.snap`; see the contract. Sense
-- and Assess (and the Rules behind them) are loaded when the first refresh is asked for: a consumer of `spotted` alone
-- never loads them. A picture is stamped when a refresh completes, never when one was tried, so one that keeps failing
-- ages. Time is wall-clock milliseconds (Clock.wallMs).
local Log = require "SecondNature/Core/Runtime/Log"
local Clock = require "SecondNature/Core/Runtime/Clock"
local Work = require "SecondNature/Core/Runtime/Work"
local Safe = require "SecondNature/Core/Lang/Safe"
local Level = require "SecondNature/Core/Safety/Level"
local Spotted = require "SecondNature/Core/Safety/Spotted"

local Threat = {}

Threat.INTERVAL = 0.2    -- seconds between refreshes (the former Controller.THINK_INTERVAL)
Threat.SLICE_MS = 2      -- what one slice of a refresh may take, checked every few zombies
Threat.STUCK_MS = 5000   -- a refresh that has not finished by then (nobody ticks Work) is given up

Threat.CALM, Threat.AWARE, Threat.THREAT, Threat.DANGER, Threat.CRITICAL =
    Level.CALM, Level.AWARE, Level.THREAT, Level.DANGER, Level.CRITICAL
Threat.LEVEL_NAME = Level.NAME

local heavy
local function parts()
    if not heavy then
        heavy = { Sense = require "SecondNature/Core/Safety/Sense", Assess = require "SecondNature/Core/Safety/Assess",
            Model = require "SecondNature/Core/Safety/Model" }
    end
    return heavy
end

-- The record Sense.snapshot calls `ctl`: `at` is when the last complete picture was made, `tried` when a refresh last
-- began.
function Threat.memory(body)
    if not body then return nil end
    local rec = body.threat
    if not rec then
        local P = parts()
        rec = { model = P.Model.new(), memory = P.Assess.newMemory(), watched = {}, prevZeds = {}, at = -1e12, tried = -1e12 }
        body.threat = rec
    end
    return rec
end

function Threat.forget(body)
    if body and body.threat and body.threat.job then Work.cancel("threat." .. tostring(body.num or 0)) end
    if body then body.threat = nil end
end

function Threat.options(body, opts)
    local rec = Threat.memory(body)
    if not rec then return end
    opts = opts or {}
    rec.arming, rec.proof, rec.refuge, rec.fight = opts.arming, opts.proof, opts.refuge, opts.fight
end

-- A caller that cannot wait out the interval (close combat's reflex has left a moment to the planner) asks for the next
-- refresh now: the next `picture` starts one at once. The refresh is the same bounded job, a few zombies a frame, so
-- asking costs no more per frame than the interval's own.
function Threat.hurry(body)
    local rec = body and body.threat
    if rec then rec.tried = -1e12 end
end

function Threat.age(body)
    local rec = body and body.threat
    if not (rec and rec.summary) then return nil end
    return math.max(0, Clock.wallMs() - rec.at)
end

local function paused()
    return type(isGamePaused) == "function" and Safe.try(isGamePaused) == true
end

local function complete(rec, job)
    rec.job = nil
    local snap = job.result
    -- Every zombie read, on every floor: a climb must know who waits where it ends.
    snap.allZeds = snap.zeds
    -- (A refuge holds on its own floor only: once the survivor is on another it is over.)
    if rec.refuge ~= nil and rec.refuge == snap.me.z then
        local kept = {}
        for _, z in ipairs(snap.zeds) do
            if z.z == snap.me.z then kept[#kept + 1] = z end
        end
        snap.zeds = kept
    end
    rec.summary = parts().Assess.assess(snap, rec.model, rec.memory, rec.proof, rec.arming)
    rec.snap, rec.at = snap, Clock.wallMs()
end

local function start(body, rec)
    local key = "threat." .. tostring(body.num or 0)
    local job = parts().Sense.snapshotJob(body.character, rec)
    rec.job = job
    Work.now(key, function()
        return job.step(Work.slice(4, Threat.SLICE_MS))
    end, function() complete(rec, job) end, function() rec.job = nil end)
end

function Threat.picture(body)
    local rec = Threat.memory(body)
    if not rec then return nil end
    if Safe.call(body.character, "isDead") == true then return nil end
    local at = Clock.wallMs()
    if rec.job and (at - rec.tried > Threat.STUCK_MS or at < rec.tried) then
        Work.cancel("threat." .. tostring(body.num or 0))
        rec.job = nil
    end
    local due = at - rec.tried >= Threat.INTERVAL * 1000 or at < rec.tried -- a clock that went back: a new session
    if not rec.job and due and not (paused() and rec.summary) then
        rec.tried = at -- the retry waits out the interval; the picture keeps its own time
        Log.guardSteady("safety:threat", start, body, rec)
    end
    return rec.summary, rec.snap
end

function Threat.level(body)
    local summary = Threat.picture(body)
    local level = summary and summary.level or Level.CALM
    return level, Level.NAME[level]
end

function Threat.spotted(body)
    if not body then return {} end
    return Spotted.entries(body.character)
end

return Threat
