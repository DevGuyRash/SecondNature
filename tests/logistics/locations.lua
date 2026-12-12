-- A real local inventory exit is the evidence, not start, success, or any submission. The model here
-- uses the shared stock-shaped game double, including the new item object a server sends under the same ID.
local S = loadTest and loadTest("core/support.lua") or dofile("tests/core/support.lua")
local eq, check = S.eq, S.check
local disk = S.game()
local Game = S.load("logistics/support/game.lua")
package.loaded["SecondNature/Logistics/Jobs"] = {}
package.loaded["SecondNature/Logistics/AutoNeeds"] = {onPlayerUpdate = function() end, forget = function() end}
local App = require "SecondNature/Logistics/App"
local World = require "SecondNature/Logistics/World"
local Transfer = require "SecondNature/Core/Items/Transfer"
local Body = require "SecondNature/Core/Body/Body"
local Hooks = require "SecondNature/Core/Runtime/Hooks"
local Log = require "SecondNature/Core/Runtime/Log"
local Json = require "SecondNature/Core/Lang/Json"
local Toast = require "SecondNature/Core/UI/Toast"

S.events({"OnPostUIDraw", "OnGameStart", "OnDisconnect", "OnMainMenuEnter", "OnPlayerUpdate", "OnTick", "OnKeyStartPressed", "OnSave"})
local sessions = {}
local function survivor(mp)
    local p = Game.reset(mp)
    local w = World.new(p, {})
    sessions[p] = {world = w, state = w.state}
    return p, w.state
