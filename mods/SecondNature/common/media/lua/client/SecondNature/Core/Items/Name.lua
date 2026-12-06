-- What the player calls an item: the one place that asks the game for a display name.
--   Name.of(item, fallback)        the item's own display name (a string), else `fallback`
--   Name.ofType(fullType, fallback) the game's name for a kind of item ("Base.Bandage" -> "Bandage"), else `fallback`,
--                                   or the full type when none is given
local Safe = require "SecondNature/Core/Lang/Safe"

local Name = {}

function Name.of(item, fallback)
    local name = Safe.call(item, "getDisplayName")
    if type(name) == "string" and name ~= "" then return name end
    return fallback
end

function Name.ofType(fullType, fallback)
    if fullType ~= nil then
        -- The item's script first (its DisplayName), then the game's own lookup of it, which also says it translated.
        local name = Safe.read(function() return getScriptManager():getItem(fullType):getDisplayName() end, nil)
            or (type(getItemDisplayName) == "function" and Safe.read(function() return getItemDisplayName(fullType) end, nil))
        if type(name) == "string" and name ~= "" then return name end
    end
    if fallback == nil then return fullType end
    return fallback
end

return Name
