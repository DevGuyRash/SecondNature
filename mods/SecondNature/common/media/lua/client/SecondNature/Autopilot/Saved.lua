-- A shim: what CraftKit still calls (Saved.set with a former key name), forwarded to Core/Data/State under the new name.
-- Nothing else uses it. CraftKit moves to State "Loops" next, and this file goes with that change. CraftKit also reads its rows straight from the character's mod data under the former key
-- (`AutoMindfulLoops`, and tests/craft.lua reads it there), so the value is also left under that name until CraftKit
-- moves onto State (`State.get(player, "Loops")`): the change that does that deletes this file.
require "SecondNature/Autopilot/Keys"
local State = require "SecondNature/Core/Data/State"

local Saved = {}
function Saved.set(player, key, value)
    local changed = State.set(player, (key:gsub("^AutoMindful", "")), value)
    local ok, data = pcall(function() return player:getModData() end)
    if ok and type(data) == "table" then data[key] = value end
    return changed
end
return Saved
