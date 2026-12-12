-- The only way to subscribe to events or wrap game functions. See docs/core/index.md, "Hooks".
--   Hooks.on(module, event, fn[, id[, opts]])        guarded handler; a repeated id replaces the earlier registration
--       opts.rest = false  a failure is logged (rate-limited) but the handler is never rested: it runs again next time
--                          (per-frame, state-critical handlers that must recover on the next frame)
--   Hooks.off(module) / Hooks.enable(module)         take a module's handlers out and let its wrappers pass through / put them back
--   Hooks.wrap(module, owner, name, wrapper, opts)   wrapper(nextFn, ...) in a chain
--       opts.outermost  stay outside wrappers other mods add later (re-checked on the first tick)
--       opts.add        the game leaves the method undefined: a missing target gets a no-op inside
--       opts.id         names the layer, so a new closure under the same id replaces the wrapper (a hook put in again)
--       opts.instance   `owner` is one of many instances wrapped the same way: they share one guard state
--   Hooks.wrapClass(module, javaClass, method, wrapper[, opts])   the same for a Java class's Lua-visible method
--   Hooks.original(owner, name)                      the function under every wrapper installed here
--   Hooks.isOff(module)                              whether the module has been switched off
--   Hooks.quiet(except, fn, ...)                     runs fn with every other module's wrappers passing straight through
--   Hooks.swap(owner, name, temp, fn, ...)           `temp` in place of the function for one call of fn, always restored
-- A module that is off registers nothing, and its wrappers (which cannot be taken out) pass straight through. A
-- missing event, function or class is skipped with one warning per module and target. Nothing here touches the
-- game until it is called.
local Log = require "SecondNature/Core/Runtime/Log"

local Hooks = {}

local function pack(...) return { n = select("#", ...), ... } end
local function noop() end

-- Where a table keeps its chains: on the table itself, so a wrapped instance and its chains are freed together
-- (Kahlua has no weak tables to do it for a registry).
local KEY = "_secondNatureHooks"

local serial = 0
local function nextSerial()
    serial = serial + 1
    return serial
end

-- Per module: { off = bool, handlers = { entry, ... }, byId = { [id] = entry } }. A module nobody has named is on.
local modules = {}
local function record(module)
    local m = modules[module]
    if not m then
        m = { off = false, handlers = {}, byId = {} }
        modules[module] = m
    end
    return m
end

local function isOff(module)
    local m = modules[module]
    return m ~= nil and m.off
end

-- Whether a module has been switched off (a module nobody has switched off, or named, is on): what the core's HUD pieces
-- and tooltip sections ask, so a switched-off feature draws nothing.
function Hooks.isOff(module) return isOff(module) == true end

-- While `Hooks.quiet(except, fn)` runs, every wrapper installed here for a module other than `except` passes straight through,
-- so a read of what other mods draw does not take in the core's own modules' wrappers.
local quietExcept = nil
function Hooks.quiet(except, fn, ...)
    local before = quietExcept
    quietExcept = except
    local r = pack(pcall(fn, ...))
    quietExcept = before
    return unpack(r, 1, r.n)
end

local warned = {}
local function skipped(module, target, why)
    local key = tostring(module) .. "|" .. target
    if warned[key] then return end
    warned[key] = true
    Log.module(module):warn("hook.skipped", { target = target, why = why })
end

local function eventOf(name)
    local event = Events and Events[name]
    if event and type(event.Add) == "function" then return event end
    return nil
end

local function detach(entry)
    if entry.active then
        local source = entry.source
        if source and type(source.Remove) == "function" then source.Remove(entry.handler) end
        entry.active = false
    end
end

