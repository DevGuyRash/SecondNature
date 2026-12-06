-- One owner of a body at a time. See docs/core/index.md, "Body".
--   Control.claim(body, module, priority, reason[, opts])   -> true, owner | false, owner
--   Control.release(body, module)     -> true when the module held it (and its movement writes are undone)
--   Control.owner(body)               -> { module, priority, reason, since, clears } or nil
--   Control.external(body)            -> the name of another automation mod driving the survivor, or nil
--   Control.status(body)              -> { owner, reason, priority, since, external } for SecondNature.status
--   Control.move(body, module, how)   how = { dx, dy }: auto-walk that way; nil or false: stop walking
--   Control.gait(body, module, gait[, keepSneak])  "walk", "run", "sprint", "sneak" or "aim"; call it every frame,
--                                     the engine clears the flags it sets. Sneaking is written as asked (walk stands a
--                                     sneaking survivor up), unless keepSneak: then a gait other than "sneak" leaves it
--                                     as the survivor has it (a player who crouched stays crouched)
--   Control.stop(body, module)        auto-walk and gait off
--   Control.renew(body, module)       keep the claim alive (a move, a gait or a claim renews it too)
-- Priorities, high to low: input (the player's own), defense, care (Autopilot's care), jobs. A name or a number. A
-- claim succeeds when the body is free, is already the module's, or the claimant ranks strictly higher than the
-- holder (the holder is then displaced and its movement writes are undone); an equal or lower claim is refused and
-- gets the holder. While another automation mod drives the survivor every claim but the player's own is refused.
-- Only the owner moves the survivor: a write by anyone else is refused (false, owner). opts.clears on a claim says
-- the owner may clear the whole action queue (Actions.clearOwn); a claim made again keeps what the holder set unless
-- new options are given. A claim lapses when its holder stops renewing for opts.ttlMs (default a minute, wall clock):
-- a holder that crashed or never released must not block lower claims for ever. When another automation mod starts
-- driving the survivor, every claim below the player's own is revoked and its movement writes are undone.
local Safe = require "SecondNature/Core/Lang/Safe"
local Num = require "SecondNature/Core/Lang/Num"
local Geom = require "SecondNature/Core/Lang/Geom"
local Clock = require "SecondNature/Core/Runtime/Clock"

local Control = {}

Control.PRIORITY = { input = 400, defense = 300, care = 200, jobs = 100 }

local function rank(priority)
    if type(priority) == "string" then return Control.PRIORITY[priority] or 0 end
    return Num.of(priority, 0)
end

-- Auto All publishes the job that holds each player's slot (AutoAll.tasks[playerNum]).
local function autoAll(character)
    if type(AutoAll) ~= "table" then return nil end
    if type(AutoAll.isRunning) == "function" and not AutoAll.isRunning(character) then return nil end
    local tasks = AutoAll.tasks
    local task = type(tasks) == "table" and tasks[Num.of(Safe.call(character, "getPlayerNum"), -1)]
    if type(task) ~= "table" or task.active == false then return nil end
    return "Auto All" .. (task.kind and (" (" .. tostring(task.kind) .. ")") or "")
end

function Control.external(body)
    if not body then return nil end
    return Safe.try(autoAll, body.character)
end

local function state(body)
    local c = body.control
    if not c then
        c = {}
        body.control = c
    end
    return c
end

local TTL_MS = 60000
local INPUT = Control.PRIORITY.input

local undo

-- The holder as it is now: nil once its claim lapsed or another automation mod took over (its writes are undone).
local function holder(body)
    local c = state(body)
    local held = c.owner
    if not held then return nil end
    local lapsed = Clock.wallMs() >= held.expires
    if lapsed or (held.priority < INPUT and Control.external(body)) then
        undo(body)
        c.owner = nil
        return nil
    end
    return held
end

function Control.owner(body)
    return body and holder(body) or nil
end

function Control.renew(body, module)
    local held = body and holder(body)
    if not held or held.module ~= module then return false end
    held.expires = Clock.wallMs() + held.ttl
    return true
end

local function drive(body)
    local d = body.drive
    if not d then
        d = {}
        body.drive = d
    end
    return d
end

local function set(body, method, ...) Safe.call(body.character, method, ...) end

