local Window = require "AutoMindful/Window"
local Options = require "AutoMindful/Options"
local Theme = require "AutoMindful/Theme"
local Log = require "AutoMindful/Log"
local Presence = require "AutoMindful/Presence"
local WorldMenu = require "AutoMindful/WorldMenu"
local ItemMenu = require "AutoMindful/ItemMenu"
require "XpSystem/ISUI/ISCharacterInfo"
require("AutoMindful/SkillsPane").install()
require("AutoMindful/SkillDecay").installTooltip(ISSkillProgressBar)
require("AutoMindful/SkillDecay").install()
local ZenMoodle = require "AutoMindful/ZenMoodle"
ZenMoodle.install()
ZenMoodle.watch()
require "ISUI/ISToolTipInv"
require "XpSystem/ISUI/ISHealthPanel"
local FoodHover = require "AutoMindful/FoodHover"
local Autocook = require "AutoMindful/Autocook"
local VehicleWork = require "AutoMindful/VehicleWork"
local HealthPanel = require "AutoMindful/HealthPanel"
require("AutoMindful/Rejoin").install()
require("AutoMindful/MoodleClock").install()
require("AutoMindful/Hud/Hud").install()
FoodHover.install()
HealthPanel.install()
Log.setLevelSource(Options.logLevel)

local function version(id)
    local mod = getModInfoByID and getModInfoByID(id)
    return mod and mod.getModVersion and mod:getModVersion()
end

local function onGameStart()
    Log.start(version("SecondNature"), version("LifestyleHobbies"))
    Theme.preload()
    ZenMoodle.onPlayerReady()
    WorldMenu.install()
    -- Mods loaded after this one may have replaced these since: wrap what is there now.
    FoodHover.install()
    HealthPanel.install()
    Autocook.hookManual()
end

local function input() Presence.key(getTimestampMs()) end

local function keyPressed(key)
    input()
    if getCore():isDoingTextEntry() or (ISChat and ISChat.focused) then return end
    if key == 0 or key ~= Options.windowKey() then return end
    local player = getSpecificPlayer(0)
    if player and not player:isDead() then Window.toggle(player) end
end

local old = AutoMindful.uiEvents
if old then
    Events.OnFillWorldObjectContextMenu.Remove(old.context)
    Events.OnKeyPressed.Remove(old.key)
    if old.wheel and Events.OnMouseWheel then Events.OnMouseWheel.Remove(old.wheel) end
    Events.OnGameStart.Remove(old.start)
    if old.playerReady then Events.OnCreatePlayer.Remove(old.playerReady) end
    if old.save then
        Events.OnSave.Remove(old.save)
        Events.EveryOneMinute.Remove(old.flushDue or old.save)
    end
    if old.itemMenu and Events.OnFillInventoryObjectContextMenu then Events.OnFillInventoryObjectContextMenu.Remove(old.itemMenu) end
    if old.autocookMenu then Events.OnFillWorldObjectContextMenu.Remove(old.autocookMenu) end
    if old.vehicleMenu then Events.OnFillWorldObjectContextMenu.Remove(old.vehicleMenu) end
    if old.autocookTick and Events.OnPlayerUpdate then Events.OnPlayerUpdate.Remove(old.autocookTick) end
end
AutoMindful.uiEvents = {context=WorldMenu.fill, key=keyPressed, start=onGameStart, playerReady=ZenMoodle.onPlayerReady, save=Log.flush, flushDue=Log.flushDue,
    wheel=input, autocookMenu=Autocook.fill, vehicleMenu=VehicleWork.fill, autocookTick=Autocook.onPlayerUpdate, itemMenu=ItemMenu.fill}
Events.OnFillWorldObjectContextMenu.Add(Autocook.fill)
Events.OnFillWorldObjectContextMenu.Add(VehicleWork.fill)
if Events.OnPlayerUpdate then Events.OnPlayerUpdate.Add(Autocook.onPlayerUpdate) end
Autocook.hookManual()
Events.OnFillWorldObjectContextMenu.Add(WorldMenu.fill)
if Events.OnFillInventoryObjectContextMenu then Events.OnFillInventoryObjectContextMenu.Add(ItemMenu.fill) end
Events.OnKeyPressed.Add(keyPressed)
if Events.OnMouseWheel then Events.OnMouseWheel.Add(input) end
Events.OnGameStart.Add(onGameStart)
Events.OnCreatePlayer.Add(ZenMoodle.onPlayerReady)
Events.OnSave.Add(Log.flush)
Events.EveryOneMinute.Add(Log.flushDue)
