-- The former ZedWatch unit-test helper (tests/unit/helper.lua), kept for the suites ported with Safety: cases named and
-- counted, `near` for the hand-worked numbers. The planner's grid world double stays with the Defense module.
local T = {}

function T.case(name, fn)
    local ok, err = pcall(fn)
    if not ok then error("FAILED " .. name .. ": " .. tostring(err), 0) end
end

function T.eq(actual, expected, what)
    if actual ~= expected then
        error(string.format("%s: expected %s, got %s", what or "value", tostring(expected), tostring(actual)), 0)
    end
end

function T.near(actual, expected, eps, what)
    -- (Written so that NaN fails: any comparison with it is false.)
    if not (math.abs(actual - expected) <= (eps or 1e-3)) then
        error(string.format("%s: expected %.4f, got %.4f", what or "value", expected, actual), 0)
    end
end

function T.truthy(v, what) if not v then error((what or "condition") .. " was false", 0) end end

-- A zombie snapshot entry.
function T.zed(id, x, y, class, extra)
    local z = { id = id, x = x, y = y, z = 0, class = class, down = false }
    z.dist = math.sqrt(x * x + y * y)
    for k, v in pairs(extra or {}) do z[k] = v end
    return z
end

return T
