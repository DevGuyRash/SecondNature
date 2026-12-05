-- One owner of a body at a time. See docs/core/index.md, "Body".
--   Control.claim(body, module, priority, reason[, opts])   -> true, owner | false, owner
--   Control.release(body, module)     -> true when the module held it (and its movement writes are undone)
--   Control.owner(body)               -> { module, priority, reason, since, clears } or nil
--   Control.external(body)            -> the name of another automation mod driving the survivor, or nil
--   Control.status(body)              -> { owner, reason, priority, since, external } for SecondNature.status
--   Control.move(body, module, how)   how = { dx, dy }: auto-walk that way; nil or false: stop walking
--   Control.gait(body, module, gait)  "walk", "run", "sprint", "sneak" or "aim"; call it every frame, the engine
--                                     clears the flags it sets
--   Control.stop(body, module)        auto-walk and gait off
--   Control.detector(fn)              another automation mod to yield to: fn(character) -> name or nil
-- Priorities, high to low: input (the player's own), defense, care (Autopilot's care), jobs. A name or a number. A
-- claim succeeds when the body is free, is already the module's, or the claimant ranks strictly higher than the
-- holder (the holder is then displaced and its movement writes are undone); an equal or lower claim is refused and
-- gets the holder. While another automation mod drives the survivor every claim but the player's own is refused.
-- Only the owner moves the survivor: a write by anyone else is refused (false, owner). opts.clears on a claim says
-- the owner may clear the whole action queue (Actions.clearOwn).
local Safe = require "SecondNature/Core/Lang/Safe"
local Num = require "SecondNature/Core/Lang/Num"
local Clock = require "SecondNature/Core/Runtime/Clock"

local Control = {}

Control.PRIORITY = { input = 400, defense = 300, care = 200, jobs = 100 }

local function rank(priority)
    if type(priority) == "string" then return Control.PRIORITY[priority] or 0 end
    return Num.of(priority, 0)
end

local detectors = {}

-- Auto All publishes the job that holds each player's slot (AutoAll.tasks[playerNum]).
local function autoAll(character)
    if type(AutoAll) ~= "table" then return nil end
    if type(AutoAll.isRunning) == "function" and not AutoAll.isRunning(character) then return nil end
    local tasks = AutoAll.tasks
    local task = type(tasks) == "table" and tasks[Num.of(Safe.call(character, "getPlayerNum"), -1)]
    if type(task) ~= "table" or task.active == false then return nil end
    return "Auto All" .. (task.kind and (" (" .. tostring(task.kind) .. ")") or "")
end

function Control.detector(fn)
    if type(fn) == "function" then detectors[#detectors + 1] = fn end
end

function Control.external(body)
    if not body then return nil end
    local name = Safe.try(autoAll, body.character)
    if name then return name end
    for _, detect in ipairs(detectors) do
        name = Safe.try(detect, body.character)
        if name then return name end
    end
    return nil
end

local function state(body)
    local c = body.control
    if not c then
        c = {}
        body.control = c
    end
    return c
end

function Control.owner(body)
    return body and state(body).owner or nil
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
local function undo(body)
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
    local held = c.owner
    if held and held.module ~= module and p <= held.priority then return false, held end
    if p < rank("input") then
        local outside = Control.external(body)
        if outside then return false, { module = "external", priority = rank("input"), reason = outside } end
    end
    if held and held.module ~= module then undo(body) end
    local mine = held and held.module == module and held or { module = module, since = Clock.wallMs() }
    mine.priority, mine.reason, mine.clears = p, reason, opts ~= nil and opts.clears == true
    c.owner = mine
    return true, mine
end

function Control.release(body, module)
    if not body then return false end
    local c = state(body)
    if not c.owner or c.owner.module ~= module then return false end
    undo(body)
    c.owner = nil
    return true
end

local function owns(body, module)
    local held = body and state(body).owner
    if held and held.module == module then return true end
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
    local length = math.sqrt(dx * dx + dy * dy)
    if not how or length == 0 then
        if d.walking then set(body, "setAutoWalk", false) end
        d.walking = nil
        return true
    end
    if Vector2 and Vector2.new then
        d.vector = d.vector or Safe.try(Vector2.new, 0, 0)
        if d.vector then
            Safe.call(d.vector, "set", dx / length, dy / length)
            set(body, "setAutoWalkDirection", d.vector)
        end
    end
    set(body, "setAutoWalk", true)
    d.walking = true
    return true
end

local FLAGS = { run = "setForceRun", sprint = "setForceSprint", aim = "setForceAim" }

function Control.gait(body, module, gait)
    local ok, held = owns(body, module)
    if not ok then return false, held end
    local d = drive(body)
    if d.gait and d.gait ~= gait then
        if FLAGS[d.gait] then set(body, FLAGS[d.gait], false) end
        if d.gait == "sneak" then set(body, "setSneaking", false) end
    end
    d.gait = gait ~= "walk" and gait or nil
    d.aim = gait == "aim" or nil
    if FLAGS[gait] then set(body, FLAGS[gait], true) end
    if gait == "sneak" and Safe.call(body.character, "isSneaking") ~= true then set(body, "setSneaking", true) end
    return true
end

function Control.status(body)
    if not body then return nil end
    local held = state(body).owner
    return {
        owner = held and held.module or nil, reason = held and held.reason or nil,
        priority = held and held.priority or nil, since = held and held.since or nil,
        external = Control.external(body),
    }
end

return Control
