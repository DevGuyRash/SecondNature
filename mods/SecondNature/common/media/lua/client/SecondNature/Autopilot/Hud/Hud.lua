-- The on-screen HUD: one set of panels per local survivor (split-screen
-- included), made when the survivor is, gone when they die, shown and hidden
-- by the settings or the HUD key.
local HudSettings = require "SecondNature/Autopilot/Hud/HudSettings"
local Theme = require "SecondNature/Autopilot/Theme"
local Icons = require "SecondNature/Autopilot/MenuIcons"

local Handles = require "SecondNature/Autopilot/Handles"
local Hud = Handles.Hud or {}
Handles.Hud = Hud
Hud.panels = Hud.panels or {}

local function read(fn, fallback)
    local ok, value = pcall(fn)
    if ok and value ~= nil then return value end
    return fallback
end

-- Each panel: its module, and whether the player's settings want it made
-- (the Body figure, once made, decides itself when to show).
Hud.kinds = {
    {key = "vitals", module = "SecondNature/Autopilot/Hud/Vitals", wanted = function(num) return HudSettings.get(num, "vitals") == true end},
    {key = "body", module = "SecondNature/Autopilot/Hud/Body", wanted = function(num) return HudSettings.get(num, "body") ~= "off" end},
}

-- The panels match the settings: made, kept or removed. The HUD key hides
-- them all ("hidden") without touching each panel's own choice.
function Hud.sync(player)
    if not player or not read(function() return player:isLocalPlayer() end, false) then return end
    local num = player:getPlayerNum()
    local panels = Hud.panels[num]
    if not panels or panels.player ~= player then
        Hud.remove(num)
        panels = {player = player}
        Hud.panels[num] = panels
    end
    local alive = not read(function() return player:isDead() end, true)
    local hidden = HudSettings.store(num).hidden == true
    for _, kind in ipairs(Hud.kinds) do
        local want = alive and not hidden and kind.wanted(num)
        if want and not panels[kind.key] then
            local panel = require(kind.module):new(player)
            panel:initialise()
            panel:addToUIManager()
            panels[kind.key] = panel
        elseif not want and panels[kind.key] then
            panels[kind.key]:close()
            panels[kind.key] = nil
        end
    end
end

function Hud.remove(num)
    local panels = Hud.panels[num]
    if not panels then return end
    Hud.panels[num] = nil
    for _, kind in ipairs(Hud.kinds) do
        if panels[kind.key] then panels[kind.key]:close() end
    end
end

function Hud.syncAll()
    for num = 0, 3 do
        local player = getSpecificPlayer and getSpecificPlayer(num)
        if player then Hud.sync(player) else Hud.remove(num) end
    end
end

-- A setting changed (from the HUD tab or the quick menu). Turning on a panel
-- that was off also undoes the HUD key's hiding, or nothing would appear.
function Hud.set(player, key, value)
    local num = player:getPlayerNum()
    local before = HudSettings.get(num, key)
    local function off(v) return v == false or v == "off" end
    -- A setting put back to its default is stored as nothing (so it follows the default).
    local entry = HudSettings.byKey[key]
    if entry and value == entry.default then value = nil end
    local effective = value
    if effective == nil and entry then effective = entry.default end
    for _, kind in ipairs(Hud.kinds) do
        if kind.key == key and off(before) and not off(effective) then HudSettings.store(num).hidden = nil end
    end
    HudSettings.set(num, key, value)
    Hud.sync(player)
end

-- The HUD key: every panel hidden or back at once.
function Hud.toggle(player)
    local num = player:getPlayerNum()
    local hidden = HudSettings.store(num).hidden == true
    if HudSettings.get(num, "keyAction") == "cycle" then
        -- Every stat, then only problems, then hidden, then every stat again.
        local only = HudSettings.get(num, "onlyProblems") == true
        if hidden then HudSettings.setMany(num, {{"hidden", nil}, {"onlyProblems", nil}})
        elseif not only then HudSettings.setMany(num, {{"onlyProblems", true}})
        else HudSettings.setMany(num, {{"hidden", true}, {"onlyProblems", nil}}) end
        Hud.sync(player)
        return
    end
    Hud.set(player, "hidden", not hidden or nil)
end

-- On a group's heading (the pointer is over it): Move up and Move down, past
-- the heading shown above or below it at the same level (the groups, or the
-- skill categories inside Skills); and, once the order is the player's own, a
-- way back to the default order.
function Hud.orderOptions(player, menu, panel)
    local num = player:getPlayerNum()
    local row = panel and panel.rowAt and read(function() return panel:rowAt(panel:getMouseX(), panel:getMouseY()) end, nil)
    if row and row.heading and row.group then
        local scope = (row.depth or 0) > 0 and "skills" or "groups"
        local before, after, passed
        for _, other in ipairs(panel.rows) do
            if other == row then
                passed = true
            elseif other.heading and (other.depth or 0) == (row.depth or 0) then
                if not passed then before = other elseif not after then after = other end
            end
        end
        if before then Icons.give(menu, menu:addOption("Move up", player, function() HudSettings.reorder(num, scope, row.group, before.group) end), "up") end
        if after then Icons.give(menu, menu:addOption("Move down", player, function() HudSettings.reorder(num, scope, row.group, after.group, true) end), "down") end
    end
    if not HudSettings.groupOrderIsDefault(num) then
        Icons.give(menu, menu:addOption("Reset group order", player, function() HudSettings.resetGroupOrder(num) end), "switch")
    end
