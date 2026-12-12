-- Mechanics and generator repair as plan entries, end to end: the real Controller, Recovery, Runner, Registry entries, Receipt,
-- Saved and VehicleWork over the contract doubles. The car, its parts, the player's record of what it worked and the generator
-- are tests/autopilot/vehicle_game.lua's doubles; with the game's media directory given (tests/autopilot/stock_mechanics.lua) the same scenarios
-- run on the installed Vehicles.lua, ISVehiclePartMenu.lua and the installed install, uninstall, repair and switch actions.
-- Every expectation is worked out by hand from the game's scripts and bytecode (see vehicle_game.lua), never read back from the code
-- under test.
SecondNatureContractHarnessOnly = true
if loadTest then loadTest("autopilot/contracts.lua") else assert(loadfile("tests/autopilot/contracts.lua"))() end
SecondNatureContractHarnessOnly = nil
local G = loadTest and loadTest("autopilot/vehicle_game.lua") or assert(loadfile("tests/autopilot/vehicle_game.lua"))()
local T, C, Q = SecondNatureTest, SecondNatureTest.controller, ISTimedActionQueue
local Options = require "SecondNature/Autopilot/Options"
local Presence = SecondNatureTest.presence
local Recovery = require "SecondNature/Autopilot/Recovery"
local Receipt = require "SecondNature/Autopilot/Receipt"
local Registry = require "SecondNature/Autopilot/Registry"
local IdleTraining = require "SecondNature/Autopilot/IdleTraining"
local VehicleWork = require "SecondNature/Autopilot/VehicleWork"

Options.practiceCare = function() return false end
Options.strictRecoveryTier = function() return false end
-- The Mechanics settings (0.32.0), at the defaults the user asked for: 100%, broken parts left on, no repair first.
local settings = {chance = 100, keepBroken = true, repairFirst = false}
Options.minChance = function() return settings.chance end
Options.keepBroken = function() return settings.keepBroken end
Options.repairFirst = function() return settings.repairFirst end
function getGameSpeed() return 1 end
Presence.policy.idle, Recovery.dangerQuietMs = 0, 0
CharacterStat.STRESS, CharacterStat.UNHAPPINESS = "STRESS", "UNHAPPINESS"
local W = {cars = {}}
G.install(T, W, SecondNatureStockMedia)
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

