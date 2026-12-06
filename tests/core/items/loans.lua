-- Items/Loans: take something, use it, put it back. Expected values are the contract in the service's header, worked by hand:
-- an exact loan names the item and goes back as that item; a stock loan names a type and a count, starts owing none (the count
-- follows the transfers that finish), never sends the character's own and goes back in batches, the lent items first; a favourite
-- is never put back; a container that cannot be reached or has no room is said and nothing is queued; a saved loan names its shelf
-- by the container key and a carried bag by its item id.
local S = (loadTest and loadTest("core/support.lua")) or assert(loadfile("tests/core/support.lua"))()
local Loans = S.fresh "SecondNature/Core/Items/Loans"
local Key = require "SecondNature/Core/Items/ContainerKey"
local Log = require "SecondNature/Core/Runtime/Log"
Log.module("core"):setLevel("normal")

function isClient() return false end
function instanceof() return false end
local squares = {}
function getCell() return {getGridSquare = function(_, x, y, z) return squares[x .. ":" .. y .. ":" .. z] end} end
ISInventoryTransferUtil = {newInventoryTransferAction = function(_, item, source, destination)
    return {kind = "transfer", item = item, source = source, destination = destination, isValid = function() return true end}
end}
ISDropWorldItemAction = {new = function(_, _, item, square) return {kind = "drop", item = item, square = square, isValid = function() return true end} end}

