-- Harness contracts: invalid arithmetic cannot pass, and the runner must observe the child's outcome.
package.path = "tests/?.lua;" .. package.path
local T = require "lib"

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

local function quoted(s) return "'" .. s:gsub("'", "'\\''") .. "'" end
local function runner(child, selector)
    local code = "arg = { [1] = '', [2] = " .. string.format("%q", selector or "util_json") .. " }\n"
    if child then
        -- Replace only the child command; execute the real runner and its shell status handling.
        code = code .. "local popen = io.popen\nio.popen = function(command)\n"
            .. "command = command:gsub('lua5%.1 tests/spec/util_json%.lua', function() return "
            .. string.format("%q", "lua5.1 -e " .. quoted(child .. "; os.exit(0)")) .. " end)\nreturn popen(command)\nend\n"
    end
    code = code .. "dofile('tests/run.lua')"
    local pipe = assert(io.popen("lua5.1 -e " .. quoted(code) .. "; printf '\\nRUNNER_EXIT=%s\\n' \"$?\""))
    local output = pipe:read("*a")
    pipe:close()
    return tonumber(output:match("RUNNER_EXIT=(%d+)\n$")), output
end

T.test("runner rejects a nonzero child even after a passing summary", function()
    local status, output = runner('io.write("1 passed, 0 failed\\n"); os.exit(7)')
    T.eq(status, 1, output)
end)
T.test("runner rejects a successful child without a summary", function()
    local status, output = runner('os.exit(0)')
    T.eq(status, 1, output)
end)
T.test("runner rejects an unmatched selector", function()
    local status, output = runner(nil, "no_such_spec")
    T.eq(status, 1, output)
end)
T.test("runner accepts a passing child and rejects a failed summary even with exit zero", function()
    local status, output = runner('io.write("1 passed, 0 failed\\n")')
    T.eq(status, 0, output)
    status, output = runner('io.write("0 passed, 1 failed\\n")')
    T.eq(status, 1, output)
end)

T.finish()
