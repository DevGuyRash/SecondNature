-- Runs the Map specs in plain Lua 5.1, each in a process of its own, as verify does:
--   lua5.1 tests/map/run.lua [only this spec, by name]
-- A spec prints "N passed, M failed" as its last line and exits non-zero on a failure. (verify runs every spec as a check in
-- both lanes; this is for working on them by hand.)
local only = arg[1]
local files = {}
local list = io.popen("ls tests/map/*.lua")
for path in list:lines() do
    local name = path:match("([^/]+)%.lua$")
    if name ~= "lib" and name ~= "run" then files[#files + 1] = { path = path, name = name } end
end
list:close()
table.sort(files, function(a, b) return a.name < b.name end)
local passed, failed, broken, selected = 0, 0, {}, 0
for _, file in ipairs(files) do
    if not only or only == file.name then
        selected = selected + 1
        -- Lua 5.1 popen:close() can report success for a failed child: read the shell status explicitly.
        local run = assert(io.popen("( lua5.1 " .. file.path .. " 2>&1 ); status=$?; printf '\\nCHILD_STATUS=%s\\n' \"$status\""))
        local last, status
        for line in run:lines() do
            if line:match("^CHILD_STATUS=%d+$") then status = tonumber(line:match("=(%d+)$"))
            elseif line:match("^%d+ passed, %d+ failed$") then last = line
            else io.write(line, "\n") end
        end
        run:close()
        local p, f = (last or ""):match("^(%d+) passed, (%d+) failed$")
        if not p then broken[#broken + 1] = file.name
        else
            passed, failed = passed + tonumber(p), failed + tonumber(f)
            if tonumber(f) > 0 or status ~= 0 then broken[#broken + 1] = file.name end
        end
    end
end
if selected == 0 then broken[#broken + 1] = "no spec matches " .. tostring(only) end
if #broken > 0 then io.write("failing or did not finish: ", table.concat(broken, ", "), "\n") end
io.write(string.format("%d passed, %d failed\n", passed, failed))
os.exit((failed == 0 and #broken == 0) and 0 or 1)
