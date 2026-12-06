-- The roaming area and its three chores (haul logs, fishing nets, trap rounds) as plan entries, end to end: the real Controller,
-- Recovery, Runner, Registry entries, Receipt, Saved and Roam over the contract doubles. The ground, the nets, the traps and the
-- actions are tests/autopilot/roam_game.lua's doubles; with the game's media directory given (tests/autopilot/stock_roaming.lua) the same scenarios run
-- on the installed net and trap actions, FishingNet.lua and TrapDefinition.lua. Every expectation is worked out by hand from the
-- game's numbers (see roam_game.lua) and the plan's section 4.9, never read back from the code under test.
SecondNatureContractHarnessOnly = true
if loadTest then loadTest("autopilot/contracts.lua") else assert(loadfile("tests/autopilot/contracts.lua"))() end
SecondNatureContractHarnessOnly = nil
local G = loadTest and loadTest("autopilot/roam_game.lua") or assert(loadfile("tests/autopilot/roam_game.lua"))()
local T, C, Q = SecondNatureTest, SecondNatureTest.controller, ISTimedActionQueue
local Options = require "SecondNature/Autopilot/Options"
local Presence = SecondNatureTest.presence
local Recovery = require "SecondNature/Autopilot/Recovery"
local Receipt = require "SecondNature/Autopilot/Receipt"
local IdleTraining = require "SecondNature/Autopilot/IdleTraining"
local Shelter = require "SecondNature/Autopilot/Shelter"

Options.practiceCare = function() return false end
Options.strictRecoveryTier = function() return false end
Presence.policy.idle, Recovery.dangerQuietMs = 0, 0
CharacterStat.STRESS, CharacterStat.UNHAPPINESS = "STRESS", "UNHAPPINESS"
local W = {}
G.install(T, W, SecondNatureStockMedia)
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

-- A survivor standing at (100, 100), the roaming origin unless a test moves it.
local function survivor(spec)
    spec = spec or {}
    Presence.policy.idle = 0
    local p = T.playerNew()
    T.now = T.now + 200000
    Presence.touch(p, T.now - 200000)
    p.noXP, p.sitting = true, false
    p.meditation, p.yoga = 0, {0, 0, 100}
    p.xpOf = {Fishing = 0, Trapping = 0}
    p.maxWeight = spec.maxWeight or 50
    p.square = W.square(spec.x or 100, spec.y or 100, 0)
    function p:getXp() return {getXP = function(_, which) return type(which) == "table" and p.xpOf[which.name] or p.xp end, getMultiplier = function() return 0.25 end} end
    function p:getMaxWeight() return self.maxWeight end
    function p:getInventoryWeight() return weight(self.inventory) end
    function p:getPrimaryHandItem() return self.primary end
    function p:getSecondaryHandItem() return self.secondary end
    function p:getCurrentSquare() return self:getSquare() end
    function p:isTimedActionInstant() return false end
    function p:getAlreadyReadPages() return 0 end
    function p:getPainEffect() return 0 end
    function p:getPainDelta() return 0 end
    function p:removeFromHands(item) if self.primary == item then self.primary = nil end if self.secondary == item then self.secondary = nil end end
    for _, name in ipairs({"SetVariable", "faceThisObject", "facePosition", "setMetabolicTarget", "playSound", "reportEvent"}) do p[name] = function() end end
    function p:isTurning() return false end
    function p:shouldBeTurning() return false end
    local square = p.square
    square.playSound = function() end
    p.inventory.Remove = function(self, item) T.remove(self, item) end
    p.inventory.containsID = function(self, id) for _, item in ipairs(self.items) do if item:getID() == id then return true end end return false end
    p.inventory.AddItem = function(self, what)
        local item = type(what) == "string" and G.item(T, what, {}) or what
        T.add(self, item)
        return item
    end
    return p
end

