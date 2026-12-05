-- Every right-click option Second Nature adds carries an icon, and no two
-- options in one menu share one. Icons are the game's own textures, named here
-- by what the option means; an option with no meaning of its own (a list of
-- values, a dressing) takes the next free step of a ladder.
local Theme = require "SecondNature/Autopilot/Theme"

local MenuIcons = {}

MenuIcons.names = {
    stop = "Quest_Failed", close = "Panel_Icon_Close", fit = "Resize_Up", away = "mouseSleep", back = "Radial_Button_Back_White",
    switch = "Furniture_Rotate", window = "Item_WallWindow", info = "Panel_info_button",
    tier = "QualityStar_5", walk = "Radial_Button_Follow_Yellow", reach = "Inventory_Off", carried = "Item_Backpack",
    settings = "Item_Screwdriver", lock = "Padlock_Locked", problems = "Radial_Button_Alert_Red",
    fold = "TreeCollapseAll", unfold = "TreeExpandAll", up = "UpArrow_Up", down = "DownArrow_Up", position = "icon_movable_place", separate = "Furniture_Disassemble",
    chores = "Item_Hammer", treat = "Item_Bandage", dress = "Item_Rag", treatAll = "Item_Backpack_MedicalBlue", autocook = "Item_BakingTray", car = "Item_CarKey",
    roamHere = "Item_CompassDirectional", roamStart = "Item_Map", glassHere = "Item_Glass_Broken",
}

-- Steps in order: a value list reads as a rising scale.
MenuIcons.ladder = {"QualityStar_0", "QualityStar_1", "QualityStar_2", "QualityStar_3", "QualityStar_4", "QualityStar_5",
    "SleepClock0", "SleepClock1", "SleepClock2", "SleepClock3", "SleepClock4", "SleepClock5"}

-- A texture's name, so two lookups of one texture compare equal.
local function nameOf(texture)
    local ok, name = pcall(function() return texture.getName and texture:getName() end)
    return ok and name or texture
end

local function taken(menu, option, texture)
    local wanted = nameOf(texture)
    for _, other in ipairs(menu and menu.options or {}) do
        if other ~= option and other.iconTexture and nameOf(other.iconTexture) == wanted then return true end
    end
    return false
end

-- The option's icon: `want` (a key of names or a texture)
-- unless another option of this menu has it, else the next free ladder step.
function MenuIcons.give(menu, option, want)
    if not option then return option end
    local texture
    if type(want) == "string" then texture = Theme.game(MenuIcons.names[want])
    else texture = want end
    if texture and not taken(menu, option, texture) then option.iconTexture = texture; return option end
    for _, name in ipairs(MenuIcons.ladder) do
        local step = Theme.game(name)
        if step and not taken(menu, option, step) then option.iconTexture = step; return option end
    end
    return option
end

return MenuIcons
