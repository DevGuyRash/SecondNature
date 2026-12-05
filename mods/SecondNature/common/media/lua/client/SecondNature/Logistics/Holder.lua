-- Who has the survivor, for the parts of Logistics that start work: nothing starts while a higher claim or another mod's
-- driver holds it (Core/Body/Control), and a refusal or a pause says who.
local Body = require "SecondNature/Core/Body/Body"
local Control = require "SecondNature/Core/Body/Control"

local MODULE = "logistics"
local Holder = {}

-- In words: another part of Second Nature, or another mod driving the survivor.
function Holder.text(holder)
    if not holder then return "Another part of Second Nature is looking after your survivor" end
    if holder.module == "external" then return "Another mod is driving your survivor: " .. tostring(holder.reason) end
    return "Another part of Second Nature is looking after your survivor" .. (holder.reason and (": " .. tostring(holder.reason)) or "")
end

-- True while nothing but Logistics itself (or nobody) has the survivor; else nil and who does.
function Holder.free(player)
    local body = Body.of(player)
    local held = Control.owner(body)
    if held and held.module ~= MODULE then return nil, Holder.text(held) end
    local outside = Control.external(body)
    if outside then return nil, Holder.text({ module = "external", reason = outside }) end
    return true
end

return Holder
