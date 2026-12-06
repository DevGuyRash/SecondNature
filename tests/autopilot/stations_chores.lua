-- 0.29.0's chores as plan entries, end to end: Tend crops, Animal care, Wash clothes and Watch and listen through the real
-- Controller, Recovery, Runner, Registry entries, Receipt, Saved and Roam over the contract doubles. The ground, walks and timed action
-- base are tests/autopilot/roam_game.lua's; the plants, animals, water, wash, devices and media XP are tests/autopilot/chores_world.lua's. With the game's
-- media directory given (tests/autopilot/stock_stations_chores.lua) the installed ISRadioInteractions.lua pays the media XP. Every expectation
-- is worked out by hand from the game's numbers (see chores_world.lua) and the plan, never read back from the code under test.
SecondNatureContractHarnessOnly = true
if loadTest then loadTest("autopilot/contracts.lua") else assert(loadfile("tests/autopilot/contracts.lua"))() end
SecondNatureContractHarnessOnly = nil
local G = loadTest and loadTest("autopilot/roam_game.lua") or assert(loadfile("tests/autopilot/roam_game.lua"))()
local CW = loadTest and loadTest("autopilot/chores_world.lua") or assert(loadfile("tests/autopilot/chores_world.lua"))()
local T, C, Q = SecondNatureTest, SecondNatureTest.controller, ISTimedActionQueue
local Options = require "SecondNature/Autopilot/Options"
local Presence = SecondNatureTest.presence
local Recovery = require "SecondNature/Autopilot/Recovery"
local Receipt = require "SecondNature/Autopilot/Receipt"
local IdleTraining = require "SecondNature/Autopilot/IdleTraining"

Options.practiceCare = function() return false end
Options.strictRecoveryTier = function() return false end
Presence.policy.idle, Recovery.dangerQuietMs = 0, 0
CharacterStat.STRESS, CharacterStat.UNHAPPINESS = "STRESS", "UNHAPPINESS"
local W = {}
G.install(T, W, nil)
CW.install(T, W, G, SecondNatureStockMedia)
Options.roamDistance = function() return W.distance or 30 end
local passes = 0
local function test(name, fn) fn(); passes = passes + 1; print("PASS " .. name) end

