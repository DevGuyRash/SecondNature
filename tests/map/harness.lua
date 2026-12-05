-- Harness contracts: invalid arithmetic cannot pass, and the runner must observe the child's outcome.
local T = loadTest and loadTest("map/lib.lua") or dofile("tests/map/lib.lua")

T.test("near rejects NaN and non-numbers in either operand", function()
    local invalid = { 0/0, "1", true, false, {}, function() end }
    for _, value in ipairs(invalid) do
        T.eq(pcall(T.near, value, 1), false)
        T.eq(pcall(T.near, 1, value), false)
    end
    T.eq(pcall(T.near, nil, 1), false)
    T.eq(pcall(T.near, 1, nil), false)
    T.eq(pcall(T.near, 1, 1, 0/0), false)
    T.eq(pcall(T.near, 1, 1, "0"), false)
    T.eq(pcall(T.near, 1, 1, -1), false)
    T.eq(pcall(T.near, 1, 2, 0.5), false)
    T.near(1, 1, 0)
    T.near(1, 1.25, 0.25)
    T.near(1, 1 + 1e-7)
end)

T.test("eq fails on a different value and names it", function()
    local ok, why = pcall(T.eq, 1, 2, "thing")
    T.eq(ok, false)
    assert(tostring(why):find("thing: got 1, want 2", 1, true), tostring(why))
    T.eq(pcall(T.eq, "a", "a"), true)
end)

T.test("a skipped test is reported as skipped, not passed", function()
    local before = T.passed
    T.test("inner skip", function() T.skip("reason") end)
    T.eq(T.passed, before)
    T.eq(T.skipped, 1)
    T.skipped = nil
end)

-- The runner: its exit status follows the children's.
local function run(selector)
    local pipe = assert(io.popen("lua5.1 tests/map/run.lua " .. selector .. " 2>&1; printf '\\nRUNNER_EXIT=%s\\n' \"$?\""))
    local output = pipe:read("*a")
    pipe:close()
    return tonumber(output:match("RUNNER_EXIT=(%d+)\n$")), output
end

T.test("runner rejects an unmatched selector", function()
    if not T.isPlain then T.skip("plain Lua only") end
    local status, output = run("no_such_spec")
    T.eq(status, 1, output)
end)
T.test("runner accepts a passing spec and reports its summary", function()
    if not T.isPlain then T.skip("plain Lua only") end
    local status, output = run("stable_sort")
    T.eq(status, 0, output)
    assert(output:find("1 passed, 0 failed", 1, true), output)
end)

T.finish()
