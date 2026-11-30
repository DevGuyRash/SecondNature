-- Runs every file in tests/spec, each in a Lua process of its own, so what one file puts
-- in place (stand-ins for the game, loaded modules, globals) cannot reach another.
--   lua5.1 tests/run.lua [path to the game's media folder] [only this spec, by name]
-- A spec file prints "N passed, M failed" as its last line and exits non-zero on a failure.
local media, only = arg[1], arg[2]
local list = io.popen("ls tests/spec/*.lua")
local files = {}
for path in list:lines() do files[#files + 1] = path end
list:close()
table.sort(files)
local passed, failed, broken, skipped = 0, 0, {}, {}
for _, path in ipairs(files) do
    local name = path:match("([^/]+)%.lua$")
    if not only or only == name then
        local command = "lua5.1 " .. path .. (media and (" '" .. media:gsub("'", "'\\''") .. "'") or " ''") .. " 2>&1"
        local run = io.popen(command)
        local last = nil
        for line in run:lines() do
            if line:match("^%d+ passed, %d+ failed$") then last = line
            else
                io.write(line, "\n")
                -- A test that could not run says "SKIP <what>: <why>": counted, and said again at the end, not passed.
                if line:match("^SKIP ") then skipped[#skipped + 1] = name .. ": " .. line end
            end
        end
        run:close()
        local p, f = nil, nil
        if last then p, f = last:match("^(%d+) passed, (%d+) failed$") end
        if not p then
            broken[#broken + 1] = name
        else
            passed, failed = passed + tonumber(p), failed + tonumber(f)
            if tonumber(f) > 0 then broken[#broken + 1] = name end
        end
    end
end
if #broken > 0 then io.write("failing or did not finish: ", table.concat(broken, ", "), "\n") end
for _, line in ipairs(skipped) do io.write("skipped ", line, "\n") end
io.write(string.format("%d passed, %d failed%s\n", passed, failed, #skipped > 0 and (", " .. #skipped .. " skipped") or ""))
os.exit((failed == 0 and #broken == 0) and 0 or 1)
