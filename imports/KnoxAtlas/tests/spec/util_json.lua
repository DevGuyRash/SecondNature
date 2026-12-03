-- Util, JSON, the work queue and the log. Expected values are worked out by hand from the request or from the game's own
-- rules, never from the code under test.
--   lua5.1 tests/run.lua [path to the game's media folder] util_json
package.path = "tests/?.lua;" .. package.path
local T = require "lib"
local test, eq = T.test, T.eq

local Util = require "KnoxAtlas/Util"
local Json = require "KnoxAtlas/Json"
local Items = require "KnoxAtlas/Items"
local Log = T.quietLog()

-- Utilities ------------------------------------------------------------------
test("compass: +x is east, +y is south, every octant", function()
    local want = { { 1, 0, "E" }, { 1, 1, "SE" }, { 0, 1, "S" }, { -1, 1, "SW" }, { -1, 0, "W" }, { -1, -1, "NW" }, { 0, -1, "N" }, { 1, -1, "NE" }, { 0, 0, "E" } }
    for _, w in ipairs(want) do eq(Util.compass(0, 0, w[1], w[2]), w[3]) end
end)
test("project clamps to the segment ends", function()
    local d, x, y, t = Util.project(5, 3, 0, 0, 10, 0)
    eq(d, 3) eq(x, 5) eq(y, 0) eq(t, 0.5)
    d, x = Util.project(13, 4, 0, 0, 10, 0)
    eq(d, 5) eq(x, 10)
end)
test("distances and durations read naturally", function()
    eq(Util.distance(322, false), "320 m") eq(Util.distance(1499, false), "1.5 km")
    eq(Util.duration(42), "42 s") eq(Util.duration(150), "3 min") eq(Util.duration(4620), "1 h 17 min")
end)
test("sortBy keeps ties in order", function()
    local l = Util.sortBy({ { 1, "a" }, { 0, "b" }, { 1, "c" }, { 0, "d" } }, function(v) return v[1] end)
    eq(l[1][2] .. l[2][2] .. l[3][2] .. l[4][2], "bdac")
end)

-- JSON -------------------------------------------------------------------------
test("json encodes to the documented text", function()
    eq(Json.encode({ b = true, a = { 1, 2.5, -3 }, c = 'q"\\\n' }), '{"a":[1,2.5,-3],"b":true,"c":"q\\"\\\\\\n"}')
    eq(Json.encode({}), "{}")
    eq(Json.encode({ x = 1 / 0 }), '{"x":null}') eq(Json.encode({ 0.000024 }), "[0.000024]", "small numbers survive")
end)
test("a null outside strings is found, one inside a string is not", function()
    eq(Json.hasNull('[1,null]'), true)
    eq(Json.hasNull('{"a":[24,48,null]}'), true)
    eq(Json.hasNull('{"a":null}'), true)
    eq(Json.hasNull('{"proof":"[null]"}'), false)
    -- An escaped quote does not end the string, an escaped backslash before the closing quote does.
    eq(Json.hasNull('{"a":"x\\"null"}'), false)
    eq(Json.hasNull('{"a":"x\\\\","b":null}'), true)
    eq(Json.hasNull('{"name":"nullable","n":1}'), false)
    eq(Json.hasNull('[1,2]'), false)
end)

test("json survives a round trip", function()
    local v = Json.decode(Json.encode({ list = { "x", "y" }, n = -12.25, t = { k = { deep = "v\tw" } } }))
    eq(v.list[2], "y") eq(v.n, -12.25) eq(v.t.k.deep, "v\tw")
end)
test("json rejects damaged text instead of guessing", function()
    for _, bad in ipairs({ "", "{", '{"a":1', "[1,]", '{"a" 1}', '"open', "nope", "{} x" }) do
        local v, why = Json.decode(bad)
        eq(v, nil, bad) assert(why, "no reason for " .. bad)
    end
end)


-- Work -------------------------------------------------------------------------------
local Work = require "KnoxAtlas/Work"
test("a job that replaces or cancels itself is neither finished nor run on", function()
    local log, clock2 = {}, 0
    getTimestampMs = function() clock2 = clock2 + 0.25 return clock2 end
    local ran = 0
    Work.now("a", function()
        ran = ran + 1
        if ran == 1 then Work.now("a", function() return true end, function() log[#log + 1] = "new" end) end
        return false
    end, function() log[#log + 1] = "old" end)
    for _ = 1, 5 do Work.tick(3, 3) end
    eq(ran, 1) eq(table.concat(log, ","), "new") eq(Work.busy(), false)
end)
test("a job that throws tells its owner and does not block the next", function()
    local realPrint = print print = function() end
    local told, after = false, false
    Work.add("bad", function() error("boom") end, function() told = "done" end, function() told = "failed" end)
    Work.add("good", function() return true end, function() after = true end)
    for _ = 1, 5 do Work.tick(3, 3) end
    print = realPrint getTimestampMs = nil
    eq(told, "failed") eq(after, true)
end)


-- Log ----------------------------------------------------------------------------------
test("an interaction is logged from intent to outcome with one id", function()
    local lines = {}
    Log.sink = function(text) lines[#lines + 1] = Json.decode(text) end
    local trace = Log.begin("test.action", { ctx = 1 })
    Log.step("did something", { detail = 5 })
    trace:finish(true, "done")
    Log.sink = function() end
    eq(lines[1].ev, "intent") eq(lines[2].what, "did something") eq(lines[3].ev, "outcome") eq(lines[3].ok, true)
    eq(lines[1].tr, lines[2].tr) eq(lines[2].tr, lines[3].tr) eq(Log.current, nil)
end)
test("the log names no one's folder: home folders and Steam accounts in paths become ~", function()
    local lines, printed = {}, {}
    Log.sink = function(text) lines[#lines + 1] = Json.decode(text) end
    local realPrint = print
    print = function(s) printed[#printed + 1] = s end
    -- An error from a mod file as the game words it on Windows, through the hook guard.
    Log.guard("paths", function() error("C:\\Users\\Jane Doe\\Zomboid\\mods\\KnoxAtlas\\42\\media\\lua\\client\\KnoxAtlas\\Items.lua:17: boom", 0) end)
    Log.info("manifest", { layout = "KnoxAtlas:/home/rashino/.local/share/Steam/steamapps/workshop/content/108600/3839405735/mods/KnoxAtlas/42:2.2.0",
        mac = "/Users/jdoe/Zomboid/Logs", old = "C:\\Documents and Settings\\bob\\Zomboid", steam = "D:\\Steam\\userdata\\123456789\\108600\\remote",
        plain = "Zomboid/Lua/KnoxAtlas/export-1.txt", word = "the users of the map",
        -- Windows takes any case: these name the same folders.
        upper = "C:/USERS/Alice/mod.lua", oldUpper = "C:\\DOCUMENTS AND SETTINGS\\Bob\\x" })
    print = realPrint
    Log.sink = function() end
    local fault, info
    for _, l in ipairs(lines) do if l.ev == "fault" then fault = l elseif l.ev == "manifest" then info = l end end
    eq(fault.message, "C:\\Users\\~\\Zomboid\\mods\\KnoxAtlas\\42\\media\\lua\\client\\KnoxAtlas\\Items.lua:17: boom")
    eq(info.layout, "KnoxAtlas:/home/~/.local/share/Steam/steamapps/workshop/content/108600/3839405735/mods/KnoxAtlas/42:2.2.0")
    eq(info.mac, "/Users/~/Zomboid/Logs") eq(info.old, "C:\\Documents and Settings\\~\\Zomboid") eq(info.steam, "D:\\Steam\\userdata\\~\\108600\\remote")
    eq(info.plain, "Zomboid/Lua/KnoxAtlas/export-1.txt", "a path in no one's folder is kept") eq(info.word, "the users of the map")
    eq(info.upper, "C:/USERS/~/mod.lua") eq(info.oldUpper, "C:\\DOCUMENTS AND SETTINGS\\~\\x")
    -- The game's console gets the same line.
    local console = table.concat(printed, "\n")
    eq(string.find(console, "Jane", 1, true), nil) assert(string.find(console, "Users\\\\~", 1, true), console)
end)
test("an interaction that ends after its parent does not revive it", function()
    local parent = Log.begin("menu") local child = Log.begin("map.open")
    Log.current = parent parent:finish(true, "done") eq(Log.current, nil)
    Log.current = child child:finish(true, "open") eq(Log.current, nil)
end)
test("a failing hook is reported with state, closes its interaction, rests and is tried again", function()
    local lines = {}
    Log.sink = function(text) lines[#lines + 1] = Json.decode(text) end
    local realPrint = print
    print = function() end
    local calls = 0
    for _ = 1, 20 do Log.guard("bad", function() calls = calls + 1 Log.begin("inner") error("boom") end) end
    print = realPrint
    Log.sink = function() end
    eq(calls, 8) eq(Log.current, nil)
    local fault, reports
    for _, l in ipairs(lines) do if l.ev == "fault" then fault, reports = l, (reports or 0) + 1 end end
    eq(fault.resting, true) assert(fault.message:find("boom")) assert(reports <= 12)
end)
test("failures with successes in between never switch a hook off, nor flood the log", function()
    local lines = 0
    Log.sink = function(text) if text:find('"fault"', 1, true) then lines = lines + 1 end end
    local realPrint = print print = function() end
    local calls = 0
    for i = 1, 200 do Log.guard("sometimes", function() calls = calls + 1 if i % 2 == 0 then error("odd") end end) end
    print = realPrint Log.sink = function() end
    -- Each success resets the consecutive count, so all 100 faults qualify; the report cap is 12.
    eq(calls, 200) eq(lines, 12, "the first twelve intermittent faults are reported")
end)

T.finish()