end
function App.of(p) return sessions[p] end
local function log()
    check(Log.flush(), "write failed")
    local out = {}
    for _, line in ipairs(disk.lines("SecondNature/log/logistics/jsonl/log-1.txt")) do
        local row = Json.decode(line)
        check(row and row.event == "item.location", "one machine-readable record per line")
        out[#out + 1] = row
    end
    return out
end
local function run(p, action)
    ISTimedActionQueue.add(action)
    for _ = 1, 14 do Game.tick(100); App.onPlayerUpdate(p) end
end
local function drop(p, item, square)
    return ISDropWorldItemAction:new(p, item, square or p:getCurrentSquare(), 0.5, 0.5, 0, 0, false)
end
local function fixture(square)
    local obj = {}
    local crate = Game.container("crate", {parent = obj})
    function obj:getSquare() return square end
    function obj:getSpriteName() return "fixtures_01" end
    function obj:getContainerIndex(c) return c == crate and 0 or -1 end
    function obj:getContainerByIndex(i) if i == 0 then return crate end end
    function obj:getObjectIndex() return 0 end
    square.objects:add(obj)
    return crate
end
-- Install through the feature's ordinary entry point, twice, as after a reload.
function ISInventoryTransferAction:checkQueueList()
    self.queueList = {self.item, {items = self.merged or {}}}
    return true, nil, "stock"
end
-- Build 42 detaches before creating the floor transfer, which may start immediately.
function ISInventoryPaneContextMenu.dropItem(item, slot)
    local player = getSpecificPlayer(slot)
    item.slot = -1
    ISTimedActionQueue.add(ISInventoryTransferAction:new(player, item, player.main, Game.container("floor")))
end
ISDropVehicleItemAction = {Type = "ISDropVehicleItemAction", start = function() end, perform = function() end}
App.install()
App.install()
if App.gameStart then App.gameStart() end
local p, state = survivor(false)
p.index = 1
local ring = p.main:put(Game.item("Base.KeyRing"))
function ring:isFakeEquipped(owner) return owner == p and self:getContainer() == owner.main end
local spot = Game.square(11, 10, 0)
local action = drop(p, ring, spot)
eq(#log(), 0, "construction is not evidence")
ISTimedActionQueue.add(action)
eq(#log(), 0, "adding and starting are not evidence")
for _ = 1, 7 do Game.tick(100); App.onPlayerUpdate(p) end
check(ring.world, "manual drop must still work for protected gear")
local rows = log()
eq(#rows, 1, "observed local ring drop recorded exactly once")
local first = rows[1]
eq(first.item, "Base.KeyRing"); eq(first.id, ring.id); eq(first.p, 1)
eq(first.x, 11); eq(first.y, 10); eq(first.z, 0)
eq(first.location, "floor"); eq(first.protection, "Equipped")
eq(first.cleanup, "possible", "a floor item is not assumed permanent")
eq(#Toast.queue(1), 1, "one warning for the correct local seat")
check(not Toast.queue(0) or #Toast.queue(0) == 0)
local Locations = require "SecondNature/Core/World/Memory/Locations"
local history = Locations.recent(p, ring.id)
eq(#history, 1); eq(history[1].x, 11)
history[1].x = 500
eq(Locations.recent(p, "Base.KeyRing")[1].x, 11, "history is a copy")
check(not require("SecondNature/Core/World/Memory").byItem["Base.KeyRing"], "not a permanent supply")
-- Same ID, different server object and a stop-after-commit: the world is what counts.
p, state = survivor(true)
local cup = p.main:put(Game.item("Base.Cup"))
local placed = Transfer.place(p, cup, p:getCurrentSquare(), 0.5, 0.5, 0)
run(p, placed)
rows = log()
eq(#rows, 2); eq(rows[2].id, cup.id); eq(rows[2].cleanup, "placement_requested")
check(not cup.world and p:getCurrentSquare().ground:get(0):getItem() ~= cup, "server replaced the object")
local band = p.main:put(Game.item("Base.Watch", {favorite = true}))
local stopped = drop(p, band)
stopped:start()
p.main:take(band)
Game.lay(Game.replica(band), p:getCurrentSquare())
stopped:stop()
eq(#log(), 3, "server had already delivered the item before stop")
eq(log()[3].protection, "Favorite")
-- No inventory change, no record, including when the server rejected the action.
Game.reject = function() return true end
local retained = p.main:put(Game.item("Base.Mug"))
run(p, drop(p, retained))
check(p.main:contains(retained)); eq(#log(), 3, "server refusal")
Game.reject = nil
local untouched = drop(p, retained)
untouched:start(); untouched:perform()
App.onPlayerUpdate(p)
eq(#log(), 3, "a nominal completion with the original still carried is not proof")
local clash = Game.replica(retained)
Game.lay(clash, p:getCurrentSquare())
Game.now = Game.now + 150
App.onPlayerUpdate(p)
eq(#log(), 3, "inventory and floor both claim the same ID")
Game.lift(clash)
local wrong = drop(p, retained)
wrong:start(); p.main:take(retained)
Game.lay(Game.item("Base.Other", {id = retained.id}), p:getCurrentSquare())
wrong:perform()
Game.now = Game.now + 5100
Game.lay(retained, p:getCurrentSquare())
App.onPlayerUpdate(p)
eq(#log(), 3, "wrong type; an appearance outside the settle window is not attributed")
-- Explicit shelf, nested carried source, same-type local items, and a late arrival.
p, state = survivor(true)
local bag = p.main:put(Game.item("Base.Bag"))
bag.inside = Game.container("bag", {bag = bag})
local book = bag.inside:put(Game.item("Base.Book"))
local crate = fixture(Game.square(11, 10))
local other = crate:put(Game.item("Base.Book"))
local shelf = Transfer.move(p, book, bag.inside, crate)
shelf:start(); shelf:perform()
bag.inside:take(book)
eq(#log(), 3)
crate:put(Game.replica(book))
Game.now = Game.now + 300; App.onPlayerUpdate(p)
local fourth = log()[4]
eq(fourth.location, "container"); eq(fourth.id, book.id); eq(fourth.x, 11)
check(fourth.container:find("crate", 1, true)); check(not fourth.cleanup)
local toBag = p.main:put(Game.item("Base.Food"))
run(p, Transfer.move(p, toBag, p.main, bag.inside))
run(p, Transfer.move(p, other, crate, p.main))
eq(#log(), 4, "repacking and taking from the world are not set-downs")
-- No proof from a stale endpoint or from another player's action; never inspect their inventory.
local old = p.main:put(Game.item("Base.Jar"))
local orphan = Transfer.move(p, old, p.main, crate)
orphan:start(); crate:put(old); crate.parent:getSquare().objects.values = {}; orphan:perform()
eq(#log(), 4, "the crate is no longer there")
local foreign = {isLocalPlayer = function() return false end, getPlayerNum = function() return 0 end}
local reads = 0
function foreign:getInventory() reads = reads + 1; error("foreign inventory") end
local outsiders = drop(foreign, old, p:getCurrentSquare())
outsiders:start(); App.onPlayerUpdate(foreign)
eq(reads, 0, "no inventory reads from remote characters")
local late = p.main:put(Game.item("Base.Spoon"))
local delayed = drop(p, late)
delayed:start(); delayed:perform(); p.main:take(late)
Body.forget(p)
Game.lay(late, p:getCurrentSquare())
App.onPlayerUpdate(p)
eq(#Locations.recent(p), 0, "a replacement has no history")
eq(#log(), 4, "a forgotten character cannot report a late arrival")
-- Ordinary mod placements also respect the player's explicit protection set in Logistics.
p, state = survivor(false)
local bag2 = p.main:put(Game.item("Base.Bag"))
bag2.inside = Game.container("bag", {bag = bag2})
local keys = bag2.inside:put(Game.item("Base.KeyRing"))
local function guard(item) return Transfer.place(p, item, p:getCurrentSquare(), 0.5, 0.5, 0) end
local stale = guard(bag2)
check(stale:isValid())
state.keep[tostring(keys.id)] = true
check(not stale:isValid(), "new Keep inside a bag")
state.keep[tostring(keys.id)] = nil
state.keepTypes[bag2.fullType] = true
check(not guard(bag2):isValid(), "keep all of this type")
run(p, drop(p, bag2))
eq(#log(), 5); eq(log()[5].protection, "Keep", "manual override warned, not prevented")
-- A merged transfer does not need three starts. Each item still needs its own evidence.
local bin = fixture(Game.square(11, 10))
local a, b, c = p.main:put(Game.item("Base.Oat")), p.main:put(Game.item("Base.Oat")), p.main:put(Game.item("Base.Oat"))
local shelving = Transfer.move(p, b, p.main, bin)
p.secondary = b
check(not shelving:isValidStart() and not shelving:isValid(), "do not put away a newly held item")
p.secondary = nil
local keptOnShelf = Transfer.move(p, a, p.main, bin)
state.keep[tostring(a.id)] = true
check(not keptOnShelf:isValid(), "do not put away an item the user has since marked Keep")
state.keep[tostring(a.id)] = nil
local batch = ISInventoryTransferAction:new(p, a, p.main, bin)
batch.merged = {b, c}
batch:start()
local firstResult, middle, last = batch:checkQueueList()
check(firstResult and middle == nil and last == "stock", "preserve all game results")
bin:put(a); bin:put(c)
batch:perform()
eq(#log(), 7, "no record for the missing middle item")
eq(#Locations.recent(p, b.id), 0)
eq(#Locations.recent(p, c.id), 1)
eq(#Locations.recent(p, a.id), 1)

-- The stock transfer may pick an adjacent eligible tile rather than the one underfoot.
local floor = Game.container("floor")
local floorItem = p.main:put(Game.item("Base.Bottle"))
local viaFloor = Transfer.move(p, floorItem, p.main, floor)
state.keep[tostring(floorItem.id)] = true
check(not viaFloor:isValidStart() and not viaFloor:isValid(), "a stale queued floor transfer is vetoed at both stock boundaries")
state.keep[tostring(floorItem.id)] = nil
local manual = ISInventoryTransferAction:new(p, floorItem, p.main, floor)
local adjacent = Game.square(9, 10)
function manual:canDropOnFloor(sq) return sq == adjacent or sq == p:getCurrentSquare() end
manual:start()
Game.lay(floorItem, adjacent)
manual:perform()
eq(#log(), 8)
eq(log()[8].x, 9, "actual landing tile, not the starting tile")
local stray = p.main:put(Game.item("Base.Can"))
local elsewhere = ISInventoryTransferAction:new(p, stray, p.main, floor)
function elsewhere:canDropOnFloor(sq) return sq == p:getCurrentSquare() end
elsewhere:start(); Game.lay(stray, adjacent); elsewhere:perform()
eq(#log(), 8, "a coincidence on another square is not the action's result")

-- A dropped bag can be a side effect of taking it off, with no drop action.
local worn = p.main:put(Game.item("Base.Satchel"))
function worn:isWorn() return self:getContainer() == p.main end
local removal = ISUnequipAction:new(p, worn)
removal:start(); Game.lay(worn, p:getCurrentSquare()); removal:perform()
eq(#log(), 9)
eq(log()[9].action, "unequip"); eq(log()[9].protection, "Equipped")
eq(#Toast.queue(0), 2, "the explicit Keep and the worn bag both warranted an alert")

-- A later appearance elsewhere must not revive a cancelled action or a pre-existing duplicate.
local cancelled = p.main:put(Game.item("Base.Fork"))
local aborted = drop(p, cancelled)
aborted:start(); aborted:stop()
Game.lay(cancelled, p:getCurrentSquare())
App.onPlayerUpdate(p)
eq(#log(), 9)
local prior = p.main:put(Game.item("Base.Pen"))
Game.lay(Game.replica(prior), p:getCurrentSquare())
local preexisting = drop(p, prior)
preexisting:start(); p.main:take(prior); preexisting:perform()
eq(#log(), 9)
local staleSeat = p.main:put(Game.item("Base.Book"))
local staleDrop = drop(p, staleSeat)
staleDrop:start(); staleDrop:perform(); Game.lay(staleSeat, p:getCurrentSquare())
local savedPlayer = Game.player
Game.player = {}
App.onPlayerUpdate(p)
Game.player = savedPlayer
App.onPlayerUpdate(p)
eq(#log(), 9, "an obsolete seat cannot report a delayed result")
-- A clipped inventory scan is not proof of absence. No per-frame inventory
-- survey runs while idle, and the history itself is capped, newest first.
p, state = survivor(false)
local hidden = p.main:put(Game.item("Base.Anchor"))
local missing = drop(p, hidden)
missing:start()
Game.lay(hidden, p:getCurrentSquare())
local many = {}
for i = 1, 128 do
    local pack = p.main:put(Game.item("Base.Bag"))
    pack.inside = Game.container("bag", {bag = pack})
    many[i] = pack
end
missing:perform()
eq(#log(), 9, "the carry traversal exhausted its container budget")
Game.now = Game.now + 5010
App.onPlayerUpdate(p)
for _, pack in ipairs(many) do p.main:take(pack) end
local spare = p.main:put(Game.item("Base.Apron"))
local count, items = 0, p.main.getItems
function p.main:getItems() count = count + 1; return items(self) end
for _ = 1, 100 do App.onPlayerUpdate(p) end
eq(count, 0, "no inventory reads without pending arrivals")
for i = 1, 129 do
    local receipt = drop(p, spare)
    receipt:start(); Game.lay(spare, p:getCurrentSquare()); receipt:perform()
    Game.lift(spare); p.main:put(spare)
end
eq(#Locations.recent(p), 128, "bounded history")
eq(#log(), 138, "distinct drops of the same ID are not rate-limited")
-- A reserved item cannot be set down by unrelated work. The matching recorded
-- operation still has to pass the recovery policy on each stock check.
p, state = survivor(false)
local store = fixture(Game.square(11, 10))
local gear = p.main:put(Game.item("Base.PersonalBag"))
local world = sessions[p].world
world.recovery = {
    isProtected = function(_, it) return it == gear end,
    allows = function(_, op)
        if op.kind ~= "transfer" or not op.personalRecovery or op.source ~= p.main or op.destination ~= store
                or op.item ~= gear then return nil, "No matching receipt" end
        local blocked, reason = world:stagingProtection(gear)
        return not blocked, reason
    end,
}
check(not Transfer.move(p, gear, p.main, store):isValid(), "other jobs cannot take reserved items")
local stage = Transfer.move(p, gear, p.main, store, false, "staging")
check(stage:isValidStart() and stage:isValid(), "a matching recovery receipt must not veto itself")
state.keep[tostring(gear.id)] = true
check(not stage:isValid(), "even a matching staging receipt respects a new Keep")
state.keep[tostring(gear.id)] = nil
stage.destContainer = bin
check(not stage:isValid(), "a changed destination cannot reuse the receipt")
local passing = p.main:put(Game.item("Base.Sorted"))
state.keepTypes[passing.fullType] = true
check(not Transfer.move(p, passing, p.main, store):isValid(), "keep the survivor's own kind")
local delivery = Transfer.move(p, passing, p.main, store, false, "transit")
check(delivery:isValid(), "the same kind originally taken from the world can finish delivery")
passing.favorite = true
check(not delivery:isValid(), "a newly favorited delivery stays with the survivor")
p, state = survivor(false)
local attached = p.main:put(Game.item("Base.Flashlight"))
attached.slot = 2
function attached:getAttachedSlot() return self.slot end
ISInventoryPaneContextMenu.dropItem(attached, p:getPlayerNum())
for _ = 1, 10 do Game.tick(100); App.onPlayerUpdate(p) end
eq(Locations.recent(p, attached.id)[1].protection, "Attached", "the stock drop detached it before starting")
local outside = p.main:put(Game.item("Base.Pencil"))
state.keep[tostring(outside.id)] = true
local vehicle = setmetatable({item = outside, character = p, dropSquare = p:getCurrentSquare()}, {__index = ISDropVehicleItemAction})
vehicle:start()
vehicle.dropSquare = Game.square(12, 10)
Game.lay(outside, vehicle.dropSquare)
vehicle:perform()
eq(Locations.recent(p, outside.id)[1].x, 12, "vehicle moved during the drop")
eq(Locations.recent(p, outside.id)[1].protection, "Keep")
local lit = p.main:put(Game.item("Base.CandleLit", {favorite = true}))
local changed = drop(p, lit)
changed:start()
p.main:take(lit)
changed.item = Game.lay(Game.item("Base.Candle"), p:getCurrentSquare())
changed:perform()
eq(Locations.recent(p, changed.item.id)[1].originalId, lit.id, "stock action supplied a new identity")
local hours, inverse = 24, false
function getSandboxOptions()
    return {getOptionByName = function(_, name)
        return {getValue = function()
            if name == "HoursForWorldItemRemoval" then return hours end
            if name == "ItemRemovalListBlacklistToggle" then return inverse end
        end}
    end, worldItemRemovalListContains = function(_, kind) return kind == "Base.Note" end}
end
local function cleanup(kind, exempt)
    local item = p.main:put(Game.item(kind))
    local action = drop(p, item)
    action:start()
    Game.lay(item, p:getCurrentSquare())
    function item.world:isIgnoreRemoveSandbox() return exempt end
    action:perform()
    return Locations.recent(p, item.id)[1]
end
local alerts = #Toast.queue(0)
local eligible = cleanup("Base.Note_Blue", false)
eq(eligible.cleanup, "eligible")
eq(eligible.removalHours, 24)
eq(#Toast.queue(0), alerts + 1)
eq(cleanup("Base.Note", true).cleanup, "exempt")
eq(cleanup("Base.Folder", false).cleanup, "outside_policy")
inverse = true
eq(cleanup("Base.Folder", false).cleanup, "eligible")
hours = 0
eq(cleanup("Base.Note", false).cleanup, "disabled")
local beforeOff = #log()
Hooks.off("logistics")
local pack = p.main:put(Game.item("Base.Pack"))
pack.inside = Game.container("bag", {bag = pack})
pack.inside:put(Game.item("Base.Socks", {favorite = true}))
local protected, why = Transfer.protected(p, pack, true)
check(protected and why == "Bag holds a Favorite item", "core guard still protects nested Favorites with Logistics off")
local off = p.main:put(Game.item("Base.Off"))
run(p, drop(p, off))
eq(#log(), beforeOff, "no tracking when Logistics is disabled")
eq(#Locations.recent(p), 0, "an inactive module releases its session records")
S.pass("item locations through local stock-shaped actions, memory, warnings and protected automation")
