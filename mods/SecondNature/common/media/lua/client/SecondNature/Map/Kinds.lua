-- What a building is called and how it looks on Map: the room that best says what it is, its title and its icon. The index of
-- buildings and rooms is the core's (World/Buildings); the words and pictures are Map's.
local Names = require "SecondNature/Map/Names"
local World = require "SecondNature/Core/World/Buildings"

local Kinds = {}

local function nameOf(b)
    local best, bestDf = nil, nil
    for room in pairs(World.roomsOf(b)) do
        if not Names.generic[room] then
            local df = World.frequency[room] or 1
            local known = Names.category(room) ~= nil
            -- A recognised kind of place beats a rare side room such as "vault",
            -- and a shop floor beats the stockroom behind it.
            local back = string.find(room, "storage", 1, true) or string.find(room, "kitchen", 1, true) or string.find(room, "counter", 1, true)
            local rank = (known and 0 or 100000) + (back and 50000 or 0) + df
            if not bestDf or rank < bestDf then best, bestDf = room, rank end
        end
    end
    return best
end

-- The room that best says what this building is, resolved on first use because
-- it depends on how common each room is across the finished index.
function Kinds.kind(b)
    if b.kind == nil then b.kind = nameOf(b) or false end
    return b.kind or nil
end

function Kinds.title(b)
    if b.title then return b.title end
    -- A basement under no building it could be linked to says what it is.
    if b.basement then
        b.title = getText and getText("UI_SecondNature_map_Basement") or "Basement"
        return b.title
    end
    local kind = Kinds.kind(b)
    if kind then b.title = Names.room(kind)
    elseif World.roomCount(b, "bedroom") > 0 or World.roomCount(b, "livingroom") > 0 then b.title = getText and getText("UI_SecondNature_map_House") or "House"
    elseif World.roomCount(b, "garagestorage") > 0 or World.roomCount(b, "garage") > 0 then b.title = Names.room("garagestorage")
    elseif World.roomCount(b, "office") > 0 then b.title = getText and getText("UI_SecondNature_map_Offices") or "Offices"
    else b.title = getText and getText("UI_SecondNature_map_Building") or "Building" end
    return b.title
end

function Kinds.icon(b)
    local kind = Kinds.kind(b)
    local category = kind and Names.category(kind)
    if category then return category.icon end
    return (World.roomCount(b, "bedroom") > 0 and not kind) and "map_house" or "map_skyscraper"
end

return Kinds
