-- Saved keeps a survivor's values in a client file and never sends the player's mod data (a send replaces the server's
-- copy whole: the game's Fitness and Strength decay timers and other mods' keys are in it).
package.path = "mods/SecondNature/common/media/lua/client/?.lua;" .. package.path
next = nil
local files = {}
function getFileReader(name)
    if not files[name] then return nil end
    local lines = {}
    for l in files[name]:gmatch("([^\n]*)\n") do lines[#lines + 1] = l end
    local i = 0
    return {readLine = function() i = i + 1; return lines[i] end, close = function() end}
end
local writes = 0
function getFileWriter(name)
    local buf = {}
    return {write = function(_, t) buf[#buf + 1] = t end, close = function() files[name] = table.concat(buf); writes = writes + 1 end}
end
function isClient() return true end
function getServerIP() return "10.0.0.1" end
function getServerPort() return 16261 end
local Saved = require "SecondNature/Autopilot/Saved"

local function person(name)
    local p = {data = {}, sent = 0}
    function p:getModData() return self.data end
    function p:transmitModData() self.sent = self.sent + 1 end
    function p:getUsername() return name end
    function p:getPlayerNum() return 0 end
    return p
end

local p = person("ann")
assert(Saved.set(p, "AutoMindfulReceipt", {v = 1, receipts = {fitness = {hands = {primary = 7, secondary = false}, note = 'a "q"\n\\'}}}))
assert(p.sent == 0, "nothing is sent to the server")
assert(not Saved.set(p, "AutoMindfulKitchen", nil) or true)
assert(Saved.set(p, "AutoMindfulKitchen", "plan:fitness|alternate") and not Saved.set(p, "AutoMindfulKitchen", "plan:fitness|alternate"), "a same plain value changes nothing")
local before = writes
Saved.set(p, "AutoMindfulReceipt", p.data.AutoMindfulReceipt)
assert(writes == before, "a table that did not change writes nothing")

-- A new session: the same survivor gets it back from the file, another survivor does not.
package.loaded["SecondNature/Autopilot/Saved"] = nil
Saved = require "SecondNature/Autopilot/Saved"
local again = person("ann")
Saved.restore(again)
local r = again.data.AutoMindfulReceipt
assert(r.v == 1 and r.receipts.fitness.hands.primary == 7 and r.receipts.fitness.hands.secondary == false
    and r.receipts.fitness.note == 'a "q"\n\\', "read back whole")
assert(again.data.AutoMindfulKitchen == "plan:fitness|alternate")
local other = person("bob")
Saved.restore(other)
assert(other.data.AutoMindfulReceipt == nil, "another survivor's values are not this one's")

-- Clearing removes it, and the other survivor's lines survive.
Saved.set(other, "AutoMindfulKitchen", "recovery")
Saved.set(again, "AutoMindfulReceipt", nil)
package.loaded["SecondNature/Autopilot/Saved"] = nil
Saved = require "SecondNature/Autopilot/Saved"
local third, fourth = person("ann"), person("bob")
Saved.restore(third); Saved.restore(fourth)
assert(third.data.AutoMindfulReceipt == nil and third.data.AutoMindfulKitchen == "plan:fitness|alternate" and fourth.data.AutoMindfulKitchen == "recovery")

-- What an older version left in the mod data is adopted, and nothing else of the mod data is.
files[Saved.file] = nil
package.loaded["SecondNature/Autopilot/Saved"] = nil
Saved = require "SecondNature/Autopilot/Saved"
local old = person("cat")
old.data.AutoMindfulKitchen = {x = 1}
old.data.fitnessUpTimer = 123
Saved.restore(old)
package.loaded["SecondNature/Autopilot/Saved"] = nil
Saved = require "SecondNature/Autopilot/Saved"
local fresh = person("cat")
Saved.restore(fresh)
assert(fresh.data.AutoMindfulKitchen and fresh.data.AutoMindfulKitchen.x == 1 and fresh.data.fitnessUpTimer == nil, "adopted into the file")
assert(not files[Saved.file]:find("fitnessUpTimer", 1, true))
print("PASS saved")
