-- Per-survivor choices that are not global Mod Options, and where this
-- computer last put the window. Screen position is local, never character data.
local Options = require "SecondNature/Autopilot/Options"
local Preferences = {}

local function saved(player)
    require "SecondNature/Autopilot/Keys"
    local State = require "SecondNature/Core/Data/State"
    local kept = State.get(player, "Preferences")
    if kept == nil then kept = {}; State.set(player, "Preferences", kept) end
    return kept
end

function Preferences.collectNearby(player)
    local value = saved(player).collectNearby
    return value == nil or value == true
end

-- One question with three answers replaces two overlapping switches: how far
-- may care reach for something it needs?
Preferences.ranges = {
    {id="walk", label="Walk to nearby supplies"},
    {id="reach", label="Only what is within reach"},
    {id="carried", label="Only what you carry"},
}

function Preferences.range(player)
    if Options.searchNearby() then return "walk" end
    return Preferences.collectNearby(player) and "reach" or "carried"
end

function Preferences.setRange(player, id)
    saved(player).collectNearby = id ~= "carried"
    Options.setSearchNearby(id == "walk")
end

-- Body tab cards the player folded away, by card id.
function Preferences.folded(player, id) return saved(player).folded and saved(player).folded[id] == true end
function Preferences.setFolded(player, id, folded)
    local data = saved(player)
    data.folded = data.folded or {}
    data.folded[id] = folded and true or nil
end

-- The window's place, in a file on this computer (Core/Data/Store: autopilot/window-<player number>), never character data.
local Store = require "SecondNature/Core/Data/Store"
local function file(player) return "autopilot/window-" .. string.format("%d", tonumber(tostring(player:getPlayerNum())) or 0) end

local function integer(value, minimum)
    if type(value) == "number" and value >= minimum and value <= 65535 then return math.floor(value + 0.5) end
end

-- Version 1 stored the old oversized window. Its position carried over; its size did not, so nobody inherits a window
-- shaped for the previous layout (Data/Legacy keeps the position only).
function Preferences.geometry(player)
    local ok, value = pcall(Store.load, file(player))
    if not ok or type(value) ~= "table" then return {} end
    local out = {x = integer(value.x, -65535), y = integer(value.y, -65535), width = integer(value.width, 1), height = integer(value.height, 1)}
    if value.mini ~= nil then out.mini = value.mini == true end
    return out
end

function Preferences.saveGeometry(player, geometry)
    local ok, done = pcall(Store.save, file(player), {x = geometry.x, y = geometry.y, width = geometry.width,
        height = geometry.height, mini = geometry.mini and true or false})
    return ok and done == true
end

return Preferences
