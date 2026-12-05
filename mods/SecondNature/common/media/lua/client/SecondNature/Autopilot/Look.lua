-- What only Autopilot's windows, menus and cards need on top of the core Theme (Core/UI/Theme): the icon for anything
-- that names none, moodle pictures, skill names as the game shows them, plain text out of the game's rich text, whole
-- numbers with separators, coordinates picked out of a sentence, and the meanings of its menu icons.
local Theme = require "SecondNature/Core/UI/Theme"

local Look = {}

-- The icon for anything that names none, with the game's own star when the shipped art is not mounted.
Look.defaultIcon = "Mindful"
Theme.setStock(Look.defaultIcon, "FavoriteStar")

-- Menu icon meanings only Autopilot has (the core's `Menu.icons` has the shared ones), as the game's texture names.
Look.icons = {
    tier = "QualityStar_5", reach = "Inventory_Off", carried = "Item_Backpack", chores = "Item_Hammer", treat = "Item_Bandage",
    dress = "Item_Rag", treatAll = "Item_Backpack_MedicalBlue", autocook = "Item_BakingTray", car = "Item_CarKey",
    roamHere = "Item_CompassDirectional", roamStart = "Item_Map", glassHere = "Item_Glass_Broken",
}

-- The game's texture for one of those meanings, for `Menu.give` or an entry's `icon`.
function Look.menuIcon(meaning) return Theme.game(Look.icons[meaning]) end

-- Every job's icon read once, so a menu shows its pictures on first opening.
function Look.preload()
    require "SecondNature/Autopilot/Registry"
    for name in pairs(Theme.stock) do Theme.icon(name) end
end

local moodles = {
    water="Status_Thirst", food="Status_Hunger", fatigue="Mood_Sleepy", endurance="Mood_Exhausted", boredom="Mood_Bored",
    stress="Mood_Stressed", unhappiness="Mood_Sad", pain="Mood_Pained", panic="Mood_Panicked",
    bleeding="Status_Bleeding", zombies="Mood_Scared", health="Status_InjuredMajor",
}
function Look.moodle(need)
    return moodles[need] and Theme.file("media/ui/Moodles/48/" .. moodles[need] .. ".png")
end

-- A skill's name as the game (or Lifestyle, for its hidden Yoga) shows it:
-- translated where a translation exists, the English name otherwise.
function Look.skillName(name)
    local perk = Perks and Perks[name]
    if perk and PerkFactory and PerkFactory.getPerkName then
        local ok, text = pcall(PerkFactory.getPerkName, perk)
        if ok and type(text) == "string" and text ~= "" then return text end
    end
    if getTextOrNull then
        local ok, text = pcall(getTextOrNull, "IGUI_perks_" .. name)
        if ok and type(text) == "string" and text ~= "" then return text end
    end
    return name
end

-- Lifestyle and the game hand out rich-text markup; these rows draw plain text.
function Look.plain(text)
    if type(text) ~= "string" then return nil end
    local value = text:gsub("%b<>", " "):gsub("[%c]", " "):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")
    if value ~= "" then return value end
end

-- 2200 -> "2,200", -2176.4 -> "-2,176": whole numbers with thousands separated.
function Look.number(value)
    local whole = math.floor(math.abs(value or 0) + 0.5)
    local text = tostring(whole):reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
    return ((value or 0) < 0 and whole > 0 and "-" or "") .. text
end

-- A sentence that names a place ("at 7186, 8336"): the place in the text
-- colour, the rest in the sentence's own. Nil when it names none.
function Look.placeSpans(text, color)
    if type(text) ~= "string" then return nil end
    local spans, position = {}, 1
    for first, coords, last in text:gmatch("()(%-?%d+, %-?%d+)()") do
        if first > position then spans[#spans + 1] = {text:sub(position, first - 1), color} end
        spans[#spans + 1] = {coords, Theme.colors.text}
        position = last
    end
    if #spans == 0 then return nil end
    if position <= #text then spans[#spans + 1] = {text:sub(position), color} end
    return spans
end

return Look
