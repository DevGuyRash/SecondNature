-- A receipt that covers an action is on the disk before the action is queued (the former Saved.set wrote as it was called):
-- when the write fails nothing is queued, and the next try writes it again. Over the real Receipt, State, Store and Owner and the
-- Controller's own batch gate; the file API is the game's as the suites' double has it, refusing writes on request.
package.path = "mods/SecondNature/common/media/lua/client/?.lua;" .. package.path
SecondNatureContractHarnessOnly = true
if loadTest then loadTest("autopilot/contracts.lua") else assert(loadfile("tests/autopilot/contracts.lua"))() end
SecondNatureContractHarnessOnly = nil
local T = SecondNatureTest

local S = (loadTest and loadTest("core/support.lua")) or assert(loadfile("tests/core/support.lua"))()
local eq, check = S.eq, S.check
local clock = getTimestampMs
local game = S.game()
getTimestampMs = clock
local files = game.files
local modData = { SecondNature = { world = "9" } }
ModData = { getOrCreate = function(name) modData[name] = modData[name] or {} return modData[name] end }
local meta = getWorld and getWorld()
function getWorld() return { getWorld = function() return "Save" end, getMetaGrid = function() return meta and meta:getMetaGrid() end } end
function getServerOptions() return { getOptionByName = function() return nil end } end
function getGameTime() return { getWorldAgeHours = function() return 1 end } end
isClient = function() return false end

local Receipt = require "SecondNature/Autopilot/Receipt"
local State = require "SecondNature/Core/Data/State"
local Store = require "SecondNature/Core/Data/Store"

local p = T.playerNew()
function p:getUsername() return "" end
function p:getDescriptor() return { getForename = function() return "Ann" end, getSurname = function() return "Doe" end } end
check(State.restore(p), "the survivor's file is read")
-- Keys worked from the spec: world sp-Save-9, character -Ann-Doe-0.
local STATE = "SecondNature/sp-Save-9/state"
local record = { stage = "work", containers = {} }

check(Receipt.save(p, "mining", record), "a receipt is written")
local rows = Store.load("sp-Save-9/state")
eq(rows["-Ann-Doe-0"].Receipt.receipts.mining.stage, "work", "on the disk at once, under the literal owner key")
check(Receipt.durable(p), "and nothing is waiting")

local queued = 0
local function batch() return T.controller.ownBatch(p, T.controller.stateFor(p), "mining", "Mining.", function() queued = queued + 1 end) end

game.broken = STATE
eq(Receipt.save(p, "carving", { stage = "work" }), false, "a receipt the disk refuses says so")
check(not Receipt.durable(p), "and is not durable")
eq(batch(), false, "so the action it covers is not queued")
eq(queued, 0, "nothing was added to the queue")
game.broken = nil
check(Receipt.durable(p), "the next try writes it")
eq(Store.load("sp-Save-9/state")["-Ann-Doe-0"].Receipt.receipts.carving.stage, "work", "(a fresh read of the file has both)")
batch()
eq(queued, 1, "and the action is queued")
S.pass("a receipt is on the disk before the action it covers is queued")

-- Boredom care borrows an ordinary book. Quit between its transfer and the next
-- controller update, then load the same survivor with fresh objects and an older mirror.
local function survivor()
    local player, bag = T.playerNew(), T.container()
    player.getUsername = p.getUsername
    function player:getDescriptor() return { getForename = function() return "Bea" end, getSurname = function() return "Doe" end } end
    bag.root = player.inventory
    bag.containingItem = T.add(player.inventory, T.item("InventoryContainer", {inventory = bag}))
    return player, bag
end

local before, source = survivor()
check(State.restore(before), "the borrower is ready")
before.values.BOREDOM = 40
local book = T.add(source, T.item("Literature"))
check(T.controller.start(before, "meditation", false), "start with a book in the bag")
T.tick(before, false)
local transfer = ISTimedActionQueue.getTimedActionQueue(before).queue[1]
check(transfer and transfer.Type == "ISInventoryTransferAction" and transfer:isValid(), "the book is about to move")
local borrower = Store.load("sp-Save-9/state")["-Bea-Doe-0"]
check(borrower and borrower.Receipt, "care borrowing is saved before collection")
local owed = borrower.Receipt.loans
eq(#owed, 1, "one care loan")
eq(owed[1].id, book:getID(), "the borrowed book")
eq(owed[1].origin.bag, source.containingItem:getID(), "its bag")
transfer:perform()
check(before.inventory:contains(book), "the transfer completed")

local after, bag = survivor()
bag.containingItem.id = source.containingItem:getID()
local copy = T.add(after.inventory, T.item("Literature"))
local descriptor = after.getDescriptor
after.getDescriptor = function() return nil end
after.data.SecondNatureReceipt = {v = 1, receipts = {}, loans = {
    {activity = "care", id = copy:getID(), fullType = "Base.Literature", origin = {bag = bag.containingItem.id}}}}
Events.OnPlayerUpdate.callback(after)
eq(#after.history, 0, "wait for the owner before acting on a stale mirror")
after.getDescriptor = descriptor
Events.OnPlayerUpdate.callback(after)
T.tick(after)
local loaded = T.add(after.inventory, T.item("Literature"))
loaded.id = book:getID()
-- Interrupt the first return before this survivor has started a job.
local queue = ISTimedActionQueue.getTimedActionQueue(after).queue
for i = 1, 3 do
    T.tick(after, false)
    if queue[1] then break end
end
check(queue[1] and queue[1].Type == "ISInventoryTransferAction", "a return was queued")
queue[1]:stop()
check(after.inventory:contains(loaded), "the interrupted return left the book in hand")
for i = 1, 12 do T.tick(after) end
check(bag:contains(loaded) and after.inventory:contains(copy), "only the borrowed book goes back after a load")
eq(#T.controller.loans(after), 0, "no live debt remains")
local saved = Store.load("sp-Save-9/state")["-Bea-Doe-0"]
check(not saved or not saved.Receipt, "no debt remains on disk")
eq(Store.load("sp-Save-9/state")["-Ann-Doe-0"].Receipt.receipts.mining.stage, "work", "the other survivor keeps her receipt")
S.pass("care returns the exact item after a load")

-- A second trip: a source square may load later than its borrower.
local away, floor = survivor(), T.container(1, 0)
floor.floor, away.nearby, away.values.BOREDOM = true, {floor}, 40
check(State.restore(away), "ready for a floor loan")
local novel = T.add(floor, T.item("Literature"))
check(T.controller.start(away, "meditation", true), "collect a floor book")
T.tick(away)
check(away.inventory:contains(novel), "the book left the floor")
local back = survivor()
local carried = T.add(back.inventory, T.item("Literature"))
carried.id = novel:getID()
Events.OnPlayerUpdate.callback(back)
T.tick(back)
local pending = Store.load("sp-Save-9/state")["-Bea-Doe-0"]
check(pending and pending.Receipt and pending.Receipt.loans[1].origin.floor.x == 1, "keep the unloaded floor spot")
local ground = T.container(1, 0)
ground.floor, ground.square.floorContainer = true, ground
T.loadSquare(back, ground.square)
for i = 1, 12 do T.tick(back) end
check(ground:contains(carried), "an idle survivor returns the book once its square loads")
S.pass("care retries an unloaded origin")
