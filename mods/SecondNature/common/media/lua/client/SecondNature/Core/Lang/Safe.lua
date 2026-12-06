-- Calls into the game that may be missing or may throw. A failure gives exactly one nil, never an error and never
-- no value at all (tostring() and string.format() fail on a missing argument in Kahlua). Nothing is logged here:
-- Runtime/Log.guard logs, and Safe.invoke is how it gets the real exception. Plain Lua, no game state.
local Safe = {}

local function index(object, key) return object[key] end

local function results(ok, ...)
    if ok then return ... end
    return nil
end

-- Run fn(...); its results, or one nil when it throws or is not a function.
function Safe.try(fn, ...)
    if type(fn) ~= "function" then return nil end
    return results(pcall(fn, ...))
end

-- fn()'s first result, or `fallback` when it throws or gives nil (false and 0 are real answers).
function Safe.read(fn, fallback)
    local value = Safe.try(fn)
    if value == nil then return fallback end
    return value
end

-- object:method(...) with the failure kept: true and the results; or false and the error message when the lookup or
-- the call threw. A nil object or a missing method is not a failure: true and one nil.
function Safe.invoke(object, method, ...)
    if object == nil then return true, nil end
    local ok, fn = pcall(index, object, method)
    if not ok then return false, fn end
    if type(fn) ~= "function" then return true, nil end
    return pcall(fn, object, ...)
end

-- Whether `object` is a game object (not nil, text or a number) that has `method`: indexing text or a number would reach
-- the string library or fail.
function Safe.has(object, method)
    return object ~= nil and type(object) ~= "string" and type(object) ~= "number" and object[method] ~= nil
end

-- object:method(...) for a game object that may be nil, may lack the method or may throw; one nil then.
function Safe.call(object, method, ...)
    return results(Safe.invoke(object, method, ...))
end

return Safe