-- The loaded cars, as the game's cell lists them.
local cellOf = getCell
function getCell()
    local cell = cellOf()
    cell.getVehicles = function()
        return {iterator = function()
            local index = 0
            return {hasNext = function() return index < #W.cars end, next = function() index = index + 1; return W.cars[index] end}
        end}
    end
    return cell
end
-- Other players, as the game lists those loaded on a client.
function getOnlinePlayers() return T.list(W.others or {}) end

-- The world -----------------------------------------------------------------------------------------------------------------
local function head(p) return Q.getTimedActionQueue(p).queue[1] end
local function step(p, ms) T.now = T.now + (ms or 1000); C.update(p) end
-- The game runs complete() where the work is done and perform() to leave the queue.
local function act(a)
    if a.isValid and a:isValid() == false then a:stop() return end
    if a.complete then a:complete() end
    a:perform()
end

local function survivor(spec)
    spec = spec or {}
    Presence.policy.idle = 0
    local p = T.playerNew()
    T.now = T.now + 200000
    Presence.touch(p, T.now - 200000)
    p.noXP, p.sitting = true, false
    p.meditation, p.yoga = 0, {0, 0, 100}
    p.level, p.electrical, p.xpOf = spec.level or 0, spec.electrical or 0, {Mechanics = 0, Electricity = 0}
    local levelOf = p.getPerkLevel
    function p:getPerkLevel(which)
        if which == Perks.Mechanics then return self.level end
        if which == Perks.Electricity then return self.electrical end
        return levelOf(self, which)
    end
    function p:getXp()
        return {getXP = function(_, which) return type(which) == "table" and p.xpOf[which.name] or p.xp end, getMultiplier = function() return 0.25 end}
    end
    function p:getPrimaryHandItem() return self.primary end
    function p:getSecondaryHandItem() return self.secondary end
    function p:getAlreadyReadPages() return 0 end
    function p:getPainEffect() return 0 end
    function p:getPainDelta() return 0 end
    G.equip(T, W, p)
    return p
end

local function count(container, fullType)
    local n = 0
    for _, item in ipairs(container.items) do if item.fullType == fullType then n = n + 1 end end
    return n
end
local function contents(container)
    local list = {}
    for _, item in ipairs(container.items) do list[#list + 1] = item.fullType .. "#" .. item.id end
    table.sort(list)
    return table.concat(list, ",")
end

-- The usual kit, in the main inventory or in a bag.
local function kit(container)
    return {jack = G.tool(T, container, "Jack", "Base.Jack", {}), lug = G.tool(T, container, "Lug wrench", "Base.LugWrench", {["base:lugwrench"] = true}),
        wrench = G.tool(T, container, "Wrench", "Base.Wrench", {["base:wrench"] = true}),
        driver = G.tool(T, container, "Screwdriver", "Base.Screwdriver", {["base:screwdriver"] = true})}
end

-- A survivor at a Mechanics level with the kit, a car designated, nothing else.
local function fixture(spec)
    spec = spec or {}
    local p = survivor(spec)
    W.cars, W.others, W.dropped, W.attempted, W.awards, W.floor = {}, nil, nil, {}, nil, {}
    local car = G.car(T, W, spec.car or {})
    W.cars[1] = car
    p.square = T.square(car.x - 1, car.y, 0)
    T.loadSquare(p, p.square)
    local w = {car = car}
    if spec.bag then w.bag, w.inner = nil, nil end
    w.kit = kit(p.inventory)
    VehicleWork.designate(p, car)
    return p, w
end

local function reset()
    files = {}
    IdleTraining.reload()
    VehicleWork.seen = nil
    T.client = false
    W.clock = 1000000000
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
local function entryOf(p) return C.status(p).plan and C.status(p).plan.entries[1] end
-- The plan is waiting with nothing it may do: the reason it gave.
local function waiting(p)
    local entry = entryOf(p)
    return entry and entry.status == "waiting" and entry.reason or nil
end
local function allOn(car)
    for _, id in ipairs(G.order) do
        if car.parts[id] and not car.parts[id]:getInventoryItem() then return false, id end
    end
    return true
end
local function attempted(kind)
    local seen, list = {}, {}
    for _, row in ipairs(W.attempted) do
        if row.kind == kind and not seen[row.part] then seen[row.part] = true; list[#list + 1] = row.part end
    end
    table.sort(list)
    return list
end
local function joined(list) return table.concat(list, ",") end
local function required(id)
    local skills = G.parts[id].install.skills
    return skills and tonumber(skills:match("Mechanics:(%d+)")) or nil
end

-- Mechanics ------------------------------------------------------------------------------------------------------------------

-- By hand from the templates: the Mechanics level each part asks for (none for the battery and the headlight), and so the first
-- level at which its chance is 100%: Tyre 1, Brake and Suspension 3, Hood 3, Door 4, Fuel tank 5, Muffler 5.
local expected = {
    [0] = {"Battery", "HeadlightLeft"},
    [1] = {"Battery", "HeadlightLeft", "TireFrontLeft"},
    [2] = {"Battery", "HeadlightLeft", "TireFrontLeft"},
    [3] = {"Battery", "BrakeFrontLeft", "EngineDoor", "HeadlightLeft", "SuspensionFrontLeft", "TireFrontLeft"},
    [4] = {"Battery", "BrakeFrontLeft", "DoorFrontLeft", "EngineDoor", "HeadlightLeft", "SuspensionFrontLeft", "TireFrontLeft"},
    [5] = {"Battery", "BrakeFrontLeft", "DoorFrontLeft", "EngineDoor", "GasTank", "HeadlightLeft", "Muffler", "SuspensionFrontLeft", "TireFrontLeft"},
    [9] = {"Battery", "BrakeFrontLeft", "DoorFrontLeft", "EngineDoor", "GasTank", "HeadlightLeft", "Muffler", "SuspensionFrontLeft", "TireFrontLeft"},
}
-- Raw XP for the first pass at each level: each part pays its award once off and once on (G.award, by hand: 2 with no skill or
-- skill 1, 4 at 2 to 3, 6 at 4 and up), so Battery 4, Headlight 4, Tyre 4, Brake 8, Suspension 8, Hood 8, Door 12, Fuel tank 12, Muffler 12.
local xpAt = {[0] = 8, [1] = 12, [2] = 12, [3] = 36, [4] = 48, [5] = 72, [9] = 72}

test("the game's own chance: 100% from the part's level, 65% one level short, 50% two short, never below 0", function()
    assert(G.chance(1, 0) == 65 and G.chance(1, 1) == 100 and G.chance(3, 2) == 65 and G.chance(3, 1) == 50 and G.chance(3, 0) == 35)
    assert(G.chance(5, 4) == 65 and G.chance(5, 0) == 5 and G.chance(7, 0) == 0 and G.chance(7, 7) == 100)
end)

for _, level in ipairs({0, 1, 2, 3, 4, 5, 9}) do
    test("at Mechanics " .. level .. " only parts that cannot fail are attempted, each is put back, and the XP is each part's award once", function()
        reset()
        local p, w = fixture({level = level})
        local before = contents(p.inventory)
        start(p, "mechanics")
        assert(until_(p, function() return waiting(p) ~= nil and waiting(p):find("24 game hours", 1, true) end, 600),
            "it worked through the car and said why it stopped: " .. tostring(waiting(p)) .. " " .. tostring(C.status(p).message))
        local off, on = attempted("ISUninstallVehiclePart"), attempted("ISInstallVehiclePart")
        assert(joined(off) == joined(expected[level]), "uninstalled: " .. joined(off))
        assert(joined(on) == joined(expected[level]), "installed: " .. joined(on))
        for _, row in ipairs(W.attempted) do
            assert(G.chance(required(row.part) or 0, level) == 100, row.part .. " has a 100% chance at level " .. level)
        end
        assert(allOn(w.car), "every part is back on the car")
        assert(p.xpOf.Mechanics == xpAt[level], "XP " .. p.xpOf.Mechanics .. " expected " .. xpAt[level])
        stopAll(p)
        assert(contents(p.inventory) == before and not Receipt.owed(p), "the survivor carries what it carried")
        assert(W.dropped == nil, "nothing was left on the ground")
    end)
end


-- A run to the end of what the car can pay now.
local function worked(p)
    assert(until_(p, function() local reason = waiting(p); return reason ~= nil and reason:find("24 game hours", 1, true) ~= nil end, 600),
        "it worked through the car: " .. tostring(waiting(p)) .. " " .. tostring(C.status(p).message))
end

test("each part pays once in 24 game hours: nothing is worked again before the day is out, and everything is again after it", function()
    reset()
    local p, w = fixture({level = 3})
    start(p, "mechanics")
    worked(p)
    local first, tries = p.xpOf.Mechanics, #W.attempted
    assert(first == xpAt[3], "the first pass paid " .. first)
    -- The game keeps a record as old as the work: at exactly a day the parts are still counted worked (it drops them past it).
    W.clock = 1000000000 + 86400000
    for _ = 1, 10 do step(p) end
    assert(#W.attempted == tries and p.xpOf.Mechanics == first, "a whole day to the millisecond is not yet a new day")
    W.clock = 1000000000 + 86400001
    assert(until_(p, function() return p.xpOf.Mechanics >= 2 * first end, 600), "a millisecond past the day every part pays again: " .. p.xpOf.Mechanics)
    worked(p)
    assert(p.xpOf.Mechanics == 2 * first and allOn(w.car), "the same parts paid again, once, and are back on the car")
    stopAll(p)
end)

test("a spare part is a new part: the game's record is by part item, so it pays when the item is new", function()
    reset()
    local p, w = fixture({level = 1, car = {parts = {"TireFrontLeft", "BrakeFrontLeft", "SuspensionFrontLeft"}}})
    start(p, "mechanics")
    worked(p)
    assert(p.xpOf.Mechanics == 4, "the one tyre it may work paid its off and on: " .. p.xpOf.Mechanics)
    -- The tyre is swapped for another item (a spare put on by hand): another item id, so the record does not hold it.
    local tire = w.car.parts.TireFrontLeft
    tire:setInventoryItem(nil)
    local spare = T.item("InventoryItem", {fullType = "Base.NormalTire2", name = "Spare tyre", conditionNow = 80, weight = 8})
    function spare:getCondition() return self.conditionNow end
    function spare:getActualWeight() return self.weight end
    function spare:getTags() return {toArray = function() return {} end} end
    function spare:setJobType() end
    function spare:setJobDelta() end
    function spare:setItemCapacity() end
    tire:setInventoryItem(spare)
    assert(until_(p, function() return p.xpOf.Mechanics >= 8 end, 600), "the new item paid: " .. p.xpOf.Mechanics)
    stopAll(p)
    assert(tire:getInventoryItem() == spare, "the spare is the part that is on the car")
end)

test("on a client the game's record stays empty and the server pays: the survivor's own mirror keeps it from working the same parts again, across a load", function()
    reset()
    T.client = true
    local p, w = fixture({level = 3})
    start(p, "mechanics")
    worked(p)
    local first, tries = p.xpOf.Mechanics, #W.attempted
    assert(first == xpAt[3], "the server paid the first pass: " .. first)
    local keys = 0
    for _ in pairs(p.mech) do keys = keys + 1 end
    assert(keys == 0, "a client's own record is empty, as the game leaves it")
    assert(p:getMechanicsItem(VehicleWork.keyOf(w.car.parts.Battery:getInventoryItem(), w.car, "0")) == nil)
    stopAll(p)
    -- Loaded again (a fresh survivor, the file Saved keeps and the same car): the parts are still counted worked.
    local saved = {}
    for key, value in pairs(p:getModData().SecondNatureMechanics.keys) do saved[key] = value end
    local after = survivor({level = 3})
    after.inventory = p.inventory
    after.xpOf = p.xpOf
    after.mech, after.server = {}, p.server
    after.inventoryPage = p.inventoryPage
    T.player = after
    after.data.SecondNatureMechanics = {car = p:getModData().SecondNatureMechanics.car, keys = saved}
    VehicleWork.seen = nil
    start(after, "mechanics")
    for _ = 1, 20 do step(after) end
    assert(#W.attempted == tries and after.xpOf.Mechanics == first, "nothing was worked again: the mirror said so")
    assert(waiting(after) and waiting(after):find("24 game hours", 1, true), tostring(waiting(after)))
    -- A day later the server would pay again, and so does the survivor work again.
    W.clock = W.clock + 86400001
    assert(until_(after, function() return after.xpOf.Mechanics >= 2 * first end, 600), "a day later the parts pay again")
    stopAll(after)
    T.client = false
end)

test("a part with no room for it in the main inventory is not taken off, and says so", function()
    reset()
    local p, w = fixture({level = 1})
    p.inventory.full = true
    start(p, "mechanics")
    for _ = 1, 20 do step(p) end
    assert(waiting(p) == "The survivor cannot carry the part: no room for it, or it would overload them, even with a bag set down.", tostring(waiting(p)))
    assert(#W.attempted == 0 and allOn(w.car) and W.dropped == nil, "nothing came off")
    stopAll(p)
end)

test("a part that would carry the survivor past what they can carry is not taken off: the game hurts one who is overloaded", function()
    reset()
    -- By hand: the kit is four tools of 1 each, the tyre weighs 8, the battery 6 and the headlight 1. At a limit of 10 the tyre (12) is too
    -- much, the battery (10) just fits.
    local p, w = fixture({level = 1})
    p.maxWeight = 10
    start(p, "mechanics")
    assert(until_(p, function() return waiting(p) == "The survivor cannot carry the part: no room for it, or it would overload them, even with a bag set down." and #W.attempted >= 4 end, 600), "it worked what it could carry: " .. tostring(waiting(p)))
    assert(joined(attempted("ISUninstallVehiclePart")) == "Battery,HeadlightLeft", joined(attempted("ISUninstallVehiclePart")))
    stopAll(p)
    reset()
    p, w = fixture({level = 1})
    p.maxWeight = 9
    start(p, "mechanics")
    assert(until_(p, function() return waiting(p) == "The survivor cannot carry the part: no room for it, or it would overload them, even with a bag set down." and #W.attempted >= 2 end, 600), "it worked what it could carry: " .. tostring(waiting(p)))
    assert(joined(attempted("ISUninstallVehiclePart")) == "HeadlightLeft", "at 9 the battery (10) is too much too: " .. joined(attempted("ISUninstallVehiclePart")))
    stopAll(p)
end)

test("a fuel tank with fuel in it is never touched: the game's own test for it fails", function()
    reset()
    local p, w = fixture({level = 5, car = {parts = {"GasTank", "Muffler"}}})
    w.car.parts.GasTank.content = 5
    G.key(T, p.inventory, 4242, "Car key")
    start(p, "mechanics")
    worked(p)
    assert(joined(attempted("ISUninstallVehiclePart")) == "Muffler", "only the muffler: " .. joined(attempted("ISUninstallVehiclePart")))
    stopAll(p)
end)

test("a part that needs a recipe the survivor has not learned is left alone", function()
    reset()
    local p, w = fixture({level = 3})
    p.known = {}
    start(p, "mechanics")
    worked(p)
    assert(joined(attempted("ISUninstallVehiclePart")) == "Battery,HeadlightLeft,TireFrontLeft", joined(attempted("ISUninstallVehiclePart")))
    stopAll(p)
end)

-- 0.32.0: the lowest chance, broken parts, one repair first, and room made by setting a bag down ------------------------------

-- The game's rolls (ZombRand), given in the order the install and uninstall actions make them; `roll` answers any other.
local rolls, roll = {}, nil
local zombRand = ZombRand
function ZombRand(a, b)
    if #rolls > 0 then return table.remove(rolls, 1) end
    if roll ~= nil then return roll end
    return zombRand(a, b)
end
local function attempts(kind)
    local n = 0
    for _, row in ipairs(W.attempted) do if row.kind == kind then n = n + 1 end end
    return n
end
local function currentLabel(p)
    local current = C.status(p).plan and C.status(p).plan.current
    return current and current.id == "mechanics" and current.label or nil
end
-- The tyre and the two parts under it: by hand, at level 0 the tyre (Mechanics 1) is 100 - (20 + 15) = 65% and the brake and
-- suspension (Mechanics 3) 100 - (20 + 45) = 35%.
local tyreCar = {parts = {"TireFrontLeft", "BrakeFrontLeft", "SuspensionFrontLeft"}}

test("below 100% a part is worked only when the setting allows its chance, and the row shows that chance", function()
    reset()
    local p, w = fixture({level = 0, car = tyreCar})
    start(p, "mechanics")
    for _ = 1, 20 do step(p) end
    assert(#W.attempted == 0 and waiting(p) == "No part of this car can be worked with at least a 100% chance of success at this level.", tostring(waiting(p)))
    stopAll(p)
    settings.chance, roll = 50, 0
    VehicleWork.seen = nil
    start(p, "mechanics")
    local label
    assert(until_(p, function()
        label = label or currentLabel(p)
        return attempts("ISInstallVehiclePart") > 0 and allOn(w.car)
    end, 600), "the tyre came off and went back on")
    assert(label == "Take the IGUI_VehiclePartTireFrontLeft off and put it back (65% chance)", tostring(label))
    assert(joined(attempted("ISUninstallVehiclePart")) == "TireFrontLeft", "35% is below 50%: " .. joined(attempted("ISUninstallVehiclePart")))
    stopAll(p)
    settings.chance, roll = 100, nil
end)

-- The slider (#163) lets any whole percent be the line: a part is worked at its own chance and not a percent less.
test("the lowest chance is the line itself: the 65% tyre is left at 66% and worked at 65%, the 35% brake at 35%", function()
    reset()
    local p, w = fixture({level = 0, car = tyreCar})
    settings.chance = 66
    start(p, "mechanics")
    for _ = 1, 20 do step(p) end
    assert(#W.attempted == 0 and waiting(p) == "No part of this car can be worked with at least a 66% chance of success at this level.", tostring(waiting(p)))
    stopAll(p)
    settings.chance, roll = 65, 0
    VehicleWork.seen = nil
    start(p, "mechanics")
    assert(until_(p, function() return attempts("ISInstallVehiclePart") > 0 and allOn(w.car) end, 600), "the tyre came off and went back on")
    assert(joined(attempted("ISUninstallVehiclePart")) == "TireFrontLeft", "35% is below 65%: " .. joined(attempted("ISUninstallVehiclePart")))
    stopAll(p)
    settings.chance, roll = 25, 0
    VehicleWork.seen = nil
    start(p, "mechanics")
    assert(until_(p, function() return attempts("ISUninstallVehiclePart") >= 3 and allOn(w.car) end, 1200), "all three came off and went back on")
    assert(joined(attempted("ISUninstallVehiclePart")):find("BrakeFrontLeft", 1, true), "35% is above 25%: " .. joined(attempted("ISUninstallVehiclePart")))
    stopAll(p)
    settings.chance, roll = 100, nil
end)

test("below 100% a removal the game's roll failed is not held against the part, and a refit is tried until the part is back on", function()
    reset()
    settings.chance = 50
    local p, w = fixture({level = 0, car = tyreCar})
    local tyre = w.car.parts.TireFrontLeft
    local item = tyre.item
    -- Off: 99 is not below 65, so it fails, and ZombRand(35) = 0 is below 100, so ZombRand(5, 10) = 7 comes off the part (80 -> 73);
    -- then 0, and it comes off. On: four failures (99 each; then 50 not below 35, no damage; 0 below 35 with 6 off the item, 80 -> 74;
    -- then 50, 50), and the fifth (0) puts it back. Allowed: log(0.001) / log(0.35) = 6.58, so 7 tries; the old limit was 3.
    rolls = {99, 0, 7, 0, 99, 50, 99, 0, 6, 99, 50, 99, 50, 0}
    start(p, "mechanics")
    assert(until_(p, function() return attempts("ISInstallVehiclePart") >= 5 and allOn(w.car) and not Receipt.owed(p) end, 800),
        "the tyre is back on after five refits: " .. attempts("ISInstallVehiclePart") .. " " .. tostring(waiting(p)))
    assert(attempts("ISUninstallVehiclePart") == 2, "a second removal after the failed one: " .. attempts("ISUninstallVehiclePart"))
    assert(tyre:getCondition() == 73 and item:getCondition() == 74, tyre:getCondition() .. " " .. item:getCondition())
    -- XP by hand: 1 for each of the five failures, and the tyre's award (2) once off and once on.
    assert(p.xpOf.Mechanics == 9, "XP " .. p.xpOf.Mechanics)
    worked(p)
    stopAll(p)
    settings.chance, rolls = 100, {}
end)

test("a tyre already at 0% whose removal fails twice on the roll (its condition cannot drop) is still not set aside", function()
    reset()
    settings.chance = 50
    local p, w = fixture({level = 0, car = tyreCar})
    w.car.parts.TireFrontLeft.condition = 0
    -- Off twice: 99 fails, ZombRand(35) = 0 is below 100, ZombRand(5, 10) = 7 off a part already at 0; then 0 and it comes off; on: 0.
    rolls = {99, 0, 7, 99, 0, 7, 0, 0}
    start(p, "mechanics")
    assert(until_(p, function() return attempts("ISUninstallVehiclePart") >= 3 and allOn(w.car) and not Receipt.owed(p) end, 800),
        "the third removal came: " .. attempts("ISUninstallVehiclePart") .. " " .. tostring(waiting(p)))
    stopAll(p)
    settings.chance, rolls = 100, {}
end)

test("a fully broken hood is left on, and the row says why; with the setting off it is worked", function()
    reset()
    -- By hand: the hood asks Mechanics 3 (100% at level 3), its template says repairMechanic and vehiclesfixing.txt has fixes for it.
    local p, w = fixture({level = 3, car = {parts = {"EngineDoor"}}})
    G.key(T, p.inventory, 4242, "Car key")
    local hood = w.car.parts.EngineDoor
    hood.condition, hood.item.conditionNow = 0, 0
    start(p, "mechanics")
    for _ = 1, 20 do step(p) end
    assert(#W.attempted == 0 and waiting(p) == "The IGUI_VehiclePartEngineDoor is fully broken: left on, as the game repairs it only while it is on the car.",
        tostring(waiting(p)))
    stopAll(p)
    settings.keepBroken = false
    VehicleWork.seen = nil
    start(p, "mechanics")
    worked(p)
    assert(joined(attempted("ISUninstallVehiclePart")) == "EngineDoor" and allOn(w.car), joined(attempted("ISUninstallVehiclePart")))
    stopAll(p)
    settings.keepBroken = true
end)

test("with repair first on, a fully broken hood is repaired once by the game's own fix when levels and spare supplies allow, then worked", function()
    reset()
    settings.repairFirst = true
    local p, w = fixture({level = 3, car = {parts = {"EngineDoor"}}})
    G.key(T, p.inventory, 4242, "Car key")
    local hood = w.car.parts.EngineDoor
    hood.condition, hood.item.conditionNow = 0, 0
    local function stock(fullType, n) for _ = 1, n do G.tool(T, p.inventory, fullType, fullType, {}) end end
    -- Welding needs Metalworking 1 (the survivor has 0); Fix Hood takes 8 screws and a sheet of metal, and the last five of each stay:
    -- 12 screws are one short.
    stock("Base.Screws", 12)
    stock("Base.SheetMetal", 6)
    start(p, "mechanics")
    for _ = 1, 20 do step(p) end
    assert(waiting(p) == "Needs 1 more Base.Screws to repair the IGUI_VehiclePartEngineDoor once", tostring(waiting(p)))
    assert(#W.attempted == 0 and W.fixQueued == nil, "nothing was touched")
    stopAll(p)
    stock("Base.Screws", 1)
    -- A favourite sheet carried: the game's repair takes the first sheet it finds (FixingManager.useFixer), so none is done.
    local sheet
    for _, item in ipairs(p.inventory.items) do if item.fullType == "Base.SheetMetal" then sheet = item end end
    sheet.isFavorite = function() return true end
    VehicleWork.seen = nil
    start(p, "mechanics")
    for _ = 1, 20 do step(p) end
    assert(waiting(p) and waiting(p):find("not repaired while a favourite", 1, true) and W.fixQueued == nil, tostring(waiting(p)))
    stopAll(p)
    sheet.isFavorite = nil
    VehicleWork.seen = nil
    start(p, "mechanics")
    worked(p)
    -- By hand: Fix Hood is the second fixing (1) and its fixer the first (0). At Mechanics 3 the chance to fail is 3 - 5 + 2 = 0; the
    -- share repaired (50 + 5) x 0.5 = 27.5, so 100 x 0.275 = 27.5, rounded to 28.
    assert(W.fixQueued and W.fixQueued.fixing == 1 and W.fixQueued.fixer == 0 and W.fixed == 1, "one repair, with Fix Hood")
    assert(hood.item:getCondition() == 28 and hood:getCondition() == 28, hood.item:getCondition() .. " " .. hood:getCondition())
    assert(count(p.inventory, "Base.Screws") == 5 and count(p.inventory, "Base.SheetMetal") == 5, "8 screws and a sheet used up")
    assert(joined(attempted("ISUninstallVehiclePart")) == "EngineDoor" and allOn(w.car), "then worked: " .. joined(attempted("ISUninstallVehiclePart")))
    stopAll(p)
    settings.repairFirst = false
end)

-- A worn schoolbag holding a 5 kg rock (6 on the back), the kit (4) in the main inventory, and what the survivor can carry at 13:
-- by hand, the tyre (8) would make 18, past 13; with the bag set down it is 12.
local function packed(p, w)
    p.maxWeight = 13
    local bag, inner = G.bag(T, p)
    G.tool(T, inner, "Stone", "Base.Stone2", {}).weight = 5
    p.worn = {{item = bag, slot = "Back"}}
    for x = w.car.x - 4, w.car.x + 2 do
        for y = w.car.y - 3, w.car.y + 3 do T.loadSquare(p, T.square(x, y, 0)) end
    end
    return bag
end
-- Lying on the ground: on the floor, and not since taken into a container (a client's pick-up transfers from the floor's).
local function onFloor(item)
    for _, lying in ipairs(W.floor) do
        if lying == item and (item.container == nil or item.container == W.floorBox) then return true end
    end
    return false
end

test("a part too heavy to carry with the pack on: the bag is placed beside the survivor first, never dropped, and worn again once the part is back", function()
    reset()
    local p, w = fixture({level = 1, car = tyreCar})
    local bag = packed(p, w)
    local tyre = w.car.parts.TireFrontLeft.item
    start(p, "mechanics")
    local label, heaviest, dropped = nil, 0, false
    assert(until_(p, function()
        local entry = entryOf(p)
        label = label or (entry and entry.reason and entry.reason:find("bag", 1, true) and entry.reason)
        heaviest = math.max(heaviest, p:getInventoryWeight())
        dropped = dropped or onFloor(tyre)
        return attempts("ISInstallVehiclePart") > 0 and allOn(w.car) and p.worn[1] and p.worn[1].item == bag and not Receipt.owed(p)
    end, 800), "the tyre went back on and the bag is worn again: " .. tostring(waiting(p)))
    assert(label == "Setting a bag down to make room for the IGUI_VehiclePartTireFrontLeft.", tostring(label))
    assert(W.placed and W.placed[1].item == bag and W.placed[1].place == true, "the bag was placed, not dropped")
    assert(not dropped and W.dropped == nil and #W.floor == 0, "nothing was left on the ground")
    assert(heaviest <= 13, "never past what the survivor can carry: " .. heaviest)
    assert(p:getModData().SecondNatureBags == nil, "the bag receipt is closed")
    stopAll(p)
end)

test("on a server too, where the client's place action is stopped once the server has placed the bag, the part comes off and the bag goes back on", function()
    reset()
    T.client = true
    local p, w = fixture({level = 1, car = tyreCar})
    local bag = packed(p, w)
    start(p, "mechanics")
    assert(until_(p, function()
        return attempts("ISInstallVehiclePart") > 0 and allOn(w.car) and p.worn[1] and p.worn[1].item == bag and not Receipt.owed(p)
    end, 800), "the tyre came off, went back on and the bag is worn again: " .. tostring(waiting(p)))
    assert(attempts("ISUninstallVehiclePart") == 1 and W.placed[1].place == true and not onFloor(bag), "one removal, the bag placed and picked up: " .. attempts("ISUninstallVehiclePart") .. " " .. tostring(onFloor(bag)))
    stopAll(p)
    T.client = false
end)

test("a bag is not set down when, off the back at its full weight for a moment, it would reach Heavy Load's damaging tier; the row says why", function()
    reset()
    local p, w = fixture({level = 1, car = tyreCar})
    local bag = packed(p, w)
    G.tool(T, bag:getInventory(), "Stone", "Base.Stone2", {}).weight = 11
    -- By hand: a pack holding 16 kg (17 off the back) that weighs 3 on it, so 7 carried with the kit; the tyre (8) makes 15, past 13, and
    -- 12 with the pack down; but coming off, the pack weighs 17: 7 - 3 + 17 = 21, past Heavy Load's third tier at 1.5 x 13 = 19.5.
    function bag:getEquippedWeight() return 3 end
    function p:getInventoryWeight() return 7 end
    W.placed = nil
    start(p, "mechanics")
    for _ = 1, 20 do step(p) end
    assert(waiting(p) == "Setting a bag down for the IGUI_VehiclePartTireFrontLeft would strain the survivor: off the back a bag weighs its full weight for a moment.",
        tostring(waiting(p)))
    assert(#W.attempted == 0 and W.placed == nil and p.worn[1].item == bag, "nothing was set down or taken off")
    stopAll(p)
end)

test("a bag set down for a part that then is not worked (the car given up) is worn again within seconds, while the plan goes on", function()
    reset()
    local p, w = fixture({level = 1, car = tyreCar})
    local bag = packed(p, w)
    start(p, "mechanics")
    assert(until_(p, function() return onFloor(bag) and not Receipt.owed(p) end, 600), "the bag is down before the part's turn")
    VehicleWork.forget(p)
    local at = T.now
    assert(until_(p, function() return p.worn[1] and p.worn[1].item == bag end, 120), "the bag was worn again")
    assert(T.now - at >= 15000 and T.now - at <= 40000 and C.stateFor(p).plan ~= nil and #W.attempted == 0, "promptly, the plan still running: " .. (T.now - at))
    stopAll(p)
end)

test("after a Stop with the part off and the bag set down, the part goes back on first and then the bag is worn again", function()
    reset()
    local p, w = fixture({level = 1, car = tyreCar})
    local bag = packed(p, w)
    local part = w.car.parts.TireFrontLeft
    start(p, "mechanics")
    assert(until_(p, function() return part:getInventoryItem() == nil and onFloor(bag) end, 600), "the tyre is off and the bag lies beside the car")
    assert(p:getModData().SecondNatureBags and p:getModData().SecondNatureBags.carry == true, "the bag is on the saved receipt as Carry's")
    local heaviest = 0
    C.stop(p)
    ISTimedActionQueue.clear(p)
    assert(until_(p, function()
        heaviest = math.max(heaviest, p:getInventoryWeight())
        return not Receipt.owed(p) and #C.loans(p) == 0
    end, 600), "everything was put back")
    assert(allOn(w.car) and p.worn[1] and p.worn[1].item == bag and #W.floor == 0, "the tyre is on and the bag worn")
    assert(heaviest <= 13, "never past what the survivor can carry: " .. heaviest)
end)

-- Refusals --------------------------------------------------------------------------------------------------------------------

test("an alarmed car is refused without its key and worked with it", function()
    reset()
    local p, w = fixture({level = 1, car = {alarmed = true}})
    start(p, "mechanics")
    for _ = 1, 20 do step(p) end
    assert(waiting(p) == "The car is alarmed and the survivor has no key to it.", tostring(waiting(p)))
    assert(#W.attempted == 0 and allOn(w.car), "nothing was touched")
    stopAll(p)
    G.key(T, p.inventory, 4242)
    VehicleWork.seen = nil
    start(p, "mechanics")
    worked(p)
    assert(#W.attempted > 0 and allOn(w.car), "with the key it worked")
    stopAll(p)
end)

test("a locked car is refused without its key and worked with it", function()
    reset()
    local p, w = fixture({level = 1, car = {locked = true}})
    start(p, "mechanics")
    for _ = 1, 20 do step(p) end
    assert(waiting(p) == "The car is locked and the survivor has no key to it.", tostring(waiting(p)))
    assert(#W.attempted == 0, "nothing was touched")
    stopAll(p)
    -- A key for another car does not do.
    G.key(T, p.inventory, 1, "Other key")
    VehicleWork.seen = nil
    start(p, "mechanics")
    for _ = 1, 20 do step(p) end
    assert(waiting(p) == "The car is locked and the survivor has no key to it." and #W.attempted == 0, "another car's key is no key")
    stopAll(p)
    G.key(T, p.inventory, 4242, "Car key")
    VehicleWork.seen = nil
    start(p, "mechanics")
    worked(p)
    assert(#W.attempted > 0 and allOn(w.car))
    stopAll(p)
end)

test("a car with a door left open is not locked: the game's own rule needs no key", function()
    reset()
    local p, w = fixture({level = 1, car = {locked = true}})
    -- The door part is gone from the car: it can be got into, so the game asks for no key (CheckForUnlockedDoorsWindows).
    w.car.parts.DoorFrontLeft.item = nil
    start(p, "mechanics")
    worked(p)
    assert(#W.attempted > 0, "it worked on a car it can get into")
    stopAll(p)
end)

test("a car another player is near is refused, and worked once they have gone", function()
    reset()
    local p, w = fixture({level = 1})
    local other = {x = 14, y = 10, dead = false}
    function other:getX() return self.x end
    function other:getY() return self.y end
    function other:isDead() return self.dead end
    W.others = {other}
    start(p, "mechanics")
    for _ = 1, 20 do step(p) end
    assert(waiting(p) == "Another player is near the car." and #W.attempted == 0, tostring(waiting(p)))
    other.x = 40
    assert(until_(p, function() return #W.attempted > 0 end, 100), "a player far from the car does not keep it from being worked")
    worked(p)
    stopAll(p)
    W.others = nil
end)

test("without a designated car it cannot start and says what to do; with the car out of the world it waits", function()
    reset()
    local p = survivor({level = 1})
    W.cars = {}
    kit(p.inventory)
    local ok, why = C.start(p, "plan", false, "mechanics")
    assert(not ok and why == "Right-click a car and choose to use it for Mechanics first.", tostring(why))
    local car = G.car(T, W, {})
    W.cars[1] = car
    VehicleWork.designate(p, car)
    W.cars = {}
    start(p, "mechanics")
    for _ = 1, 10 do step(p) end
    assert(waiting(p) == "The Chevalier is not loaded here: go near it.", tostring(waiting(p)))
    stopAll(p)
end)

test("tools in a bag come out for the work and go back, and a missing or broken tool is asked for by name", function()
    reset()
    local p = survivor({level = 1})
    W.cars, W.attempted = {}, {}
    local car = G.car(T, W, {parts = {"TireFrontLeft", "BrakeFrontLeft", "SuspensionFrontLeft"}})
    W.cars[1] = car
    p.square = T.square(car.x - 1, car.y, 0)
    local pack, inner = G.bag(T, p, "Toolbag")
    G.arm(T, inner)
    local tools = kit(inner)
    VehicleWork.designate(p, car)
    local before = contents(inner)
    p.inventoryPage.inventoryPane.inventoryPage.backpacks = {{inventory = p.inventory}}
    start(p, "mechanics")
    worked(p)
    assert(joined(attempted("ISUninstallVehiclePart")) == "TireFrontLeft", "it used the tools in the bag")
    stopAll(p)
    assert(contents(inner) == before and #p.inventory.items == 1 and p.inventory.items[1] == pack, "the bag holds what it held and nothing else is carried")
    assert(tools.jack:getContainer() == inner and tools.lug:getContainer() == inner, "the jack and the lug wrench are back in the bag")
    -- A day later, without the lug wrench: it asks for it.
    W.clock = W.clock + 86400001
    T.remove(inner, tools.lug)
    VehicleWork.seen = nil
    W.attempted = {}
    start(p, "mechanics")
    for _ = 1, 20 do step(p) end
    local reason = waiting(p)
    assert(reason and reason:find("Needs lugwrench for the", 1, true), "it names what it lacks: " .. tostring(reason))
    assert(#W.attempted == 0)
    stopAll(p)
    -- A broken one is no tool (VehicleUtils.getItems leaves out what has no condition).
    T.add(inner, tools.lug)
    tools.lug.conditionNow = 0
    VehicleWork.seen = nil
    start(p, "mechanics")
    for _ = 1, 20 do step(p) end
    assert(waiting(p) and waiting(p):find("Needs lugwrench", 1, true) and #W.attempted == 0, "a broken tool is not used: " .. tostring(waiting(p)))
    stopAll(p)
end)

test("what was in the hands goes back to the hands after the tools the game took up", function()
    reset()
    local p, w = fixture({level = 1})
    local axe = G.tool(T, p.inventory, "Axe", "Base.Axe", {})
    p.primary, p.secondary = axe, nil
    start(p, "mechanics")
    worked(p)
    stopAll(p)
    assert(p.primary == axe and p.secondary == nil, "the axe is in the primary hand again, nothing in the other")
    -- And with empty hands the tools do not stay in them.
    p.primary = nil
    VehicleWork.seen = nil
    W.clock = W.clock + 86400001
    start(p, "mechanics")
    worked(p)
    stopAll(p)
    assert(p.primary == nil and p.secondary == nil, "hands empty as they were")
end)


-- Stopping, danger and loading --------------------------------------------------------------------------------------------------

-- The real-game check of the plan, in doubles: stopped after any number of steps, every part is on the car, the main inventory is as
-- it was and the hands hold what they held.
test("stopped after any step, every part is back on the car and the survivor carries and holds what it did", function()
    local longest, stopsInside = 0, 0
    for stopAt = 0, 90 do
        reset()
        local p, w = fixture({level = 3})
        local axe = G.tool(T, p.inventory, "Axe", "Base.Axe", {})
        p.primary = axe
        local before = contents(p.inventory)
        start(p, "mechanics")
        local offAt
        for _ = 1, stopAt do
            step(p)
            local a = head(p)
            if a and a.Type ~= "ISQueueActionsAction" then act(a) end
            if not allOn(w.car) then offAt = true end
        end
        local finished = waiting(p) ~= nil and waiting(p):find("24 game hours", 1, true) ~= nil
        stopAll(p)
        assert(allOn(w.car), "after " .. stopAt .. " steps every part is back on the car: " .. tostring((select(2, allOn(w.car)))))
        assert(not Receipt.owed(p) and #C.loans(p) == 0, "after " .. stopAt .. " steps nothing is owed")
        assert(contents(p.inventory) == before, "after " .. stopAt .. " steps the main inventory is as it was")
        assert(p.primary == axe and p.secondary == nil, "after " .. stopAt .. " steps the hands are as they were")
        if offAt then stopsInside = stopsInside + 1 end
        longest = stopAt
        if finished then break end
    end
    assert(longest >= 40 and stopsInside >= 10, "the stops covered the work: " .. longest .. " steps, " .. stopsInside .. " with a part off")
end)

test("a part off the car at a quit is put back when the game is loaded again, from the receipt alone", function()
    reset()
    local p, w = fixture({level = 3})
    start(p, "mechanics")
    assert(until_(p, function() return not allOn(w.car) end, 200), "a part came off")
    assert(Receipt.owed(p, "mechanics"), "the receipt was written before the part came off")
    local function copy(value)
        if type(value) ~= "table" then return value end
        local out = {}
        for key, item in pairs(value) do out[key] = copy(item) end
        return out
    end
    local receipt, mine = copy(p:getModData().SecondNatureReceipt), copy(p:getModData().SecondNatureMechanics)
    local after = survivor({level = 3})
    after.inventory = p.inventory
    after.xpOf, after.mech, after.server, after.inventoryPage = p.xpOf, p.mech, p.server, p.inventoryPage
    T.player = after
    after.data.SecondNatureReceipt, after.data.SecondNatureMechanics = receipt, mine
    Options.resumeRecovery = function() return false end
    for _ = 1, 300 do
        T.now = T.now + 250
        Events.OnPlayerUpdate.callback(after)
        local a = head(after)
        if a then act(a) end
        if not Receipt.owed(after) and not C.status(after).active then break end
    end
    Options.resumeRecovery = function() return true end
    assert(allOn(w.car) and not Receipt.owed(after), "the loaded survivor put every part back: " .. tostring((select(2, allOn(w.car)))))
end)

test("zombies arriving with a part off hold the work, and the part goes back on once they have gone", function()
    reset()
    local p, w = fixture({level = 3})
    start(p, "mechanics")
    assert(until_(p, function() return not allOn(w.car) end, 200), "a part came off")
    local before = #W.attempted
    p.zombies = 2
    for _ = 1, 30 do step(p) end
    local taken = 0
    for _, row in ipairs(W.attempted) do if row.kind == "ISUninstallVehiclePart" then taken = taken + 1 end end
    p.zombies = 0
    assert(until_(p, function() return allOn(w.car) and not Receipt.owed(p, "mechanics") end, 400),
        "the part is back once it is quiet: " .. tostring(C.status(p).message))
    stopAll(p)
    assert(allOn(w.car) and not Receipt.owed(p))
end)

test("away with Keep still only chosen, outdoor work waits where it is: Mechanics is outdoor work", function()
    reset()
    local p, w = fixture({level = 1})
    Options.dangerAway = function() return "still" end
    Presence.pin(p, true)
    start(p, "mechanics")
    for _ = 1, 20 do step(p) end
    local reason = entryOf(p).reason
    assert(entryOf(p).status == "waiting" and reason and reason:find("outdoor work", 1, true) and #W.attempted == 0, tostring(reason))
    Presence.pin(p, false)
    Options.dangerAway = nil
    stopAll(p)
end)

-- The right-click menu ------------------------------------------------------------------------------------------------------------

local function contextDouble()
    local menu = {options = {}}
    function menu:addOption(name, target, onSelect, param1)
        local option = {name = name, target = target, onSelect = onSelect, param1 = param1}
        self.options[#self.options + 1] = option
        return option
    end
    return menu
end

test("a car's menu offers to use it for Mechanics with an icon that no other option of that menu has, and to stop using it", function()
    reset()
    local textures = {}
    function getTexture(name) textures[name] = textures[name] or {path = name, getName = function() return name end}; return textures[name] end
    package.loaded["ISUI/ISContextMenu"], package.loaded["ISUI/ISToolTip"] = true, true
    ISToolTip = {new = function() return {initialise = function() end, setName = function(self, name) self.name = name end} end}
    function getMouseXScaled() return 0 end
    function getMouseYScaled() return 0 end
    IsoObjectPicker = {Instance = {PickVehicle = function() return W.cars[1] end}}
    local p, w = fixture({level = 1})
    VehicleWork.forget(p)
    local context = contextDouble()
    VehicleWork.fill(0, context, {}, false)
    local option = context.options[1]
    assert(option and option.name == "Second Nature: use this car for Mechanics" and option.iconTexture.path == "Item_CarKey", tostring(option and option.name))
    assert(option.toolTip and option.toolTip.description:find("alarmed", 1, true) and option.toolTip.description:find("another player", 1, true))
    option.onSelect(option.target, option.param1)
    assert(VehicleWork.designated(p).id == 777 and VehicleWork.designated(p).name == "Chevalier", "the car is the designated one")
    -- The same car now offers to stop, with the game's cross; another option with that icon already there gives way to the ladder.
    context = contextDouble()
    local taken = context:addOption("Something else")
    taken.iconTexture = getTexture("Quest_Failed")
    VehicleWork.fill(0, context, {}, false)
    local stop = context.options[2]
    assert(stop.name == "Second Nature: stop using this car for Mechanics", stop.name)
    assert(stop.iconTexture and stop.iconTexture.path ~= "Quest_Failed", "no two options of a menu share an icon: " .. tostring(stop.iconTexture and stop.iconTexture.path))
    stop.onSelect(stop.target, stop.param1)
    assert(VehicleWork.designated(p) == nil, "forgotten")
    -- Nothing for a test pass, a wreck, or a survivor in a car.
    context = contextDouble()
    VehicleWork.fill(0, context, {}, true)
    w.car.getScript = function() return {getName = function() return "Base.CarNormalBurnt" end, getCarModelName = function() return "Burnt" end} end
    VehicleWork.fill(0, context, {}, false)
    assert(#context.options == 0, "no option for a test pass or a wreck")
end)

test("the Start list and the Chores list name both, each with an icon of its own", function()
    reset()
    local p = fixture({level = 1})
    local ids = {}
    for _, row in ipairs(Registry.startable(p)) do ids[row.entry.id] = row end
    assert(ids.mechanics and ids.mechanics.entry.title == "Mechanics" and ids.mechanics.entry.icon == "Mechanics")
    assert(ids.generator and ids.generator.entry.kind == "chore" and ids.generator.entry.icon == "Generator")
    local seen = {}
    for _, entry in ipairs(Registry.all()) do
        local texture = require("SecondNature/Core/UI/Theme").stock[entry.icon]
        if entry.id ~= "tier" and texture and entry.kind == "chore" then
            assert(not seen[texture], "two chores share the icon " .. texture)
            seen[texture] = entry.id
        end
    end
    assert(require("SecondNature/Core/UI/Theme").stock.Mechanics == "Item_Wrench" and require("SecondNature/Core/UI/Theme").stock.Generator == "Item_Generator")
end)

-- Generators ----------------------------------------------------------------------------------------------------------------------

local function scrap(container, n)
    local list = {}
    for _ = 1, n do
        list[#list + 1] = T.add(container, T.item("InventoryItem", {fullType = "Base.ElectronicsScrap", name = "Electronics scrap"}))
    end
    return list
end
local function generatorFixture(spec)
    spec = spec or {}
    reset()
    local p = survivor({electrical = spec.electrical or 0})
    G.arm(T, p.inventory)
    p.inventory.hasRoomFor = function() return true end
    W.cars, W.attempted = {}, {}
    local generator = G.generator(T, p, {x = 12, y = 10, condition = spec.condition or 50, on = spec.on ~= false, fuel = spec.fuel})
    p.square = T.square(10, 10, 0)
    T.loadSquare(p, p.square)
    return p, generator
end

-- By hand from ISFixGenerator.complete: each piece of scrap gives 4 + half the Electrical level (as the integer the condition is) and 5 XP,
-- while the generator is off and below 100.
test("a damaged generator that is running is switched off, repaired with spare scrap and switched back on", function()
    local p, generator = generatorFixture({condition = 50, on = true})
    scrap(p.inventory, 18)
    start(p, "generator")
    assert(until_(p, function() return not C.stateFor(p).plan end, 400), "it ended: " .. tostring(C.status(p).message))
    stopAll(p)
    -- 50 to 100 at 4 a piece is 13 pieces, and the last five of the scrap are kept.
    assert(generator.condition == 100 and generator.activated == true, "repaired and on again: " .. generator.condition)
    assert(count(p.inventory, "Base.ElectronicsScrap") == 5, "13 used, 5 kept: " .. count(p.inventory, "Base.ElectronicsScrap"))
    assert(p.xpOf.Electricity == 65, "5 XP a piece: " .. p.xpOf.Electricity)
    local card = p.cards[#p.cards]
    assert(card and card.detail:find("Put 13 Electronics Scrap into generators.", 1, true), "the card says what it did: " .. tostring(card and card.detail))
end)

test("a generator that was off stays off, and a better Electrical level needs fewer pieces", function()
    local p, generator = generatorFixture({condition = 50, on = false, electrical = 4})
    scrap(p.inventory, 14)
    start(p, "generator")
    assert(until_(p, function() return not C.stateFor(p).plan end, 400), "it ended")
    stopAll(p)
    -- At Electrical 4 a piece gives 6: 50 to 100 is 9 pieces.
    assert(generator.condition == 100 and generator.activated == false, "repaired, still off " .. generator.condition .. " " .. tostring(generator.activated) .. " " .. tostring(C.status(p).message))
    assert(count(p.inventory, "Base.ElectronicsScrap") == 5 and p.xpOf.Electricity == 45, "9 pieces, 45 XP: " .. p.xpOf.Electricity)
end)

test("scrap in a bag is used and what is left goes back to the bag; too little spare scrap is asked for by number", function()
    local p, generator = generatorFixture({condition = 50, on = true})
    local pack, inner = G.bag(T, p, "Schoolbag")
    scrap(inner, 18)
    start(p, "generator")
    assert(until_(p, function() return not C.stateFor(p).plan end, 500), "it ended: " .. tostring(C.status(p).message))
    stopAll(p)
    assert(generator.condition == 100 and generator.activated == true)
    assert(count(inner, "Base.ElectronicsScrap") == 5 and count(p.inventory, "Base.ElectronicsScrap") == 0, "five stay in the bag, none in the main inventory: " .. count(inner, "Base.ElectronicsScrap") .. "/" .. count(p.inventory, "Base.ElectronicsScrap") .. " cond " .. generator.condition .. " xp " .. p.xpOf.Electricity)
    local q, other = generatorFixture({condition = 50, on = true})
    scrap(q.inventory, 10)
    start(q, "generator")
    for _ = 1, 20 do step(q) end
    assert(waiting(q) == "Needs 8 more Electronics Scrap (the last 5 are kept)", tostring(waiting(q)))
    assert(other.condition == 50 and other.activated == true and count(q.inventory, "Base.ElectronicsScrap") == 10, "nothing was touched")
    stopAll(q)
end)

test("a generator stopped after any step is back on and the scrap is counted: used scrap and XP agree", function()
    local longest = 0
    for stopAt = 0, 60 do
        local p, generator = generatorFixture({condition = 50, on = true})
        scrap(p.inventory, 18)
        start(p, "generator")
        for _ = 1, stopAt do
            step(p)
            local a = head(p)
            if a and a.Type ~= "ISQueueActionsAction" then act(a) end
        end
        local finished = not C.stateFor(p).plan
        stopAll(p)
        assert(generator.activated == true, "after " .. stopAt .. " steps the generator is running again")
        local left = count(p.inventory, "Base.ElectronicsScrap")
        assert(p.xpOf.Electricity == 5 * (18 - left) and generator.condition == math.min(100, 50 + 4 * (18 - left)),
            "after " .. stopAt .. " steps the scrap used (" .. (18 - left) .. ") is what the XP and the condition say")
        assert(not Receipt.owed(p) and #C.loans(p) == 0)
        longest = stopAt
        if finished then break end
    end
    assert(longest >= 20, "the stops covered the repair: " .. longest)
end)

test("a generator that will not start again is said so, and the plan does not try for ever", function()
    local p, generator = generatorFixture({condition = 20, on = true})
    scrap(p.inventory, 30)
    local roll = ZombRand
    function ZombRand() return 0 end
    start(p, "generator")
    local used = 0
    assert(until_(p, function()
        used = 30 - count(p.inventory, "Base.ElectronicsScrap")
        return used >= 3
    end, 300), "some scrap went in")
    stopAll(p)
    ZombRand = roll
    -- Below 51 the game's ISActivateGenerator fails to start it (failToStart) half the time; with every roll failing it stays off.
    assert(generator.activated == false and (generator.failed or 0) >= 1, "it would not start")
    assert(not Receipt.owed(p), "it gave up after its tries")
    local said = false
    for _, card in ipairs(p.cards) do if card.detail and card.detail:find("Could not put everything back", 1, true) then said = true end end
    assert(said, "the card says it could not put everything back")
end)

test("a generator whose fuel has gone while it was off is left off and said so: the game would not start it", function()
    local p, generator = generatorFixture({condition = 80, on = true})
    scrap(p.inventory, 12)
    start(p, "generator")
    assert(until_(p, function() return generator.activated == false end, 200), "it was switched off")
    generator.fuel = 0
    assert(until_(p, function() return generator.condition >= 100 end, 200))
    stopAll(p)
    assert(generator.activated == false, "no fuel, still off")
    local said = false
    for _, card in ipairs(p.cards) do if card.detail and card.detail:find("has no fuel", 1, true) then said = true end end
    assert(said, "it says why")
end)

test("a part whose uninstall table asks for more than its install table does is left alone until both are 100%", function()
    reset()
    -- The mechanics window shows the chance of the table it is asked about; a car script may ask more of taking a part off than of
    -- putting it on. The muffler here asks level 5 to fit and level 7 to remove: at level 5 its window shows 50% for removing it.
    local p, w = fixture({level = 5, car = {parts = {"Muffler"}}})
    local muffler = w.car.parts.Muffler
    local uninstall = {}
    for key, value in pairs(muffler.def.uninstall) do uninstall[key] = value end
    uninstall.skills = "Mechanics:7"
    muffler.def = {install = muffler.def.install, uninstall = uninstall, area = muffler.def.area, itemType = muffler.def.itemType, weight = muffler.def.weight}
    assert(G.chance(7, 5) == 50 and G.chance(5, 5) == 100, "by hand: 100% to fit, 50% to remove")
    start(p, "mechanics")
    for _ = 1, 20 do step(p) end
    assert(#W.attempted == 0 and waiting(p) == "No part of this car can be worked with at least a 100% chance of success at this level.", tostring(waiting(p)))
    stopAll(p)
    p.level = 7
    VehicleWork.seen = nil
    start(p, "mechanics")
    worked(p)
    assert(joined(attempted("ISUninstallVehiclePart")) == "Muffler", "at level 7 it is worked")
    stopAll(p)
end)


-- The game moves the survivor along a path action's route: the player has not walked off, whatever the survivor's feet are doing.
local function walkingUntil(p, done, limit)
    local released = 0
    for _ = 1, limit do
        step(p)
        local a = head(p)
        if a and (a.Type == "ISPathFindAction" or a.Type == "ISWalkToTimedAction") then
            -- Seconds on the road, the feet moving: taken for the player walking off, the Controller lets go of the walk it queued.
            p.moving = true
            for _ = 1, 4 do step(p) end
            if a.stopped then released = released + 1 end
            p.moving = false
            a = head(p)
        end
        if a and a.Type ~= "ISQueueActionsAction" then act(a) end
        if done() then return true, released end
    end
    return false, released
end

test("the survivor walking to the car or to the generator under its own path is not the player walking off", function()
    reset()
    local p, w = fixture({level = 1})
    start(p, "mechanics")
    local done, released = walkingUntil(p, function() return p.xpOf.Mechanics >= 4 end, 300)
    assert(done and released == 0, "the car was worked while the survivor walked to it, its walk never let go: " .. tostring(C.status(p).message) .. " " .. released)
    stopAll(p)
    local q, generator = generatorFixture({condition = 90, on = true})
    scrap(q.inventory, 8)
    start(q, "generator")
    local repaired, letGo = walkingUntil(q, function() return q.xpOf.Electricity >= 15 end, 300)
    assert(repaired and letGo == 0, "the generator was repaired while the survivor walked to it, its walk never let go: " .. tostring(C.status(q).message) .. " " .. letGo)
    stopAll(q)
    assert(generator.activated == true)
end)

-- Review fixes ---------------------------------------------------------------------------------------------------------------------

test("Stop stops a generator repair: no follow-up repair stays queued to spend more scrap", function()
    local p, generator = generatorFixture({condition = 80, on = true})
    scrap(p.inventory, 12)
    start(p, "generator")
    local used = false
    for _ = 1, 200 do
        step(p)
        local a = head(p)
        if a and a.Type ~= "ISQueueActionsAction" then act(a) end
        if generator.condition > 80 then used = true; break end
    end
    assert(used, "a piece went in")
    C.stop(p)
    for _, a in ipairs(Q.getTimedActionQueue(p).queue) do assert(a.Type ~= "ISFixGenerator", "a repair is still queued after Stop") end
    local left = count(p.inventory, "Base.ElectronicsScrap")
    ISTimedActionQueue.clear(p)
    stopAll(p)
    assert(count(p.inventory, "Base.ElectronicsScrap") == left and generator.activated == true, "nothing more was spent, and it is running again")
end)

test("a favourite piece of scrap is never spent: the chore says so instead", function()
    local p, generator = generatorFixture({condition = 90, on = true})
    local pieces = scrap(p.inventory, 8)
    pieces[1].favorite = true
    local first = pieces[1]
    function first:isFavorite() return true end
    start(p, "generator")
    assert(until_(p, function() return not C.stateFor(p).plan end, 100), "the chore gave up")
    local card = p.cards[#p.cards]
    assert(card and card.detail:find("favourite piece of Electronics Scrap", 1, true) and generator.condition == 90, tostring(card and card.detail))
    stopAll(p)
end)

test("each piece asks again before it goes in: if the spare piece is gone, the last five stay", function()
    local p, generator = generatorFixture({condition = 96, on = true})
    scrap(p.inventory, 6)
    assert(require("SecondNature/Core/Items/Wants").get("scrap").bulk, "scrap is fetched a batch at a time")
    start(p, "generator")
    assert(until_(p, function() return generator.activated == false end, 100), "switched off")
    -- The one spare piece goes elsewhere (the player uses it) after the work was chosen.
    local spare = p.inventory.items[#p.inventory.items]
    T.remove(p.inventory, spare)
    for _ = 1, 60 do
        step(p)
        local a = head(p)
        if a and a.Type ~= "ISQueueActionsAction" then act(a) end
    end
    stopAll(p)
    assert(count(p.inventory, "Base.ElectronicsScrap") == 5 and generator.condition == 96 and generator.activated == true, "five kept: " .. count(p.inventory, "Base.ElectronicsScrap"))
end)

test("the first generator the spare scrap covers is repaired, not just the nearest", function()
    local p, near = generatorFixture({condition = 50, on = true})
    local far = G.generator(T, p, {x = 16, y = 10, condition = 96, on = false})
    scrap(p.inventory, 6)
    start(p, "generator")
    assert(until_(p, function() return far.condition == 100 end, 300), "the far one was repaired with the one spare piece")
    stopAll(p)
    assert(near.condition == 50 and count(p.inventory, "Base.ElectronicsScrap") == 5, "the near one, needing 13, was left")
end)

test("a generator with another player near it is left alone", function()
    local p, generator = generatorFixture({condition = 80, on = true})
    scrap(p.inventory, 12)
    local other = {x = 14, y = 10}
    function other:getX() return self.x end
    function other:getY() return self.y end
    function other:isDead() return false end
    W.others = {other}
    local ok, why = C.start(p, "plan", false, "generator")
    assert(not ok and why == "No damaged generator nearby", "it will not start: " .. tostring(why))
    assert(generator.condition == 80 and generator.activated == true, "untouched")
    W.others = nil
end)

test("a generator switched off whose square is out of the world stays owed, and is switched back on when it is back", function()
    local p, generator = generatorFixture({condition = 60, on = true})
    scrap(p.inventory, 20)
    start(p, "generator")
    assert(until_(p, function() return generator.activated == false and generator.condition > 60 end, 200), "switched off and repair begun")
    C.stop(p)
    ISTimedActionQueue.clear(p)
    local key = generator.square:getX() .. ":" .. generator.square:getY() .. ":" .. generator.square:getZ()
    local square = p.loadedSquares[key]
    p.loadedSquares[key] = nil
    for _ = 1, 30 do step(p) end
    assert(Receipt.owed(p, "generator") and generator.activated == false, "still owed while the square is out of the world")
    p.loadedSquares[key] = square
    until_(p, function() return not Receipt.owed(p) and #C.loans(p) == 0 end, 300)
    assert(generator.activated == true, "back on once it could be reached")
end)

-- Mechanics, the car it is ----------------------------------------------------------------------------------------------------

test("a car with the same mechanical id but another key is not the designated car, and two that fit are refused", function()
    reset()
    local p, w = fixture({level = 1, car = {mech = 55, keyId = 1}})
    local other = G.car(T, W, {mech = 55, keyId = 2})
    W.cars = {other}
    start(p, "mechanics")
    for _ = 1, 20 do step(p) end
    assert(#W.attempted == 0 and allOn(other) and waiting(p):find("not loaded", 1, true), "the other car was not touched: " .. tostring(waiting(p)))
    stopAll(p)
    local twin = G.car(T, W, {mech = 55, keyId = 1})
    W.cars = {w.car, twin}
    VehicleWork.seen = nil
    start(p, "mechanics")
    for _ = 1, 20 do step(p) end
    assert(#W.attempted == 0 and waiting(p):find("More than one loaded car", 1, true), tostring(waiting(p)))
    stopAll(p)
end)

test("a wreck is refused, and a locked door is never taken off (the game unlocks it when it is fitted)", function()
    reset()
    local p, w = fixture({level = 4, car = {script = "Base.CarNormalBurnt"}})
    start(p, "mechanics")
    for _ = 1, 20 do step(p) end
    assert(#W.attempted == 0 and waiting(p) == "That car is a wreck.", tostring(waiting(p)))
    stopAll(p)
    reset()
    p, w = fixture({level = 4, car = {locked = true}})
    G.key(T, p.inventory, 4242)
    start(p, "mechanics")
    worked(p)
    assert(joined(attempted("ISUninstallVehiclePart")):find("DoorFrontLeft", 1, true) == nil and #W.attempted > 0, joined(attempted("ISUninstallVehiclePart")))
    assert(w.car.parts.DoorFrontLeft.door:isLocked(), "still locked")
    stopAll(p)
end)

test("another player coming near after the work was chosen keeps the part on the car", function()
    reset()
    local p, w = fixture({level = 1})
    start(p, "mechanics")
    for _ = 1, 3 do step(p) end
    local other = {x = 12, y = 10}
    function other:getX() return self.x end
    function other:getY() return self.y end
    function other:isDead() return false end
    W.others = {other}
    for _ = 1, 40 do
        step(p)
        local a = head(p)
        if a and a.Type ~= "ISQueueActionsAction" then act(a) end
    end
    assert(allOn(w.car) and p.xpOf.Mechanics == 0, "nothing came off")
    stopAll(p)
    W.others = nil
end)

test("a part dropped when the pack filled is picked up from the ground and fitted again, never a spare of its kind", function()
    reset()
    local p, w = fixture({level = 0, car = {parts = {"Battery"}}})
    local original = w.car.parts.Battery:getInventoryItem()
    local spare = T.item("InventoryItem", {fullType = original:getFullType(), name = "Spare battery", conditionNow = 80, weight = 1})
    function spare:getCondition() return self.conditionNow end
    function spare:getActualWeight() return self.weight end
    function spare:getTags() return {toArray = function() return {} end} end
    T.add(p.inventory, spare)
    G.key(T, p.inventory, 4242)
    start(p, "mechanics")
    for _ = 1, 100 do
        step(p)
        local a = head(p)
        if a and a.Type == "ISUninstallVehiclePart" then p.inventory.full = true end
        if a and a.Type ~= "ISQueueActionsAction" then act(a) end
        p.inventory.full = false
        if not allOn(w.car) or #W.floor > 0 then break end
    end
    assert(#W.floor == 1, "the battery fell to the ground")
    assert(until_(p, function() return allOn(w.car) and not Receipt.owed(p) end, 300), "it was fitted again")
    stopAll(p)
    assert(w.car.parts.Battery:getInventoryItem() == original and spare:getContainer() == p.inventory and #W.floor == 0, "the original is back and the spare was never used")
end)

test("a part that keeps coming to nothing is left out, and the rest of the car is still worked", function()
    reset()
    -- By hand: a door pays 6 off and 6 on at level 4 and takes the least time per XP, so it is chosen first; the walk to it fails.
    local p, w = fixture({level = 4})
    W.unreachable = {SeatFrontLeft = true}
    start(p, "mechanics")
    worked(p)
    W.unreachable = nil
    assert(w.car.parts.DoorFrontLeft:getInventoryItem() ~= nil and joined(attempted("ISUninstallVehiclePart")):find("Battery", 1, true), "the door stayed, the battery was worked: " .. joined(attempted("ISUninstallVehiclePart")))
    stopAll(p)
end)

print("PASS " .. passes .. " mechanics cases")
