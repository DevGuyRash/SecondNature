-- A short message to the player, as the game's own halo text over the survivor: the one helper every part uses (UI.say is
-- this function).
local Log = require "SecondNature/Core/Runtime/Log"

local Say = {}
local log = Log.module("logistics")

-- `who` is a player number or the survivor itself.
function Say.to(who, text, good)
    local player = type(who) == "table" and who or (who ~= nil and getSpecificPlayer(who) or nil)
    text = tostring(text or "")
    if player and HaloTextHelper then
        local show = good and HaloTextHelper.addGoodText or HaloTextHelper.addBadText
        if show then show(player, text); return end
    end
    log:detail("say", { text = text, good = good == true }, player)
end

return Say
