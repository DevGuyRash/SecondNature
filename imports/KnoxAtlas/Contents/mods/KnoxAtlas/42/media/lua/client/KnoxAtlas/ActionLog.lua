-- Follows the player's timed actions (grab, drop, eat, craft, loot, open, build, and
-- those of other mods) from queued to done, stopped, cancelled, rejected or merged,
-- with what each acts on and the player's state. Log only; nothing changes.
local Log = require "KnoxAtlas/Log"
local Snap = require "KnoxAtlas/Snap"
local ActionLog = { number = 0 }

local SKIP = { character = true, action = true, playerObj = true, player = true }

local function thing(v)
    if instanceof(v, "InventoryItem") then return Snap.item(v) end
    if instanceof(v, "ItemContainer") then return { container = v:getType(), items = v:getItems():size(), square = Snap.square(v:getSourceGrid()) } end
    if instanceof(v, "BaseVehicle") then return Snap.vehicle(v) end
    if instanceof(v, "VehiclePart") then return { part = v:getId(), condition = v:getCondition() } end
    if instanceof(v, "IsoGridSquare") then return Snap.square(v) end
    if instanceof(v, "IsoObject") then
        local out = Snap.object(v)
        out.square = Snap.square(v:getSquare())
        return out
    end
    return nil
end

-- Whatever the action holds that the log can describe.
local function subjects(action)
    local out, n = {}, 0
    for name, value in pairs(action) do
        if type(name) == "string" and not SKIP[name] and n < 8 then
            local described = nil
            if type(value) == "userdata" then described = thing(value)
            elseif (type(value) == "string" or type(value) == "number") and (name == "recipe" or name == "type" or name == "amount") then described = value end
            if described then
                out[name] = described
                n = n + 1
            end
        end
    end
    return out
end

local function mine(action)
    return Log.enabled and Log.detailed and action and action.character and action.character.isLocalPlayer and action.character:isLocalPlayer()
end

local function note(action, what, full)
    if not mine(action) then return end
    if not action.atlasLog then
        full = true -- some actions are put in the queue without passing through it
        ActionLog.number = ActionLog.number + 1
        action.atlasLog = "a" .. tostring(ActionLog.number)
    end
    -- Queueing happens in bursts ("loot all"), where the player cannot have changed.
    Log.debug("action", { id = action.atlasLog, type = action.Type or "?", what = what, on = full and subjects(action) or nil, player = what ~= "queued" and Snap.player(action.character) or nil })
end

function ActionLog.install()
    if ActionLog.installed or not ISTimedActionQueue or not ISBaseTimedAction then return end
    ActionLog.installed = true
    local function before(class, method, what, full)
        local original = class[method]
        if type(original) ~= "function" then return end
        class[method] = function(self, ...)
            Log.guard("log:" .. what, note, self, what, full)
            return original(self, ...)
        end
    end
    local add = ISTimedActionQueue.addToQueue
    ISTimedActionQueue.addToQueue = function(self, action, ...)
        Log.guard("log:queued", note, action, "queued", true)
        return add(self, action, ...)
    end
    before(ISBaseTimedAction, "begin", "began", false)
    before(ISBaseTimedAction, "perform", "done", true)
    before(ISBaseTimedAction, "stop", "stopped", true)
    before(ISBaseTimedAction, "forceCancel", "cancelled", false)
    local reset = ISTimedActionQueue.resetQueue
    ISTimedActionQueue.resetQueue = function(self, ...)
        Log.guard("log:reset", function()
            if not mine(self.current) or self.current:isStarted() then return end
            note(self.current, "rejected", true)
        end)
        return reset(self, ...)
    end
end

return ActionLog
