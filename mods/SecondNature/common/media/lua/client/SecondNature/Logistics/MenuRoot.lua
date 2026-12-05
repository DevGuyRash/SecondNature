-- The one submenu every Logistics row of a right-click menu goes into: made by the first caller whose entries apply (so an
-- empty one never shows), and added to by the others. Menus, and the fluid menus that join it when another mod owns the
-- name of theirs, use this one place for it.
local Menu = require "SecondNature/Core/UI/Menu"

local MenuRoot = {}

-- The shared submenu's identity for Core/UI/Menu. Its icon is a meaning Menus registers (`logistics.root`).
MenuRoot.spec = { id = "logistics", label = "Logistics", icon = "logistics.root" }

-- Icons, by what each option means: the game's own textures.
MenuRoot.art = {
    root = "media/ui/LootableMaps/map_lightbulb.png", job = "media/ui/craftingMenus/BuildProperty_Clock_16.png",
    pause = "media/ui/LootableMaps/map_columns.png", resume = "media/ui/LootableMaps/map_arroweast.png",
    stop = "media/ui/LootableMaps/map_x.png", show = "media/ui/LootableMaps/map_eye.png",
    take = "media/ui/LootableMaps/map_arrowsoutheast.png", takeSome = "media/ui/LootableMaps/map_star.png",
    takeSame = "media/ui/inventoryPanes/TakeSameTypeOneContainer.png", put = "media/ui/inventoryPanes/TransferSameTypeOneContainer.png",
    putMenu = "media/ui/LootableMaps/map_arrowsouthwest.png", sort = "media/ui/Entity/BTN_Swap_Icon_48x48.png",
    drop = "media/ui/LootableMaps/map_arrowsouth.png", vehicle = "media/ui/LootableMaps/map_steeringwheel.png",
    myVehicle = "media/ui/LootableMaps/map_key.png", trash = "media/ui/LootableMaps/map_garbage.png",
    unpack = "media/ui/Container_Crate.png", move = "media/ui/LootableMaps/map_arrownortheast.png",
    all = "media/ui/LootableMaps/map_asterisk.png", category = "media/ui/craftingMenus/Icon_Grid.png",
    label = "Item_Pencil", more = "media/ui/craftingMenus/Icon_List.png", keep = "media/ui/LootableMaps/map_lock.png",
    list = "media/ui/LootableMaps/map_checkmark.png", newCategory = "media/ui/Entity/BTN_Plus_Icon_48x48.png",
    tag = "media/ui/Entity/icon_link_io.png", around = "media/ui/LootableMaps/map_target.png", reach = "media/ui/LootableMaps/map_o.png",
    room = "media/ui/LootableMaps/map_house.png", floor = "media/ui/LootableMaps/map_ladder.png", building = "media/ui/LootableMaps/map_skyscraper.png",
    area = "media/ui/LootableMaps/map_diamond.png", preset = "media/ui/LootableMaps/map_vhs.png", plan = "media/ui/LootableMaps/map_gears.png",
    amount = "media/ui/LootableMaps/map_spade.png", inside = "media/ui/LootableMaps/map_door.png", belongs = "Item_Clipboard",
}


local registered
-- Puts the meanings in the shared table of Core/UI/Menu as `logistics.<name>`, once.
function MenuRoot.register()
    if registered then return end
    registered = true
    for name, texture in pairs(MenuRoot.art) do Menu.icon("logistics." .. name, texture) end
end

-- The meaning `name` as an entry's `icon`.
function MenuRoot.icon(name)
    MenuRoot.register()
    return "logistics." .. name
end

-- Adds entries to the shared submenu of `menu`; returns how many applied.
function MenuRoot.add(menu, entries, ctx) return Menu.root(menu, MenuRoot.spec, entries, ctx) end

-- The shared submenu of `menu`, when it has one.
function MenuRoot.sub(menu)
    for _, option in ipairs(menu and menu.options or {}) do
        if option.secondNatureRoot == MenuRoot.spec.id then return option.secondNatureSub end
    end
end

return MenuRoot
