local Num = require "SecondNature/Core/Lang/Num"
local call = require("SecondNature/Core/Lang/Safe").call
local Food = {}

-- Native intake checks age against offAgeMax even where isRotten() masks it.
-- Do not count an unreadable threshold as proof that a food is safe.
function Food.beforeSpoilage(item)
    local age = call(item, "getAge")
    if not Num.number(age) then return false end
    local limit = call(item, "getOffAgeMax")
    return Num.number(limit) and age < limit
end

return Food
