-- Right-click an item: an activity may offer to train with it ("Train Reloading with this" on a gun or a
-- magazine). Which activities and what they offer is declared with them (the registry entry's menu); this
-- only draws it, in the same words and icons as the other menus, and starts or retargets the plan.
require "ISUI/ISContextMenu"
local Controller = require "SecondNature/Autopilot/Controller"
local Jobs = require "SecondNature/Autopilot/Jobs"
local Registry = require "SecondNature/Autopilot/Registry"
local log = require("SecondNature/Core/Runtime/Log").module("autopilot")
local Theme = require "SecondNature/Core/UI/Theme"
local Look = require "SecondNature/Autopilot/Look"
local Icons = require "SecondNature/Core/UI/Menu"

local Handles = require "SecondNature/Autopilot/Handles"
local ItemMenu = Handles.ItemMenu or {}
Handles.ItemMenu = ItemMenu

local function choose(player, id, offer)
    log:event("ui.choose", {"job", id, "source", "item", "item", offer.item and offer.item:getFullType()}, player)
    Jobs.launch(player, id, nil, {pin = offer.pin})
end

-- The first item of a clicked stack, whichever form the game hands over.
local function firstItem(entry)
    if type(entry) == "table" and entry.items then return entry.items[2] or entry.items[1] end
    return entry
end

function ItemMenu.fill(playerIndex, context, items)
    local player = getSpecificPlayer(playerIndex)
    if not player or player:isDead() or not items then return end
    local actual = ISInventoryPane.getActualItems and ISInventoryPane.getActualItems(items) or items
    local item = actual and actual[1] or firstItem(items[1])
    if not item then return end
    for _, entry in ipairs(Registry.all()) do
        if entry.menu and Registry.isPlanned(entry.id) then
            local ok, offer = pcall(entry.menu, player, item)
            if ok and offer then
                local allowed, reason = Controller.check(player, entry.id)
                local option = context:addOption(offer.title, player, choose, entry.id, offer)
                if option then
                    Icons.give(context, option, Theme.icon(entry.icon))
                    option.notAvailable = not allowed
                    Jobs.tip(context, option, offer.title, allowed and "Autopilot looks after the survivor meanwhile, and the item goes back as it was."
                        or Look.plain(reason), not allowed)
                end
            end
        end
    end
end

return ItemMenu
