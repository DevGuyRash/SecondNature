-- The zombies the survivor has in sight right now, by the engine's own count (IsoPlayer.updateLOS fills getSpottedList
-- every frame): a few dozen objects at most, read directly, never a snapshot of the world. Map's sightings take this.
--   Spotted.read(player)  the zombie objects in sight (not dead, not playing dead), or nil when the engine did not say
--   Spotted.set(player)   the same as a set keyed by zombie (an empty one when the engine did not say)
--   Spotted.entries(player) the same as { id = zombie, x, y, z (floor) } records (an empty list when it did not say)
-- A failure to read the list is logged once (Log.guardSteady repeats a message only now and then), never read as "none
-- in sight" without a word.
local Log = require "SecondNature/Core/Runtime/Log"

local Spotted = {}

local function list(player)
    local stack = player:getSpottedList()
    local out = {}
    for i = 0, stack:size() - 1 do
        local o = stack:get(i)
        if instanceof(o, "IsoZombie") and not o:isDead() and not o:isFakeDead() then out[#out + 1] = o end
    end
    return out
end

function Spotted.read(player)
    if not player then return nil end
    return Log.guardSteady("safety:spotted", list, player)
end

function Spotted.set(player)
    local set = {}
    for _, z in ipairs(Spotted.read(player) or {}) do set[z] = true end
    return set
end

local function placed(player)
    local out = {}
    for _, z in ipairs(list(player)) do out[#out + 1] = { id = z, x = z:getX(), y = z:getY(), z = math.floor(z:getZ()) } end
    return out
end

function Spotted.entries(player)
    if not player then return {} end
    return Log.guardSteady("safety:spotted", placed, player) or {}
end

return Spotted
