-- A shim for CraftKit alone, which is being moved onto Core/Data/State (the change that does it deletes this file): its
-- `Saved.set(player, key, value)` is forwarded to State as the key "Loops". CraftKit also reads its rows straight from the
-- character's mod data under the name it passes (and tests/craft.lua looks there), which State does not fill from the file, so the
-- value is also left in the mod data under that name. This is the one place the old name remains, until CraftKit uses
-- `State.get(player, "Loops")` and `State.set(player, "Loops", rows)`.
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
