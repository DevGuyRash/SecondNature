-- Attach only to the stock action Second Nature just constructed. Manual actions
-- (even for the same item and player) keep their stock behavior.
local Actions = require "SecondNature/Core/Body/Actions"
local Body = require "SecondNature/Core/Body/Body"
local Guard = {}

function Guard.bind(action, check, ...)
    local function safe(self)
        if self.secondNatureIntakeBlocked then return false end
        local ok, allowed = pcall(check, self)
        if ok and allowed then return true end
        self.secondNatureIntakeBlocked, self.secondNatureStopped = true, true
        return false
    end
    local begin, validStart = action.begin, action.isValidStart
    if begin then
        -- Stock clears the whole queue when a waiting head fails isValidStart.
        -- Run both admission checks in begin instead, before native dispatch.
        action.isValidStart = function() return true end
        action.begin = function(self, ...)
            if safe(self) and (not validStart or validStart(self)) then return begin(self, ...) end
            self.secondNatureStopped = true
            local timed = ISTimedActionQueue.getTimedActionQueue(self.character)
            if timed.current == self and timed.queue[1] == self then timed:onCompleted(self) end
        end
    end
    local valid, stop = action.isValid, action.stop
    action.isValid = function(self, ...) return safe(self) and valid(self, ...) end
    if stop then
        action.stop = function(self, ...)
            if not safe(self) then
                local timed = ISTimedActionQueue.getTimedActionQueue(self.character)
                if not (timed.secondNatureHandoff and timed.secondNatureHandoff.inStop) then
                    -- The waiters dropped with it are its own module's (none when it is nobody's).
                    local owner = self.secondNatureOwner
                    return Actions.nativeStop(Body.of(self.character), owner and owner.module or false, self, stop, ...)
                end
            end
            return stop(self, ...)
        end
    end
    -- A stock SP cancellation can eat a fraction; drinks are consumed during
    -- updates as well as at completion. A validity poll is not an intake fence.
    for _, method in ipairs({...}) do
        local native = action[method]
        if native then action[method] = function(self, ...)
            if safe(self) then return native(self, ...) end
            return false
        end end
    end
    return action
end

return Guard
