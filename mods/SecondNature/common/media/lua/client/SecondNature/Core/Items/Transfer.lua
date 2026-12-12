-- Transfer: the stock actions that move things, made the way the game wants them in single player and on a server. The game's
-- own world menu is the model (ISWorldObjectContextMenu.onGrabAllWItems and the loot window's transfers):
--   * an item in a container moves by ISInventoryTransferUtil.newInventoryTransferAction (the floor container of the loot window
--     is a container too);
--   * an item lying on the ground has no container in single player once it is dropped, so it is picked up by ISGrabItemAction on
--     its world object, taking the time the world menu says (grabItemTime). On a client the stock action merges the grabs it is
--     given and transacts only the first world object there, so a client picks an item up by the inventory transfer from the
--     item's floor container instead;
--   * an item is put on the ground by ISDropWorldItemAction, as a placement (isPlaceItem): subject to the rules of that world.
-- Making an action does not queue it: the caller owns the queue (Core/Body/Actions), and checks `ready` when it wants to know
-- before it queues that the game would accept it.
--
--   Transfer.move(character, item, source, destination, exact[, delivery])  -> the stock transfer action. `exact`: it never merges into a
--                                         neighbouring transfer (the stock head replaces its item with the merged one, which an
--                                         exact loan guard and an ownership receipt cannot allow). Delivery passes the job's
--                                         purpose to its protection policy, never permission to move an item.
--   Transfer.single(character, item, source, destination) -> ok, action: the transfer as a single-player game makes it (for its
--                                         time, when a server runs it on its own clock); the same as pcall gives
--   Transfer.grab(character, item, world[, time]) -> the action that picks up a dropped item (`world` is its world object), for
--                                         the time the world menu says unless the caller gives one
--   Transfer.place(character, item, square, x, y, z, rotation) -> the action that puts a carried item on the ground at that
--                                         offset (ISTransferAction.GetDropItemOffset gives the game's own spot); rotation is 0
--                                         unless given
--   Transfer.refused(action)              -> whether the game ignores the action (it would do nothing)
--   Transfer.ready(action)                -> whether the game would take it now: not ignored, valid, and not one that adds itself
--   Transfer.guard(action, accessible)    -> false when `accessible()` is false now; otherwise the action's isValid also asks it
--                                         each time, so a source that became unreachable (a car driven off, a body that rose)
--                                         stops the transfer
local Safe = require "SecondNature/Core/Lang/Safe"
local ContainerKey = require "SecondNature/Core/Items/ContainerKey"
local Watch = require "SecondNature/Core/Items/Watch"
local Hooks = require "SecondNature/Core/Runtime/Hooks"
local Actions = require "SecondNature/Core/Body/Actions"

local Transfer = {}

-- A feature can supply its per-survivor Keep rules. Without it we still honour the game's
-- own protections. A failed read must not give permission to put an item down.
local provider, owner
function Transfer.protector(module, fn) owner, provider = module, fn end

local function read(object, method, ...)
    if object and object[method] then return object[method](object, ...) end
end

local function protect(player, item, removingBag, action)
    if not item then return true, "Item missing" end
    if provider and not Hooks.isOff(owner) then return provider(player, item, removingBag, action) end
    if read(item, "isFavorite") then return true, "Favorite" end
    local main = read(item, "getContainer") == read(player, "getInventory")
    local reason = Watch.equipmentReason(player, item, true, main, read, removingBag)
    if reason then return true, reason end
    return Watch.bagProtection(item, read)
end

function Transfer.protected(player, item, removingBag, action)
    local blocked, why = Safe.try(protect, player, item, removingBag, action)
    if blocked == nil then return true, "Protection unavailable" end
    return blocked, why
end

-- A validator is installed on our action instance, not the game's manual controls. Never
-- skip the stock check or turn an ignored action back into one that can run.
local function validate(action, allowed, start)
    local function wrap(native)
        return function(self, ...)
            if not allowed(self) then return false end
            if native then return native(self, ...) end
            return true
        end
    end
    action.isValid = wrap(action.isValid)
    if start and action.isValidStart then action.isValidStart = wrap(action.isValidStart) end
end

local function setDown(action, player, item, previewRemoval)
    if not action then return nil end
    local native = action.isValid
    if Transfer.protected(player, item, previewRemoval, action) then action.ignoreAction = true end
    validate(action, function(self)
        return not self.ignoreAction and (not self.item or self.item == item) and not Transfer.protected(player, item, false, self)
    end, true)
    return native
end

-- The game's floor transfer can choose a neighbouring tile. Both the real job and
-- the passive observer freeze the same eligible squares before the inventory moves.
function Transfer.floorDestinations(player, action)
    local here, result = player:getCurrentSquare(), {}
    if not here then return result end
    if not action.canDropOnFloor then return {here} end
    local cell = getCell()
    for dy = -1, 1 do
        for dx = -1, 1 do
            local square = cell:getGridSquare(here:getX() + dx, here:getY() + dy, here:getZ())
            if square and action:canDropOnFloor(square) then result[#result + 1] = square end
        end
    end
    return result
end

local function refuseMerge() return false end
local function onExactComplete() end

function Transfer.move(character, item, source, destination, exact, delivery)
    local action = ISInventoryTransferUtil.newInventoryTransferAction(character, item, source, destination)
    -- Retrieving or repacking is not a set-down. Only an exit from this survivor's
    -- inventory needs a private check at each stock validation boundary.
    if ContainerKey.owns(character, source) and not ContainerKey.owns(character, destination) then
        if action and delivery then action._secondNatureDelivery = delivery end
        setDown(action, character, item)
        exact = true -- a merge would replace the item and lose the individual veto
    end
    if exact and action and action.canMergeAction then
        action.canMergeAction = refuseMerge
        -- Stock also rejects merging an incoming action with an onComplete: this protects ours if other work becomes the head.
        if action.setOnComplete and not action.onCompleteFunc then action:setOnComplete(onExactComplete) end
    end
    return action
end

-- The transfer as a single-player game makes it (pcall's results: true and the action, or false and why), whatever this game is: to
-- know how long it would take, when a server runs it on its own clock.
function Transfer.single(character, item, source, destination)
    return Actions.preview({ ISInventoryTransferAction, "new" }, { isClient = function() return false end },
        ISInventoryTransferAction, character, item, source, destination)
end

function Transfer.grab(character, item, world, time)
    local source = item:getContainer()
    if isClient() and source then
        return ISInventoryTransferUtil.newInventoryTransferAction(character, item, source, character:getInventory())
    end
    local menu = ISWorldObjectContextMenu
    time = time or menu and menu.grabItemTime and Safe.try(menu.grabItemTime, character, world) or 50
    return ISGrabItemAction:new(character, world, time)
end

-- Puts a carried item on the ground the way the game's "drop" does (not a placement: it asks nothing of where the character
-- stands and world cleanup may take it).
function Transfer.drop(character, item, square, x, y, z, rotation)
    if not ISDropWorldItemAction then require "TimedActions/ISDropWorldItemAction" end
    local action = ISDropWorldItemAction:new(character, item, square, x, y, z, rotation or 0, false)
    setDown(action, character, item)
    return action
end

function Transfer.place(character, item, square, x, y, z, rotation)
    local action = Transfer.drop(character, item, square, x, y, z, rotation)
    if action then action.isPlaceItem = true end
    return action
end

-- Only BagPark plans the removal of a specific worn bag, followed by placement and
-- restoration from its receipt. Preview the stock square check before taking it off.
-- The actual placement still refuses any item that is worn when the game validates it.
function Transfer.park(character, item, square, x, y, z)
    if not ISDropWorldItemAction then require "TimedActions/ISDropWorldItemAction" end
    local action = ISDropWorldItemAction:new(character, item, square, x, y, z, 0, false)
    if not action then return nil end
    action.isPlaceItem = true
    local valid = setDown(action, character, item, true)
    if not action.ignoreAction and valid and valid(action) then return action end
end

function Transfer.refused(action) return action == nil or action.ignoreAction == true end

function Transfer.ready(action)
    return not Transfer.refused(action) and action:isValid() and not action.dontAdd
end

function Transfer.guard(action, accessible, start)
    if not accessible() then return false end
    validate(action, function() return accessible() end, start)
    return true
end

return Transfer
