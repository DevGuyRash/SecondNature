-- Runtime/Log on the game's real file API (getFileWriter, getFileReader) in an isolated cache folder.
-- Run by tools/NativeLogCheck.java, which provides the real file functions, getTimestampMs and nativeBytes(name).
local Log = require "SecondNature/Core/Runtime/Log"
local function check(condition, message) if not condition then error(message, 2) end end
local function eq(actual, expected, message)
    if actual ~= expected then error(message .. ": expected " .. tostring(expected) .. ", got " .. tostring(actual), 2) end
end
local function lines(name)
    local reader = getFileReader(name, false)
    check(reader ~= nil, "cannot read back " .. name)
    local out = {}
    while true do
        local line = reader:readLine()
        if line == nil then break end
        out[#out + 1] = tostring(line)
    end
    reader:close()
    return out
end

local unicode = "Médicaments 医療 🧰"
local limit = 600
Log.config.slots, Log.config.slotBytes = 3, limit
local alpha = Log.module("alpha")
alpha:event("unicode", { text = unicode })
for index = 1, 30 do alpha:event("line" .. index, { text = unicode, n = index }) end
alpha:warn("flush-now")
Log.flush()

local index = lines("SecondNature/log/alpha/index.txt")
check(tonumber(index[1]) >= 1 and tonumber(index[1]) <= 3, "index names a slot")
local seen = 0
for slot = 1, 3 do
    local name = "SecondNature/log/alpha/log-" .. slot .. ".txt"
    local bytes = nativeBytes(name)
    check(bytes > 0, name .. " exists")
    check(bytes <= limit, name .. " stays within the limit: " .. bytes)
    local content = lines(name)
    check(content[1]:find("^Second Nature log alpha | game "), "each file starts with its header: " .. tostring(content[1]))
    seen = seen + #content - 1
end
check(seen < 32 and seen > 4, "older lines were rotated away, newest kept: " .. seen)
local newest = lines("SecondNature/log/alpha/log-" .. index[1] .. ".txt")
check(newest[#newest]:find(" W flush%-now$"), "the newest line is last: " .. newest[#newest])
local with = 0
for _, line in ipairs(newest) do if line:find(unicode, 1, true) then with = with + 1 end end
check(with > 0, "non-ASCII text survives a real write and read")
check(nativeBytes("SecondNature/log/alpha/check.txt") > 0, "the folder check file was written")

-- A restart continues after the slot the index names.
local last = tonumber(index[1])
package.loaded["SecondNature/Core/Runtime/Log"] = nil
nativeForget("SecondNature/Core/Runtime/Log")
local again = require "SecondNature/Core/Runtime/Log"
again.config.slots, again.config.slotBytes = 3, limit
again.module("alpha"):event("restarted")
again.flush()
eq(tonumber(lines("SecondNature/log/alpha/index.txt")[1]), last % 3 + 1, "the next session uses the next slot")

-- The module's folder is its own.
Log.module("beta"):event("only-beta"); Log.flush()
check(nativeBytes("SecondNature/log/beta/log-1.txt") > 0, "beta has a folder of its own")
print("Native log contracts passed using the installed game's real file readers and writers")
