-- The few timed actions Second Nature adds to the game's own, for the doors and cars a trip goes through.
--
-- Why they live under `shared`: in multiplayer the client sends an action to the server as its class name and the
-- arguments of its constructor, and the server builds it again from them (zombie.core.NetTimedAction.parse looks the class
-- up by name and calls its `new`), then runs `complete` there. The stock actions run whatever they are given, so a check
-- made on the client when the action was queued can be out of date when it completes: a door shut in between is opened
-- by the stock toggle, and a key that left the pack in between no longer stops the alarm. These subclasses look again at
-- the live state inside `complete`, on the server as on a single-player game, and do nothing when it changed.
--
-- Each `new` is written out with the same parameter names as the stock one and keeps the same fields, because the game
-- sends an action by reading the fields named like its constructor's parameters. Servers need the mod in their list for
-- the class to exist there; where it does not, the action is not built and nothing happens (the trip then ends as if
-- the door or the car had refused it).

-- Shut a door only while it is open: the stock action toggles, so a door that was shut meanwhile would be opened.
if ISOpenCloseDoor and ISOpenCloseDoor.derive then
    SNCloseDoor = ISOpenCloseDoor:derive("SNCloseDoor")

    function SNCloseDoor:new(character, item)
        return ISOpenCloseDoor.new(self, character, item)
    end

    function SNCloseDoor:complete()
        local door = self.item
        if not door or not door.IsOpen or door:IsOpen() ~= true then return true end
        return ISOpenCloseDoor.complete(self)
    end
end

local function keyed(character, vehicle)
    local inventory = character and character:getInventory()
    return inventory ~= nil and inventory:haveThisKeyId(vehicle:getKeyId()) ~= nil
end

-- Open a car's door only if it is not locked and, when the car is alarmed and was never entered, the key is in the pack
-- (or in the ignition): the stock action sounds the alarm in exactly that case, and also when the door is still locked.
if ISOpenVehicleDoor and ISOpenVehicleDoor.derive then
    SNOpenVehicleDoor = ISOpenVehicleDoor:derive("SNOpenVehicleDoor")

    function SNOpenVehicleDoor:new(character, vehicle, part)
        return ISOpenVehicleDoor.new(self, character, vehicle, part)
    end

    function SNOpenVehicleDoor:complete()
        local vehicle, part = self.vehicle, self.part
        if not vehicle or not part then return false end
        local door = part:getDoor()
        if not door then return false end
        if door:isOpen() then return true end
        if door:isLocked() then return false end
        if not vehicle:isPreviouslyEntered() and vehicle:isAlarmed()
                and not (keyed(self.character, vehicle) or vehicle:isKeysInIgnition()) then
            return false
        end
        return ISOpenVehicleDoor.complete(self)
    end
end

-- Unlock a car's door only while it is still locked and the key is still in the pack.
if ISUnlockVehicleDoor and ISUnlockVehicleDoor.derive then
    SNUnlockVehicleDoor = ISUnlockVehicleDoor:derive("SNUnlockVehicleDoor")

    function SNUnlockVehicleDoor:new(character, part)
        return ISUnlockVehicleDoor.new(self, character, part)
    end

    local function mayUnlock(self)
        local vehicle, part = self.vehicle, self.part
        local door = part and part:getDoor()
        return vehicle ~= nil and door ~= nil and door:isLocked() and keyed(self.character, vehicle)
    end

    -- A single-player game unlocks in `start`, without `complete`.
    function SNUnlockVehicleDoor:start()
        if not isClient() and not isServer() and not mayUnlock(self) then
            self:forceStop()
            return
        end
        ISUnlockVehicleDoor.start(self)
    end

    function SNUnlockVehicleDoor:complete()
        local vehicle, part = self.vehicle, self.part
        local door = part and part:getDoor()
        if not vehicle or not door then return false end
        if not door:isLocked() then return true end
        if not keyed(self.character, vehicle) then return false end
        return ISUnlockVehicleDoor.complete(self)
    end
end