local function list(values)
    return {size = function() return #values end, get = function(_, i) return values[i + 1] end}
end
local function container(name)
    local box = {name = name, items = {}, room = true}
    function box:getItems() return list(self.items) end
    function box:getItemById(id) for _, item in ipairs(self.items) do if item.id == id then return item end end end
    function box:hasRoomFor() return self.room end
    function box:getOutermostContainer() return self.outer or self end
    function box:add(item) item.holder = self; self.items[#self.items + 1] = item; return item end
    function box:remove(item) for i, x in ipairs(self.items) do if x == item then table.remove(self.items, i) end end end
    return box
end
local nextId = 100
local function item(kind, fields)
    nextId = nextId + 1
    local thing = {id = nextId, kind = kind, fields = fields or {}}
    function thing:getID() return self.id end
    function thing:getFullType() return self.kind end
    function thing:getContainer() return self.holder end
    function thing:isFavorite() return self.fields.favorite == true end
    function thing:getWorldItem() return self.fields.world end
    return thing
end
local inventory = container("inventory")
inventory.outer = inventory
local me = {}
function me:getInventory() return inventory end
function me:getPlayerNum() return 0 end

-- identity and matches.
local pan = item("Base.Pan")
local identity = Loans.identity(pan)
S.eq(identity.id, pan:getID(), "the id"); S.eq(identity.fullType, "Base.Pan", "and the full type")
S.check(Loans.matches(pan, identity), "the same item matches")
S.check(not Loans.matches(item("Base.Pan"), identity), "another of the same type does not")
S.check(not Loans.matches(nil, identity), "nothing does not")

-- exact: nil when it is carried already; else its origin, the ids already there and what use turns it into.
local shelf = container("shelf")
shelf.outer = shelf
local bottle = shelf:add(item("Base.Bottle"))
inventory:add(item("Base.Rag"))
local loan = Loans.exact(me, bottle, {["Base.BottleEmpty"] = true})
S.eq(loan.origin, shelf, "from the shelf"); S.eq(loan.original, bottle, "the item"); S.check(loan.defer, "its return waits for the use")
S.check(loan.expected["Base.BottleEmpty"], "what it may become")
S.check(loan.before[inventory.items[1]:getID()] and not loan.before[bottle:getID()], "what was carried before")
S.eq(Loans.exact(me, inventory.items[1]), nil, "an item already carried is no loan")
local spot = {getSquare = function() return "square" end, getOffX = function() return 0.25 end, getOffY = function() return 0.5 end, getOffZ = function() return 0 end}
local lying = item("Base.Jar", {world = spot})
local floorLoan = Loans.exact(me, shelf:add(lying))
S.eq(floorLoan.floor.square, "square", "an item lying on the floor returns to that square"); S.eq(floorLoan.floor.x, 0.25, "and spot")

-- watch and finish: used up and replaced under another id; found, or given up on after 3 s.
local used = inventory:add(item("Base.Bottle"))
Loans.watch(me, loan, used, {["Base.BottleEmpty"] = true})
S.eq(loan.usedItem, used, "the item in use"); S.eq(#loan.items, 2, "now among the loan's own")
S.eq(Loans.finish(me, loan, 1000), true, "while the item is still carried the use is not over, nothing is awaited")
Loans.watch(me, loan, used, {["Base.BottleEmpty"] = true})
inventory:remove(used)
S.eq(Loans.finish(me, loan, 1000), false, "the item is gone and the empty bottle has not come yet")
S.eq(loan.awaitResultUntil, 4000, "it is waited for 3 s")
S.eq(Loans.finish(me, loan, 3999), false, "still")
S.eq(Loans.finish(me, loan, 4000), true, "then it is given up on")
S.check(loan.notice:find("did not confirm"), "and said")
loan = Loans.exact(me, bottle, {["Base.BottleEmpty"] = true})
Loans.watch(me, loan, used, {["Base.BottleEmpty"] = true})
local empty = inventory:add(item("Base.BottleEmpty"))
S.eq(Loans.finish(me, loan, 1000), true, "one new empty bottle is found")
S.eq(loan.items[#loan.items], empty, "and added to the loan")

-- A stock loan: 2 of the character's own rounds in the main inventory, 3 on the shelf.
local ammoShelf = container("ammo shelf")
ammoShelf.outer = ammoShelf
local own = {inventory:add(item("Base.Bullets9mm")), inventory:add(item("Base.Bullets9mm"))}
local lent = {ammoShelf:add(item("Base.Bullets9mm")), ammoShelf:add(item("Base.Bullets9mm")), ammoShelf:add(item("Base.Bullets9mm"))}
local stock = Loans.stock(me, lent, ammoShelf, 0)
S.check(stock.fungible, "by type and count"); S.eq(stock.count, 0, "owing none until the transfers finish"); S.eq(stock.keep, 2, "the character's own two are never the loan's")
S.eq(#stock.ids, 3, "the three it asked for")
-- They arrive one by one.
for index = 1, 2 do ammoShelf:remove(lent[index]); inventory:add(lent[index]) end
S.check(Loans.poll(me, stock), "the count moved"); S.eq(stock.count, 2, "two have arrived")
ammoShelf:remove(lent[3]); inventory:add(lent[3])
S.check(Loans.poll(me, stock), "again"); S.eq(stock.count, 3, "all three")
S.check(not Loans.poll(me, stock), "and then it does not")
-- Giving back: three go, the lent ones first.
local policy = {floor = function() return true end, origin = function() return true end, guard = function() return true end,
    allowed = function() return true end}
local action, notice, finished, rest = Loans.give(me, stock, policy)
S.eq(action.kind, "transfer", "a transfer"); S.eq(action.destination, ammoShelf, "to the shelf")
S.eq(#rest, 2, "the other two follow"); S.eq(#stock.sent, 3, "three were sent")
local sentSet = {}
for _, id in ipairs(stock.sent) do sentSet[id] = true end
S.check(sentSet[lent[1]:getID()] and sentSet[lent[2]:getID()] and sentSet[lent[3]:getID()], "the lent items, not the character's own")
-- They have gone: the count follows.
for _, thing in ipairs(lent) do inventory:remove(thing); ammoShelf:add(thing) end
action, notice, finished = Loans.give(me, stock, policy)
S.eq(action, nil, "nothing more to send"); S.check(finished, "the loan is over"); S.eq(stock.count, 0, "owing none")
-- A shelf that cannot be reached, then one that is full: said, nothing queued, the count kept.
local more = ammoShelf:add(item("Base.Bullets9mm"))
local again = Loans.stock(me, {more}, ammoShelf, 0)
ammoShelf:remove(more); inventory:add(more)
Loans.poll(me, again)
S.eq(again.count, 1, "one has arrived")
local unreachable = {floor = policy.floor, guard = policy.guard, allowed = policy.allowed, origin = function() return false end}
action, notice = Loans.give(me, again, unreachable)
S.eq(action, nil, "nothing queued"); S.check(notice:find("no longer reachable"), "the shelf is out of reach")
ammoShelf.room = false
action, notice = Loans.give(me, again, policy)
S.check(notice:find("is full"), "or full")
ammoShelf.room = true

-- An exact return: to the origin, never a favourite, floor loans by placement.
local tool = shelf:add(item("Base.Hammer"))
local hammer = Loans.exact(me, tool)
shelf:remove(tool); inventory:add(tool)
action = Loans.give(me, hammer, policy)
S.eq(action.kind, "transfer", "back to the shelf"); S.eq(action.destination, shelf, "the shelf it came from")
tool.fields.favorite = true
action, notice = Loans.give(me, hammer, policy)
S.eq(action, nil, "a favourite is never put back"); S.check(notice:find("favorites"), "and the player is told")
tool.fields.favorite = false
local gone = Loans.give(me, hammer, {floor = policy.floor, origin = function() return false end, guard = policy.guard, allowed = policy.allowed})
S.eq(gone, nil, "an unreachable origin queues nothing")
local jar = inventory:add(item("Base.Jar"))
local onFloor = {origin = shelf, items = {jar}, original = jar, floor = {square = "square", x = 0.25, y = 0.5, z = 0}}
action = Loans.give(me, onFloor, policy)
S.eq(action.kind, "drop", "a loan from the floor goes back by placement"); S.check(action.isPlaceItem, "as a placement"); S.eq(action.square, "square", "on its square")

-- A loan whose origin is the floor container goes back whatever the floor "holds": the game asks no room of it.
local floorBox = container("floor"); function floorBox:getType() return "floor" end; floorBox.room = false
local cup = floorBox:add(item("Base.Cup")); local cupLoan = Loans.exact(me, cup)
floorBox:remove(cup); inventory:add(cup)
action, notice = Loans.give(me, cupLoan, policy)
S.eq(action and action.kind, "transfer", "back to a floor container with no room to ask: " .. tostring(notice))

-- Saved: a fixed shelf by its container key, a carried bag by its item id, the floor by its spot.
local sq = {x = 3, y = 4, z = 0}
function sq:getX() return self.x end
function sq:getY() return self.y end
function sq:getZ() return self.z end
squares["3:4:0"] = sq
local fixture = {kind = "IsoObject", sq = sq}
sq.objects = {fixture}
function sq:getObjects() return list(self.objects) end
function fixture:getSquare() return sq end
function fixture:getMasterObject() return self end
function fixture:getSpriteName() return "furniture_a" end
function fixture:getContainerCount() return 1 end
function fixture:getContainerByIndex() return fixture.box end
instanceof = function(object, kind) return object == fixture and kind == "IsoObject" end
local shelfBox = container("fixed shelf")
shelfBox.outer = shelfBox
function shelfBox:getParent() return fixture end
function shelfBox:getSourceGrid() return sq end
function shelfBox:getType() return "crate" end
fixture.box = shelfBox
local fixedLoan = {origin = shelfBox, items = {}, original = tool}
tool.fields = {}
local saved = Loans.origin(me, fixedLoan)
S.eq(saved.key, "world:3:4:0:#0:furniture_a:0:crate|||", "a fixed shelf is saved as its key (with its class, group and facing: none in this double)")
local record = Loans.record(me, {origin = shelfBox, original = tool, want = "gun"}, "reloading")
S.eq(record.origin.key, saved.key, "in the record"); S.eq(record.id, tool:getID(), "of the item"); S.eq(record.want, "gun", "and what it was for")
S.eq(Loans.resolve(me, saved), shelfBox, "and found again by it")
local live = Loans.live(me, record)
S.eq(live.origin, shelfBox, "a live loan from the record") ; S.check(live.plan, "of a plan")
local pack = {bag = nil}
local bagItem = {getID = function() return 777 end, getInventory = function() return pack.inner end}
pack.inner = container("pack"); pack.inner.outer = inventory
pack.inner.getContainingItem = function() return bagItem end
inventory.items[#inventory.items + 1] = bagItem
bagItem.getInventory = function() return pack.inner end
S.eq(Loans.origin(me, {origin = pack.inner}).bag, 777, "a carried bag is saved by its item id")
S.eq(Loans.origin(me, {floor = {square = sq, x = 0.25, y = 0.5, z = 0}}).floor.x, 3, "a floor spot by its square")
S.eq(Loans.origin(me, {origin = nil}), nil, "no origin, nothing to save")
-- Owed items in flight when a save was made are counted from where they actually are.
local flight = Loans.inflight(me, {sent = {stock.ids[1]}, sentGone = {}})
S.eq(flight.dir, "out", "going back"); S.eq(flight.ids[1], stock.ids[1], "which")
S.eq(Loans.inflight(me, {fetching = {123456}}).dir, "in", "coming")
S.pass("items/loans")