end

-- Right-click on a panel: hide this one, the quick settings, fold or open the
-- groups, separate the panels when docked, reset its place or size, and the
-- HUD settings window for the rest. With `into` (a menu already open, as the
-- body figure's treatment menu), they go in a submenu at its end.
function Hud.quickMenu(player, panel, into)
    local num = player:getPlayerNum()
    local menu
    if into then
        local parent = into:addOption(Theme.brand .. " HUD")
        Icons.give(into, parent, Theme.icon(Theme.defaultIcon))
        menu = ISContextMenu:getNew(into)
        into:addSubMenu(parent, menu)
    else
        menu = ISContextMenu.get(num, getMouseX(), getMouseY())
    end
    local key = panel and panel.key or "vitals"
    -- The figure's own menu leads with Treat all (a part's menu has it already).
    if key == "body" and not into then require("SecondNature/Autopilot/CareMenu").treatAll(menu, player) end
    Icons.give(menu, menu:addOption("HUD settings...", player, function() Hud.openSettings(player, key == "body" and "body" or "stats") end), "settings")
    Icons.give(menu, menu:addOption("Hide this panel", player, function() Hud.set(player, key, key == "body" and "off" or false) end), "close")
    if key == "body" then
        -- When the figure shows: the choices other than Hidden (that is Hide above).
        local mode = HudSettings.get(num, "body")
        for _, choice in ipairs(HudSettings.byKey.body.choices) do
            if choice[1] ~= "off" then
                local option = Icons.give(menu, menu:addOption("Show " .. choice[2]:lower(), player, function() Hud.set(player, "body", choice[1]) end))
                if option and mode == choice[1] then menu:setOptionChecked(option, true) end
            end
        end
    end
    for _, entry in ipairs(HudSettings.schema) do
        -- Quick toggles for this panel: only problems is the Vitals panel's.
        if entry.quick and entry.kind == "toggle" and entry.key ~= "vitals" and not (key == "body" and entry.key == "onlyProblems") then
            local value = HudSettings.get(num, entry.key) == true
            local option = Icons.give(menu, menu:addOption(entry.label, player, function() Hud.set(player, entry.key, not value) end),
                entry.key == "lock" and "lock" or entry.key == "onlyProblems" and "problems" or nil)
            if option and value then menu:setOptionChecked(option, true) end
        end
    end
    if key == "vitals" and HudSettings.get(num, "grouped") == true then
        local Metrics = require "SecondNature/Autopilot/Hud/Metrics"
        local function foldAll(folded)
            local list = {}
            for _, group in ipairs(Metrics.groups) do list[#list + 1] = {"fold." .. group, folded or nil} end
            for _, category in ipairs(Metrics.skillGroups()) do list[#list + 1] = {"fold." .. category.key, folded or nil} end
            HudSettings.setMany(num, list)
        end
        Icons.give(menu, menu:addOption("Fold all groups", player, function() foldAll(true) end), "fold")
        Icons.give(menu, menu:addOption("Open all groups", player, function() foldAll(false) end), "unfold")
        Hud.orderOptions(player, menu, panel)
    end
    if panel and panel:docked() and panel:partner() then
        Icons.give(menu, menu:addOption("Separate the panels", player, function() Hud.set(player, "dock", false) end), "separate")
    end
    if panel then
        Icons.give(menu, menu:addOption("Reset position", player, function() panel:resetPosition() end), "position")
        if panel.sizeKey and not HudSettings.isDefault(num, panel.sizeKey) then
            Icons.give(menu, menu:addOption("Reset size", player, function() panel:resetSize() end), "fit")
        end
    end
    if into then return menu end
    -- A controller player gets the menu's focus, as the game's own menus do.
    local joypad = JoypadState and JoypadState.players and JoypadState.players[num + 1]
    if joypad and updateJoypadFocus then
        menu.mouseOver = 1
        joypad.focus = menu
        updateJoypadFocus(joypad)
    end
    return menu
end

-- The HUD settings window, on a tab.
function Hud.openSettings(player, tab)
    return require("SecondNature/Autopilot/Hud/Studio").open(player, tab)
end

function Hud.keyPressed(key)
    local Options = require "SecondNature/Autopilot/Options"
    if not key or key == 0 or key ~= Options.hudKey() then return end
    if read(function() return getCore():isDoingTextEntry() end, false) or (ISChat and ISChat.focused) then return end
    local player = getSpecificPlayer and getSpecificPlayer(0)
    if player and not player:isDead() then Hud.toggle(player) end
end

function Hud.install()
    local hooks = {created = "OnCreatePlayer", died = "OnPlayerDeath", started = "OnGameStart", key = "OnKeyPressed"}
    local old = Hud.events
    if old then
        for name, event in pairs(hooks) do if Events[event] then Events[event].Remove(old[name]) end end
    end
    Hud.events = {
        created = function(_, player) pcall(Hud.sync, player) end,
        died = function(player) pcall(function() Hud.remove(player:getPlayerNum()) end) end,
        started = function() pcall(Hud.syncAll) end,
        key = function(key) pcall(Hud.keyPressed, key) end,
    }
    for name, event in pairs(hooks) do if Events[event] then Events[event].Add(Hud.events[name]) end end
end

Hud.brand = Theme.brand
return Hud