-- Everything the owner wrote to the survivor, undone.
function undo(body)
    local d = body.drive
    if not d then return end
    if d.walking then set(body, "setAutoWalk", false) end
    if d.gait == "run" then set(body, "setForceRun", false) end
    if d.gait == "sprint" then set(body, "setForceSprint", false) end
    if d.gait == "aim" then set(body, "setForceAim", false) end
    if d.gait == "sneak" then set(body, "setSneaking", false) end
    body.drive = nil
end

function Control.claim(body, module, priority, reason, opts)
    if not body or module == nil then return false, nil end
    local c, p = state(body), rank(priority)
    local held = holder(body)
    if held and held.module ~= module and p <= held.priority then return false, held end
    if p < INPUT then
        local outside = Control.external(body)
        if outside then return false, { module = "external", priority = INPUT, reason = outside } end
    end
    if held and held.module ~= module then undo(body) end
    local mine = held and held.module == module and held or { module = module, since = Clock.wallMs(), clears = false }
    mine.priority, mine.reason = p, reason
    if opts ~= nil and opts.clears ~= nil then mine.clears = opts.clears == true end
    if opts ~= nil and opts.ttlMs ~= nil then mine.ttl = Num.of(opts.ttlMs, TTL_MS) end
    mine.ttl = mine.ttl or TTL_MS
    mine.expires = Clock.wallMs() + mine.ttl
    c.owner = mine
    return true, mine
end

function Control.release(body, module)
    if not body then return false end
    local held = holder(body)
    if not held or held.module ~= module then return false end
    undo(body)
    state(body).owner = nil
    return true
end

local function owns(body, module)
    local held = body and holder(body)
    if held and held.module == module then
        held.expires = Clock.wallMs() + held.ttl
        return true
    end
    return false, held
end

function Control.stop(body, module)
    local ok, held = owns(body, module)
    if not ok then return false, held end
    undo(body)
    return true
end

function Control.move(body, module, how)
    local ok, held = owns(body, module)
    if not ok then return false, held end
    local d = drive(body)
    local dx, dy = how and Num.of(how.dx, 0) or 0, how and Num.of(how.dy, 0) or 0
    local length = Geom.hypot(dx, dy)
    if not how or length == 0 then
        if d.walking then set(body, "setAutoWalk", false) end
        d.walking = nil
        return true
    end
    -- setAutoWalkDirection takes the screen-relative input vector, which the engine maps to the world direction with
    -- x = in.y + in.x and y = in.y - in.x (IsoPlayer): the input for a world direction is ((dx-dy)/2, (dx+dy)/2),
    -- as Defense's Motor.steerInput did.
    if Vector2 and Vector2.new then
        d.vector = d.vector or Safe.try(Vector2.new, 0, 0)
        if d.vector then
            local ix, iy = (dx - dy) / 2, (dx + dy) / 2
            local size = Geom.hypot(ix, iy)
            Safe.call(d.vector, "set", ix / size, iy / size)
            set(body, "setAutoWalkDirection", d.vector)
        end
    end
    set(body, "setAutoWalk", true)
    d.walking = true
    return true
end

-- The flags the engine rebuilds from its input state every frame are written again each call: run and sprint
-- as asked (on or off), sneaking as asked (or, with keepSneak and a gait other than "sneak", left alone), forced aim
-- when it is asked for or was.
function Control.gait(body, module, gait, keepSneak)
    local ok, held = owns(body, module)
    if not ok then return false, held end
    local d = drive(body)
    set(body, "setForceRun", gait == "run")
    set(body, "setForceSprint", gait == "sprint")
    if gait == "aim" or d.aim then set(body, "setForceAim", gait == "aim") end
    if (keepSneak ~= true or gait == "sneak")
            and (Safe.call(body.character, "isSneaking") == true) ~= (gait == "sneak") then
        set(body, "setSneaking", gait == "sneak")
    end
    d.gait = gait ~= "walk" and gait or nil
    d.aim = gait == "aim" or nil
    return true
end

function Control.status(body)
    if not body then return nil end
    local held = holder(body)
    return {
        owner = held and held.module or nil, reason = held and held.reason or nil,
        priority = held and held.priority or nil, since = held and held.since or nil,
        external = Control.external(body),
    }
end

return Control
