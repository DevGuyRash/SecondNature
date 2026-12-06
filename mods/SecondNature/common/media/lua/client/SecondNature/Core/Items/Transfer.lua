-- Transfer: the stock actions that move things, made the way the game wants them in single player and on a server. The game's
-- own world menu is the model (ISWorldObjectContextMenu.onGrabAllWItems and the loot window's transfers):
--   * an item in a container moves by ISInventoryTransferUtil.newInventoryTransferAction (the floor container of the loot window
--     is a container too);
--   * an item lying on the ground has no container in single player once it is dropped, so it is picked up by ISGrabItemAction on
--     its world object, taking the time the world menu says (grabItemTime). On a client the stock action merges the grabs it is
--     given and transacts only the first world object there, so a client picks an item up by the inventory transfer from the
--     item's floor container instead;
--   * an item is put on the ground by ISDropWorldItemAction, as a placement (isPlaceItem): not dropped, which world cleanup
--     would take.
-- Making an action does not queue it: the caller owns the queue (Core/Body/Actions), and checks `ready` when it wants to know
-- before it queues that the game would accept it.
--
--   Transfer.move(character, item, source, destination, exact)  -> the stock transfer action. `exact`: it never merges into a
--                                         neighbouring transfer (the stock head replaces its item with the merged one, which an
--                                         exact loan guard and an ownership receipt cannot allow)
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
local Actions = require "SecondNature/Core/Body/Actions"

local Transfer = {}

local function refuseMerge() return false end
local function onExactComplete() end

function Transfer.move(character, item, source, destination, exact)
    local action = ISInventoryTransferUtil.newInventoryTransferAction(character, item, source, destination)
    if exact and action.canMergeAction then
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
    return ISDropWorldItemAction:new(character, item, square, x, y, z, rotation or 0, false)
end

function Transfer.place(character, item, square, x, y, z, rotation)
    if not ISDropWorldItemAction then require "TimedActions/ISDropWorldItemAction" end
    local action = ISDropWorldItemAction:new(character, item, square, x, y, z, rotation or 0, false)
    action.isPlaceItem = true
    return action
end

function Transfer.refused(action) return action == nil or action.ignoreAction == true end

function Transfer.ready(action)
    return not Transfer.refused(action) and action:isValid() and not action.dontAdd
end

function Transfer.guard(action, accessible)
    if not accessible() then return false end
    local native = action.isValid
    action.isValid = function(self, ...)
        return accessible() and (not native or native(self, ...))
    end
    return true
end

return Transfer
