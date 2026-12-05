-- The module registry. Each feature folder's Feature.lua returns a declaration
--   { id = "logistics", title = "Logistics", settings = { ... }, install = function(core) ... end }
-- which is handed to `Features.declare`. `Features.boot(opts)` then decides, for each declared module in the fixed
-- order, whether it runs, and calls `install(core)` for those that do.
--   Features.declare(decl)       -> decl, or nil and why
--   Features.boot(opts)          opts.switch(id) -> bool (default true: the Settings service supplies it);
--                                opts.conflict(id) -> reason or nil (the former mods enabled alongside; Data/Legacy
--                                supplies it); opts.core is handed to `install`
--   Features.on(id)              whether the module is installed and on
--   Features.status()            list of { id, title, on, why }, in install order
-- A module that is off registers nothing: it is switched off in Hooks before anything of it can subscribe. Boot may run
-- again at the next world; a module that was installed and is now off has its handlers taken out and its wrappers pass
-- through, and one switched back on gets its handlers back (it is not installed twice).
local Log = require "SecondNature/Core/Runtime/Log"
local Hooks = require "SecondNature/Core/Runtime/Hooks"

local Features = {}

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

function Features.boot(opts)
    opts = opts or {}
    logger()
    local switch, conflict = opts.switch, opts.conflict
    for _, id in ipairs(installOrder()) do
        local decl = declared[id]
        local wanted = true
        if switch then
            local value = switch(id)
            wanted = value ~= false and value ~= nil
        end
        local reason = conflict and conflict(id) or nil
        local s = state[id]
        if not wanted or reason then
            Hooks.off(id)
            local why = reason and ("off while " .. tostring(reason) .. " is enabled") or "switched off in the settings"
            if settle(id, false, why) then logger():event("feature.off", { id = id, why = why }) end
        elseif s and s.installed then
            Hooks.enable(id)
            if s.failed then
                -- Installing failed earlier this session: it is not tried again until the game restarts.
                Hooks.off(id)
            elseif settle(id, true, "on") then
                logger():event("feature.on", { id = id })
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
