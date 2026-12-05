-- The on-screen HUD: two pieces of the core's HUD (Core/UI/Hud) for each local survivor (split-screen included), the
-- Vitals panel and the body figure. The core's frame moves them (hold to move), resizes them by the grip, docks the
-- figure beside the panel, locks them, lets clicks through while aiming, keeps their place and makes and removes them
-- with the survivor; this file says what they are (Vitals.piece, Body.piece), what their right-click menu adds, what the
-- HUD key does, and opens the HUD settings window.
local CoreHud = require "SecondNature/Core/UI/Hud"
local Theme = require "SecondNature/Core/UI/Theme"
local HudSettings = require "SecondNature/Autopilot/Hud/HudSettings"

local Handles = require "SecondNature/Autopilot/Handles"
local Safe = require "SecondNature/Core/Lang/Safe"
local Hud = Handles.Hud or {}
Handles.Hud = Hud

-- The pieces' keys in the core's HUD, by the setting that shows each.
Hud.keys = {vitals = "autopilot.vitals", body = "autopilot.body"}

-- A piece's live frame for a survivor (nil while it is not shown).
function Hud.frame(num, kind) return CoreHud.frame(num, Hud.keys[kind]) end

function Hud.sync(player) CoreHud.sync(player) end
function Hud.syncAll() CoreHud.syncAll() end

-- The look the pieces draw with, from the HUD's own theme and accent (the frame's background, edge, title and hint too).
function Hud.look(num)
    local look = HudSettings.look(num)
    local theme = look.theme
    return {bg = theme.bg, border = theme.border or false, accent = look.accent, text = theme.text, muted = theme.muted,
        faint = theme.faint, font = look.font, veil = theme.veil or 1, shadow = look.shadow}
end

-- A setting changed (from the HUD tab, the settings window or a menu). Turning on a panel that was off also undoes the
-- HUD key's hiding, or nothing would appear.
function Hud.set(player, key, value)
    local num = player:getPlayerNum()
    local before = HudSettings.get(num, key)
    local function off(v) return v == false or v == "off" end
    -- A setting put back to its default is stored as nothing (so it follows the default).
    local entry = HudSettings.byKey[key]
    if entry and value == entry.default then value = nil end
    local effective = value
    if effective == nil and entry then effective = entry.default end
    if Hud.keys[key] and off(before) and not off(effective) then HudSettings.set(num, "hidden", nil) end
    HudSettings.set(num, key, value)
    CoreHud.sync(player)
end

-- The HUD key: every piece hidden or back at once (the core's hiding, which every module's pieces follow), or, set to
-- cycle, every stat, then only problems, then hidden, then every stat again.
function Hud.toggle(player)
    local num = player:getPlayerNum()
    if HudSettings.get(num, "keyAction") == "cycle" then
        local hidden = HudSettings.get(num, "hidden") == true
        local only = HudSettings.get(num, "onlyProblems") == true
        if hidden then HudSettings.setMany(num, {{"hidden", nil}, {"onlyProblems", nil}})
        elseif not only then HudSettings.setMany(num, {{"onlyProblems", true}})
        else HudSettings.setMany(num, {{"hidden", true}, {"onlyProblems", nil}}) end
        CoreHud.sync(player)
        return
    end
    CoreHud.toggle(player)
end

-- The key that shows or hides the HUD (Settings dispatches it, with the body of the player the keyboard belongs to).
function Hud.keyPressed(body)
    local player = body and body.character
    if player and not player:isDead() then Hud.toggle(player) end
end

-- The HUD settings window, on a tab.
function Hud.openSettings(player, tab)
    return require("SecondNature/Autopilot/Hud/Studio").open(player, tab)
end

