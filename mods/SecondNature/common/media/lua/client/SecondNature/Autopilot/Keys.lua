-- What a survivor keeps across saves (Core/Data/State): every key Autopilot uses, declared once. `Keys.<Name>` is the key's
-- mod data name (`SecondNature<Name>`), where the values are read and where tests look; the State calls take `<Name>`.
-- The client file is per world and survivor. State mirrors it locally without transmitting mod data.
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
        "GlassRound", "Resume", "ResumeAt", "ResumeHours", "Preferences", "PainCare", "ReadHistory", "LastCompleted", "Bags"}) do
    Keys[name] = State.declare("autopilot", name)
end
-- A world key can settle before the file is readable. Keep edits made during
-- login by field so they cannot replace an entire unread table.
local ready, edits = {}, {}
function Keys.waiting(player)
    return isClient and isClient() and getWorld and getWorld() ~= nil and ready[player:getPlayerNum()] ~= player
end

function Keys.fields(player, key)
    local pending = edits[player:getPlayerNum()]
    if pending and pending.player == player and pending[key] then return pending[key] end
    return State.get(player, key)
end

function Keys.setField(player, key, field, value, group)
    local data
    if Keys.waiting(player) then
        local slot = player:getPlayerNum()
        if not edits[slot] or edits[slot].player ~= player then edits[slot] = {player = player} end
        data = edits[slot][key] or {}
        edits[slot][key] = data
    else
        data = State.get(player, key) or {}
    end
    if group then
        data[group] = data[group] or {}
        data[group][field] = value
    else data[field] = value end
    if not Keys.waiting(player) then State.set(player, key, data) end
end

function Keys.restore(player)
    if not State.restore(player) then return false end
    local slot = player:getPlayerNum()
    local pending = edits[slot]
    ready[slot], edits[slot] = player, nil
    if pending and pending.player == player then
        for key, changes in pairs(pending) do
            if key ~= "player" then
                local data = State.get(player, key) or {}
                for field, value in pairs(changes) do
                    if type(value) == "table" then
                        data[field] = require("SecondNature/Core/Lang/Tables").assign(data[field] or {}, value)
                    else data[field] = value end
                end
                State.set(player, key, data)
            end
        end
    end
    return true
end

return Keys
