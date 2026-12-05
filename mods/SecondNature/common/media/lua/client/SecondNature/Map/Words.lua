-- The module's translated text: the key `UI_SecondNature_map_<id>` in the mod's one translation file, read through the
-- core's Theme.t (which adds the `UI_SecondNature_` prefix and the game's %1 .. %n arguments).
local Theme = require "SecondNature/Core/UI/Theme"

local Words = {}

function Words.t(id, ...) return Theme.t("map_" .. tostring(id), ...) end

-- A floor in words: "2 up", "1 below ground", and the ground floor named only when `ground` asks for it (nil otherwise).
-- An unknown floor is nil.
function Words.floor(z, ground)
    if z == nil then return nil end
    if z < 0 then return Words.t("floorBelowN", tostring(-z)) end
    if z > 0 then return Words.t("floorUp", tostring(z)) end
    return ground and Words.t("floor0") or nil
end

return Words
