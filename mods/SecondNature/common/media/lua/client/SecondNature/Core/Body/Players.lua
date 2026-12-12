-- Loaded players are not necessarily visible. Use the game's visibility rules
-- before offering another survivor as a target or recording where they are.
local Safe = require "SecondNature/Core/Lang/Safe"
local Num = require "SecondNature/Core/Lang/Num"
local Players = {}

function Players.others(player)
    local list = Safe.try(getOnlinePlayers)
    local index, n = 0, Num.of(Safe.call(list, "size"), 0)
    return function()
        while index < n do
            local other = Safe.call(list, "get", index)
            index = index + 1
            if other and other ~= player and not Safe.call(other, "isDead") then return other end
        end
    end
end

function Players.visible(body, other)
    local square = Safe.call(other, "getSquare")
    return square and Safe.call(other, "isInvisible") == false and Safe.call(other, "isGhostMode") == false
        and Safe.call(square, "isCanSee", body.num) == true
        and (Safe.call(other, "isLocalPlayer") == true or Safe.call(body.character, "checkCanSeeClient", other) == true)
end

return Players