local function reset()
    files = {}
    IdleTraining.reload()
    W.distance, W.roll, W.size = nil, function() return 1 end, nil
    W.squares, W.traps, W.sent, W.maxCarried, W.walked, W.droppedHeavy = {}, {}, {}, 0, 0, 0
    W.clock, W.hours = 1000000000, 100
    W.unreachable, G.loaded = nil, 48
    T.client = false
    for index = #CTrapSystem.instance.sent, 1, -1 do CTrapSystem.instance.sent[index] = nil end
    W.sent = CTrapSystem.instance.sent
    require("SecondNature/Autopilot/Hauling").seen = nil
    require("SecondNature/Autopilot/FishingNets").seen = nil
end

local function start(p, spec)
    local ok, why = C.start(p, "plan", false, spec)
    assert(ok, why)
end
local function until_(p, done, limit)
    for _ = 1, limit or 400 do
        step(p)
        local a = head(p)
        if a and a.Type ~= "ISQueueActionsAction" then act(a) end
        if done() then return true end
    end
    return false
end
local function stopAll(p)
    C.stop(p)
    ISTimedActionQueue.clear(p)
    until_(p, function() return not Receipt.owed(p) and #C.loans(p) == 0 end, 400)
end
local function at(p, x, y) local square = p:getSquare(); return square:getX() == x and square:getY() == y end
local function entryOf(p) return C.status(p).plan and C.status(p).plan.entries[1] end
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
-- A schoolbag in the main inventory, its own container inside it (the outermost container is the survivor's).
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

-- Haul logs ------------------------------------------------------------------------------------------------------------------

test("haul: the logs inside the circle come to the origin's crate a load at a time, never past what the survivor can carry", function()
    reset()
    -- By hand: a log weighs 9; the survivor carries 1 (a bag) and can carry 20, so a load is two logs (19). Three logs lie 10
    -- tiles east, one 20 east; one lies 40 east, outside the 30-tile circle. The crate beside the origin holds 50, so the four
    -- logs inside the circle (36) go in it, in two loads.
    local p = survivor({maxWeight = 20})
    bag(p)
    local crate = G.crate(T, W, 101, 100, 50)
    for _ = 1, 3 do G.log(T, W, 110, 100) end
    G.log(T, W, 120, 100)
    G.log(T, W, 140, 100)
    start(p, "haul")
    assert(until_(p, function() return not C.status(p).plan end, 600), "the chore ended: " .. tostring(C.status(p).message))
    assert(count(crate, "Base.Log") == 4, "the four logs inside the circle are in the crate: " .. count(crate, "Base.Log"))
    assert(lying(140, 100, "Base.Log") == 1 and lying(110, 100, "Base.Log") == 0 and lying(120, 100, "Base.Log") == 0)
    assert(W.maxCarried <= 20 and W.maxCarried == 19, "a load of two logs, never past 20: " .. W.maxCarried)
    assert(count(p.inventory, "Base.Log") == 0 and at(p, 100, 100), "nothing carried, back on the origin")
    assert(card(p):find("Hauled 4 logs to the roaming origin.", 1, true), card(p))
    assert(card(p):find("the nearest log is 40 tiles from the roaming origin; the wander distance is 30", 1, true), card(p))
    assert(not Receipt.owed(p))
end)

test("haul: with no container the logs go on the origin's floor, at most 50 of weight to a square", function()
    reset()
    -- By hand: six logs (54) in one load (the survivor can carry 60); the origin's square takes five (45), the sixth goes beside it.
    local p = survivor({maxWeight = 60})
    for index = 1, 6 do G.log(T, W, 100 + index * 3, 105) end
    start(p, "haul")
    assert(until_(p, function() return not C.status(p).plan end, 600), tostring(C.status(p).message))
    assert(lying(100, 100, "Base.Log") == 5, "five on the origin's square: " .. lying(100, 100, "Base.Log"))
    local beside = 0
    for dx = -1, 1 do for dy = -1, 1 do if dx ~= 0 or dy ~= 0 then beside = beside + lying(100 + dx, 100 + dy, "Base.Log") end end end
    assert(beside == 1 and W.square(100, 100, 0):getTotalWeightOfItemsOnFloor() <= 50, "the sixth beside it")
end)

test("haul: a log that would take the survivor past what it can carry is left, and the reason says so", function()
    reset()
    -- By hand: carrying 15 of 20, a log (9) would make 24.
    local p = survivor({maxWeight = 20})
    T.add(p.inventory, G.item(T, "Base.Brick", {weight = 15}))
    G.log(T, W, 110, 100)
    start(p, "haul")
    assert(until_(p, function() return not C.status(p).plan end, 200), tostring(C.status(p).message))
    assert(lying(110, 100, "Base.Log") == 1 and W.maxCarried == 0, "nothing was picked up")
    assert(card(p):find("would take the survivor past what it can carry (15.0 of 20)", 1, true), card(p))
end)

test("haul: a stop while carrying puts the logs down at the survivor's feet; nothing is lost, nothing stays owed", function()
    reset()
    local p = survivor({maxWeight = 50})
    G.log(T, W, 110, 100)
    G.log(T, W, 110, 100)
    start(p, "haul")
    assert(until_(p, function() return count(p.inventory, "Base.Log") == 2 end, 200), "it picked up both logs")
    local here = p:getSquare()
    stopAll(p)
    assert(count(p.inventory, "Base.Log") == 0 and lying(here:getX(), here:getY(), "Base.Log") == 2, "both logs lie where the survivor stood")
    assert(not Receipt.owed(p))
end)

test("haul: the wander distance bounds the circle, and the logs outside it are reported with it", function()
    reset()
    W.distance = 10
    local p = survivor()
    G.log(T, W, 115, 100)
    local ok, why = C.check(p, "haul")
    assert(not ok and why == "No logs inside the roaming area: the nearest log is 15 tiles from the roaming origin; the wander distance is 10", tostring(why))
    W.distance, T.now = 20, T.now + 3000
    assert(C.check(p, "haul"), "at 20 tiles it is inside")
end)

-- The roaming origin --------------------------------------------------------------------------------------------------------

test("origin: Set roaming origin here moves the circle for the plan running now; Roam from where the plan starts puts it back", function()
    reset()
    W.distance = 10
    local p = survivor({maxWeight = 50})
    -- A log 8 tiles from the start keeps the plan going; one 35 east is outside until the origin moves to (130, 100).
    G.log(T, W, 108, 100)
    G.log(T, W, 135, 100)
    start(p, "haul")
    C.setRoamOrigin(p, W.square(130, 100, 0))
    assert(C.roamChosen(p))
    assert(until_(p, function() return lying(130, 100, "Base.Log") >= 1 end, 400), "the far log came to the new origin")
    assert(lying(108, 100, "Base.Log") == 1, "the log near the start is outside the new circle")
    C.resetRoamOrigin(p)
    assert(not C.roamChosen(p))
    assert(until_(p, function() return not C.status(p).plan end, 400), tostring(C.status(p).message))
    assert(lying(100, 100, "Base.Log") == 1 and at(p, 100, 100), "back to the start: the near log came home, and so did the survivor")
end)

test("origin: a later plan starting within the wander distance of the chosen origin roams from it; one farther away from where it starts", function()
    reset()
    W.distance = 10
    local p = survivor()
    C.setRoamOrigin(p, W.square(105, 100, 0))
    G.log(T, W, 112, 100)
    start(p, "haul")
    assert(until_(p, function() return not C.status(p).plan end, 400))
    assert(lying(105, 100, "Base.Log") == 1, "the chosen origin, 5 tiles away, was used")
    reset()
    W.distance = 10
    local q = survivor({x = 200})
    q.data.SecondNatureRoam = p.data.SecondNatureRoam
    G.log(T, W, 205, 100)
    start(q, "haul")
    assert(until_(q, function() return not C.status(q).plan end, 400))
    assert(lying(200, 100, "Base.Log") == 1, "100 tiles from the chosen origin: the plan's own start")
end)

test("origin: a need calls the survivor home before care, from the middle of a round", function()
    reset()
    local p = survivor({maxWeight = 50})
    for _ = 1, 2 do G.log(T, W, 110, 100) end
    G.log(T, W, 118, 100)
    start(p, "haul")
    assert(until_(p, function() return count(p.inventory, "Base.Log") == 2 end, 200), "out picking up")
    assert(not at(p, 100, 100))
    -- Critically thirsty with nothing to drink: the walk home comes before anything else.
    p.values.THIRST = 0.95
    local walked = false
    for _ = 1, 20 do
        step(p)
        local a = head(p)
        if a and a.Type == "ISWalkToTimedAction" and a.square and a.square:getX() == 100 and a.square:getY() == 100 then walked = true end
        if a then act(a) end
        if at(p, 100, 100) then break end
    end
    assert(walked and at(p, 100, 100), "it walked back to the origin")
    stopAll(p)
end)

test("origin: out on a round, the shelter's origin is the roaming origin; after danger the survivor walks home before going on", function()
    reset()
    local p = survivor({maxWeight = 50})
    for _ = 1, 2 do G.log(T, W, 110, 100) end
    G.log(T, W, 118, 100)
    start(p, "haul")
    assert(until_(p, function() return count(p.inventory, "Base.Log") == 2 end, 200), "out picking up")
    local state = C.stateFor(p)
    assert(Shelter.origin(state).x == 100 and Shelter.origin(state).y == 100 and Shelter.origin(state).z == 0, "Hide first would shelter from the roaming origin")
    -- A zombie in view while the player is away, with "Keep still only": the survivor keeps still, and the round is over.
    Options.dangerAway = function() return "still" end
    p.zombies = 1
    for _ = 1, 5 do
        step(p)
        local a = head(p)
        if a then act(a) end
    end
    assert(state.plan.out == nil, "the round ended with the danger")
    p.zombies = 0
    Options.dangerAway = nil
    local home
    for _ = 1, 200 do
        step(p)
        local a = head(p)
        if a then
            if a.Type == "ISWalkToTimedAction" and a.square and a.square:getX() == 100 and a.square:getY() == 100 then home = true end
            if a.Type == "ISGrabItemAction" and not home then error("it went on picking up before walking home") end
            act(a)
        end
        if home and at(p, 100, 100) then break end
    end
    assert(home and at(p, 100, 100), "home first")
    stopAll(p)
end)

-- Fishing nets ---------------------------------------------------------------------------------------------------------------

local function netSquare(x, y) return W.square(x, y, 0) end
local function netAt(x, y)
    for _, object in ipairs(netSquare(x, y).objects) do if object:getName() == "FishingNet" then return object end end
end

test("nets: a net whose shore is inside the circle is checked once the hour has passed and baited with chum; one outside is left", function()
    reset()
    -- Water in a column at x = 115 (shore at 114) and at x = 140 (shore at 139, outside the 30-tile circle). Checked 3 hours
    -- ago, no catch (the roll never lands on 0): 1 Fishing XP for the check. The chum's hunger -0.1 makes bait 10.
    local p = survivor()
    G.water(W, 115, 95, 105)
    G.water(W, 140, 95, 105)
    local near = G.net(W, 115, 100, 3, nil)
    local far = G.net(W, 140, 100, 3, nil)
    local farStamp = netSquare(140, 100).data.fishingNetTS
    T.add(p.inventory, G.food(T, "Base.Chum", -0.1))
    start(p, "nets")
    assert(until_(p, function() return not C.status(p).plan end, 400), tostring(C.status(p).message))
    assert(netSquare(115, 100).data.fishingNetTS == W.clock and netSquare(115, 100).data.fishingNetBait == 10, "checked now and baited")
    assert(netSquare(140, 100).data.fishingNetTS == farStamp and netSquare(140, 100).data.fishingNetBait == nil, "the far net untouched")
    assert(p.xpOf.Fishing == 1, "a check pays 1: " .. p.xpOf.Fishing)
    assert(count(p.inventory, "Base.Chum") == 0 and at(p, 100, 100), "the chum is in the net; the survivor is home")
    assert(card(p):find("Tended 1 fishing net.", 1, true), card(p))
    assert(near and far)
end)

test("nets: a net checked less than an hour ago waits; a catch pays one more XP", function()
    reset()
    local p = survivor()
    G.water(W, 110, 98, 102)
    G.net(W, 110, 100, 0, 50)
    local ok, why = C.check(p, "nets")
    assert(not ok and why:find("checked within the hour", 1, true), "nothing to do within the hour: " .. tostring(why))
    reset()
    -- Every roll lands on 0: two hours give two catches, and the check pays 1 + 1.
    W.roll = function() return 0 end
    local q = survivor()
    G.water(W, 110, 98, 102)
    G.net(W, 110, 100, 2, 50)
    start(q, "nets")
    assert(until_(q, function() return not C.status(q).plan end, 400))
    assert(q.xpOf.Fishing == 2 and count(q.inventory, "Base.Crayfish") + count(q.inventory, "Base.BaitFish") >= 2, "two catches, 2 XP: " .. q.xpOf.Fishing)
end)

test("nets: nets carried beyond the last five are placed in the water by the circle; five stay", function()
    reset()
    local p = survivor()
    G.water(W, 110, 95, 105)
    for _ = 1, 7 do T.add(p.inventory, G.item(T, "Base.FishingNet", {weight = 1})) end
    start(p, "nets")
    assert(until_(p, function() return not C.status(p).plan end, 400), tostring(C.status(p).message))
    local placed = 0
    for y = 95, 105 do if netAt(110, y) then placed = placed + 1 end end
    assert(placed == 2 and count(p.inventory, "Base.FishingNet") == 5, "two placed, five kept: " .. placed)
end)

test("nets: with no water inside the circle the row says how far the nearest water is", function()
    reset()
    local p = survivor()
    G.water(W, 144, 99, 101)
    local ok, why = C.check(p, "nets")
    assert(not ok and why == "No water inside the roaming area: the nearest water is 44 tiles from the roaming origin; the wander distance is 30", tostring(why))
end)

test("nets: chum fetched from a bag goes back to it when the job is stopped before it is used", function()
    reset()
    local p = survivor()
    local inner = bag(p)
    G.water(W, 120, 98, 102)
    G.net(W, 120, 100, 0, nil)
    local chum = T.add(inner, G.food(T, "Base.Chum", -0.1))
    start(p, "nets")
    assert(until_(p, function() return chum:getContainer() == p.inventory end, 100), "the chum was brought out")
    stopAll(p)
    assert(chum:getContainer() == inner and netSquare(120, 100).data.fishingNetBait == nil, "back in the bag, unused")
end)

-- Trap rounds ----------------------------------------------------------------------------------------------------------------

test("traps: the survivor's own traps give up their catch and are baited with the best spare bait; another player's are left", function()
    reset()
    -- By hand from TrapDefinition: a box trap's best bait among those carried is the carrot (rabbit 30 + 45 = 75) over the apple
    -- (squirrel 25 + 40 = 65). Six of each are carried, so one of each is spare. The squirrel caught (size 30 here) pays 30 / 3 = 10.
    W.size = 30
    local p = survivor()
    local squirrel
    for _, animal in ipairs(TrapAnimals) do if animal.type == "squirrel" then squirrel = animal end end
    local mine = G.trap(T, W, {x = 106, y = 100, player = p:getUsername(), animal = squirrel})
    local theirs = G.trap(T, W, {x = 108, y = 100, player = "someone else", animal = squirrel})
    for _ = 1, 6 do T.add(p.inventory, G.food(T, "Base.Carrots", -0.1)) end
    for _ = 1, 6 do T.add(p.inventory, G.food(T, "Base.Apple", -0.1)) end
    start(p, "traps")
    assert(until_(p, function() return not C.status(p).plan end, 400), tostring(C.status(p).message))
    assert(mine.animal.type == nil and mine.bait == "Base.Carrots", "emptied and baited with a carrot: " .. tostring(mine.bait))
    assert(theirs.animal.type == "squirrel" and theirs.bait == nil, "the other player's trap untouched")
    assert(p.xpOf.Trapping == 10, "the catch paid " .. p.xpOf.Trapping)
    assert(count(p.inventory, "Base.DeadSquirrel") == 1 and count(p.inventory, "Base.Carrots") == 6, "the catch is carried; the carrot is only bitten into")
    assert(W.droppedHeavy == 1, "the hands were cleared before the check, as the stock menu does")
    -- Every trap is within 48 tiles of the origin: the game rolls no catch while the survivor waits there, and the card says so.
    assert(card(p):find("stays in the ground the game keeps loaded while the survivor waits at its origin", 1, true), card(p))
end)

test("traps: on a client the server is asked to clear the hands, as the stock menu does", function()
    reset()
    T.client = true
    local p = survivor()
    local squirrel
    for _, animal in ipairs(TrapAnimals) do if animal.type == "squirrel" then squirrel = animal end end
    G.trap(T, W, {x = 106, y = 100, player = p:getUsername(), animal = squirrel})
    start(p, "traps")
    assert(until_(p, function() return #W.sent > 0 end, 100))
    assert(W.sent[1].command == "checkTrap" and W.sent[1].x == 106 and W.droppedHeavy == 0)
    stopAll(p)
    T.client = false
end)

test("traps: a trap beyond the loaded ground is visited, then the survivor waits at the origin for the next round", function()
    reset()
    -- By hand: with a 75-tile circle a trap 60 tiles east is out of the 48 tiles the origin keeps loaded. The round walks to it
    -- (empty, baited), comes home and waits 6 game hours.
    W.distance = 75
    local p = survivor()
    local far = G.trap(T, W, {x = 160, y = 100, player = p:getUsername(), bait = "Base.Carrots"})
    start(p, "traps")
    assert(until_(p, function() return entryOf(p) and entryOf(p).status == "waiting" and at(p, 100, 100) end, 400),
        "it went out and came back to wait: " .. tostring(entryOf(p) and entryOf(p).reason))
    assert(W.walked >= 2, "it walked out and back")
    assert(entryOf(p).reason == "Waiting at the roaming origin for catches: 1 trap is out of the loaded ground around it; the next round in about 6 game hours",
        entryOf(p).reason)
    -- Six game hours on, with a catch: the next round takes it out.
    W.hours = W.hours + 6
    local rabbit
    for _, animal in ipairs(TrapAnimals) do if animal.type == "rabbit" then rabbit = animal end end
    far.animal = {type = "rabbit", item = "Base.DeadRabbit", minSize = 30}
    assert(until_(p, function() return far.animal.type == nil end, 400), "the second round emptied it")
    assert(rabbit)
    stopAll(p)
end)

test("traps: with no trap of the survivor's inside the circle the row says how far the nearest is", function()
    reset()
    local p = survivor()
    G.trap(T, W, {x = 145, y = 100, player = p:getUsername(), bait = "Base.Carrots"})
    local ok, why = C.check(p, "traps")
    assert(not ok and why == "No trap of yours inside the roaming area: the nearest trap is 45 tiles from the roaming origin; the wander distance is 30", tostring(why))
end)

-- The review round's cases ----------------------------------------------------------------------------------------------------

test("an unreachable log is left after its walk fails twice, and the reachable ones are still hauled", function()
    reset()
    -- The nearer square cannot be walked to (the stock walk stops itself when it starts); the farther one can.
    local p = survivor({maxWeight = 50})
    W.unreachable = {["105:100"] = true}
    G.log(T, W, 105, 100)
    G.log(T, W, 112, 100)
    start(p, "haul")
    assert(until_(p, function() return not C.status(p).plan end, 600), tostring(C.status(p).message))
    assert(lying(112, 100, "Base.Log") == 0 and lying(105, 100, "Base.Log") == 1, "the reachable log came home, the other stayed")
    assert(card(p):find("Hauled 1 log to the roaming origin.", 1, true) and card(p):find("could not be reached", 1, true), card(p))
end)

test("an unreachable net is left after its path fails twice, and the reachable one is checked", function()
    reset()
    local p = survivor()
    G.water(W, 105, 99, 101)
    G.water(W, 115, 99, 101)
    G.net(W, 105, 100, 3, 50)
    G.net(W, 115, 100, 3, 50)
    -- The near net's shore (west of the water) cannot be reached.
    for y = 95, 105 do W.unreachable = W.unreachable or {}; W.unreachable["104:" .. y] = true end
    start(p, "nets")
    assert(until_(p, function() return not C.status(p).plan end, 600), tostring(C.status(p).message))
    assert(W.square(115, 100, 0).data.fishingNetTS == W.clock, "the reachable net was checked")
    assert(W.square(105, 100, 0).data.fishingNetTS ~= W.clock, "the other was left")
end)

test("a breaking net keeps the chum: the bait is not put into the water where the net was", function()
    reset()
    -- Every roll lands on 0: a net left 16 hours breaks when it is checked (FishingNet.lua: hours > 15 and ZombRand(5) == 0).
    W.roll = function() return 0 end
    local p = survivor()
    G.water(W, 110, 98, 102)
    G.net(W, 110, 100, 16, nil)
    T.add(p.inventory, G.food(T, "Base.Chum", -0.1))
    start(p, "nets")
    assert(until_(p, function() return not C.status(p).plan end, 400), tostring(C.status(p).message))
    assert(count(p.inventory, "Base.BrokenFishingNet") == 1 and count(p.inventory, "Base.Chum") == 1, "the net broke, the chum is still carried")
    assert(W.square(110, 100, 0).data.fishingNetBait == nil)
end)

test("after a fresh login a far trap with no owner sent yet is walked to, and emptied once it shows as the survivor's", function()
    reset()
    W.distance = 75
    local p = survivor()
    local rabbit = {type = "rabbit", item = "Base.DeadRabbit", minSize = 30}
    local mine = G.trap(T, W, {x = 165, y = 100, player = p:getUsername(), animal = rabbit, hidden = true})
    local theirs = G.trap(T, W, {x = 100, y = 165, player = "someone else", animal = {type = "rabbit", item = "Base.DeadRabbit", minSize = 30}, hidden = true})
    assert(C.check(p, "traps"), "a far trap with no owner yet is a trap to see to")
    start(p, "traps")
    assert(until_(p, function() return mine.animal.type == nil end, 600), "its own trap was emptied")
    assert(until_(p, function() return entryOf(p) and entryOf(p).status == "waiting" and at(p, 100, 100) end, 600), "and it waits at home")
    assert(theirs.animal.type == "rabbit", "someone else's trap, once its owner showed, was left as it was")
    assert(p.data.SecondNatureTraps["165:100:0"] == true and p.data.SecondNatureTraps["100:165:0"] == false, "both owners are remembered")
    stopAll(p)
end)

test("a trap that stays loaded from the origin (a larger screen keeps more loaded) ends the chore with the reason, with no promise of a round", function()
    reset()
    W.distance, G.loaded = 75, 76
    local p = survivor()
    G.trap(T, W, {x = 160, y = 100, player = p:getUsername(), bait = "Base.Carrots"})
    local ok, why = C.check(p, "traps")
    G.loaded = 48
    assert(not ok and why:find("stays in the ground the game keeps loaded", 1, true), tostring(why))
end)

test("a plan that starts far from the chosen origin leaves the choice for the next plan that starts near it", function()
    reset()
    W.distance = 10
    local p = survivor()
    C.setRoamOrigin(p, W.square(105, 100, 0))
    p.square = W.square(160, 100, 0)
    G.log(T, W, 165, 100)
    start(p, "haul")
    assert(until_(p, function() return not C.status(p).plan end, 400))
    assert(lying(160, 100, "Base.Log") == 1, "the far plan hauled to its own start")
    C.stop(p)
    p.square = W.square(101, 100, 0)
    G.log(T, W, 112, 100)
    T.now = T.now + 5000
    start(p, "haul")
    assert(until_(p, function() return not C.status(p).plan end, 400))
    assert(lying(105, 100, "Base.Log") == 1, "the next plan near the choice used it")
end)

test("moving the origin while a log is carried home takes the log to the new origin", function()
    reset()
    W.distance = 30
    local p = survivor({maxWeight = 50})
    G.log(T, W, 110, 100)
    start(p, "haul")
    assert(until_(p, function() return count(p.inventory, "Base.Log") == 1 end, 200), "carrying it")
    C.setRoamOrigin(p, W.square(120, 100, 0))
    assert(until_(p, function() return not C.status(p).plan end, 400), tostring(C.status(p).message))
    assert(lying(120, 100, "Base.Log") == 1 and lying(100, 100, "Base.Log") == 0, "the log went to the new origin")
end)

test("logs and water 25 tiles out with a 10-tile circle are reported with their distance", function()
    reset()
    W.distance = 10
    local p = survivor()
    G.log(T, W, 125, 100)
    G.water(W, 100, 125, 126)
    local ok, why = C.check(p, "haul")
    assert(not ok and why:find("the nearest log is 25 tiles from the roaming origin; the wander distance is 10", 1, true), tostring(why))
    ok, why = C.check(p, "nets")
    assert(not ok and why:find("the nearest water is 25 tiles from the roaming origin; the wander distance is 10", 1, true), tostring(why))
end)

test("Set roaming origin here on a crate puts the origin beside it, and the logs go into that crate", function()
    reset()
    local p = survivor({maxWeight = 50})
    local crate = G.crate(T, W, 103, 100, 50)
    G.log(T, W, 112, 100)
    start(p, "haul")
    assert(C.setRoamOrigin(p, W.square(103, 100, 0)), "the click on the crate was taken")
    assert(until_(p, function() return not C.status(p).plan end, 400), tostring(C.status(p).message))
    assert(count(crate, "Base.Log") == 1, "the log is in the crate")
    local here = p:getSquare()
    assert(not (here:getX() == 103 and here:getY() == 100), "the survivor stands beside the crate, not on it")
end)

test("logs in someone else's safehouse are left alone", function()
    reset()
    T.client = true
    SafeHouse = {isSafehouseAllowInteract = function(square) return not square.safe end, isSafehouseAllowLoot = function(square) return not square.safe end}
    local p = survivor({maxWeight = 50})
    W.square(110, 100, 0).safe = true
    G.log(T, W, 110, 100)
    G.log(T, W, 112, 100)
    start(p, "haul")
    assert(until_(p, function() return not C.status(p).plan end, 400), tostring(C.status(p).message))
    assert(lying(110, 100, "Base.Log") == 1 and lying(112, 100, "Base.Log") == 0, "only the log outside the safehouse came home")
    T.client, SafeHouse = false, nil
end)

print("PASS " .. passes .. " roaming cases")
