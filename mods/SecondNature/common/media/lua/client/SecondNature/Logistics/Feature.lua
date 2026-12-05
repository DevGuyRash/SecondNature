-- The Logistics module's declaration for the runtime (Core/Runtime/Features). Loading this file registers nothing:
-- `install` runs when a world starts with the module on, and `gameStart` at OnGameStart for what must be put in again
-- then. Every registration goes through Hooks under the module id "logistics", so a module that is off has no handler,
-- no wrapper effect, no window, no HUD piece and no menu entry.
local Options = require "SecondNature/Logistics/Options"

local Feature = { id = "logistics", title = "Logistics", about = Options.about, settings = Options.schema }

-- The files that register something, in the order they do. Each exports `install()` and, when it must wrap again after
-- other mods have loaded, `gameStart()`. A file that has neither is only required by the ones that need it.
local PARTS = { "App", "UI", "GameWindows", "Menus", "StorageView", "Spotted", "Navigation", "Matching", "Selection",
    "AutoPutAway" }

-- Modules whose install needs the UI table (they start work and open windows through it).
local NEEDS_UI = { Menus = true, Matching = true }

local function each(call)
    for _, name in ipairs(PARTS) do
        local part = require("SecondNature/Logistics/" .. name)
        call(part, name)
    end
end

function Feature.install()
    local Log = require "SecondNature/Core/Runtime/Log"
    local Hooks = require "SecondNature/Core/Runtime/Hooks"
    local Tooltip = require "SecondNature/Core/UI/Tooltip"
    local Toast = require "SecondNature/Core/UI/Toast"
    local UI = require "SecondNature/Logistics/UI"

    -- The log's detail follows the switch on the settings page.
    Log.module("logistics"):setLevel(function() return Options.get("detailedLog") and "detailed" or "normal" end)

    each(function(part, name)
        if type(part.install) == "function" then
            if NEEDS_UI[name] then part.install(UI) else part.install() end
        end
    end)

    -- The item card is the core's; these are the module's choices of when it shows and whether it stands in.
    Tooltip.install({
        enabled = function() return not Hooks.isOff("logistics") and Options.get("itemCard") end,
        only = function() return not Hooks.isOff("logistics") and Options.get("itemCardOnly") end,
    })
    Toast.install()
end

-- At OnGameStart, from the runtime's own handler (registered when the mod loaded, so it keeps the place it had among
-- other mods' handlers): wrap again over what mods loaded later have put in place.
function Feature.gameStart()
    each(function(part)
        if type(part.gameStart) == "function" then part.gameStart() end
    end)
end

return Feature
