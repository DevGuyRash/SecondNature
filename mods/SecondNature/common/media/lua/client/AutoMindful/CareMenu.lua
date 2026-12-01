-- Second Nature's care entries for one body part, in one place: the Health
-- tab's right-click, the Body tab's Dressing button and the HUD's body figure
-- all show the same choices in the same words. Each function adds to a menu
-- the caller already has; none opens, positions or focuses it.
require "ISUI/ISToolTip"
local FirstAid = require "AutoMindful/FirstAid"
local Theme = require "AutoMindful/Theme"
local Treat = require "AutoMindful/Treat"

AutoMindful = AutoMindful or {}
local CareMenu = AutoMindful.CareMenu or {}
AutoMindful.CareMenu = CareMenu

function CareMenu.tooltip(text)
    local tip = ISToolTip:new()
    tip:initialise()
    tip:setVisible(false)
    tip.description = text
    return tip
end

-- The dressing on the part now, and every clean one within reach to put on
-- (or swap for it), the best first. Says so when there is none.
function CareMenu.dressings(menu, player, part, choices)
    local current = Treat.dressingName(part)
    if current then menu:addOption("On it now: " .. current .. (part:isBandageDirty() and ", dirty" or "")) end
    choices = choices or Treat.dressings(player)
    if #choices == 0 then
        local option = menu:addOption("No clean dressing within reach")
        if option then option.notAvailable = true end
        return
    end
    local covered = part:bandaged()
    for index, choice in ipairs(choices) do
        menu:addOption((covered and "Replace with " or "Dress with ") .. choice.name .. ", " .. choice.where .. (index == 1 and ", best" or ""),
            player, function() Treat.request(player, part, {change = true, prefer = choice.item}) end)
    end
end

-- Second Nature's entries for one part: see it through in one click (or why
-- not), a dressing to put on or swap in, and every wound at once when there
-- are several.
function CareMenu.fill(context, player, part)
    local allowed, why = Treat.allowed(player)
    local plan = Treat.plan(player, part)
    local name = FirstAid.partName(part)
    local option = context:addOption(Theme.brand .. ": treat the " .. name:lower(), player, function() Treat.request(player, part) end)
    if option then
        local cost = Treat.cost(plan)
        local bleeder = Treat.bleedingElsewhere(player, part)
        if plan.count == 0 or not allowed then option.notAvailable = true end
        local text = plan.count > 0 and (cost .. ". <LINE> " .. Treat.tip(plan, bleeder and ("The bleeding " .. bleeder:lower() .. " is dressed first.") or nil))
            or (#plan.missing > 0 and ("Not found nearby: " .. table.concat(plan.missing, "; ") .. ".") or "Nothing to do for it now.")
        if not allowed then text = why .. " <LINE> " .. text end
        option.toolTip = CareMenu.tooltip(text)
    end
    local choices = Treat.dressings(player)
    if (part:bandaged() or plan.count > 0) and #choices > 0 and allowed then
        local parent = context:addOption(Theme.brand .. ": " .. (part:bandaged() and "fresh dressing" or "dress with"))
        local sub = ISContextMenu:getNew(context)
        context:addSubMenu(parent, sub)
        CareMenu.dressings(sub, player, part, choices)
    end
    local parts, count = player:getBodyDamage():getBodyParts(), 0
    for index = 0, parts:size() - 1 do if FirstAid.danger(player, parts:get(index)) > 0 then count = count + 1 end end
    if count > 1 then
        local all = context:addOption(Theme.brand .. ": treat all " .. count .. " wounds", player, function() Treat.request(player, nil) end)
        if all and not allowed then all.notAvailable = true; all.toolTip = CareMenu.tooltip(why) end
    end
end

-- The game's own Health-tab menu for a part, at the mouse: every treatment the
-- game (and other mods) offer for it, with Second Nature's entries chained in
-- by HealthPanel. Uses the survivor's own Health panel, which the game makes
-- with the character info window, shown or not. `origin` is where a joypad's
-- focus goes back when the menu closes (the caller, not the hidden panel).
-- Like the Health tab, nothing opens while the game is paused. True when a
-- menu is showing.
function CareMenu.openGameMenu(player, part, origin)
    local info = getPlayerInfoPanel and getPlayerInfoPanel(player:getPlayerNum())
    local health = info and info.healthView
    if not health or not health.doBodyPartContextMenu or health.character ~= player then return false end
    local speed = UIManager and UIManager.getSpeedControls and UIManager.getSpeedControls()
    if speed and speed:getCurrentGameSpeed() == 0 and not (getDebug and getDebug()) then return false end
    -- The game places the menu at the panel's corner plus the offset given.
    local x, y = getMouseX() - health:getAbsoluteX(), getMouseY() - health:getAbsoluteY()
    health:doBodyPartContextMenu(part, x, y)
    local context = getPlayerContextMenu and getPlayerContextMenu(player:getPlayerNum())
    if not context then return false end
    if origin then context.origin = origin end
    return context:getIsVisible() == true
end

return CareMenu
