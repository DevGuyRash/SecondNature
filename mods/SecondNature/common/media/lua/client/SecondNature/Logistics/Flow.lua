-- One thing the player asked for, carried out as a series of stock actions.
-- A subclass decides the next step; this waits its turn, follows the action,
-- looks for its result and ends cleanly. One step runs at a time, the player's
-- own queued actions go first, and nothing new starts once they intervene.
-- Whose a queued action is, how a stopped head hands over and what is foreign is Core/Body/Actions; whether the player
-- is acting is Core/Body/Presence. What stays here is one request's own bookkeeping: which stock action does the work,
-- what may go on after it stops, and how long the game and the server may take.
require "TimedActions/ISTimedActionQueue"
local Watch = require "SecondNature/Core/Items/Watch"
local Feedback = require "SecondNature/Logistics/Feedback"
local Actions = require "SecondNature/Core/Body/Actions"
local Body = require "SecondNature/Core/Body/Body"
local Control = require "SecondNature/Core/Body/Control"
local Holder = require "SecondNature/Logistics/Holder"
local Presence = require "SecondNature/Core/Body/Presence"
local Safe = require "SecondNature/Core/Lang/Safe"
local Clock = require "SecondNature/Core/Runtime/Clock"
local Hooks = require "SecondNature/Core/Runtime/Hooks"
local Log = require "SecondNature/Core/Runtime/Log"