-- Each registration has its own guard site, so a healthy handler on the same event never resets (or hides) the
-- failures of another. An id gives the site a stable name across re-installs.
function Hooks.on(module, event, fn, id, opts)
    if isOff(module) or type(fn) ~= "function" then return nil end
    local source = eventOf(event)
    if not source then
        skipped(module, "event " .. tostring(event), "no such event in this build")
        return nil
    end
    local m = record(module)
    local key = id ~= nil and tostring(id) or nil
    if key and m.byId[key] then
        local old = m.byId[key]
        detach(old)
        old.dead = true
        for i = #m.handlers, 1, -1 do
            if m.handlers[i] == old then table.remove(m.handlers, i) end
        end
    end
    local site = tostring(module) .. ":" .. tostring(event) .. (key and (":" .. key) or ("#" .. nextSerial()))
    local entry = { event = event, source = source, active = false, dead = false }
    local guard = (opts and opts.rest == false) and Log.guardSteady or Log.guard
    entry.handler = function(...)
        if entry.dead or isOff(module) then return end
        return guard(site, fn, ...)
    end
    source.Add(entry.handler)
    entry.active = true
    m.handlers[#m.handlers + 1] = entry
    if key then m.byId[key] = entry end
    return entry.handler
end

local function notifyOff(module, m)
    for _, change in ipairs(m.lifecycle or {}) do Log.guard(tostring(module) .. ":lifecycle.off:" .. change.id, change.off) end
end

-- Takes the module's handlers out of their events; its wrappers pass through; later registrations are ignored. What the
-- module registered with `Hooks.lifecycle` is told (after its handlers are out), so a change that has no handler to remove
-- (another mod's listener the module had taken over) is put back at once.
function Hooks.off(module)
    local m = record(module)
    m.off = true
    for _, entry in ipairs(m.handlers) do detach(entry) end
    notifyOff(module, m)
end

-- `Hooks.lifecycle(module, id, off, on)`: `off()` runs when the module is switched off and `on()` when it is switched on
-- again (after its handlers are back). The same id replaces the earlier pair. Nothing is registered for a module that is off.
function Hooks.lifecycle(module, id, off, on)
    local m = record(module)
    if m.off or type(off) ~= "function" then return false end
    m.lifecycle = m.lifecycle or {}
    for i = #m.lifecycle, 1, -1 do if m.lifecycle[i].id == id then table.remove(m.lifecycle, i) end end
    m.lifecycle[#m.lifecycle + 1] = { id = id, off = off, on = on }
    return true
end

-- The module is on again: handlers it had come back, its wrappers work again.
function Hooks.enable(module)
    local m = modules[module]
    if not m then return end
    m.off = false
    for _, entry in ipairs(m.handlers) do
        if not entry.active and not entry.dead then
            local source = eventOf(entry.event)
            if source then
                source.Add(entry.handler)
                entry.source, entry.active = source, true
            end
        end
    end
    for _, change in ipairs(m.lifecycle or {}) do
        if change.on then Log.guard(tostring(module) .. ":lifecycle.on:" .. change.id, change.on) end
    end
end

local function chainOf(owner, name, create)
    local byName = rawget(owner, KEY)
    if not byName then
        if not create then return nil end
        byName = {}
        rawset(owner, KEY, byName)
    end
    local chain = byName[name]
    if not chain and create then
        chain = { layers = {} }
        byName[name] = chain
    end
    return chain
end

local function onTop(chain, top)
    for _, layer in ipairs(chain.layers) do
        if layer.fn == top then return true end
    end
    return false
end

-- Marks an error that came out of `nextFn` (the game's, or the next layer's): it is the caller's to get, not a fault of
-- the wrapper that happened to be on the stack.
local DOWNSTREAM = {}

-- One call through one layer. A wrapper that returns without calling `nextFn` consumes the call.
local function dispatch(entry, ...)
    local inner = entry.inner
    if entry.superseded or isOff(entry.module) or (quietExcept ~= nil and entry.module ~= quietExcept) then return inner(...) end
    local called, failure, result = false, nil, nil
    local function nextFn(...)
        called = true
        local r = pack(pcall(inner, ...))
        if not r[1] then
            failure = r
            error(DOWNSTREAM, 0)
        end
        result = r
        return unpack(r, 2, r.n)
    end
    local finished, out = false, nil
    Log.guard(entry.site, function(...)
        local r = pack(pcall(entry.wrapper, nextFn, ...))
        if r[1] then
            out, finished = r, true
            r = nil
        elseif r[2] ~= DOWNSTREAM then
            -- The wrapper's own fault: the guard logs it against this layer.
            error(r[2], 0)
        end
        -- A downstream error returns normally here: it is not charged to the wrapper.
    end, ...)
    if finished then return unpack(out, 2, out.n) end
    if failure then error(failure[2], 0) end
    -- The wrapper failed, or is resting. If it had already run the game's own function, that stands.
    if called and result then return unpack(result, 2, result.n) end
    return inner(...)
end

local function install(module, owner, name, wrapper, opts, chain, inner)
    local entry = { module = module, name = name, wrapper = wrapper, inner = inner, id = opts.id,
        outermost = opts.outermost == true, instance = opts.instance == true }
    entry.site = tostring(module) .. ":" .. tostring(name) .. (entry.instance and "" or ("#" .. nextSerial()))
    entry.fn = function(...) return dispatch(entry, ...) end
    owner[name] = entry.fn
    chain.layers[#chain.layers + 1] = entry
    return entry
end

-- A layer that something else has been put over: a new layer goes on top of it. The old layer passes straight
-- through, so the wrapper runs once, outside the wrapper that came after it.
local function reinstall(owner, name, layer, chain)
    layer.superseded = true
    for i = #chain.layers, 1, -1 do
        if chain.layers[i] == layer then table.remove(chain.layers, i) end
    end
    return install(layer.module, owner, name, layer.wrapper, layer, chain, owner[name])
end

local pending, ticking, tickSource = {}, nil, nil

local function settle()
    if ticking then
        if type(tickSource.Remove) == "function" then tickSource.Remove(ticking) end
        ticking, tickSource = nil, nil
    end
    local list = pending
    pending = {}
    for _, item in ipairs(list) do
        local entry, owner = item.entry, item.owner
        if not entry.superseded and not isOff(entry.module) and owner[entry.name] ~= entry.fn
            and type(owner[entry.name]) == "function" then
            local chain = chainOf(owner, entry.name, true)
            reinstall(owner, entry.name, entry, chain)
        end
    end
end

-- Lua may be reloaded while the game's event lists survive. Retire only this
-- registry's subscriptions, including handlers already in a dispatch snapshot.
local function retireEvents(previous)
    for module, m in pairs(modules) do
        for _, entry in ipairs(m.handlers) do
            entry.dead = true
            detach(entry)
        end
        -- Return a listener the module displaced only to the event list it came from.
        if not m.off and previous == Events then notifyOff(module, m) end
        m.lifecycle = nil
    end
    pending = {}
    settle()
end

function Hooks.begin(state)
    if state.retireEvents and state.retireEvents ~= retireEvents then state.retireEvents(state.events) end
    state.retireEvents, state.events = retireEvents, Events
end

local function queue(owner, entry)
    for _, item in ipairs(pending) do
        if item.entry == entry then return end
    end
    pending[#pending + 1] = { owner = owner, entry = entry }
    if not ticking then
        local tick = eventOf("OnTick")
        if tick then
            ticking = function() Log.guard("hooks:settle", settle) end
            tickSource = tick
            tick.Add(ticking)
        end
    end
end

function Hooks.wrap(module, owner, name, wrapper, opts)
    if isOff(module) then return nil end
    opts = opts or {}
    if type(owner) ~= "table" or type(wrapper) ~= "function" then
        skipped(module, tostring(name), "nothing to wrap")
        return nil
    end
    local inner, added = owner[name], false
    if type(inner) ~= "function" then
        if not opts.add then
            skipped(module, tostring(name), "no such function in this build")
            return nil
        end
        inner, added = noop, true
    end
    local chain = chainOf(owner, name, true)
    -- The same wrapper (or the same id) asked for again, as a hook put in at each world start.
    for _, layer in ipairs(chain.layers) do
        if layer.module == module and not layer.superseded
            and ((opts.id ~= nil and layer.id == opts.id) or layer.wrapper == wrapper) then
            layer.wrapper = wrapper
            if onTop(chain, owner[name]) then
                -- Already outside: another mod may still wrap over it before the first tick, so look once more then too.
                if layer.outermost or opts.outermost then
                    layer.outermost = true
                    queue(owner, layer)
                end
                return layer.fn
            end
            local fresh = reinstall(owner, name, layer, chain)
            if fresh.outermost or opts.outermost then
                fresh.outermost = true
                queue(owner, fresh)
            end
            return fresh.fn
        end
    end
    if not chain.seen then
        chain.seen = true
        if not added then chain.original = inner end
    end
    local entry = install(module, owner, name, wrapper, opts, chain, inner)
    if entry.outermost then queue(owner, entry) end
    return entry.fn
end

-- A Java class's methods are reached through its class metatable; patching `__index` there patches every call.
function Hooks.wrapClass(module, javaClass, method, wrapper, opts)
    local metas = __classmetatables
    local class = javaClass and javaClass.class
    local meta = metas and class and metas[class]
    local methods = meta and meta.__index
    if type(methods) ~= "table" then
        if not isOff(module) then skipped(module, "class method " .. tostring(method), "no such class in this build") end
        return nil
    end
    return Hooks.wrap(module, methods, method, wrapper, opts)
end

function Hooks.original(owner, name)
    if type(owner) ~= "table" then return nil end
    local chain = chainOf(owner, name, false)
    if chain and chain.seen then return chain.original end
    return owner[name]
end

-- Runs fn(...) with owner[name] set to `temp`, and puts back what was there, whatever fn does. Returns what
-- pcall does: true and fn's results, or false and the error. A function that was inherited stays inherited.
function Hooks.swap(owner, name, temp, fn, ...)
    local own = rawget(owner, name)
    owner[name] = temp
    local r = pack(pcall(fn, ...))
    owner[name] = own
    return unpack(r, 1, r.n)
end

return Hooks
