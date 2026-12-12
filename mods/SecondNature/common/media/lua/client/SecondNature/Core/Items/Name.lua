-- What the player calls an item: the one place that asks the game for a display name.
--   Name.of(item, fallback, nonEmpty)         the item's own display name (a string), else `fallback`
--   Name.ofScript(fullType)                   a kind of item's DisplayName from its script alone, else nil
--   Name.ofType(fullType, fallback, nonEmpty) the game's name for a kind of item ("Base.Bandage" -> "Bandage"), else `fallback`,
--                                             or the full type when none is given
-- An empty name is a name unless `nonEmpty` is true (a caller that would rather show its fallback).
local Safe = require "SecondNature/Core/Lang/Safe"

local Name = {}

local function usable(name, nonEmpty) return type(name) == "string" and (not nonEmpty or name ~= "") end

function Name.of(item, fallback, nonEmpty)
    local name = Safe.call(item, "getDisplayName")
    if usable(name, nonEmpty) then return name end
    return fallback
end

-- The item's script only: a type the game does not know has none (the game's own lookup echoes such a type back).
function Name.ofScript(fullType)
    if fullType == nil then return nil end
    local name = Safe.read(function() return getScriptManager():getItem(fullType):getDisplayName() end, nil)
    if type(name) == "string" then return name end
    return nil
end

function Name.ofType(fullType, fallback, nonEmpty)
    if fullType ~= nil then
        -- The item's script first (its DisplayName), then the game's own lookup of it, which also says it translated.
        local name = Name.ofScript(fullType)
        if not usable(name, nonEmpty) and type(getItemDisplayName) == "function" then
            name = Safe.read(function() return getItemDisplayName(fullType) end, nil)
        end
        if usable(name, nonEmpty) then return name end
    end
    if fallback == nil then return fullType end
    return fallback
end

-- Registry tags are shared by map aliases and loot searches. Preserve the raw spelling for exact searches.
function Name.tagWords(script, raw)
    local words = {}
    for _, tag in ipairs(script:getTags():toArray()) do
        if raw then raw[#raw + 1] = tostring(tag) end
        -- "base:BallPeenHammer" (a registry name, namespace first) as "ball peen hammer".
        local word = string.match(tostring(tag), "([^:]*)$")
        word = word and string.lower((string.gsub(string.gsub(word, "(%l)(%u)", "%1 %2"), "_", " ")))
        if word and word ~= "" then words[#words + 1] = word end
    end
    return words
end

return Name
