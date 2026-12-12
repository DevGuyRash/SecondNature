-- Bags Lifestyle takes off before a session: set down first when carrying
-- them would overload the survivor, and put back on once the job ends. The
-- weights are worked by hand from the game's rules: an item on the body
-- counts at its equipped weight and off it at its unequipped weight
-- (IsoGameCharacter getInventoryWeight), compared with the inventory's
-- maximum as ISHotbar does; a bag the game drops as it comes off is picked
-- back up and placed.
package.path = "mods/SecondNature/common/media/lua/client/?.lua;" .. package.path
local function near(a, b) return math.abs(a - b) < 1e-9 end

function instanceof(value, kind) return type(value) == "table" and value.kind == kind end
Perks = {Meditation = "Meditation"}
SandboxVars = {Yoga = {}, Meditation = {}}

local squares = {}
-- As the game's: beside it and not walled off (IsoGridSquare.canReachTo).
local walled = {}
local function square(x, y)
    local key = x .. "," .. y
    squares[key] = squares[key] or {x = x, y = y, worlds = {},
        getX = function(self) return self.x end, getY = function(self) return self.y end, getZ = function() return 0 end,
        isFree = function() return true end, isBlockedTo = function() return false end,
        isAdjacentTo = function(self, other) return math.abs(self.x - other.x) <= 1 and math.abs(self.y - other.y) <= 1 end,
        canReachTo = function(self, other) return not walled[other] end,
        getWorldObjects = function(self) return {size = function() return #self.worlds end, get = function(_, i) return self.worlds[i + 1] end} end}
    return squares[key]
end
function getCell() return {getGridSquare = function(_, x, y) return square(x, y) end} end
local picked
package.loaded["SecondNature/Autopilot/Fetch"] = {entry = function(item, container, world) return {item = item, world = world} end,
    queue = function(_, entry) picked = entry end}
ISWearClothing = {new = function(_, player, item) return {wear = item, isValid = function() return true end} end}
ISTransferAction = {GetDropItemOffset = function() return 0.5, 0.5, 0 end}
ISUnequipAction = {new = function(_, _, bag, _, reason) return {unequip = bag, reason = reason, isValid = function() return true end, isValidStart = function() return true end} end}
local full = {}
ISDropWorldItemAction = {new = function(_, _, bag, sq) return {place = bag, sq = sq, isValid = function(self) return not full[self.sq] end} end}
local queued = {}
ISTimedActionQueue = {add = function(action) queued[#queued + 1] = action end}
local walked
luautils = {walkAdj = function(_, target) walked = target end}

local BagPark = require "SecondNature/Autopilot/BagPark"

local id = 0
local function item(kind, equipped, unequipped, fullType)
    id = id + 1
    local self = {kind = kind, id = id, equipped = equipped, unequipped = unequipped, fullType = fullType or "Base.Bag_ALICEpack"}
    function self:getID() return self.id end
    function self:getFullType() return self.fullType end
    function self:getEquippedWeight() return self.equipped end
    function self:getUnequippedWeight() return self.unequipped end
    function self:isEquipped() return self.inHand == true end
    function self:getContainer() return self.container end
    return self
end

local function survivor(capacity, max, worn, level)
    local inventory = {items = {}, room = true}
    local self = {worn = worn or {}, level = level or 0, unlimited = false, inventory = inventory, data = {}}
    function inventory:getCapacityWeight() return capacity end
    function inventory:getMaxWeight() return max end
    function inventory:hasRoomFor() return self.room end
    -- What the inventory holds before the game drops what comes off (unset: no limit given).
    function inventory:getEffectiveCapacity() return self.cap end
    function inventory:getItemById(wanted) for _, it in ipairs(self.items) do if it:getID() == wanted then return it end end end
    function self:getInventory() return inventory end
    function self:getModData() return self.data end
    function self:getPerkLevel() return self.level end
    function self:getPrimaryHandItem() return self.primary end
    function self:getSecondaryHandItem() return self.secondary end
    function self:isUnlimitedCarry() return self.unlimited end
    function self:getWornItems()
        local list = self.worn
        return {size = function() return #list end, get = function(_, i)
            local entry = list[i + 1]
            return {getItem = function() return entry.item end, getLocation = function() return entry.slot end}
        end}
    end
    function self:getWornItem(slot) for _, entry in ipairs(self.worn) do if entry.slot == slot then return entry.item end end end
    self.here = square(10, 10)
    function self:getSquare() return self.here end
    function self:getCurrentSquare() return self.here end
    return self
end

-- A plan with nothing to set down: every bag stays with the survivor, to go back on after.
local function keepsAll(plan) return plan ~= nil and #plan.bags == 0 and #plan.keep > 0 end

local function carry(player, bag) bag.container = player.inventory; player.inventory.items = {bag} end
local function lay(bag, sq)
    local world = {getItem = function() return bag end}
    sq.worlds = {world}
    bag.container = nil
    return world
end

do
    -- Yoga always takes bags off unless the sandbox keeps them; Meditation only below rank 3.
    local player = survivor(0, 10, {}, 2)
    assert(BagPark.strips(player, "yoga") and BagPark.strips(player, "meditation"))
    player.level = 3
    assert(BagPark.strips(player, "yoga") and not BagPark.strips(player, "meditation"))
    SandboxVars.Yoga.KeepBags = true
    assert(not BagPark.strips(player, "yoga"), "the sandbox keeps the bags on")
    SandboxVars.Yoga.KeepBags = nil
end
print("PASS the bags come off exactly when Lifestyle takes them off")

do
    -- The game's costs, worked by hand with what it can carry at 10: standing
    -- (Yoga), the Heavy Load moodle's second tier from 1.25 x 10 = 12.5 stops
    -- endurance coming back; sitting (Meditation) costs nothing at any load;
    -- either way, past what the inventory holds, the game drops what comes off.
    -- A pack of planks: 3.75 on the back, 23 off it. Carrying 5.15:
    -- 5.15 - 3.75 + 23 = 24.4, past 12.5, so for Yoga it is set down first
    -- (leaving 5.15 - 3.75 = 1.4).
    local pack = item("InventoryContainer", 3.75, 23)
    local player = survivor(5.15, 10, {{item = pack, slot = "Back"}})
    assert(near(BagPark.weightAfter(player, "yoga", {{item = pack}}), 24.4))
    local plan = BagPark.plan(player, "yoga")
    assert(#plan.bags == 1 and plan.bags[1].slot == "Back" and near(plan.after, 1.4) and plan.limit == 10 and plan.why == "load")
    -- Sat for Meditation the load costs nothing: kept, unless the inventory
    -- cannot hold it (20 here: 24.4 is past it, so it is set down after all).
    assert(keepsAll(BagPark.plan(player, "meditation")), "sitting, the weight costs nothing")
    player.inventory.cap = 20
    plan = BagPark.plan(player, "meditation")
    assert(plan and #plan.bags == 1 and plan.why == "room")
    -- Meditation also empties the hands: an axe at 0.6 in hand weighs 2 off it,
    -- 24.4 + 1.4 = 25.8. Yoga leaves the hands alone. A two-handed item counts once.
    local axe = item("HandWeapon", 0.6, 2, "Base.Axe")
    player.primary, player.secondary = axe, axe
    assert(near(BagPark.weightAfter(player, "meditation", {{item = pack}}), 25.8))
    assert(near(BagPark.weightAfter(player, "yoga", {{item = pack}}), 24.4))
    -- The game's room check, as the bag leaves its slot: it already weighs its
    -- 2 off the body and the check adds the 2 again. A light bag (1 on, 2 off)
    -- at 8.5 is 9.5 off, checked as 11.5 against 10: it goes down, leaving
    -- 8.5 - 1 + 1.4 (the axe out of hand) = 8.9.
    local light = item("InventoryContainer", 1, 2)
    player = survivor(8.5, 10, {{item = light, slot = "Back"}})
    assert(keepsAll(BagPark.plan(player, "yoga")), "9.5 standing is under 12.5: Lifestyle takes it off as usual")
    player.primary, player.inventory.cap = axe, 10
    plan = BagPark.plan(player, "meditation")
    assert(plan and near(plan.after, 8.9), "11.5 does not fit in 10")
    -- The hands do not count for room: Meditation empties them only after the
    -- bags are off. At 47 with the axe in hand, the bag is 48 off and checked
    -- as 50 against 50: it fits (with the axe it would be 51.4).
    player = survivor(47, 10, {{item = light, slot = "Back"}})
    player.primary, player.inventory.cap = axe, 50
    assert(keepsAll(BagPark.plan(player, "meditation")), "the hands come later")
    -- The game rounds the carried weight to hundredths before adding the bag,
    -- and adds in single precision, so a sum on the room exactly fits: at
    -- 46.2049 with a bag of 1 on and 2.4 off, it is 47.6049 off, rounded to
    -- 47.60, plus 2.4 is 50 against 50: kept (unrounded it would be 50.0049).
    local exact = item("InventoryContainer", 1, 2.4)
    player = survivor(46.2049, 10, {{item = exact, slot = "Back"}})
    player.inventory.cap = 50
    assert(keepsAll(BagPark.plan(player, "meditation")), "rounded as the game rounds, it fits exactly")
    -- Exactly 1.25 x 10 standing already stops endurance coming back: at 11.5
    -- the bag off makes 12.5, so it goes down.
    plan = BagPark.plan(survivor(11.5, 10, {{item = light, slot = "Back"}}), "yoga")
    assert(plan and #plan.bags == 1 and plan.why == "load", "12.5 is the second tier already")
    -- Unlimited carry never sets anything down, but the bags still come off and
    -- go back on after; no bag or no stripping, no plan.
    player.unlimited = true
    assert(keepsAll(BagPark.plan(player, "meditation")))
    assert(BagPark.plan(survivor(5, 10, {}), "yoga") == nil and BagPark.plan(survivor(5, 10, {{item = pack, slot = "Back"}}, 3), "meditation") == nil)
    -- A worn item that is not a bag is never counted as one.
    assert(BagPark.plan(survivor(5, 10, {{item = item("Clothing", 0.1, 20, "Base.Shirt"), slot = "Torso"}}), "yoga") == nil)
end
print("PASS a bag is set down only when the game would drop it or, standing, the load would cost endurance")

do
    -- The fewest bags: a big one (3 on, 15 off) and a small one (1 on, 4 off),
    -- carrying 10. Both kept: 10 - 3 + 15 - 1 + 4 = 25; only the big one kept:
    -- 10 - 1 - 3 + 15 = 21; only the small one kept: 10 - 3 - 1 + 4 = 10, under
    -- 12.5. So the big one alone is set down and the small one stays.
    local big, small = item("InventoryContainer", 3, 15), item("InventoryContainer", 1, 4)
    local player = survivor(10, 10, {{item = big, slot = "Back"}, {item = small, slot = "FannyPackFront"}})
    local plan = BagPark.plan(player, "yoga")
    assert(#plan.bags == 1 and plan.bags[1].item == big and near(plan.after, 10) and plan.kept[2] and not plan.kept[1])
    -- Two that would each do: the one leaving the most carried is kept. A (1
    -- on, 3 off) and B (1 on, 2 off) at 10: both kept 13; A kept 10 - 1 - 1 + 3
    -- = 11; B kept 10. Set B down, keep A.
    local a, b = item("InventoryContainer", 1, 3), item("InventoryContainer", 1, 2)
    player = survivor(10, 10, {{item = a, slot = "Back"}, {item = b, slot = "FannyPackFront"}})
    plan = BagPark.plan(player, "yoga")
    assert(#plan.bags == 1 and plan.bags[1].item == b and near(plan.after, 11))
    -- Room is checked bag by bag as Lifestyle takes them off (in the order
    -- worn), so it can pick the other bag. Carrying 31 (29 and two bags of 1
    -- on), room for 50, able to carry 100: A (12 off) kept is 30 - 1 + 12 = 41,
    -- checked as 53; B (10 off) kept is 39, checked as 49, which fits. So A
    -- goes down (keeping A would carry more, but the game would drop it).
    local bigA, smallB = item("InventoryContainer", 1, 12), item("InventoryContainer", 1, 10)
    player = survivor(31, 100, {{item = bigA, slot = "Back"}, {item = smallB, slot = "FannyPackFront"}})
    player.inventory.cap = 50
    plan = BagPark.plan(player, "yoga")
    assert(plan and #plan.bags == 1 and plan.bags[1].item == bigA and plan.why == "room" and plan.keep[1].item == smallB)
    -- Carrying too much without any bag (20 of 10): no choice does it, so every bag goes down, as before.
    local one = item("InventoryContainer", 1, 2)
    plan = BagPark.plan(survivor(20, 10, {{item = one, slot = "Back"}}), "yoga")
    assert(#plan.bags == 1 and near(plan.after, 19))
end
print("PASS only the fewest bags go down, the rest stay carried")

do
    -- Each bag is taken off and placed where the game's place action accepts it:
    -- the survivor's own square, then the open squares around it, one to a square.
    local a, b = item("InventoryContainer", 1, 20), item("InventoryContainer", 1, 20)
    local player = survivor(0, 10, {{item = a, slot = "Back"}, {item = b, slot = "Satchel"}})
    full[player.here] = true
    queued = {}
    local receipt = BagPark.queuePlace(player, BagPark.plan(player, "yoga"), nil)
    assert(#receipt.bags == 2 and #queued == 4 and queued[1].unequip == a and queued[1].reason == "place" and queued[2].isPlaceItem)
    assert(queued[2].sq ~= player.here and queued[4].sq ~= queued[2].sq, "never the full square, never two to one")
    assert(BagPark.placed(a) and BagPark.placed(b), "set-down bags are never burned or taken for anything else")
    local plank = item("Normal", 3, 3, "Base.Plank")
    plank.container = {getContainingItem = function() return a end}
    assert(BagPark.placed(plank), "nor what is inside them")
    -- Kept in the survivor's mod data: a reload knows them again.
    assert(#player.data.SecondNatureBags.bags == 2 and player.data.SecondNatureBags.bags[1].place == nil, "only plain data is saved")
    BagPark.forget(player, receipt)
    assert(not BagPark.placed(a) and player.data.SecondNatureBags == nil)
    player.data.SecondNatureBags = {bags = {{id = a:getID(), fullType = a:getFullType(), slot = "Back", at = {x = 11, y = 10, z = 0}}}}
    local loaded = BagPark.load(player)
    assert(#loaded.bags == 1 and BagPark.placed(a), "after a reload the bag is still protected and still goes back on")
    BagPark.forget(player, loaded)
    -- Nowhere to put one: nothing is queued at all.
    for x = 9, 11 do for y = 9, 11 do full[square(x, y)] = true end end
    queued = {}
    assert(BagPark.queuePlace(player, {bags = {{item = item("InventoryContainer", 1, 20), slot = "Back"}}}, nil) == nil and #queued == 0)
    full = {}
end
print("PASS bags are placed where the game accepts them, and remembered across a reload")

do
    -- On a server the server places the bag; it leaves the client's inventory and the
    -- client's place action is then stopped though it ran to the end (its isValid wants
    -- the item still carried). That is a placement, not a drop to pick back up.
    local pack = item("InventoryContainer", 4, 44)
    local player = survivor(0, 10, {{item = pack, slot = "Back"}})
    queued = {}
    local receipt = BagPark.queuePlace(player, BagPark.plan(player, "yoga"), nil)
    local place = queued[2]
    player.worn = {}
    lay(pack, place.sq)
    place.secondNatureStopped, place.action = true, {getJobDelta = function() return 1 end}
    picked = nil
    assert(BagPark.settle(player, receipt) == nil and picked == nil and not receipt.bags[1].settling and receipt.notice == nil,
        "stopped at full progress: placed, not picked up again")
    -- Stopped part way (the player moved): not placed.
    assert(not BagPark.finished({secondNatureStopped = true, action = {getJobDelta = function() return 0.4 end}}))
    -- A fanny pack on a dextrous survivor places in under a tick: no progress to read.
    assert(BagPark.finished({secondNatureStopped = true, maxTime = 0, action = {getJobDelta = function() return 0 end}}))
    place.sq.worlds = {}
end
print("PASS a placement the server finished counts, though the client's action was stopped")

do
    -- A clear square before one with a chair, and never a potted plant first.
    local pot = {kind = "IsoObject", getSprite = function() return {getName = function() return "vegetation_indoor_01_8" end} end}
    local chair = {kind = "IsoObject", getSprite = function() return {getName = function() return "furniture_seating_indoor_01_0" end} end}
    local function objects(list) return function() return {size = function() return #list end, get = function(_, i) return list[i + 1] end} end end
    square(9, 9).getObjects, square(9, 10).getObjects = objects({pot}), objects({chair})
    assert(BagPark.clutter(square(9, 9)) == 2 and BagPark.clutter(square(9, 10)) == 1 and BagPark.clutter(square(9, 11)) == 0)
    -- Grass is ground (a lawn stays a fine spot); a bush is a plant, by name or by the game's flag.
    local grass = {kind = "IsoObject", getSprite = function() return {getName = function() return "e_newgrass_1_12" end} end}
    local bush = {kind = "IsoObject", getSprite = function() return {getName = function() return "f_bushes_1_3" end} end}
    local flagged = {kind = "IsoObject", getSprite = function() return {getName = function() return "x_unnamed_1" end} end,
        getProperties = function() return {has = function(_, flag) return flag == "veg" end} end}
    IsoFlagType = {vegitation = "veg"}
    assert(BagPark.clutter({getObjects = objects({grass})}) == 0 and BagPark.clutter({getObjects = objects({bush})}) == 2
        and BagPark.clutter({getObjects = objects({flagged})}) == 2)
    IsoFlagType = nil
    local pack = item("InventoryContainer", 4, 44)
    local player = survivor(0, 10, {{item = pack, slot = "Back"}})
    queued = {}
    BagPark.queuePlace(player, BagPark.plan(player, "yoga"), nil)
    assert(queued[2].sq == square(9, 11), "the first clear square, not the plant or the chair: " .. queued[2].sq.x .. "," .. queued[2].sq.y)
    square(9, 9).getObjects, square(9, 10).getObjects = nil, nil
    BagPark.forget(player, nil)
end
print("PASS bags go on clear floor, never into a plant while there is room")

do
    -- Right after setting down. Placed by our action: done.
    local pack = item("InventoryContainer", 4, 44)
    local player = survivor(0, 10, {{item = pack, slot = "Back"}})
    queued = {}
    local receipt = BagPark.queuePlace(player, BagPark.plan(player, "yoga"), nil)
    local place = queued[2]
    player.worn = {}
    lay(pack, place.sq)
    place.secondNatureFinished = true
    assert(BagPark.settle(player, receipt) == nil and not receipt.bags[1].settling and receipt.notice == nil)
    -- Placed: the receipt says which bag and where, once, for the decision log.
    local placed = receipt.placed and receipt.placed[1]
    assert(placed and placed.at == place.sq:getX() .. ", " .. place.sq:getY() and #receipt.placed == 1, tostring(placed and placed.at))
    assert(BagPark.settle(player, receipt) == nil and #receipt.placed == 1, "a bag already confirmed is not announced again")
    assert(place.sq ~= player.here, "beside the survivor first, so a drop on their own square can be told apart")
    -- On a server the client may see our place action finish while the game
    -- had already dropped the bag: it then lies on the survivor's own square,
    -- not where it was to be placed, and is picked back up.
    place.sq.worlds = {}
    receipt = BagPark.queuePlace(survivor(0, 10, {{item = pack, slot = "Back"}}), {bags = {{item = pack, slot = "Back"}}}, nil)
    receipt.bags[1].place.secondNatureFinished = true
    local world = lay(pack, player.here)
    picked = nil
    local again = BagPark.settle(player, receipt); again()
    assert(picked and picked.world == world, "a drop is not taken for a placement")
    -- Dropped by the game as it came off: our place action never ran. Picked up, then placed.
    receipt = BagPark.queuePlace(survivor(0, 10, {{item = pack, slot = "Back"}}), {bags = {{item = pack, slot = "Back"}}}, nil)
    world = lay(pack, player.here)
    picked = nil
    local fix = BagPark.settle(player, receipt); fix()
    assert(picked.world == world, "back into the inventory")
    carry(player, pack)
    player.here.worlds = {}
    queued = {}
    fix = BagPark.settle(player, receipt); fix()
    assert(queued[1].place == pack and queued[1].isPlaceItem, "then placed")
    -- Dropped and too heavy to pick back up: left there, and the player told where.
    receipt = {bags = {{id = pack:getID(), fullType = pack:getFullType(), slot = "Back", at = {x = 10, y = 10, z = 0}, settling = true}}}
    lay(pack, player.here)
    player.inventory.items = {}
    player.inventory.room = false
    assert(BagPark.settle(player, receipt) == nil and receipt.notice:find("10, 10", 1, true))
    player.inventory.room = true
    -- Never came off (the session was cancelled): nothing to do; the next session plans again.
    player.here.worlds = {}
    player.worn = {{item = pack, slot = "Back"}}
    receipt = {bags = {{id = pack:getID(), fullType = pack:getFullType(), slot = "Back", settling = true}}}
    assert(BagPark.settle(player, receipt) == nil and receipt.bags[1].done)
end
print("PASS a bag the game drops as it comes off is picked back up and placed")

do
    -- Only some set down: the kept bag is in the receipt too, first and with
    -- no spot, so once the job ends it is put back on from the inventory
    -- (Lifestyle leaves it off), then the placed one is fetched.
    local big, small = item("InventoryContainer", 3, 15), item("InventoryContainer", 1, 4)
    local player = survivor(10, 10, {{item = big, slot = "Back"}, {item = small, slot = "FannyPackFront"}})
    queued = {}
    local receipt = BagPark.queuePlace(player, BagPark.plan(player, "yoga"), nil)
    assert(#receipt.bags == 2 and receipt.bags[1].id == small:getID() and receipt.bags[1].at == nil and receipt.bags[2].at)
    assert(not BagPark.placed(small), "a kept bag is no placed one")
    -- Saved with the rest, so a reload puts it back on too.
    local reloaded = BagPark.load(player)
    assert(reloaded and #reloaded.bags == 2 and reloaded.bags[1].id == small:getID())
    -- Lifestyle took both off: the small one is in the inventory, the big one on the floor.
    player.worn = {}
    carry(player, small)
    receipt.bags[2].settling = nil
    queued = {}
    local kind, queue = BagPark.next(player, receipt)
    assert(kind == "wear"); queue(); assert(queued[1].wear == small, "the kept bag goes on first")
end
do
    -- Nothing to set down at all: the bags Lifestyle takes off are still
    -- recorded, so they go back on after the job.
    local light = item("InventoryContainer", 1, 2)
    local player = survivor(5, 10, {{item = light, slot = "Back"}})
    local receipt = BagPark.keep(player, BagPark.plan(player, "yoga"), nil)
    assert(receipt and #receipt.bags == 1 and receipt.bags[1].kept and receipt.bags[1].at == nil)
    player.worn = {}
    carry(player, light)
    queued = {}
    local kind, queue = BagPark.next(player, receipt)
    assert(kind == "wear"); queue(); assert(queued[1].wear == light)
    -- Planned again before the session starts (a cycle, or more carried):
    -- the bag is recorded once, the newest way. Kept, then placed: one placed entry.
    local big, small = item("InventoryContainer", 3, 15), item("InventoryContainer", 1, 4)
    player = survivor(10, 10, {{item = big, slot = "Back"}, {item = small, slot = "FannyPackFront"}})
    receipt = BagPark.keep(player, {bags = {}, keep = {{item = big, slot = "Back"}, {item = small, slot = "FannyPackFront"}}}, nil)
    receipt = BagPark.keep(player, {bags = {}, keep = {{item = big, slot = "Back"}, {item = small, slot = "FannyPackFront"}}}, receipt)
    assert(#receipt.bags == 2, "the same bags kept twice are recorded once: " .. #receipt.bags)
    receipt = BagPark.queuePlace(player, BagPark.plan(player, "yoga"), receipt)
    local seen = {}
    for _, entry in ipairs(receipt.bags) do seen[entry.id] = (seen[entry.id] or 0) + 1 end
    assert(#receipt.bags == 2 and seen[big:getID()] == 1 and seen[small:getID()] == 1)
    for _, entry in ipairs(receipt.bags) do
        if entry.id == big:getID() then assert(entry.at and not entry.kept, "the big one is now a placed one") end
    end
    -- A kept bag the game dropped after all, too heavy to pick back up: its
    -- spot is remembered, and the player told it was dropped (not placed).
    local pack = item("InventoryContainer", 1, 2)
    player = survivor(0, 10, {})
    lay(pack, player.here)
    player.inventory.room = false
    receipt = {bags = {{id = pack:getID(), fullType = pack:getFullType(), slot = "Back", kept = true}}}
    assert(BagPark.next(player, receipt) == "done")
    assert(receipt.bags[1].at and receipt.bags[1].at.x == 10 and receipt.notice:find("dropped", 1, true) and not receipt.notice:find("not cleaned up", 1, true), tostring(receipt.notice))
end
do
    -- A bag left on the floor once, then worn again by the player and kept in
    -- a later session: one entry, the new one (the old spot is over).
    local pack = item("InventoryContainer", 1, 2)
    local player = survivor(5, 10, {{item = pack, slot = "Back"}})
    local receipt = {bags = {{id = pack:getID(), fullType = pack:getFullType(), slot = "Back", at = {x = 3, y = 3, z = 0}, done = true, left = true}}}
    receipt = BagPark.keep(player, BagPark.plan(player, "yoga"), receipt)
    assert(#receipt.bags == 1 and receipt.bags[1].kept and receipt.bags[1].at == nil and not BagPark.placed(pack))
    -- A kept bag the game dropped after all, seen at the next settle while
    -- the survivor is beside it: it becomes a dropped bag to pick up and place.
    player.worn = {}
    local world = lay(pack, player.here)
    picked = nil
    local fix = BagPark.settle(player, receipt)
    assert(not receipt.bags[1].kept and receipt.bags[1].at and receipt.bags[1].at.x == 10, "its spot is noted")
    fix()
    assert(picked and picked.world == world, "picked back up, to be placed")
end
do
    -- An item lying on the floor is in no container: asking whether it is a
    -- set-down bag's must not throw inside the guard (the game logs every
    -- error a pcall catches, and the supply scan asks for every floor item).
    local loose = item("Normal", 1, 1, "Base.Plank")
    loose.container = nil
    local failures, realPcall = 0, pcall
    pcall = function(fn, ...)
        local result = {realPcall(fn, ...)}
        if not result[1] then failures = failures + 1 end
        return unpack(result)
    end
    local placed = BagPark.placed(loose)
    pcall = realPcall
    assert(not placed and failures == 0, "errors caught: " .. failures)
end
print("PASS kept bags go back on after the job too")

do
    -- In the inventory and its slot free: worn again. Then done.
    local pack = item("InventoryContainer", 1, 2)
    local player = survivor(0, 10, {})
    carry(player, pack)
    local receipt = {bags = {{id = pack:getID(), fullType = pack:getFullType(), slot = "Back"}}}
    queued = {}
    local kind, queue = BagPark.next(player, receipt)
    assert(kind == "wear"); queue(); assert(queued[1].wear == pack)
    player.worn = {{item = pack, slot = "Back"}}
    assert(BagPark.next(player, receipt) == "done" and receipt.notice == nil)
    -- Something else on the back: left in the inventory, and the player told.
    player.worn = {{item = item("InventoryContainer", 1, 2), slot = "Back"}}
    receipt = {bags = {{id = pack:getID(), fullType = pack:getFullType(), slot = "Back"}}}
    assert(BagPark.next(player, receipt) == "done" and receipt.notice:find("Something else is worn", 1, true))
    -- Set down five squares away: walk there first, then pick it up beside it.
    player = survivor(0, 10, {})
    local floor = square(15, 10)
    local world = lay(pack, floor)
    receipt = {bags = {{id = pack:getID(), fullType = pack:getFullType(), slot = "Back", at = {x = 15, y = 10, z = 0}}}}
    kind, queue = BagPark.next(player, receipt); queue()
    assert(kind == "walk" and walked == floor, "the survivor walks back to it")
    player.here = square(14, 10)
    picked = nil
    kind, queue = BagPark.next(player, receipt); queue()
    assert(kind == "pick" and picked.world == world and picked.item == pack)
    -- Beside it but walled off: left where it is, and the player told where.
    walled[floor] = true
    receipt = {bags = {{id = pack:getID(), fullType = pack:getFullType(), slot = "Back", at = {x = 15, y = 10, z = 0}}}}
    assert(BagPark.next(player, receipt) == "done" and receipt.notice:find("15, 10", 1, true))
    walled[floor] = nil
    -- Too heavy to pick up with what is carried now: left, and said so.
    player.inventory.room = false
    receipt = {bags = {{id = pack:getID(), fullType = pack:getFullType(), slot = "Back", at = {x = 15, y = 10, z = 0}}}}
    assert(BagPark.next(player, receipt) == "done" and receipt.notice:find("too heavy", 1, true))
    player.inventory.room = true
    -- Taken by someone: nothing to fetch.
    floor.worlds = {}
    receipt = {bags = {{id = pack:getID(), fullType = pack:getFullType(), slot = "Back", at = {x = 15, y = 10, z = 0}}}}
    assert(BagPark.next(player, receipt) == "done" and receipt.notice:find("no longer where it was left", 1, true))
    -- Further than Second Nature looks for supplies: left to the player, who is told where.
    lay(pack, floor)
    player.here = square(10, 10)
    BagPark.reach = function() return 3 end
    receipt = {bags = {{id = pack:getID(), fullType = pack:getFullType(), slot = "Back", at = {x = 15, y = 10, z = 0}}}}
    assert(BagPark.next(player, receipt) == "done" and receipt.notice:find("15, 10", 1, true), "five squares is past a reach of three")
    BagPark.reach = nil
    -- A walk that never gets there gives up after six tries rather than looping.
    lay(pack, floor)
    player.here = square(10, 10)
    receipt = {bags = {{id = pack:getID(), fullType = pack:getFullType(), slot = "Back", at = {x = 15, y = 10, z = 0}}}}
    for _ = 1, 6 do assert(BagPark.next(player, receipt) == "walk") end
    assert(BagPark.next(player, receipt) == "done" and receipt.notice:find("still on the floor at 15, 10", 1, true))
end
do
    -- The game's body slot is an object mod data cannot keep: saved by name,
    -- and a reload still finds the bag worn (or its slot taken) by that name.
    local back = setmetatable({}, {__tostring = function() return "base:back" end})
    local pack = item("InventoryContainer", 4, 44)
    local player = survivor(0, 10, {{item = pack, slot = back}})
    queued = {}
    local receipt = BagPark.queuePlace(player, BagPark.plan(player, "yoga"), nil)
    local saved = player.data.SecondNatureBags.bags[1]
    assert(saved.slot == "base:back" and type(saved.slot) == "string", "saved by name")
    local loaded = BagPark.load(player)
    player.worn = {{item = pack, slot = setmetatable({}, getmetatable(back))}}
    assert(BagPark.next(player, loaded) == "done" and loaded.notice == nil, "worn again, found by the slot's name")
    -- A bag left on the floor (too heavy to pick up) stays protected, and stays
    -- in the saved record, so the planks in it are never burned meanwhile.
    player.worn = {}
    local floor = square(11, 10)
    lay(pack, floor)
    player.inventory.room = false
    receipt = {bags = {{id = pack:getID(), fullType = pack:getFullType(), slot = "base:back", at = {x = 11, y = 10, z = 0}}}}
    assert(BagPark.next(player, receipt) == "done" and receipt.notice:find("too heavy", 1, true))
    BagPark.close(player, receipt)
    local plank = item("Normal", 3, 3, "Base.Plank")
    plank.container = {getContainingItem = function() return pack end}
    assert(BagPark.placed(plank) and player.data.SecondNatureBags.bags[1].left, "still protected and remembered")
    -- The next set-down keeps it in the record rather than writing over it.
    local satchel = item("InventoryContainer", 1, 30)
    player.worn = {{item = satchel, slot = "base:satchel"}}
    player.inventory.room = true
    receipt = BagPark.queuePlace(player, BagPark.plan(player, "yoga"), nil)
    assert(#player.data.SecondNatureBags.bags == 2 and receipt.bags[1].done, "the bag already left is not tried again")
    -- Once it is worn again, closing the record lets it go.
    BagPark.forget(player, receipt)
    assert(not BagPark.placed(plank) and player.data.SecondNatureBags == nil)
end
print("PASS slots are saved by name, and a bag left on the floor stays safe")
print("PASS each bag goes back on: from the inventory, or walked to and picked up from the floor")
do
    -- Two heavy bags come off for one session and both are placed: each gets its
    -- own entry for the decision log, on its own square.
    local a, b = item("InventoryContainer", 4, 30), item("InventoryContainer", 3, 25, "Base.Bag_Satchel")
    function a:getDisplayName() return "Large Backpack" end
    function b:getDisplayName() return "Satchel" end
    local player = survivor(0, 10, {{item = a, slot = "Back"}, {item = b, slot = "Satchel"}})
    queued = {}
    local receipt = BagPark.queuePlace(player, BagPark.plan(player, "yoga"), nil)
    local first, second = queued[2], queued[4]
    player.worn = {}
    lay(a, first.sq); lay(b, second.sq)
    first.secondNatureFinished, second.secondNatureFinished = true, true
    assert(BagPark.settle(player, receipt) == nil)
    local placed = receipt.placed or {}
    assert(#placed == 2 and placed[1].name == "Large Backpack" and placed[2].name == "Satchel" and placed[1].at ~= placed[2].at,
        "both bags announced, each on its own square")
    for x = 8, 12 do for y = 8, 12 do square(x, y).worlds = {} end end
end
print("PASS two bags set down together are each announced")

print("Bag park PASS")

do
    local pack = item("InventoryContainer", 1, 20)
    local player = survivor(0, 10, {{item = pack, slot = "Back"}})
    carry(player, pack)
    function pack:isFavorite() return self.favorite end
    function pack:isWorn() return self.worn end
    pack.worn = true
    local plan = BagPark.plan(player, "yoga")
    queued = {}
    assert(BagPark.queuePlace(player, plan))
    assert(#queued == 2 and queued[1]:isValid(), "permit the specific worn bag's planned removal")
    assert(not queued[2]:isValid(), "never set down a still-worn bag")
    pack.favorite = true
    assert(not queued[1]:isValid() and not queued[1]:isValidStart(), "a new Favorite prevents the removal too")
    pack.favorite, player.worn = false, {}
    assert(not queued[1]:isValid(), "a different or empty slot cannot be taken off for the stale plan")
    pack.favorite = true
    pack.worn = false
    assert(not queued[2]:isValid(), "the second action also honours a new Favorite")
    pack.favorite = false
    assert(queued[2]:isValid(), "once off, the intended placement still works")
    player.primary = pack
    assert(not queued[2]:isValid(), "a bag held instead is not parked")
    queued = {}
    assert(not BagPark.queuePlace(player, plan) and #queued == 0)
    print("PASS a planned exercise park can remove the worn bag but cannot override new protections")
end
