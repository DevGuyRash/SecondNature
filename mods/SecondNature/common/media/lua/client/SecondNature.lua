-- The one entry file, and the one Lua global Second Nature defines. At load it only subscribes the runtime to the
-- game's start events (Core/Runtime/Boot); each module installs when a world starts and its switch is on.
SecondNature = SecondNature or {}

-- The modules, each with whether it is on and why (Core/Runtime/Features), read when asked, not at load.
function SecondNature.features()
    return require("SecondNature/Core/Runtime/Features").status()
end

-- Who holds the character and why (Core/Body/Control): { owner, reason, priority, since, external }, with owner nil
-- while nothing holds it. Nil for no character. Any character, the player's or another's, goes through the same body.
function SecondNature.status(character)
    local Body = require("SecondNature/Core/Body/Body")
    local Control = require("SecondNature/Core/Body/Control")
    return Control.status(Body.of(character))
end

-- Confirmed local set-downs, newest first. Optional query: numeric item ID or full type.
function SecondNature.itemLocations(character, query)
    return require("SecondNature/Core/World/Memory/Locations").recent(character, query)
end

-- One table per feature for state that must survive a Lua reload.
SecondNature.state = SecondNature.state or {}

require("SecondNature/Core/Runtime/Hooks").begin(SecondNature.state)
require("SecondNature/Core/Runtime/Boot").install()
