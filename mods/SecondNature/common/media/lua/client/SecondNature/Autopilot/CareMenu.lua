-- Second Nature's care entries for one body part, in one place: the Health
-- tab's right-click, the Body tab's Dressing button and the HUD's body figure
-- all show the same choices in the same words. Each function adds to a menu
-- the caller already has; none opens, positions or focuses it.
require "ISUI/ISToolTip"
local FirstAid = require "SecondNature/Autopilot/FirstAid"
local Theme = require "SecondNature/Core/UI/Theme"
local Look = require "SecondNature/Autopilot/Look"
local Icons = require "SecondNature/Core/UI/Menu"
local Treat = require "SecondNature/Autopilot/Treat"
local Wounds = require "SecondNature/Autopilot/Wounds"

local Handles = require "SecondNature/Autopilot/Handles"
local CareMenu = Handles.CareMenu or {}
Handles.CareMenu = CareMenu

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
    if current then Icons.give(menu, menu:addOption("On it now: " .. current .. (part:isBandageDirty() and ", dirty" or "")), "info") end
    choices = choices or Treat.dressings(player)
    if #choices == 0 then
        local option = menu:addOption("No clean dressing within reach")
        if option then option.notAvailable = true; Icons.give(menu, option, "stop") end
        return
    end
    local covered = part:bandaged()
    for index, choice in ipairs(choices) do
        local option = menu:addOption((covered and "Replace with " or "Dress with ") .. choice.name .. ", " .. choice.where .. (index == 1 and ", best" or ""),
            player, function() Treat.request(player, part, {change = true, prefer = choice.item}) end)
        -- The dressing's own picture; a second of the same picture takes a step of the ladder.
        local ok, texture = pcall(function() return choice.item:getTex() end)
        Icons.give(menu, option, ok and texture or nil)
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
        Icons.give(context, option, Look.menuIcon("treat"))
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
        local parent = Icons.give(context, context:addOption(Theme.brand .. ": " .. (part:bandaged() and "fresh dressing" or "dress with")), Look.menuIcon("dress"))
        local sub = ISContextMenu:getNew(context)
        context:addSubMenu(parent, sub)
        CareMenu.dressings(sub, player, part, choices)
    end
    -- Every wound at once when several have something to do: the same count,
    -- words and rules as Treat all everywhere else.
    if CareMenu.treatable(player) > 1 then CareMenu.treatAll(context, player) end
end

-- What Treat all would see to: how many wounds have something to do, and each
-- with its cost, most dangerous first (the Wounds card's own count and words).
function CareMenu.treatable(player)
    local count, tips = 0, {}
    for _, wound in ipairs(Wounds.read(player)) do
        if wound.danger > 0 then
            local plan = Treat.plan(player, wound.part)
            if plan.count > 0 then
                count = count + 1
                tips[count] = wound.name .. ": " .. Treat.cost(plan)
            end
        end
    end
    return count, tips
end

-- Treat all for menus that are not about one part: asks Treat for every wound,
-- as the Wounds card's button does. Absent when nothing can be treated, greyed
-- out with the reason when treating is not allowed, and not added twice to a
-- menu CareMenu.fill already gave one. Returns the option.
function CareMenu.treatAll(context, player)
    local prefix = Theme.brand .. ": treat all"
    for _, option in ipairs(context.options or {}) do
        if option.name and option.name:sub(1, #prefix) == prefix then return nil end
    end
    local count, tips = CareMenu.treatable(player)
    if count == 0 then return nil end
    local allowed, why = Treat.allowed(player)
    local option = context:addOption(prefix .. " " .. count .. (count == 1 and " wound" or " wounds"), player, function() Treat.request(player, nil) end)
    if option then
        Icons.give(context, option, Look.menuIcon("treatAll"))
        if not allowed then option.notAvailable = true end
        option.toolTip = CareMenu.tooltip((allowed and "" or (why .. " <LINE> ")) .. "Every wound in turn, most dangerous first: <LINE> " .. table.concat(tips, " <LINE> "))
    end
    return option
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
