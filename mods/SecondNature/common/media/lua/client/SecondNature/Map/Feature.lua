-- The Map module's declaration for the runtime (Core/Runtime/Features). Loading this file registers nothing: `install` runs
-- when a world starts with the module on (OnInitWorld, before the map can open), `gameStart` at OnGameStart, and `off` when
-- the module is found switched off after it was installed. Everything goes through Hooks under the module id "map", so a
-- module that is off has no handler, no wrapper effect, no window, HUD piece or menu entry (Install has the details).
local Options = require "SecondNature/Map/Options"

local Feature = { id = "map", title = "Map", about = Options.about, settings = Options.schema }

-- The game's own files are required when the module installs, not here: this file loads without the game.
function Feature.install(core)
    require("SecondNature/Map/Install").run(core)
end

-- At OnGameStart, from the runtime's own handler (registered when the mod loaded, so it keeps the place it had among other
-- mods' handlers): what must come after their game-start handlers.
function Feature.gameStart()
    require("SecondNature/Map/Install").gameStart()
end

-- The module was installed and has been switched off: the maps go back to what the game made them.
function Feature.off()
    require("SecondNature/Map/Install").off()
end

return Feature