-- What the pieces add to the frame's right-click menu (UI/Menu entries, after the frame's Lock in place and Hide this
-- panel): the settings window first, the quick toggles, and for the Vitals panel folding and the order of the groups.
function Hud.entries(player, kind, frame)
    local num = player:getPlayerNum()
    local entries = {
        {id = "settings", label = "HUD settings...", icon = "settings", run = function() Hud.openSettings(player, kind == "body" and "body" or "stats") end},
    }
    if kind == "body" then
        -- When the figure shows: the choices other than Hidden (that is Hide this panel).
        for _, choice in ipairs(HudSettings.byKey.body.choices) do
            if choice[1] ~= "off" then
                entries[#entries + 1] = {id = "body." .. choice[1], label = "Show " .. choice[2]:lower(),
                    checked = function() return HudSettings.get(num, "body") == choice[1] end,
                    run = function() Hud.set(player, "body", choice[1]) end}
            end
        end
    end
    for _, entry in ipairs(HudSettings.schema) do
        -- Quick toggles: Only show problems is the Vitals panel's; Lock in place is the frame's own.
        if entry.quick and entry.kind == "toggle" and entry.key ~= "vitals" and entry.key ~= "lock" and not (kind == "body" and entry.key == "onlyProblems") then
            entries[#entries + 1] = {id = entry.key, label = entry.label, icon = entry.key == "onlyProblems" and "problems" or nil,
                checked = function() return HudSettings.get(num, entry.key) == true end,
                run = function() Hud.set(player, entry.key, not (HudSettings.get(num, entry.key) == true)) end}
        end
    end
    if kind == "vitals" and HudSettings.get(num, "grouped") == true then
        local Metrics = require "SecondNature/Autopilot/Hud/Metrics"
        local function foldAll(folded)
            local list = {}
            for _, group in ipairs(Metrics.groups) do list[#list + 1] = {"fold." .. group, folded or nil} end
            for _, category in ipairs(Metrics.skillGroups()) do list[#list + 1] = {"fold." .. category.key, folded or nil} end
            HudSettings.setMany(num, list)
        end
        entries[#entries + 1] = {id = "fold", label = "Fold all groups", icon = "fold", run = function() foldAll(true) end}
        entries[#entries + 1] = {id = "unfold", label = "Open all groups", icon = "unfold", run = function() foldAll(false) end}
        for _, entry in ipairs(Hud.orderEntries(player, frame)) do entries[#entries + 1] = entry end
    end
    return entries
end

-- On a group's heading (the pointer is over it): Move up and Move down, past the heading shown above or below it at the
-- same level (the groups, or the skill categories inside Skills); and, once the order is the player's own, a way back to
-- the default order.
function Hud.orderEntries(player, frame)
    local num = player:getPlayerNum()
    local entries = {}
    local state = frame and require("SecondNature/Autopilot/Hud/Vitals").stateOf(player)
    local row = state and frame:getMouseX() and state:rowAt(frame:getMouseX(), frame:getMouseY())
    if row and row.heading and row.group then
        local scope = (row.depth or 0) > 0 and "skills" or "groups"
        local before, after, passed
        for _, other in ipairs(state.rows) do
            if other == row then
                passed = true
            elseif other.heading and (other.depth or 0) == (row.depth or 0) then
                if not passed then before = other elseif not after then after = other end
            end
        end
        if before then entries[#entries + 1] = {id = "up", label = "Move up", icon = "up", run = function() HudSettings.reorder(num, scope, row.group, before.group) end} end
        if after then entries[#entries + 1] = {id = "down", label = "Move down", icon = "down", run = function() HudSettings.reorder(num, scope, row.group, after.group, true) end} end
    end
    if not HudSettings.groupOrderIsDefault(num) then
        entries[#entries + 1] = {id = "order", label = "Reset group order", icon = "switch", run = function() HudSettings.resetGroupOrder(num) end}
    end
    return entries
end

-- The frame's menu entries as a submenu at the end of a menu a piece opened itself (the game's menu for a body part).
function Hud.submenu(menu, frame, except)
    local Menu = require "SecondNature/Core/UI/Menu"
    Menu.fill(menu, {{id = "hud", label = Theme.brand .. " HUD", icon = Theme.icon("Mindful"), children = function()
        local out = {}
        for _, entry in ipairs(CoreHud.entries(frame)) do
            if not (except and except[entry.id]) then out[#out + 1] = entry end
        end
        return out
    end}}, {module = "autopilot", playerIndex = frame.num, frame = frame})
end

-- The pieces go in with the core's HUD (made with the survivor, gone when they die), and the HUD key with them.
function Hud.install()
    CoreHud.install()
    CoreHud.piece("autopilot", "vitals", require("SecondNature/Autopilot/Hud/Vitals").piece())
    CoreHud.piece("autopilot", "body", require("SecondNature/Autopilot/Hud/Body").piece())
    require("SecondNature/Core/Data/Settings").onKey("autopilot.hudKey", Hud.keyPressed)
end

return Hud
