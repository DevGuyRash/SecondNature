-- The Autopilot module's declaration for the runtime (Core/Runtime/Features). Loading this file registers nothing:
-- `install` runs when a world starts with the module on, and `boot` when the game boots, for the one part that
-- works on the main menu. Everything goes through Hooks under the module id "autopilot", so a module that is off
-- has no handler, no wrapper effect, no window, HUD piece or menu entry.
local Options = require "SecondNature/Autopilot/Options"
local Feature = { id = "autopilot", title = "Autopilot", about = Options.about, settings = Options.schema }

local function version(id)
    local mod = getModInfoByID and getModInfoByID(id)
    return mod and mod.getModVersion and mod:getModVersion()
end

-- At OnGameBoot: Rejoin works at the main menu and on the connect screens, before any world exists. Its
-- registrations are by id, so a later boot replaces them.
function Feature.boot()
    require("SecondNature/Autopilot/Rejoin").install()
end

function Feature.install()
    local Hooks = require "SecondNature/Core/Runtime/Hooks"
    local Settings = require "SecondNature/Core/Data/Settings"
    local Log = require "SecondNature/Autopilot/Log"
    local Presence = require "SecondNature/Autopilot/Presence"
    local Window = require "SecondNature/Autopilot/Window"
    local WorldMenu = require "SecondNature/Autopilot/WorldMenu"
    local ItemMenu = require "SecondNature/Autopilot/ItemMenu"
    local Controller = require "SecondNature/Autopilot/Controller"
    local Shelter = require "SecondNature/Autopilot/Shelter"
    local Kitchen = require "SecondNature/Autopilot/Kitchen"
    local Books = require "SecondNature/Autopilot/Books"
    local CompletionHUD = require "SecondNature/Autopilot/CompletionHUD"
    local SkillsPane = require "SecondNature/Autopilot/SkillsPane"
    local SkillDecay = require "SecondNature/Autopilot/SkillDecay"
    local ZenMoodle = require "SecondNature/Autopilot/ZenMoodle"
    local FoodHover = require "SecondNature/Autopilot/FoodHover"
    local HealthPanel = require "SecondNature/Autopilot/HealthPanel"
    local Autocook = require "SecondNature/Autopilot/Autocook"
    local VehicleWork = require "SecondNature/Autopilot/VehicleWork"
    require "XpSystem/ISUI/ISCharacterInfo"
    require "ISUI/ISToolTipInv"
    require "XpSystem/ISUI/ISHealthPanel"

    Log.setLevelSource(Options.logLevel)

    -- What the job runs on: the Controller's events, the kitchen watch, the book poll, the end-of-job card, the
    -- shelter ladder.
    Controller.install()
    Shelter.install()
    Kitchen.install()
    Books.install()
    if CompletionHUD.install then CompletionHUD.install() end

    -- Game windows and tooltips.
    SkillsPane.install()
    SkillDecay.installTooltip(ISSkillProgressBar)
    SkillDecay.install()
    ZenMoodle.install()
    ZenMoodle.watch()
    require("SecondNature/Autopilot/MoodleClock").install()
    require("SecondNature/Autopilot/Hud/Hud").install()
    FoodHover.install()
    HealthPanel.install()
    Autocook.hookManual()
    WorldMenu.install()

    local function input() Presence.key(getTimestampMs()) end
    Hooks.on("autopilot", "OnFillWorldObjectContextMenu", Autocook.fill, "autocook.menu", {rest = false})
    Hooks.on("autopilot", "OnFillWorldObjectContextMenu", VehicleWork.fill, "vehicle.menu", {rest = false})
    Hooks.on("autopilot", "OnFillWorldObjectContextMenu", WorldMenu.fill, "world.menu", {rest = false})
    Hooks.on("autopilot", "OnFillInventoryObjectContextMenu", ItemMenu.fill, "item.menu", {rest = false})
    Hooks.on("autopilot", "OnPlayerUpdate", Autocook.onPlayerUpdate, "autocook.update", {rest = false})
    Hooks.on("autopilot", "OnKeyPressed", input, "presence.key")
    -- The window's key: the one chosen on the settings page, or the number-row 0 while nothing else uses it.
    Settings.onKey("autopilot.openWindow", function(body)
        local player = body and body.character
        if player and not player:isDead() then Window.toggle(player) end
    end, {key = Options.windowKey})
    Hooks.on("autopilot", "OnMouseWheel", input, "presence.wheel")
    Hooks.on("autopilot", "OnCreatePlayer", ZenMoodle.onPlayerReady, "zenmoodle.ready")
    -- Autopilot's own log (a later slice moves it onto the core log).
    Hooks.on("autopilot", "OnSave", Log.flush, "log.save")
    Hooks.on("autopilot", "EveryOneMinute", Log.flushDue, "log.due")
end

-- At OnGameStart, from the runtime's own handler (registered when the mod loaded, so it keeps the place it had among
-- other mods' handlers: a mod that wraps the same functions at game start does so after this, as before).
function Feature.gameStart()
    local Log = require "SecondNature/Autopilot/Log"
    Log.start(version("SecondNature"), version("LifestyleHobbies"))
    require("SecondNature/Autopilot/Theme").preload()
    require("SecondNature/Autopilot/ZenMoodle").onPlayerReady()
    -- Mods loaded after this one may have replaced these since: wrap what is there now.
    require("SecondNature/Autopilot/WorldMenu").install()
    require("SecondNature/Autopilot/FoodHover").install()
    require("SecondNature/Autopilot/HealthPanel").install()
    require("SecondNature/Autopilot/Autocook").hookManual()
end

return Feature
