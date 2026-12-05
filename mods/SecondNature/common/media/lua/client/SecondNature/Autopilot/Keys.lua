-- What a survivor keeps across saves (Core/Data/State): every key Autopilot uses, declared once. `Keys.<Name>` is the key's
-- mod data name (`SecondNature<Name>`), where the values are read and where tests look; the State calls take `<Name>`.
-- Filed keys are kept in the world's client file and mirrored in the character's mod data; the mirror-only ones are in the
-- mod data alone (the game saves it with the character).
local State = require "SecondNature/Core/Data/State"

local Keys = {}
for _, name in ipairs({"Receipt", "Kitchen", "Leftovers", "SetAside", "Recovery", "Loops", "Mechanics", "Roam", "Traps", "Glass",
        "GlassRound"}) do
    Keys[name] = State.declare("autopilot", name)
end
-- The resume job also has a file of its own with a clock (Recovery); Bags is BagPark's.
for _, name in ipairs({"Resume", "ResumeAt", "Preferences", "PainCare", "ReadHistory", "LastCompleted", "Bags"}) do
    Keys[name] = State.declare("autopilot", name, {filed = false})
end
return Keys
