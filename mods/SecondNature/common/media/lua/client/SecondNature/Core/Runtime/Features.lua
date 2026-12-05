-- The module registry. Each feature folder's Feature.lua returns a declaration
--   { id = "logistics", title = "Logistics", settings = { ... }, install = function(core) ... end }
-- which is handed to `Features.declare`. `Features.boot(opts)` then decides, for each declared module in the fixed
-- order, whether it runs, and calls `install(core)` for those that do.
--   Features.declare(decl)       -> decl, or nil and why
--   Features.boot(opts)          opts.switch(id) -> bool (nil or no function: on; the Settings service supplies it);
--                                opts.core is handed to `install`; opts.each() is called every frame after the clock's tick
--   Features.on(id)              whether the module is installed and on
--   Features.status()            list of { id, title, on, why }, in install order
-- Boot also subscribes `Work.tick` (front jobs 10 ms a frame, background 4 ms) and `Clock.tick` to OnTickEvenPaused, the one per-frame tick the clock advances from.
-- A declaration may also have `off = function(core)`: called once, under Log.guard("feature:<id>:off"), when a module that
-- was installed earlier in this Lua state is found switched off at a boot (not again until it is switched on again), so it can
-- put back what it changed in the game (state its wrappers cannot undo by passing through).
-- A module that is off registers nothing: it is switched off in Hooks before anything of it can subscribe. Boot may run
-- again at the next world; a module that was installed and is now off has its handlers taken out and its wrappers pass
-- through, and one switched back on gets its handlers back (it is not installed twice).
local Log = require "SecondNature/Core/Runtime/Log"
local Hooks = require "SecondNature/Core/Runtime/Hooks"
local Clock = require "SecondNature/Core/Runtime/Clock"
local Work = require "SecondNature/Core/Runtime/Work"

local Features = {}
Features.FRONT_MS, Features.BACK_MS = 10, 4 -- what Work.tick gets each frame

-- The fixed install order. A module declared that is not named here comes after these, in declaration order.
local ORDER = { "autopilot", "logistics", "defense", "map" }

local declared, declaredOrder = {}, {}
local state = {}       -- id -> { on, why, installed }

local log
local function logger()
    if not log then log = Log.module("feature") end
    return log
end

function Features.declare(decl)
    if type(decl) ~= "table" or type(decl.id) ~= "string" or decl.id == "" then
        return nil, "a feature declaration needs an id"
    end
    if type(decl.install) ~= "function" then return nil, "feature " .. decl.id .. " has no install function" end
    if not declared[decl.id] then declaredOrder[#declaredOrder + 1] = decl.id end
    declared[decl.id] = decl
    return decl
end

local function installOrder()
    local list, named = {}, {}
    for _, id in ipairs(ORDER) do
        named[id] = true
        if declared[id] then list[#list + 1] = id end
    end
    for _, id in ipairs(declaredOrder) do
        if not named[id] then list[#list + 1] = id end
    end
    return list
end

local function settle(id, on, why)
    local s = state[id]
    if not s then
        s = { installed = false }
        state[id] = s
    end
    local changed = s.on ~= on or s.why ~= why
    s.on, s.why = on, why
    return changed
end

-- Asks the Settings function about one module under the guard: a throw (or no function) is `default`.
local function ask(site, fn, id, default)
    if type(fn) ~= "function" then return default end
    local value, done = nil, false
    Log.guard(site, function()
        value = fn(id)
        done = true
    end)
    if done then return value end
    return default
end

function Features.boot(opts)
    opts = opts or {}
    logger()
    -- The one per-frame tick the runtime owns: the clock advances from it. A repeat boot replaces it.
    -- (`opts.each`, when there is one, is the runtime's own per-frame check, run after the clock's tick under its own guard.)
    Hooks.on("core", "OnTickEvenPaused", function()
        Clock.tick()
        if type(opts.each) == "function" then Log.guard("feature:each", opts.each) end
    end, "clock")
    -- The work scheduler runs from the same tick, and its frame ends with the drawing (a repeat boot replaces both).
    Hooks.on("core", "OnTickEvenPaused", function() Work.tick(Features.FRONT_MS, Features.BACK_MS) end, "work")
    Hooks.on("core", "OnPostUIDraw", Work.endFrame, "work.end")
    for _, id in ipairs(installOrder()) do
        local decl = declared[id]
        -- No answer means on; a switch that throws leaves the module as it is.
        local wanted = ask("feature:switch", opts.switch, id, true) ~= false
        local s = state[id]
        if not wanted then
            Hooks.off(id)
            if s and s.installed and not s.failed and not s.undone and type(decl.off) == "function" then
                s.undone = true
                Log.guard("feature:" .. id .. ":off", decl.off, opts.core or {})
            end
            local why = "switched off in the settings"
            if settle(id, false, why) then logger():event("feature.off", { id = id, why = why }) end
        elseif s and s.installed then
            if s.failed then
                -- Installing failed earlier this session: it is not tried again until the game restarts.
                Hooks.off(id)
                settle(id, false, "install failed, see the log")
            else
                Hooks.enable(id)
                s.undone = false
                if settle(id, true, "on") then logger():event("feature.on", { id = id }) end
            end
        else
            Hooks.enable(id)
            local done = false
            Log.guard("feature:" .. id .. ":install", function()
                decl.install(opts.core or {})
                done = true
            end)
            settle(id, done, done and "on" or "install failed, see the log")
            state[id].installed = true
            state[id].failed = not done
            if done then
                logger():event("feature.on", { id = id })
            else
                Hooks.off(id)
                logger():error("feature.install.failed", { id = id })
            end
        end
    end
end

function Features.on(id)
    local s = state[id]
    return s ~= nil and s.on == true
end

function Features.status()
    local list = {}
    for _, id in ipairs(installOrder()) do
        local s, decl = state[id], declared[id]
        list[#list + 1] = { id = id, title = decl.title or id, on = s ~= nil and s.on == true,
            why = s and s.why or "not started" }
    end
    return list
end

return Features
