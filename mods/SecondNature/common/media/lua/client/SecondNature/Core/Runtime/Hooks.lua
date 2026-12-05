-- The only way to subscribe to events or wrap game functions. See docs/core/index.md, "Hooks".
--   Hooks.on(module, event, fn)                      guarded handler; nothing if the event does not exist in this build
--   Hooks.off(module) / Hooks.enable(module)         take a module's handlers out and let its wrappers pass through / put them back
--   Hooks.wrap(module, owner, name, wrapper, opts)   wrapper(nextFn, ...) in a chain; opts.outermost stays outside later wrappers
--   Hooks.wrapClass(module, javaClass, method, wrapper)   the same for a Java class's Lua-visible method
--   Hooks.original(owner, name)                      the function under every wrapper installed here
--   Hooks.swap(owner, name, temp, fn, ...)           `temp` in place of the function for one call of fn, always restored
-- A module that is off registers nothing, and its wrappers (which cannot be taken out) pass straight through.
-- Nothing here touches the game until it is called.
local Log = require "SecondNature/Core/Runtime/Log"

local Hooks = {}

local function pack(...) return { n = select("#", ...), ... } end

-- Per module: { off = bool, handlers = { {event, handler}, ... } }. A module nobody has named is on.
local modules = {}
local function record(module)
    local m = modules[module]
    if not m then
        m = { off = false, handlers = {} }
        modules[module] = m
    end
    return m
end

local function isOff(module)
    local m = modules[module]
    return m ~= nil and m.off
end

local function eventOf(name)
    local event = Events and Events[name]
    if event and type(event.Add) == "function" then return event end
    return nil
end

function Hooks.on(module, event, fn)
    if isOff(module) or type(fn) ~= "function" then return nil end
    local source = eventOf(event)
    if not source then return nil end
    local site = tostring(module) .. ":" .. tostring(event)
    local entry = { event = event, active = false }
    entry.handler = function(...)
        if isOff(module) then return end
        return Log.guard(site, fn, ...)
    end
    source.Add(entry.handler)
    entry.active = true
    local list = record(module).handlers
    list[#list + 1] = entry
    return entry.handler
end

-- Takes the module's handlers out of their events; its wrappers pass through; later registrations are ignored.
function Hooks.off(module)
    local m = record(module)
    m.off = true
    for _, entry in ipairs(m.handlers) do
        if entry.active then
            local source = eventOf(entry.event)
            if source and type(source.Remove) == "function" then source.Remove(entry.handler) end
            entry.active = false
        end
    end
end

-- The module is on again: handlers it had come back, its wrappers work again.
function Hooks.enable(module)
    local m = modules[module]
    if not m then return end
    m.off = false
    for _, entry in ipairs(m.handlers) do
        if not entry.active then
            local source = eventOf(entry.event)
            if source then
                source.Add(entry.handler)
                entry.active = true
            end
        end
    end
end

-- owner -> name -> { original = fn, layers = { entry, ... } }
local chains = setmetatable({}, { __mode = "k" })
local pending, ticking = {}, nil

local function chainOf(owner, name, create)
    local byName = chains[owner]
    if not byName then
        if not create then return nil end
        byName = {}
        chains[owner] = byName
    end
    local chain = byName[name]
    if not chain and create then
        chain = { layers = {} }
        byName[name] = chain
    end
    return chain
end

-- One call through one layer. A wrapper that returns without calling `nextFn` consumes the call.
local function dispatch(entry, ...)
    local inner = entry.inner
    if entry.superseded or isOff(entry.module) then return inner(...) end
    local called, failure, result = false, nil, nil
    local function nextFn(...)
        called = true
        local r = pack(pcall(inner, ...))
        if not r[1] then
            failure = r
            error(r[2], 0)
        end
        result = r
        return unpack(r, 2, r.n)
    end
    local finished, out = false, nil
    Log.guard(entry.site, function(...)
        out = pack(entry.wrapper(nextFn, ...))
        finished = true
    end, ...)
    if finished then return unpack(out, 1, out.n) end
    -- The wrapper failed, or is resting. If it had already run the game's own function, that stands.
    if called then
        if failure then error(failure[2], 0) end
        if result then return unpack(result, 2, result.n) end
    end
    return inner(...)
end

local function install(module, owner, name, wrapper, opts, chain)
    local inner = owner[name]
    local entry = { module = module, owner = owner, name = name, wrapper = wrapper, inner = inner,
        site = tostring(module) .. ":" .. tostring(name), outermost = opts and opts.outermost == true }
    entry.fn = function(...) return dispatch(entry, ...) end
    owner[name] = entry.fn
    chain.layers[#chain.layers + 1] = entry
    return entry
end

-- On the first tick: a wrapper that asked to be outermost and was wrapped over puts a new layer on top. Its old
-- layer passes straight through, so the wrapper runs once, outside the wrapper that came after it.
local function settle()
    if ticking then
        local tick = eventOf("OnTick")
        if tick and type(tick.Remove) == "function" then tick.Remove(ticking) end
        ticking = nil
    end
    local list = pending
    pending = {}
    for _, entry in ipairs(list) do
        if not entry.superseded and not isOff(entry.module) and entry.owner[entry.name] ~= entry.fn then
            local chain = chainOf(entry.owner, entry.name, true)
            entry.superseded = true
            local fresh = install(entry.module, entry.owner, entry.name, entry.wrapper, nil, chain)
            fresh.outermost = true
        end
    end
end

function Hooks.wrap(module, owner, name, wrapper, opts)
    if isOff(module) or type(owner) ~= "table" or type(wrapper) ~= "function" then return nil end
    local inner = owner[name]
    if type(inner) ~= "function" then return nil end
    local chain = chainOf(owner, name, true)
    -- The same wrapper asked for again (a hook installed at each world start) is the one already there.
    for _, layer in ipairs(chain.layers) do
        if layer.module == module and layer.wrapper == wrapper and not layer.superseded then return layer.fn end
    end
    if not chain.original then chain.original = inner end
    local entry = install(module, owner, name, wrapper, opts, chain)
    if entry.outermost then
        pending[#pending + 1] = entry
        if not ticking then
            local tick = eventOf("OnTick")
            if tick then
                ticking = function() Log.guard("hooks:settle", settle) end
                tick.Add(ticking)
            end
        end
    end
    return entry.fn
end

-- A Java class's methods are reached through its class metatable; patching `__index` there patches every call.
function Hooks.wrapClass(module, javaClass, method, wrapper)
    local metas = __classmetatables
    local class = javaClass and javaClass.class
    local meta = metas and class and metas[class]
    local methods = meta and meta.__index
    if type(methods) ~= "table" then return nil end
    return Hooks.wrap(module, methods, method, wrapper)
end

function Hooks.original(owner, name)
    local chain = type(owner) == "table" and chainOf(owner, name, false)
    if chain and chain.original then return chain.original end
    return type(owner) == "table" and owner[name] or nil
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
