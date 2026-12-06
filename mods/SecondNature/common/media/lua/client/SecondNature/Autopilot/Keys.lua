-- What a survivor keeps across saves (Core/Data/State): every key Autopilot uses, declared once. `Keys.<Name>` is the key's
-- mod data name (`SecondNature<Name>`), where the values are read and where tests look; the State calls take `<Name>`.
-- Filed keys are kept in the world's client file and mirrored in the character's mod data; the mirror-only ones are in the
-- mod data alone (the game saves it with the character).
local State = require "SecondNature/Core/Data/State"
local ContainerKey = require "SecondNature/Core/Items/ContainerKey"

local Keys = {}

-- Version 2 of the receipt: a loan's shelf is named by its container key, where version 1 kept {x, y, z, suffix}. A shelf whose
-- old identity cannot be read stays as it was (and resolves as missing). Run again on its own result it changes nothing.
local function receiptKeys(value)
    for _, loan in ipairs(type(value) == "table" and type(value.loans) == "table" and value.loans or {}) do
        local origin = type(loan) == "table" and loan.origin
        if type(origin) == "table" and origin.suffix ~= nil and origin.key == nil then
            local key = ContainerKey.fromLegacy(origin.x, origin.y, origin.z, origin.suffix)
            if key then loan.origin = {key = key} end
        end
    end
    return value
end
Keys.upgradeReceipt = receiptKeys
Keys.Receipt = State.declare("autopilot", "Receipt", {version = 2, upgrade = {[1] = receiptKeys}})
for _, name in ipairs({"Kitchen", "Leftovers", "SetAside", "Recovery", "Loops", "Mechanics", "Roam", "Traps", "Glass",
        "GlassRound"}) do
    Keys[name] = State.declare("autopilot", name)
end
-- The resume job also has a file of its own with a clock (Recovery); Bags is BagPark's.
for _, name in ipairs({"Resume", "ResumeAt", "Preferences", "PainCare", "ReadHistory", "LastCompleted", "Bags"}) do
    Keys[name] = State.declare("autopilot", name, {filed = false})
end
return Keys
