-- Calls into the game that may be missing or may throw. A failure gives nil, never an error, and is not logged here
-- (Runtime/Log.guard logs; this package is plain Lua with no game state).
local Safe = {}

local function index(object, key) return object[key] end

local function results(ok, ...)
    if ok then return ... end
end

-- Run fn(...); its results, or nil when it throws.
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

-- object:method(...) for a game object that may be nil, may lack the method or may throw; nil then.
function Safe.call(object, method, ...)
    if object == nil then return nil end
    local ok, fn = pcall(index, object, method)
    if not ok or type(fn) ~= "function" then return nil end
    return results(pcall(fn, object, ...))
end

return Safe
