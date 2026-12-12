-- The Defense module's declaration for the runtime (Core/Runtime/Features). Loading this file registers nothing: `install`
-- runs when a world starts with the module on. Everything goes through Hooks under the module id "defense", so a module that
-- is off has no handler, tick, HUD piece, ring or menu entry. Defense keeps the survivor unbitten: it reads the core's
-- threat picture (Core/Safety/Threat), takes the survivor (a Core/Body/Control claim) on its key or when the player is away,
-- busy or asleep and danger comes, and fights, runs, hides, climbs or shelters.
local Options = require "SecondNature/Defense/Options"
local Feature = { id = "defense", title = "Defense", about = Options.about, settings = Options.schema }

-- The status line: one strip at the top of the survivor's screen, a passive piece of the core HUD.
local TOP = 48           -- below the top-docked inventory and loot window title bars
local PAD = 10

local function statusOf(character, width)
    local Controller = require "SecondNature/Defense/Controller"
    local Status = require "SecondNature/Defense/Status"
    local Theme = require "SecondNature/Core/UI/Theme"
    local ctl = Controller.all[Controller.numOf(character)]
    if not (ctl and ctl.opts and ctl.opts.hud) then return nil end
    local parts, color, keepLast = Status.parts(ctl, character)
    if not parts then return nil end
    local measure = function(text) return Theme.width(text) end
    local text = Status.fit(parts, keepLast, math.max(40, width - 8 - 2 * PAD), measure)
    return text, color, measure(text)
end

local function statusPiece()
    local Theme = require "SecondNature/Core/UI/Theme"
    local Hud = require "SecondNature/Core/UI/Hud"
    local Controller = require "SecondNature/Defense/Controller"
    return {
        passive = true, background = false,
        size = function(frame, character)
            local screen = { Hud.screen(Controller.numOf(character)) }
            local text, _, w = statusOf(character, screen[3] or 1000)
            return (w or 0) + 2 * PAD, Theme.line(frame.font) + 4
        end,
        home = function(num, screen, w, h)
            return screen.left + (screen.width - w) / 2, screen.top + math.min(TOP, math.max(0, screen.height - h))
        end,
        wanted = function(character)
            local screen = { Hud.screen(Controller.numOf(character)) }
            return statusOf(character, screen[3] or 1000) ~= nil
        end,
        draw = function(frame, character, x, y, w, h)
            local text, color = statusOf(character, w)
            if not text then return end
            frame:drawRect(x, y, w, h, 0.5, 0, 0, 0)
            frame:drawTextCentre(text, x + w / 2, y + 2, color[1], color[2], color[3], 1, frame.font)
        end,
    }
end

Feature.statusPiece = statusPiece   -- (the test reads the piece's functions)

function Feature.install(core)
    local Hooks = core and core.Hooks or require "SecondNature/Core/Runtime/Hooks"
    local Journal = require "SecondNature/Defense/Journal"
    local Readers = require "SecondNature/Defense/Readers"
    local Controller = require "SecondNature/Defense/Controller"
    local Hud = require "SecondNature/Core/UI/Hud"
    local Marker = require "SecondNature/Core/UI/Marker"
    local Settings = require "SecondNature/Core/Data/Settings"

    -- The log level is the module's setting, read at every line.
    Journal.logger():setLevel(Options.logLevel)
    -- The "count me as away after" slider is what the core's activity classifier takes as away (the one threshold).
    require("SecondNature/Core/Body/Presence").config.afkMs = Options.afkMs
    Readers.install()
    Marker.install()
    Hud.install()
    Hud.piece("defense", "status", statusPiece())
    -- Kill history: counting is installed whatever the counter's setting says; the counter (a HUD piece) is only a view of it.
    require("SecondNature/Defense/KillHistory").install()
    require("SecondNature/Defense/KillHud").install()

    -- The toggle key is the settings page's own key option: the page handles the press, with the player at the controls.
    Settings.onKey("defense.toggleKey", function(body) Controller.toggleBody(body) end)
    Controller.install()
    -- Fight or flee is a rung of the core's safety ladder (a switched-off Defense never gets here: no rung).
    require("SecondNature/Defense/Rung").install()

    -- Dev-only: the test lab's fixture drives and reads the module through this table (never used in play).
    local dev = SecondNature.defense or {}
    SecondNature.defense = dev
    dev.controllers = Controller.all
    dev.labStatus = function(player) return Controller.status(Controller.of(player)) end
    dev.lab = function(player, args) return require("SecondNature/Defense/Lab").command(player, args) end
end

return Feature
