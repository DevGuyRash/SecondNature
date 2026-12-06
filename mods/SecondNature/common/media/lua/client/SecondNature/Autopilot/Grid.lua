-- The identity of a square across frames and saves, and whether an item is a favourite. (What "next to", "in reach" and "round
-- here" mean is Items/Find's.)

local Grid = {}

-- "x:y:z", the identity of a square across frames and saves.
function Grid.key(square)
    return square:getX() .. ":" .. square:getY() .. ":" .. square:getZ()
end

function Grid.favorite(item)
    return item ~= nil and item.isFavorite ~= nil and item:isFavorite() == true
end

return Grid
