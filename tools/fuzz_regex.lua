-- Driver for tools/fuzz_regex.py: runs the shared Core/Lang/Regex module on cases read from
-- standard input and prints what it answered and how many Lua VM instructions each
-- call took (counted by a debug hook, not by the module's own accounting).
--   P <hex pattern>   compile; prints  C ok  or  C no <hex reason>  or  C crash <hex error>
--   T <hex text>      match the last pattern on the lower-cased text; prints
--                     R <1|0|nil|crash> <instructions> [hex error]
-- Standard Lua 5.1, run from the repository root.
package.path = "mods/SecondNature/common/media/lua/client/?.lua;" .. package.path
local Regex = require "SecondNature/Core/Lang/Regex"

local function unhex(s) return (string.gsub(s, "%x%x", function(h) return string.char(tonumber(h, 16)) end)) end
local function hex(s) return (string.gsub(s, ".", function(c) return string.format("%02x", string.byte(c)) end)) end

local GRAIN = 100
local ticks = 0
local function tick() ticks = ticks + 1 end

local current = nil
for line in io.lines() do
    local kind, data = string.match(line, "^(%a) ?(%x*)$")
    if kind == "P" then
        current = nil
        local ok, r, why = pcall(Regex.compile, unhex(data))
        if not ok then io.write("C crash ", hex(tostring(r)), "\n")
        elseif r then current = r io.write("C ok\n")
        else io.write("C no ", hex(tostring(why)), "\n") end
    elseif kind == "T" and not current then
        io.write("R none 0\n")
    elseif kind == "T" then
        local text = string.lower(unhex(data))
        ticks = 0
        debug.sethook(tick, "", GRAIN)
        local ok, hit = pcall(current.matches, current, text)
        debug.sethook()
        local cost = ticks * GRAIN
        if not ok then io.write("R crash ", cost, " ", hex(tostring(hit)), "\n")
        elseif hit == nil then io.write("R nil ", cost, "\n")
        else io.write("R ", hit and "1" or "0", " ", cost, "\n") end
    end
end
