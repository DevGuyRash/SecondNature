-- Items/Transfer: the stock actions that move things, as the game's own world menu makes them. Expected values are the rules
-- in the service's header: in single player a dropped item is picked up by ISGrabItemAction on its world object for the time the
-- world menu says; on a client the stock grab merges grabs and transacts only the first world object, so the pick-up is the
-- inventory transfer from the item's floor container; a placement is a drop action marked isPlaceItem.
local S = (loadTest and loadTest("core/support.lua")) or assert(loadfile("tests/core/support.lua"))()
local Transfer = S.fresh "SecondNature/Core/Items/Transfer"

local client = false
function isClient() return client end
ISInventoryTransferUtil = {newInventoryTransferAction = function(character, item, source, destination)
    local action = {kind = "transfer", character = character, item = item, source = source, destination = destination}
    function action:canMergeAction() return true end
    function action:setOnComplete(fn) self.onCompleteFunc = fn end
    function action:isValid() return self.valid ~= false end
    return action
end}
ISGrabItemAction = {new = function(_, character, world, time) return {kind = "grab", character = character, world = world, time = time} end}
ISDropWorldItemAction = {new = function(_, character, item, square, x, y, z, rotation, flag)
    return {kind = "drop", character = character, item = item, square = square, x = x, y = y, z = z, rotation = rotation, flag = flag,
        isValid = function() return true end}
end}
local me = {getInventory = function() return "main" end}
local thing = {getContainer = function() return "floor container" end}
local world = {}

-- grab: single player, with and without the world menu's own time.
local grab = Transfer.grab(me, thing, world)
S.eq(grab.kind, "grab", "single player picks up by the world object"); S.eq(grab.world, world, "the item's"); S.eq(grab.time, 50, "for 50 without the menu")
ISWorldObjectContextMenu = {grabItemTime = function(character, object) return character == me and object == world and 37 or nil end}
S.eq(Transfer.grab(me, thing, world).time, 37, "for the time the world menu says")
-- A caller that always took 50 (the hauling of logs, the animals' goods, a gun put back) says so and gets 50, whatever the menu says.
S.eq(Transfer.grab(me, thing, world, 50).time, 50, "the time a caller gives is the time it gets")
-- on a client: the transfer from the floor container into the inventory.
client = true
local viaTransfer = Transfer.grab(me, thing, world)
S.eq(viaTransfer.kind, "transfer", "a client transfers instead"); S.eq(viaTransfer.source, "floor container", "from the item's floor container")
S.eq(viaTransfer.destination, "main", "into the main inventory")
local loose = {getContainer = function() return nil end}
S.eq(Transfer.grab(me, loose, world).kind, "grab", "a client with no floor container for the item grabs the stock way")
client = false

-- move: plain, or exact (no merging into a neighbour, and an onComplete so no one merges it away).
local plain = Transfer.move(me, thing, "a", "b")
S.check(plain.canMergeAction(), "a plain transfer merges as the game does")
S.eq(plain.onCompleteFunc, nil, "and has no onComplete")
local exact = Transfer.move(me, thing, "a", "b", true)
S.eq(exact.canMergeAction(), false, "an exact transfer never merges")
S.check(exact.onCompleteFunc ~= nil, "and has an onComplete that says so to the stock head")
S.eq(exact.source, "a", "from its source"); S.eq(exact.destination, "b", "to its destination")
ISInventoryTransferUtil.newInventoryTransferAction = function() return {} end
S.eq(Transfer.move(me, thing, "a", "b", true).canMergeAction, nil, "an action with nothing to merge is left as it is")

-- place: a placement, not a drop; rotation 0 unless given.
local placed = Transfer.place(me, thing, "square", 0.25, 0.75, 0)
S.check(placed.isPlaceItem, "marked a placement")
S.eq(placed.rotation, 0, "no rotation"); S.eq(placed.flag, false, "and not the 'drop all' flag"); S.eq(placed.x, 0.25, "where it was asked to go")
S.eq(Transfer.place(me, thing, "square", 0, 0, 0, 90).rotation, 90, "the rotation given")

-- refused and ready.
S.check(Transfer.refused(nil), "no action is refused")
S.check(Transfer.refused({ignoreAction = true}), "the game ignores it")
S.check(not Transfer.refused({}), "an action the game does not ignore")
S.check(Transfer.ready({isValid = function() return true end}), "a valid action is ready")
S.check(not Transfer.ready({isValid = function() return false end}), "an invalid one is not")
S.check(not Transfer.ready({isValid = function() return true end, dontAdd = true}), "one that adds itself is not")
S.check(not Transfer.ready({ignoreAction = true, isValid = function() return true end}), "nor one the game ignores")

-- guard: refused at once when the source is unreachable; else every isValid asks again.
local reachable = true
local guarded = {isValid = function() return true end}
S.check(Transfer.guard(guarded, function() return reachable end), "a reachable source is guarded")
S.check(guarded:isValid(), "valid while it stays reachable")
reachable = false
S.check(not guarded:isValid(), "invalid once it is not")
S.check(not Transfer.guard({isValid = function() return true end}, function() return false end), "an unreachable source is refused at once")
local bare = {}
reachable = true
S.check(Transfer.guard(bare, function() return reachable end) and bare:isValid(), "an action with no check of its own is guarded too")
-- drop: the game's drop, not a placement (a placement asks for the square beside the character's).
local dropped = Transfer.drop(me, thing, "square", 0.5, 0.5, 0)
S.check(not dropped.isPlaceItem, "a drop is not a placement"); S.eq(dropped.flag, false, "and not the 'drop all' flag")
S.pass("items/transfer")

-- The mod must not park personally equipped or protected gear for convenience. The stock action stays
-- usable, and taking an item in hand after planning but before the game's validity check is caught.
do
    local native = ISDropWorldItemAction.new
    local gear = {getContainer = function() return me:getInventory() end}
    local function prepare() return Transfer.place(me, gear, "square", 0, 0, 0) end
    function gear:isFakeEquipped(owner) return owner == me and self.ring == true end
    function gear:isFavorite() return self.favorite == true end
    function gear:getAttachedSlot() return self.slot or -1 end
    function gear:isWorn() return self.worn == true end
    function me:getPrimaryHandItem() return self.primary end
    local action = prepare()
    S.check(action:isValid())
    me.primary = gear
    S.check(not action:isValid(), "do not set down newly held gear")
    me.primary = nil
    gear.ring = true
    S.check(not prepare():isValid(), "leave fake-equipped personal gear alone")
    gear.ring, gear.worn = false, true
    S.check(not prepare():isValid(), "worn")
    gear.worn, gear.slot = false, 0
    S.check(not prepare():isValid(), "attached")
    gear.slot, gear.favorite = -1, true
    S.check(not Transfer.drop(me, gear, "square", 0, 0, 0):isValid(), "a favorite is not dropped either")
    S.check(ISDropWorldItemAction:new(me, gear, "square"):isValid(), "manual action is unmodified")
    function gear:isFavorite() error("not readable") end
    S.check(not prepare():isValid(), "a failed protection read is not permission")
    S.eq(ISDropWorldItemAction.new, native)
    S.pass("items/transfer protections")
end