local MODULE = "logistics"
-- What a request lets go on after its work stops (a follow-up of the game's own) is stamped as a different owner, so
-- stopping the work never takes it out of the queue.
local KEEP = MODULE .. ".keep"
local log = Log.module(MODULE)

-- The player's own steering, or the engine's motion (being pushed, sitting down, an animation).
local function moving(body)
    local reason = Presence.acting(body)
    if reason == "moving" or reason == "running" then return true end
    local c = body.character
    return Safe.call(c, c.isPlayerMoving and "isPlayerMoving" or "isMoving") == true
end

-- Nothing queued and nothing running.
local function idle(body)
    local queue = body:queue()
    return queue ~= nil and #queue.queue == 0 and not Actions.occupied(body, MODULE)
end

-- What makes the player unable or plainly unwilling to go on, in the words the player is told, or nil.
local BLOCKED = {
    absent = "You are not in the world", dead = "You cannot act now", asleep = "You cannot act now",
    aiming = "You aimed", attacking = "You attacked or shoved", shoving = "You attacked or shoved", running = "You ran",
    climbing = "You cannot act in this state", falling = "You cannot act in this state",
    ["knocked down"] = "You cannot act in this state", grappled = "You cannot act in this state",
    ["dragging a corpse"] = "Put down the corpse first", trading = "Finish trading first",
}

local function blocked(body)
    if not body.isLocal then return BLOCKED.absent end
    return BLOCKED[Presence.acting(body)]
end

-- A run: the stock actions of one step, from the click to the end ---------------------------------------------------

local Run = {}
Run.__index = Run
Run.LIMIT_MS = 120000

local function queued(queue, action)
    for _, entry in ipairs(queue.queue) do if entry == action then return true end end
    return false
end

local function anyOwned(self, queue)
    for _, entry in ipairs(queue.queue) do if self.owned[entry] then return true end end
    return false
end

local function allowed(self, phase)
    if self.problem then return false end
    if not self.allow then return true end
    local ok, why = Log.guard("logistics.flow.allow", self.allow, phase, self.action)
    if ok then return true end
    self.problem = why or "The game or your selection changed"
    return false
end

-- Every action of the step: its stop is the queue-keeping stop, and what stopped it is noted.
local function hook(self, action)
    Hooks.wrap(MODULE, action, "stop", function(game, stopping, ...)
        if not self.keep[action] then
            self.stopped = true
            self.problem = self.problem or blocked(self.body) or moving(self.body) and "You moved"
                or "The game stopped the action"
        end
        return Actions.nativeStop(self.body, MODULE, stopping, game, ...)
    end, { instance = true })
end

-- The action that does the work. It is checked at the last moment before the game commits to it (in multiplayer:
-- before the request is sent).
local function hookMain(self, action, lasting)
    local valid = action.isValid
    local function refuse()
        self.problem = self.problem or "The game refused the action"
        self:cancel(self.problem)
        return true
    end
    Hooks.wrap(MODULE, action, "isValid", function(game, ...)
        return game(...) or lasting ~= nil and self.started == true and lasting()
    end, { instance = true })
    Hooks.wrap(MODULE, action, "waitToStart", function(game, ...)
        if not allowed(self, "start") then return refuse() end
        if game(...) ~= false then return true end
        if not valid(...) then return refuse() end
        return false
    end, { instance = true })
    Actions.watch(action, {
        name = MODULE,
        start = function() self.started = true end,
        -- The game also "performs" a bite whose food vanished before it began.
        perform = function()
            if self.started then self.performed, self.performedAt = true, Clock.now()
            else self.problem = self.problem or "The item is gone" end
        end,
    })
end

-- Queues stock actions and follows them.
--   begin    queues the actions with the game's own functions
--   main     main(action): which of them does the work; default the first
--   allow    allow(phase, action), phase "start" or "run"; false, reason stops it
--   keepAfter  what is queued behind it must happen even if the work stops
--   lasting    finishing can make the game call the action invalid an instant
--              before it ends (a drained bottle); lasting() says it may go on
--   limitMs
function Run.start(player, opts)
    local body = Body.of(player)
    if not body or not idle(body) then return nil, "Finish the current action first", "busy" end
    local why = blocked(body)
    if why then return nil, why, "blocked" end
    local self = setmetatable({ player = player, body = body, op = opts.op, allow = opts.allow, owned = {}, keep = {},
        startedAt = Clock.now(), limit = opts.limitMs or Run.LIMIT_MS }, Run)
    -- The game may start the first action inside the call that queues it, so each is taken in hand on its way there.
    -- Each action is taken in hand before the game gets it (it may start the first one inside the call that queues it);
    -- a follow-up that must outlive the work is stamped as another owner, so stopping the work never removes it.
    local ok, err = Actions.own(body, MODULE, opts.begin, "flow", { each = function(action)
        local after = self.action ~= nil
        self.owned[action] = true
        hook(self, action)
        if not after and (not opts.main or opts.main(action)) then
            self.action = action
            hookMain(self, action, opts.lasting)
        end
        if after and opts.keepAfter then
            self.keep[action] = true
            return KEEP
        end
    end })
    if not ok then
        log:warn("flow.begin.failed", { op = self.op, error = err }, player)
        err = "The game could not start this action"
    end
    local main = self.action
    local queue = body:queue()
    if main and not self.performed and not self.stopped and not (queue and queued(queue, main)) then main = nil end
    if not ok or not main then
        why = not ok and err or self.problem or "The game did not start this action"
        self:cancel(why)
        return nil, why, "not-started"
    end
    log:detail("flow.op", { op = self.op, action = main.Type, queue = Log.describe.queue(player) }, player)
    return self
end

-- Something the player queued behind ours.
function Run:foreign() return Actions.foreign(self.body) ~= nil end

-- Stops what is ours of it: the engine may still be draining a stopped head, so poll asks again until it is done.
function Run:cancel(reason)
    self.problem = self.problem or reason or "Cancelled"
    self.cancelling = true
    return Actions.clearOwn(self.body, MODULE)
end

-- nil while any of it is queued, then true, or false and the reason.
function Run:poll()
    if self.cancelling then Actions.clearOwn(self.body, MODULE) end
    local queue = self.body:queue()
    if queue and anyOwned(self, queue) then
        if self.performed then
            -- Follow-ups are the game's own; do not wait on them for ever.
            if Clock.now() - self.performedAt < self.limit then return nil end
        else
            local stopping = blocked(self.body)
            if stopping then self:cancel(stopping)
            elseif Clock.now() - self.startedAt >= self.limit then self:cancel("The action took too long")
            elseif self.problem or not allowed(self, "run") then self:cancel(self.problem) end
            return nil
        end
    end
    local ok = self.performed == true
    local why = not ok and (self.problem or "The action ended early") or nil
    local fields = { op = self.op, ok = ok, reason = why, started = self.started == true, stopped = self.stopped == true,
        elapsedMs = Clock.now() - self.startedAt }
    if ok then
        log:detail("flow.op.end", fields, self.player)
    else
        fields.player = Log.describe.player(self.player)
        log:warn("flow.op.end", fields, self.player)
    end
    return ok, why
end

-- A request ------------------------------------------------------------------------------------------------------

local Flow = {}
Flow.moving = moving
Flow.__index = Flow
-- How long a confirmed result may take to show up, and how long the player's
-- own queue may keep us waiting.
Flow.SETTLE_MS, Flow.PATIENCE_MS = 4000, 30000

function Flow.class()
    local class = setmetatable({}, { __index = Flow })
    class.__index = class
    return class
end

-- A request holds the survivor at the jobs priority while it runs (a job that already holds it shares it).
local function claim(self)
    self.claimChecked = true
    local body = Body.of(self.player)
    local held = Control.owner(body)
    if held and held.module == MODULE then return true end
    local ok, holder = Control.claim(body, MODULE, "jobs", self.name or "request")
    if ok then self.claimed = true return true end
    return nil, Holder.text(holder)
end

-- `trace` is the trace of the request when the caller opened one (`log:begin`); it is finished with the flow.
function Flow.begin(class, player, trace, fields)
    local self = setmetatable(fields or {}, class)
    self.player, self.trace, self.state, self.startedAt = player, trace, "running", Clock.now()
    self.count, self.liters, self.total = self.count or 0, self.liters or 0, self.total or 1
    return self
end

function Flow:isBusy() return self.state == "running" or self.state == "cancelling" end

function Flow:status()
    return { state = self.state, reason = self.reason, action = self.action, intent = self.action, done = self.count, moved = self.count,
        total = self.total, pourLiters = self.liters, skipped = self.skipped or 0, reasons = {}, hasJob = self:isBusy(),
        canPause = false, canResume = false }
end

-- Runs stock actions when the player is free, then done(). failed(why)
-- defaults to ending the flow.
function Flow:act(opts, done, failed) self.pending = { opts = opts, done = done, failed = failed } end

local function launch(self)
    local pending = self.pending
    self.pending = nil
    local opts = pending.opts
    local run, why = Run.start(self.player, opts)
    if run then
        self.launched, self.run, self.done, self.failed = true, run, pending.done, pending.failed
        return
    end
    log:warn("flow.refused", { op = opts.op, reason = why, queue = Log.describe.queue(self.player),
        player = Log.describe.player(self.player) }, self.player)
    if pending.failed then return pending.failed(why) end
    return self:finish("cancelled", why)
end

-- Looks for a result until look() returns something, then done(result).
function Flow:await(look, done, missed, ms)
    self.waiting = { look = look, done = done, missed = missed, untilAt = Clock.now() + (ms or Flow.SETTLE_MS) }
end

function Flow:cancel(silent, reason)
    if not self:isBusy() or self.stopping then return true end
    self.silent, self.stopping, self.state = silent, reason or "Cancelled", "cancelling"
    if self.run then self.run:cancel(self.stopping) else self:finish("cancelled", self.stopping) end
    return true
end

-- Extra facts for the log line that ends the flow, and the player's card.
function Flow:facts() end
function Flow:card() end

function Flow:finish(state, reason)
    if not self:isBusy() then return end
    self.state, self.reason, self.waiting, self.pending = state, reason, nil, nil
    if self.claimed then
        self.claimed = nil
        Control.release(Body.of(self.player), MODULE)
    end
    local good = state == "finished"
    local fields = { op = self.action, state = state, reason = reason, done = self.count, of = self.total,
        litres = self.liters > 0 and string.format("%.3f", self.liters) or nil, submitted = self.launched == true,
        elapsedMs = Clock.now() - self.startedAt }
    if good then
        log:event("flow.end", fields, self.player)
    else
        fields.player = Log.describe.player(self.player)
        log:warn("flow.end", fields, self.player)
    end
    local trace = self.trace
    if type(trace) == "table" and trace.finish then trace:finish(state, { reason = reason }) end
    local shown = not self.silent and not self.automatic
    if shown and not good and not self.launched and self.adopted then
        require("SecondNature/Logistics/Say").to(self.player, tostring(reason))
    end
    if self.launched and shown then
        local card = Log.guard("logistics.flow.card", self.card, self)
        if card then
            Feedback.show(self.player, card.title, card.detail or {}, Clock.now() - self.startedAt, not good and "stopped" or nil,
                card.note or not good and reason or nil)
        end
    end
end

local function step(self)
    if self.run then
        local ok, why = self.run:poll()
        if ok == nil then return end
        local done, failed = self.done, self.failed
        self.run, self.done, self.failed = nil, nil, nil
        if self.stopping then return self:finish("cancelled", self.stopping) end
        if ok then return done() end
        if failed then return failed(why) end
        return self:finish("cancelled", why)
    end
    if self.waiting then
        local waiting = self.waiting
        local found, extra, more = waiting.look()
        if found then
            self.waiting = nil
            return waiting.done(found, extra, more)
        elseif Clock.now() >= waiting.untilAt then
            self.waiting = nil
            return waiting.missed()
        end
        return
    end
    local body = Body.of(self.player)
    local stopped = blocked(body)
    if stopped then return self:finish("cancelled", stopped) end
    if not idle(body) or moving(body) then
        self.heldAt = self.heldAt or Clock.now()
        if Clock.now() - self.heldAt >= Flow.PATIENCE_MS then
            return self:finish("cancelled", "You were busy with something else")
        end
        return
    end
    self.heldAt = nil
    if not self.pending then self:next() end
    if self.pending and self:isBusy() then launch(self) end
end

function Flow:tick()
    if not self:isBusy() then return end
    if not self.claimChecked then
        local ok, why = claim(self)
        if not ok then return self:finish("cancelled", why) end
    elseif self.claimed and not Control.renew(Body.of(self.player), MODULE) then
        local _, why = Holder.free(self.player)
        if why then return self:cancel(false, why) end
        local ok, again = claim(self)
        if not ok then return self:cancel(false, again) end
    end
    local ok, err = pcall(step, self)
    if ok then return end
    log:warn("flow.fault", { action = self.action, error = err }, self.player)
    if self.run then self:cancel(false, "Something in the game changed")
    else self:finish("failed", "Something in the game changed") end
end

Flow.Items = Watch
return Flow