local files = {}
function getFileReader(name)
    if not files[name] then return nil end
    local lines = {}
    for line in files[name]:gmatch("[^\n]+") do lines[#lines + 1] = line end
    local at = 0
    return {readLine = function() at = at + 1; return lines[at] end, close = function() end}
end
function getFileWriter(name)
    files[name] = ""
    return {write = function(_, text) files[name] = files[name] .. text end, close = function() end}
end

local function head(p) return Q.getTimedActionQueue(p).queue[1] end
local function step(p, ms) T.now = T.now + (ms or 1000); C.update(p) end
local function act(a)
    if a.isValid and a:isValid() == false then a:stop() return end
    if a.complete then a:complete() end
    a:perform()
end

local function weight(container)
    local total = 0
    for _, item in ipairs(container.items) do
        total = total + (item.weight or 0)
        if item.inventory then total = total + weight(item.inventory) end
    end
    return total
end

-- A survivor standing at (100, 100), the roaming origin.
local function survivor(spec)
    spec = spec or {}
    Presence.policy.idle = 0
    local p = T.playerNew()
    T.now = T.now + 200000
    Presence.touch(p, T.now - 200000)
    p.noXP, p.sitting = true, false
    p.meditation, p.yoga = 0, {0, 0, 100}
    p.xpOf, p.levels, p.known = {Farming = 0, Husbandry = 0, Cooking = 0, Electricity = 0}, spec.levels or {}, {}
    p.maxWeight = spec.maxWeight or 50
    p.square = W.square(spec.x or 100, spec.y or 100, 0)
    function p:getXp() return {getXP = function(_, which) return type(which) == "table" and p.xpOf[which.name] or p.xp end, getMultiplier = function() return 0.25 end} end
    function p:getPerkLevel(perk) return perk == Perks.Meditation and self.meditation or self.levels[perk and perk.name] or 0 end
    function p:getMaxWeight() return self.maxWeight end
    function p:getInventoryWeight() return weight(self.inventory) end
    function p:getPrimaryHandItem() return self.primary end
    function p:getSecondaryHandItem() return nil end
    function p:getCurrentSquare() return self:getSquare() end
    function p:isTimedActionInstant() return false end
    function p:getAlreadyReadPages() return 0 end
    function p:getPainEffect() return 0 end
    function p:getPainDelta() return 0 end
    function p:hasFullInventory() return false end
    function p:isKnownMediaLine(guid) return self.known[guid] == true end
    function p:addKnownMediaLine(guid) self.known[guid] = true end
    function p:getOnlineID() return 0 end
    local moodles = p.getMoodles
    function p:getMoodles() local m = moodles(self); m.Update = function() end; return m end
    for _, name in ipairs({"SetVariable", "faceThisObject", "facePosition", "setMetabolicTarget", "playSound", "reportEvent"}) do p[name] = function() end end
    function p:isTurning() return false end
    function p:shouldBeTurning() return false end
    p.inventory.Remove = function(self, item) T.remove(self, item) end
    p.inventory.containsID = function(self, id) for _, item in ipairs(self.items) do if item:getID() == id then return true end end return false end
    p.inventory.AddItem = function(self, what)
        local item = type(what) == "string" and G.item(T, what, {}) or what
        T.add(self, item)
        return item
    end
    -- The game's choice of a container for milk: an empty bucket in the main inventory.
    p.inventory.getAvailableFluidContainer = function(self)
        local found = {}
        for _, item in ipairs(self.items) do if item.fullType == "Base.BucketEmpty" and item.fluid and item.fluid.amount < item.fluid.capacity then found[#found + 1] = item end end
        return G.list(found)
    end
    p.inventory.getSoapList = function() return G.list(p.soaps or {}) end
    p.inventory.getItemsFromFullType = function(self, full)
        local found = {}
        for _, item in ipairs(self.items) do if item.fullType == full then found[#found + 1] = item end end
        return G.list(found)
    end
    return p
end

local function reset()
    files = {}
    IdleTraining.reload()
    W.distance, W.roll = nil, function() return 1 end
    W.squares, W.traps, W.walked = {}, {}, 0
    W.plants, W.zones, W.devices, W.buildings, W.others = {}, {}, {}, {}, {}
    W.clock, W.hours, W.seasons, W.month, W.power, W.produce, W.milkStress = 1000000000, 100, false, 5, true, 3, 0
    W.unreachable, G.loaded = nil, 48
    T.client = false
    require("SecondNature/Autopilot/Washing").seen = nil
    require("SecondNature/Autopilot/Media").seen = nil
end

local function start(p, spec)
    local ok, why = C.start(p, "plan", false, spec)
    assert(ok, why)
end
-- Runs the plan: each queued action completes in turn; the media watch is the game's update while the device speaks its lines.
local function until_(p, done, limit)
    for _ = 1, limit or 400 do
        step(p)
        local a = head(p)
        if a and a.Type == "SNWatchMedia" then
            for _ = 1, 50 do
                if head(p) ~= a then break end
                W.tickDevices()
                a:update()
            end
        elseif a and a.Type ~= "ISQueueActionsAction" then act(a) end
        if done() then return true end
    end
    return false
end
-- Runs the plan until done holds, looked at before the head action runs.
local function before(p, done, limit)
    for _ = 1, limit or 400 do
        step(p)
        if done() then return true end
        local a = head(p)
        if a and a.Type ~= "ISQueueActionsAction" then act(a) end
    end
    return false
end
local function stopAll(p)
    C.stop(p)
    ISTimedActionQueue.clear(p)
    until_(p, function() return not Receipt.owed(p) and #C.loans(p) == 0 end, 400)
end
local function ended(p) return not C.status(p).plan end
local function at(p, x, y) local square = p:getSquare(); return square:getX() == x and square:getY() == y end
local function card(p) local last = p.cards[#p.cards]; return last and last.detail or "" end
local function count(container, full)
    local n = 0
    for _, item in ipairs(container.items) do if item.fullType == full then n = n + 1 end end
    return n
end
local function lying(x, y, full)
    local n = 0
    for _, world in ipairs(W.square(x, y, 0).worldObjects) do if world.item.fullType == full then n = n + 1 end end
    return n
end
-- A schoolbag in the main inventory, its own container inside it.
local function bag(p)
    local inner = T.container(0, 0)
    inner.root = p.inventory
    local item = G.item(T, "Base.Bag_Schoolbag", {kind = "InventoryContainer", weight = 1})
    item.inventory = inner
    inner.containingItem = item
    function item:getInventory() return inner end
    T.add(p.inventory, item)
    return inner
end

-- Tend crops -----------------------------------------------------------------------------------------------------------------

test("crops: ripe crops are harvested (Farming XP for the survivor's own), dry ones watered, sick ones sprayed, a furrow sown from a spare seed", function()
    reset()
    -- By hand: a ripe carrot at health 80 sown by this survivor pays 80 / 2 + 25 = 65 and gives the 3 carrots the harvest makes;
    -- a crop at water 40 (wants 70) takes min(10, ceil(60 / 10)) = 6 uses to reach 100, 1.2 litres of the can's 8; mildew 8 takes
    -- one use of milk spray (10 off at Farming 0) from the sixth of six sprays, the last five kept; six carrot seeds leave one spare beyond the last five, so one furrow of two is
    -- sown. A crop 40 tiles east is outside the 30-tile circle.
    local p = survivor()
    local can = CW.can(T, G, 8)
    local sprays = {}
    for index = 1, 6 do sprays[index] = CW.spray(T, G, "Base.GardeningSprayMilk", 3); T.add(p.inventory, sprays[index]) end
    T.add(p.inventory, can)
    for _ = 1, 6 do T.add(p.inventory, G.item(T, "Base.CarrotSeed", {weight = 0.01})) end
    local ripe = CW.plant(W, {x = 105, y = 100, ripe = true, health = 80, owner = 0})
    local dry = CW.plant(W, {x = 108, y = 100, water = 40})
    local sick = CW.plant(W, {x = 110, y = 100, mildew = 8})
    local furrow = CW.plant(W, {x = 112, y = 100, state = "plow"})
    local other = CW.plant(W, {x = 113, y = 100, state = "plow"})
    CW.plant(W, {x = 140, y = 100, water = 10})
    start(p, "crops")
    assert(until_(p, function() return ended(p) end, 600), "the chore ended: " .. tostring(C.status(p).message))
    assert(ripe.state == "harvested" and count(p.inventory, "Base.Carrots") == 3, "harvested, the crop kept")
    assert(p.xpOf.Farming == 65, "the harvest paid " .. p.xpOf.Farming)
    assert(dry.waterLvl == 100 and math.abs(can.fluid.amount - 6.8) < 0.001, "watered to 100 with 1.2 litres: " .. dry.waterLvl .. ", " .. can.fluid.amount)
    local uses = 0
    for _, spray in ipairs(sprays) do uses = uses + spray.uses end
    assert(sick.mildewLvl == 0 and uses == 17, "sprayed once, from one spray: " .. uses)
    assert(furrow.state == "seeded" and other.state == "plow" and count(p.inventory, "Base.CarrotSeed") == 5, "one furrow sown, the last five seeds kept")
    assert(at(p, 100, 100), "back on the origin")
    assert(card(p):find("Tended 4 crops.", 1, true), card(p))
    assert(not Receipt.owed(p))
end)

test("crops: a dry crop with an empty watering can waits for the can to be filled at water inside the circle", function()
    reset()
    -- By hand: the can takes 8 litres from the barrel (100 to 92), then 6 uses (1.2 litres) take the crop from 40 to 100.
    local p = survivor()
    local can = CW.can(T, G, 0)
    T.add(bag(p), can)
    local barrel = CW.barrel(W, 95, 100, 100)
    local dry = CW.plant(W, {x = 108, y = 100, water = 40})
    start(p, "crops")
    assert(until_(p, function() return ended(p) end, 600), tostring(C.status(p).message))
    assert(barrel.liters == 92 and dry.waterLvl == 100 and math.abs(can.fluid.amount - 6.8) < 0.001, barrel.liters .. ", " .. dry.waterLvl .. ", " .. can.fluid.amount)
    assert(can.container ~= p.inventory and can.container.containingItem, "the can went back into the bag")
    assert(card(p):find("Tended 1 crop.", 1, true), card(p))
end)

test("crops: on a server another player within 12 tiles keeps the survivor off that plot", function()
    reset()
    local p = survivor()
    T.add(p.inventory, CW.can(T, G, 8))
    CW.plant(W, {x = 108, y = 100, water = 40})
    W.others = {{getX = function() return 110.5 end, getY = function() return 100.5 end, isDead = function() return false end}}
    local ok, why = C.check(p, "crops")
    assert(not ok and why == "No crops or furrows inside the roaming area", tostring(why))
    W.others, T.now = {}, T.now + 5000
    assert(C.check(p, "crops"), "alone, the crop is tended")
end)

test("crops: with growing seasons on, seeds are sown only in their sowing months", function()
    reset()
    -- By hand: barley is sown in August to October (sowMonth 8, 9, 10); it is May.
    W.seasons, W.month = true, 5
    local p = survivor()
    for _ = 1, 6 do T.add(p.inventory, G.item(T, "Base.BarleySeed", {weight = 0.01})) end
    local furrow = CW.plant(W, {x = 104, y = 100, state = "plow"})
    local ok, why = C.check(p, "crops")
    assert(not ok and tostring(why):find("no spare seeds in season", 1, true), tostring(why))
    W.month, T.now = 9, T.now + 5000
    start(p, "crops")
    assert(until_(p, function() return ended(p) end, 400), tostring(C.status(p).message))
    assert(furrow.state == "seeded" and furrow.typeOfSeed == "Barley" and count(p.inventory, "Base.BarleySeed") == 5)
end)

test("crops: a stop on the way loses nothing: the watering can goes back into its bag", function()
    reset()
    local p = survivor()
    local inner = bag(p)
    local can = CW.can(T, G, 8)
    T.add(inner, can)
    CW.plant(W, {x = 120, y = 100, water = 40})
    start(p, "crops")
    assert(before(p, function() return can.container == p.inventory and head(p) and head(p).Type == "ISWalkToTimedAction" end, 200), "the can came out and the walk began")
    stopAll(p)
    assert(can.container == inner and not Receipt.owed(p) and #C.loans(p) == 0, "the can is back in the bag")
end)

test("crops: another player coming within 12 tiles during the walk stops the harvest there", function()
    reset()
    local p = survivor()
    local ripe = CW.plant(W, {x = 112, y = 100, ripe = true, owner = 0})
    start(p, "crops")
    assert(before(p, function() return head(p) and head(p).Type == "ISWalkToTimedAction" end, 200), "the walk began")
    W.others = {{getX = function() return 114.5 end, getY = function() return 100.5 end, isDead = function() return false end}}
    assert(until_(p, function() return ended(p) end, 400), tostring(C.status(p).message))
    assert(ripe.hasVegetable and count(p.inventory, "Base.Carrots") == 0, "the crop was left for the other player")
end)

test("crops: only seed items are sown, and a rotten seed does not count toward the five kept", function()
    reset()
    -- By hand: six corn cobs are food, not seed; six barley seeds of which one is rotten are five good ones, none spare.
    local p = survivor()
    for _ = 1, 6 do T.add(p.inventory, G.item(T, "Base.Corn", {kind = "Food", weight = 0.2})) end
    for index = 1, 6 do T.add(p.inventory, G.item(T, "Base.BarleySeed", {kind = "Food", weight = 0.01})).rotten = index == 1 end
    CW.plant(W, {x = 104, y = 100, state = "plow"})
    local ok, why = C.check(p, "crops")
    assert(not ok and tostring(why):find("no spare seeds in season", 1, true), tostring(why))
end)

-- Animal care ----------------------------------------------------------------------------------------------------------------

test("animals: water, spare feed, milk and wool for the tame animals in the zone; a wild one and a stressed one are left; nothing is killed", function()
    reset()
    -- By hand: thirst 0.3 is six ticks of 0.05 litres at 2 XP each (12), 0.3 litres of the can; a feed pays at least 4 (the game's
    -- Rand.Next from 4 to 10), and six bags leave one spare; 0.5 of milk is five pulls into the empty bucket at 2 or more each (10);
    -- 3 wool is three pulls (6) and three raw wool on the ground, picked up after. The wild cow is not the player's; the cow at
    -- stress 50 is not milked at Animal Care 0 (the game's action always fails then).
    local p = survivor()
    local can = CW.can(T, G, 8)
    T.add(p.inventory, can)
    for _ = 1, 6 do T.add(p.inventory, CW.feed(T, G)) end
    local bucket = CW.vessel(T, "Base.BucketEmpty", 0, 10, "Water")
    T.add(p.inventory, bucket)
    local shears = G.item(T, "Base.SheepShears", {weight = 0.5})
    shears.tags[ItemTag.SHEAR] = true
    T.add(p.inventory, shears)
    local zone = CW.zone(W, 100, 95, 21, 11)
    local thirsty = CW.animal(W, zone, {x = 106, y = 100, thirst = 0.3})
    local hungry = CW.animal(W, zone, {x = 110, y = 100, hunger = 0.5})
    local milky = CW.animal(W, zone, {x = 112, y = 100, milk = 0.5})
    local sheep = CW.animal(W, zone, {x = 114, y = 100, kind = "sheep", wool = 3})
    local wild = CW.animal(W, zone, {x = 116, y = 100, thirst = 0.5, wild = true})
    local stressed = CW.animal(W, zone, {x = 118, y = 100, milk = 1, stress = 50})
    start(p, "animals")
    assert(until_(p, function() return ended(p) end, 800), "the chore ended: " .. tostring(C.status(p).message))
    assert(thirsty.thirst < 1e-6 and math.abs(can.fluid.amount - 7.7) < 0.001, "watered: " .. can.fluid.amount)
    assert(hungry.hunger == 0 and count(p.inventory, "Base.AnimalFeedBag") == 5, "fed one spare bag")
    assert(milky.milk < 0.1 and math.abs(bucket.fluid.amount - 0.5) < 0.001, "milked into the bucket")
    assert(sheep.wool == 0 and lying(114, 100, "Base.WoolRaw") == 0 and count(p.inventory, "Base.WoolRaw") == 3, "sheared, the wool picked up")
    assert(wild.thirst == 0.5 and stressed.milk == 1, "the wild cow and the stressed cow were left alone")
    assert(p.xpOf.Husbandry == 32, "Animal Care XP 12, 4, 10 and 6: " .. p.xpOf.Husbandry)
    assert(#zone.animals == 6, "every animal is still there")
    for _, animal in ipairs({thirsty, hungry, milky, sheep}) do assert(animal.blocks and animal.blocks > 0 and not animal.blocked, "held for the walk, then let go") end
    assert(card(p):find("Saw to the animals 5 times.", 1, true), card(p))
    assert(at(p, 100, 100) and not Receipt.owed(p))
end)

test("animals: at Animal Care 8 a stressed cow is milked", function()
    reset()
    local p = survivor({levels = {Husbandry = 8}})
    local bucket = CW.vessel(T, "Base.BucketEmpty", 0, 10, "Water")
    T.add(p.inventory, bucket)
    local zone = CW.zone(W, 100, 95, 21, 11)
    local stressed = CW.animal(W, zone, {x = 108, y = 100, milk = 0.3, stress = 50})
    start(p, "animals")
    assert(until_(p, function() return ended(p) end, 400), tostring(C.status(p).message))
    assert(stressed.milk < 0.01 and math.abs(bucket.fluid.amount - 0.3) < 0.001, stressed.milk .. ", " .. bucket.fluid.amount .. ", " .. card(p))
end)

test("animals: a pull that takes the cow past stress 40 is the last: the bucket and the milk in it are kept", function()
    reset()
    -- By hand: at stress 38 a pull is safe and adds 3 (41); the next pull at Animal Care 0 would make the cow run off with the milk.
    W.milkStress = 3
    local p = survivor()
    local bucket = CW.vessel(T, "Base.BucketEmpty", 0, 10, "Water")
    T.add(p.inventory, bucket)
    local zone = CW.zone(W, 100, 95, 21, 11)
    local cow = CW.animal(W, zone, {x = 108, y = 100, milk = 0.5, stress = 38})
    start(p, "animals")
    assert(until_(p, function() return ended(p) end, 400), tostring(C.status(p).message))
    assert(bucket.container == p.inventory and math.abs(bucket.fluid.amount - 0.1) < 0.001 and lying(108, 100, "Base.BucketEmpty") == 0, "one pull, the bucket kept")
    assert(math.abs(cow.milk - 0.4) < 0.001 and not cow.blocked)
end)

test("animals: no pet while the hands hold what the game would drop for it, and no milk while a favourite of the container's kind is carried", function()
    reset()
    local p = survivor()
    local generator = G.item(T, "Base.Generator", {weight = 1})
    generator.heavy = true
    T.add(p.inventory, generator)
    p.primary = generator
    local bucket = CW.vessel(T, "Base.BucketEmpty", 0, 10, "Water")
    local favourite = CW.vessel(T, "Base.BucketEmpty", 0, 10, "Water")
    function favourite:isFavorite() return true end
    T.add(p.inventory, bucket)
    T.add(p.inventory, favourite)
    T.add(p.inventory, CW.can(T, G, 0))
    local zone = CW.zone(W, 100, 95, 21, 11)
    CW.animal(W, zone, {x = 108, y = 100, milk = 0.5, pet = true})
    assert(not C.check(p, "animals"), "the pet waits for the hands, the milk for the favourite bucket")
    p.primary, T.now = nil, T.now + 5000
    assert(C.check(p, "animals"), "with empty hands the pet is due")
end)

test("animals: eggs come out of the nest boxes no hen sits in, and eggs on the ground are picked up", function()
    reset()
    -- By hand: boxes of 2, 0 and 3 eggs with a hen in the third: 2 eggs at 1 XP each; one egg lies in the zone.
    local p = survivor()
    local zone = CW.zone(W, 100, 95, 21, 11)
    local hutch = CW.hutch(W, zone, 104, 98, {2, 0, 3}, {false, false, true})
    G.lay(W, G.item(T, "Base.Egg", {weight = 0.1}), W.square(108, 102, 0))
    start(p, "animals")
    assert(until_(p, function() return ended(p) end, 400), tostring(C.status(p).message))
    assert(hutch.boxes[1].eggs == 0 and hutch.boxes[3].eggs == 3, "the box with the hen was left")
    assert(count(p.inventory, "Base.Egg") == 3 and lying(108, 102, "Base.Egg") == 0 and p.xpOf.Husbandry == 2)
    assert(card(p):find("Saw to the animals 2 times.", 1, true), card(p))
end)

test("animals: a zone outside the circle is reported with its distance", function()
    reset()
    local p = survivor()
    local zone = CW.zone(W, 140, 95, 10, 10)
    CW.animal(W, zone, {x = 142, y = 100, thirst = 0.5})
    local ok, why = C.check(p, "animals")
    assert(not ok and why == "No animal zone inside the roaming area: the nearest animal zone is 40 tiles from the roaming origin; the wander distance is 30", tostring(why))
end)

-- Wash clothes ---------------------------------------------------------------------------------------------------------------

test("wash: the dirty and bloody clothes carried are washed at the sink in the building; worn clothes are not; they go back in the bag", function()
    reset()
    -- By hand: a shirt with blood 0.5 and dirt 0.2 takes ceil(4 + 1.5 + 0.2) = 6 litres, trousers with dirt 0.6 take ceil(4.6) = 5;
    -- the sink holds 40 and 20 stay in it, so both are washed and 29 litres are left. A sink in another building is not used.
    for x = 96, 104 do for y = 96, 104 do W.buildings[x .. ":" .. y] = "house" end end
    local p = survivor()
    local inner = bag(p)
    local shirt = CW.clothing(T, G, {blood = 0.5, dirt = 0.2})
    local trousers = CW.clothing(T, G, {full = "Base.Trousers", dirt = 0.6})
    local jacket = CW.clothing(T, G, {full = "Base.Jacket", blood = 1, worn = true})
    T.add(inner, shirt)
    T.add(inner, trousers)
    T.add(p.inventory, jacket)
    local sink = CW.sink(W, 103, 100, 40, "house")
    local next = CW.sink(W, 99, 100, 50, "shop")
    -- The only soap is a favourite: the wash is given none.
    local soap = G.item(T, "Base.Soap2", {weight = 0.1})
    function soap:isFavorite() return true end
    T.add(p.inventory, soap)
    p.soaps = {soap}
    start(p, "wash")
    assert(until_(p, function() return ended(p) end, 400), tostring(C.status(p).message))
    assert(shirt.blood == 0 and shirt.dirt == 0 and trousers.dirt == 0 and shirt.wetness == 100, "both washed")
    assert(jacket.blood == 1, "the worn jacket was not washed")
    assert(W.washSoaps == nil, "the favourite soap was not offered to the wash")
    assert(sink.liters == 29 and next.liters == 50, "the house sink's water: " .. sink.liters)
    assert(shirt.container == inner and trousers.container == inner, "back in the bag")
    assert(card(p):find("Washed 2 pieces of clothing.", 1, true), card(p))
    assert(not Receipt.owed(p))
end)

test("wash: only what the water covers is washed, and the reason says the rest waits", function()
    reset()
    -- By hand: 28 litres less the 20 kept leave 8, which wash the shirt (6); the trousers (5) do not fit in the 2 left.
    for x = 96, 104 do for y = 96, 104 do W.buildings[x .. ":" .. y] = "house" end end
    local p = survivor()
    local shirt = CW.clothing(T, G, {blood = 0.5, dirt = 0.2})
    local trousers = CW.clothing(T, G, {full = "Base.Trousers", dirt = 0.6})
    T.add(p.inventory, shirt)
    T.add(p.inventory, trousers)
    local sink = CW.sink(W, 103, 100, 28, "house")
    start(p, "wash")
    assert(until_(p, function() return ended(p) end, 400), tostring(C.status(p).message))
    assert(shirt.blood == 0 and trousers.dirt == 0.6 and sink.liters == 22)
    local ok, why = C.check(p, "wash")
    assert(not ok and why == "The water within reach is too little to wash any of the clothes", tostring(why))
end)

-- Watch and listen -----------------------------------------------------------------------------------------------------------

test("media: a cooking tape plays on the TV for Cooking XP below the cutoff; the TV goes back off, to its channel and volume", function()
    reset()
    -- By hand: three lines, the first two carry COO+2 (50 x 2 = 100 each, Cooking 0 is below the cutoff of 3), the second and third
    -- ELC+1 (Electrical 5 is at or above 3: nothing). The TV was off on channel 200 at volume 0: it is switched on, set to 0.5 to
    -- be heard, and put back after; the tape comes out and goes back into the bag.
    local p = survivor({levels = {Electricity = 5}})
    local inner = bag(p)
    local tape = CW.tape(T, G, "cook1", {"COO+2", "COO+2,ELC+1", "ELC+1"})
    T.add(inner, tape)
    local _, tv = CW.device(W, 103, 100, {on = false, channel = 200, volume = 0})
    start(p, "media")
    assert(until_(p, function() return ended(p) end, 400), tostring(C.status(p).message))
    assert(p.xpOf.Cooking == 200 and p.xpOf.Electricity == 0, "Cooking " .. p.xpOf.Cooking .. ", Electrical " .. p.xpOf.Electricity)
    assert(p.known["cook1-1"] and p.known["cook1-3"], "every line was heard")
    assert(not tv.media and not tv.on and tv.channel == 200 and tv.volume == 0, "the TV is as it was")
    assert(count(inner, "Base.VHS_Retail") == 1 and count(p.inventory, "Base.VHS_Retail") == 0, "the tape is back in the bag")
    assert(card(p):find("Played 1 tape or disc.", 1, true), card(p))
    assert(not Receipt.owed(p) and #C.loans(p) == 0)
end)

test("media: a skill at the cutoff is not trained, a tape already heard is skipped, and a radio takes no tape", function()
    reset()
    local p = survivor({levels = {Cooking = 3}})
    T.add(p.inventory, CW.tape(T, G, "cook2", {"COO+2"}))
    CW.device(W, 103, 100, {})
    local ok, why = C.check(p, "media")
    assert(not ok and why == "No tape or disc carried that teaches a skill below level 3 (the server's media XP cutoff) in lines not heard yet", tostring(why))
    p.levels.Cooking = 0
    p.known["cook2-1"] = true
    T.now = T.now + 5000
    assert(not C.check(p, "media"), "every line of it was heard")
    p.known = {}
    W.devices, W.squares = {}, {}
    CW.device(W, 103, 100, {takes = 0, tv = false})
    T.now = T.now + 5000
    ok, why = C.check(p, "media")
    assert(not ok and why == "No TV or radio within 10 tiles that has power, nothing in it, and takes the tapes or discs carried", tostring(why))
end)

test("media: a stop while the tape plays takes it out and puts the TV back", function()
    reset()
    local p = survivor()
    local tape = CW.tape(T, G, "cook3", {"COO+1", "COO+1", "COO+1", "COO+1"})
    T.add(p.inventory, tape)
    local _, tv = CW.device(W, 103, 100, {on = true, channel = 210, volume = 0.3})
    start(p, "media")
    assert(before(p, function() return tv.playing end, 200), "the tape plays")
    stopAll(p)
    assert(not tv.media and tv.on and tv.channel == 210 and tv.volume == 0.3 and count(p.inventory, "Base.VHS_Retail") == 1, "as it was, the tape carried")
    assert(not Receipt.owed(p))
end)

local function titleIn(container)
    local out = {}
    for _, item in ipairs(container.items) do if item.fullType == "Base.VHS_Retail" then out[#out + 1] = item:getMediaData():getId() end end
    table.sort(out)
    return table.concat(out, ",")
end

test("media: a tape another player puts in the TV first is never played or taken; ours goes back into its bag and the TV is left alone", function()
    reset()
    local p = survivor()
    local inner = bag(p)
    T.add(inner, CW.tape(T, G, "cook5", {"COO+1", "COO+1"}))
    local _, tv = CW.device(W, 103, 100, {on = false, channel = 200, volume = 0})
    start(p, "media")
    assert(before(p, function() return head(p) and head(p).Type == "ISDeviceMediaAction" end, 200), "the survivor reached the TV")
    local theirs = CW.tape(T, G, "theirs", {"COO+1"})
    tv.media = theirs
    assert(until_(p, function() return ended(p) end, 400), tostring(C.status(p).message))
    assert(tv.media == theirs and not tv.on and tv.volume == 0 and p.xpOf.Cooking == 0, "their tape is still in, the TV untouched")
    assert(titleIn(inner) == "cook5" and titleIn(p.inventory) == "", "our tape is back in the bag")
    assert(not Receipt.owed(p))
end)

test("media: the tape played goes back into its bag by title, a heard one stays where it was, and a favourite is not played", function()
    reset()
    local p = survivor()
    local inner = bag(p)
    local old = CW.tape(T, G, "old1", {"COO+1"})
    p.known["old1-1"] = true
    T.add(p.inventory, old)
    local favourite = CW.tape(T, G, "fav1", {"COO+1"})
    function favourite:isFavorite() return true end
    T.add(p.inventory, favourite)
    T.add(inner, CW.tape(T, G, "cook9", {"COO+1", "COO+1"}))
    CW.device(W, 103, 100, {})
    start(p, "media")
    assert(until_(p, function() return ended(p) end, 400), tostring(C.status(p).message))
    assert(p.known["cook9-1"] and not p.known["fav1-1"], "the bag's tape was played, the favourite not")
    assert(titleIn(inner) == "cook9" and titleIn(p.inventory) == "fav1,old1", titleIn(inner) .. " | " .. titleIn(p.inventory))
end)

print("PASS " .. passes .. " station chore cases (" .. W.mediaRules .. " media XP)")
