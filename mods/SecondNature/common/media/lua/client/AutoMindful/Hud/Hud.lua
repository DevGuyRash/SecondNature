-- The on-screen HUD: one set of panels per local survivor (split-screen
-- included), made when the survivor is, gone when they die, shown and hidden
-- by the settings or the HUD key.
local HudSettings = require "AutoMindful/Hud/HudSettings"
local Theme = require "AutoMindful/Theme"

AutoMindful = AutoMindful or {}
local Hud = AutoMindful.Hud or {}
AutoMindful.Hud = Hud
Hud.panels = Hud.panels or {}

local function read(fn, fallback)
    local ok, value = pcall(fn)
    if ok and value ~= nil then return value end
    return fallback
end

-- The panels match the settings: made, kept or removed.
function Hud.sync(player)
    if not player or not read(function() return player:isLocalPlayer() end, false) then return end
    local num = player:getPlayerNum()
    local panels = Hud.panels[num] or {}
    Hud.panels[num] = panels
    if panels.player ~= player then
        Hud.remove(num)
        panels = {player = player}
        Hud.panels[num] = panels
    end
    local alive = not read(function() return player:isDead() end, true)
    local want = alive and HudSettings.get(num, "vitals") == true
    if want and not panels.vitals then
        local Vitals = require "AutoMindful/Hud/Vitals"
        panels.vitals = Vitals:new(player)
        panels.vitals:initialise()
        panels.vitals:addToUIManager()
    elseif not want and panels.vitals then
        panels.vitals:close()
        panels.vitals = nil
    end
end

function Hud.remove(num)
    local panels = Hud.panels[num]
    if not panels then return end
    if panels.vitals then panels.vitals:close() end
    Hud.panels[num] = nil
end

function Hud.syncAll()
    for num = 0, 3 do
        local player = getSpecificPlayer and getSpecificPlayer(num)
        if player then Hud.sync(player) else Hud.remove(num) end
    end
end

-- A setting changed (from the HUD tab or the quick menu).
function Hud.set(player, key, value)
    HudSettings.set(player:getPlayerNum(), key, value)
    Hud.sync(player)
end

-- The HUD key: everything on or off at once.
function Hud.toggle(player)
    local num = player:getPlayerNum()
    Hud.set(player, "vitals", HudSettings.get(num, "vitals") ~= true)
end

-- Right-click on a panel: the quick settings, and the HUD tab for the rest.
function Hud.quickMenu(player)
    local num = player:getPlayerNum()
    local menu = ISContextMenu.get(num, getMouseX(), getMouseY())
    for _, entry in ipairs(HudSettings.schema) do
        if entry.quick and entry.kind == "toggle" then
            local value = HudSettings.get(num, entry.key) == true
            local option = menu:addOption(entry.key == "vitals" and "Hide this panel" or entry.label, player, function()
                Hud.set(player, entry.key, not value)
            end)
            if option and entry.key ~= "vitals" and value then menu:setOptionChecked(option, true) end
        end
    end
    local panels = Hud.panels[num]
    if panels and panels.vitals then
        menu:addOption("Reset position", player, function() panels.vitals:resetPosition() end)
    end
    menu:addOption("HUD settings...", player, function()
        local window = AutoMindful.UI and AutoMindful.UI.open(player)
        if window then window:show("hud"); window:invalidate(true) end
    end)
    -- A controller player gets the menu's focus, as the game's own menus do.
    local joypad = JoypadState and JoypadState.players and JoypadState.players[num + 1]
    if joypad and updateJoypadFocus then
        menu.mouseOver = 1
        joypad.focus = menu
        updateJoypadFocus(joypad)
    end
    return menu
end

function Hud.keyPressed(key)
    local Options = require "AutoMindful/Options"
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
