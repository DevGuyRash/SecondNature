-- 0.30.0's First Aid practice end to end: bandage practice and the glass loop as a plan entry through the real Controller, Recovery,
-- Runner, Registry, Receipt, Saved, FirstAid and Treat over the contract doubles. The ground and walks are tests/roam_game.lua's; the
-- body and the timed actions below are transcribed from the installed game (tests/stock_first_aid_practice.lua reads those files):
--   * ISApplyBandage:complete pays 5 First Aid XP when the part's getBandageXp latch is set and the dressing is not dirty; the
--     dressing clears the latch (BodyPart.setBandaged); taking it off gives back a new item of its type, used up only when its life
--     ran out, and a healthy part's dressing loses no life.
--   * IsoPlayer.updateFootInjuries: no shoes with condition above 0, standing on broken glass: each update a foot without a deep wound
--     with glass in it gets one (generateDeepShardWound: deep wound, glass, bleeding). Socks do not protect.
--   * ISRemoveGlass:complete pays 15 every time and takes the glass out; ISStitch:complete pays 15 once a part (isGetStitchXp);
--     ISDisinfect pays nothing.
-- What health does is this test world's own rule, so that every count can be worked out by hand: each shard wound takes 4 off
-- overall health (100 - 4 x wounds).
AutoMindfulContractHarnessOnly = true
if loadTest then loadTest("contracts.lua") else assert(loadfile("tests/contracts.lua"))() end
AutoMindfulContractHarnessOnly = nil
local G = loadTest and loadTest("roam_game.lua") or assert(loadfile("tests/roam_game.lua"))()
local T, C, Q = AutoMindfulTest, AutoMindfulTest.controller, ISTimedActionQueue
local Options = require "AutoMindful/Options"
local Presence = require "AutoMindful/Presence"
local Recovery = require "AutoMindful/Recovery"
local Receipt = require "AutoMindful/Receipt"
local IdleTraining = require "AutoMindful/IdleTraining"
local GlassLoop = require "AutoMindful/GlassLoop"
local Books = require "AutoMindful/Books"

Options.practiceCare = function() return false end
Options.strictRecoveryTier = function() return false end
Options.searchNearby = function() return false end
Presence.policy.idle, Recovery.dangerQuietMs = 0, 0
CharacterStat.STRESS, CharacterStat.UNHAPPINESS = "STRESS", "UNHAPPINESS"
CharacterTrait.HEMOPHOBIC = "hemophobic"
ItemTag.REMOVE_GLASS, ItemTag.REMOVE_BULLET, ItemTag.SEWING_NEEDLE, ItemTag.THREAD = "removeglass", "removebullet", "sewingneedle", "thread"
ItemBodyLocation = {SOCKS = "Socks", SHOES = "Shoes"}
Perks.Doctor = {name = "Doctor", getName = function() return "First Aid" end, getId = function() return "Doctor" end,
    getXpForLevel = function() return 100 end, getTotalXpForLevel = function(_, level) return level * 100 end}
local W = {}
G.install(T, W, nil)
local passes = 0
local function test(name, fn) fn(); passes = passes + 1; print("PASS " .. name) end

local options = {bandage = false, glass = false, health = 80}
Options.bandagePractice = function() return options.bandage end
Options.glassLoop = function() return options.glass end
Options.glassHealth = function() return options.health end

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

-- ------------------------------------------------------------------ the body, as the game keeps it

local names = {"Hand_L", "Hand_R", "ForeArm_L", "ForeArm_R", "UpperArm_L", "UpperArm_R", "Torso_Upper", "Torso_Lower", "Head", "Neck",
    "Groin", "UpperLeg_L", "UpperLeg_R", "LowerLeg_L", "LowerLeg_R", "Foot_L", "Foot_R"}
BodyPartType = {getDisplayName = function(kind) return (tostring(kind):gsub("_", " ")) end}

-- A dressing hides the bleeding, deep-wound and stitched flags; their timers stay (BodyPart.setBandaged).
local function newPart(name, index)
    local b = {name = name, index = index, latch = true, stitchLatch = true, deep = 0}
    function b:getType() return self.name end
    function b:getIndex() return self.index end
    function b:bandaged() return self.cover == true end
    function b:bleeding() return self.blood == true and not self.cover end
    function b:getBleedingTime() return self.blood and 10 or 0 end
    function b:haveGlass() return self.glass == true end
    function b:haveBullet() return false end
    function b:deepWounded() return self.deep > 0 and not self.cover end
    function b:isDeepWounded() return self:deepWounded() end
    function b:getDeepWoundTime() return self.deep end
    function b:stitched() return self.stitches == true and not self.cover end
    function b:getStitchTime() return self.stitches and 5 or 0 end
    for _, method in ipairs({"getScratchTime", "getCutTime", "getBiteTime", "getBurnTime", "getFractureTime", "getSplintFactor",
            "getWoundInfectionLevel", "getPlantainFactor", "getComfreyFactor", "getGarlicFactor", "getAdditionalPain", "getStiffness"}) do
        b[method] = function() return 0 end
    end
    for _, method in ipairs({"scratched", "isCut", "bitten", "isNeedBurnWash", "isBandageDirty"}) do b[method] = function() return false end end
    function b:getAlcoholLevel() return self.alcohol or 0 end
    function b:isInfectedWound() return self.infected == true end
    function b:isGetBandageXp() return self.latch end
    function b:getBandageType() return self.bandageType end
    function b:getBandageLife() return self.life or 0 end
    function b:getHealth() return 100 end
    function b:HasInjury() return self.blood == true or self.deep > 0 end
    return b
end

local function body(p)
    local parts, list = {}, {}
    for index, name in ipairs(names) do parts[name] = newPart(name, index - 1); list[index] = parts[name] end
    p.parts, p.wounds = parts, 0
    local damage = {}
    function damage:getBodyParts() return G.list(list) end
    function damage:getBodyPart(kind) return parts[kind] end
    function damage:getOverallBodyHealth() return 100 - 4 * p.wounds end
    function damage:getHealth() return self:getOverallBodyHealth() end
    function damage:getNumPartsBleeding()
        local n = 0
        for _, part in ipairs(list) do if part:bleeding() then n = n + 1 end end
        return n
    end
    function damage:getNumPartsBitten() return 0 end
    function damage:isInfected() return false end
    function damage:getApparentInfectionLevel() return 0 end
    function damage:getColdStrength() return 0 end
    function damage:getThermoregulator() return nil end
    function p:getBodyDamage() return damage end
end

-- IsoPlayer.updateFootInjuries, once each update of the survivor: barefoot on glass, a foot without a deep wound with glass in it
-- gets one (the game picks a foot at random each update; the first such foot is where a run of picks lands within a few updates).
local function feet(p)
    local shoes = p.worn.Shoes
    if shoes then return end
    local square = p:getSquare()
    if not (square and square.glass) then return end
    for _, name in ipairs({"Foot_L", "Foot_R"}) do
        local foot = p.parts[name]
        if not (foot:isDeepWounded() and foot.glass) then
            foot.deep, foot.glass, foot.blood = 15, true, true
            p.wounds = p.wounds + 1
            W.cuts = (W.cuts or 0) + 1
            if W.onCut then W.onCut(foot) end
            return
        end
    end
end

-- ------------------------------------------------------------------ items and the timed actions

local function item(full, spec)
    spec = spec or {}
    local i = G.item(T, full, {weight = 0.1, favorite = spec.favorite, name = spec.name})
    i.power, i.alcoholic, i.category, i.slot = spec.power, spec.alcoholic, spec.category or "FirstAid", spec.slot
    function i:getBandagePower() return self.power or 0 end
    function i:isAlcoholic() return self.alcoholic == true end
    function i:isInfected() return false end
    function i:getDisplayCategory() return self.category end
    function i:IsDrainable() return spec.drainable == true end
    function i:getAlcoholPower() return spec.alcoholPower or 0 end
    function i:getCurrentUsesFloat() return 1 end
    function i:isBroken() return false end
    function i:isEquipped() return false end
    function i:getAttachedSlot() return -1 end
    function i:isWorn() return self.worn == true end
    return i
end
local function bandage(spec) return item("Base.Bandage", {power = 4, favorite = spec and spec.favorite}) end

-- ISApplyBandage:complete, as the game has it.
ISApplyBandage = {new = function(_, doctor, patient, it, part, doIt)
    local a = T.action(doctor, "ISApplyBandage", function()
        if doIt then
            local dirty = it:getType():find("Dirty", 1, true) ~= nil
            if part.latch and not dirty then addXp(doctor, Perks.Doctor, 5) end
            part.cover, part.latch, part.bandageType, part.life = true, false, it:getFullType(), dirty and 0 or 4
            part.alcoholicBandage = it:isAlcoholic()
            T.remove(it:getContainer(), it)
        else
            local back = item(part.bandageType, {power = 4})
            T.add(doctor:getInventory(), back)
            if part.life <= 0 then T.remove(doctor:getInventory(), back) end
            part.cover, part.bandageType, part.life = false, nil, 0
        end
    end)
    a.part, a.doIt = part, doIt
    function a:isValid() if doIt then return doctor:getInventory():contains(it) else return part.cover == true end end
    return a
end}
ISRemoveGlass = {new = function(_, doctor, patient, part, hands)
    local a = T.action(doctor, "ISRemoveGlass", function() addXp(doctor, Perks.Doctor, 15); part.glass = false end)
    a.part, a.hands = part, hands
    return a
end}
ISDisinfect = {new = function(_, doctor, patient, it, part)
    return T.action(doctor, "ISDisinfect", function() part.alcohol = (part.alcohol or 0) + it:getAlcoholPower() end)
end}
ISStitch = {new = function(_, doctor, patient, it, part, doIt)
    return T.action(doctor, "ISStitch", function()
        if part.stitchLatch then addXp(doctor, Perks.Doctor, 15); part.stitchLatch = false end
        part.stitches = doIt
        -- BodyPart.setStitched(true): bleeding and the deep wound end.
        if doIt then part.blood, part.deep = false, 0 end
        if it then T.remove(it:getContainer(), it) end
    end)
end}
ISUnequipAction = {new = function(_, p, it)
    local a = T.action(p, "ISUnequipAction", function()
        for slot, worn in pairs(p.worn) do if worn == it then p.worn[slot] = nil end end
        it.worn = false
    end)
    a.item = it
    return a
end}
ISWearClothing = {new = function(_, p, it)
    local a = T.action(p, "ISWearClothing", function() p.worn[it.slot] = it; it.worn = true end)
    a.item = it
    function a:isValid() return p:getInventory():contains(it) end
    return a
end}

-- ------------------------------------------------------------------ the survivor and the world

local function weight(container)
    local total = 0
    for _, it in ipairs(container.items) do
        total = total + (it.weight or 0)
        if it.inventory then total = total + weight(it.inventory) end
    end
    return total
end

-- A survivor at (100, 100) wearing socks and shoes.
local function survivor(spec)
    spec = spec or {}
    Presence.policy.idle = 0
    local p = T.playerNew()
    T.now = T.now + 200000
    Presence.touch(p, T.now - 200000)
    p.noXP, p.sitting = true, false
    p.meditation, p.yoga = 0, {0, 0, 100}
    p.xpOf, p.levels = {Doctor = 0}, {}
    p.square = W.square(100, 100, 0)
    p.worn = {}
    body(p)
    function p:getXp() return {getXP = function(_, which) return type(which) == "table" and p.xpOf[which.name] or p.xp end, getMultiplier = function() return 1 end,
        getPerkBoost = function() return 1 end} end
    function p:getPerkLevel(perk) return perk == Perks.Meditation and self.meditation or self.levels[perk and perk.name] or 0 end
    function p:getMaxWeight() return 50 end
    function p:getInventoryWeight() return weight(self.inventory) end
    function p:getPrimaryHandItem() return nil end
    function p:getSecondaryHandItem() return nil end
    function p:getCurrentSquare() return self:getSquare() end
    function p:isTimedActionInstant() return false end
    function p:getAlreadyReadPages() return 0 end
    function p:getPainEffect() return 0 end
    function p:getPainDelta() return 0 end
    function p:hasFullInventory() return false end
    function p:getOnlineID() return 0 end
    function p:getWornItems()
        return {getItem = function(_, slot) return p.worn[slot] end,
            contains = function(_, it) for _, worn in pairs(p.worn) do if worn == it then return true end end return false end}
    end
    local moodles = p.getMoodles
    function p:getMoodles() local m = moodles(self); m.Update = function() end; return m end
    for _, name in ipairs({"SetVariable", "faceThisObject", "facePosition", "setMetabolicTarget", "playSound", "reportEvent"}) do p[name] = function() end end
    function p:isTurning() return false end
    function p:shouldBeTurning() return false end
    p.inventory.Remove = function(self, it) T.remove(self, it) end
    p.inventory.AddItem = function(self, it) T.add(self, it); return it end
    if not spec.barefoot then
        local socks = item("Base.Socks_Ankle", {slot = "Socks", category = "Clothing", name = "Ankle Socks"})
        local shoes = item("Base.Shoes_Black", {slot = "Shoes", category = "Clothing", name = "Black Shoes"})
        for _, worn in ipairs({socks, shoes}) do T.add(p.inventory, worn); p.worn[worn.slot] = worn; worn.worn = true end
        p.socks, p.shoes = socks, shoes
    end
    return p
end

-- What the glass loop and its patch-up take: tweezers, two suture needles, alcohol wipes, four bandages.
local function kit(p)
    T.add(p.inventory, item("Base.Tweezers", {name = "Tweezers"}))
    for _ = 1, 2 do T.add(p.inventory, item("Base.SutureNeedle", {name = "Suture Needle"})) end
    T.add(p.inventory, item("Base.AlcoholWipes", {name = "Alcohol Wipes", drainable = true, alcoholPower = 4}))
    for _ = 1, 4 do T.add(p.inventory, bandage()) end
end

-- A schoolbag in the main inventory, its own container inside it.
local function bag(p)
    local inner = T.container(0, 0)
    inner.root = p.inventory
    local it = G.item(T, "Base.Bag_Schoolbag", {kind = "InventoryContainer", weight = 1})
    it.inventory = inner
    inner.containingItem = it
    function it:getInventory() return inner end
    T.add(p.inventory, it)
    return inner
end

local function reset()
    files = {}
    IdleTraining.reload()
    W.squares, W.traps, W.walked, W.cuts, W.onCut = {}, {}, 0, 0, nil
    W.unreachable, G.loaded = nil, 48
    W.roll = function() return 1 end
    options.bandage, options.glass, options.health = false, false, 80
    W.present = true
    T.client = false
    GlassLoop.seen = nil
    Books.volumeFor = W.volumeFor
end
W.volumeFor = Books.volumeFor

local function glassAt(x, y) local square = W.square(x, y, 0); square.glass = true; function square:getBrokenGlass() return self.glass and {} or nil end; return square end

local function head(p) return Q.getTimedActionQueue(p).queue[1] end
-- W.present: the player is at the controls (the mouse moves every second).
local function step(p, ms)
    T.now = T.now + (ms or 1000)
    if W.present then Presence.touch(p, T.now) end
    feet(p)
    C.update(p)
end
local function act(a)
    if a.isValid and a:isValid() == false then a:stop() return end
    if a.complete then a:complete() end
    a:perform()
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
local function start(p, spec)
    local ok, why = C.start(p, "plan", false, spec)
    assert(ok, why)
end
local function count(container, full)
    local n = 0
    for _, it in ipairs(container.items) do if it.fullType == full then n = n + 1 end end
    return n
end
local function at(p, x, y) local square = p:getSquare(); return square:getX() == x and square:getY() == y end
-- The actions queued, in order, by type.
local function history(p, from)
    local out = {}
    for index = from or 1, #p.history do out[#out + 1] = p.history[index] end
    return table.concat(out, ",")
end
local function first(list, kind) for index, value in ipairs(list) do if value == kind then return index end end end
local function last(list, kind) local found for index, value in ipairs(list) do if value == kind then found = index end end return found end

local function index(p, kind, nth)
    local seen = 0
    for i, value in ipairs(p.history) do
        if value == kind then seen = seen + 1; if seen == (nth or 1) then return i end end
    end
end
local function lastOf(p, kind) local found for i, value in ipairs(p.history) do if value == kind then found = i end end return found end
local function patched(p)
    return not Receipt.owed(p) and p.parts.Foot_L.cover == true and p.parts.Foot_R.cover == true
        and p.parts.Foot_L.stitches == true and p.parts.Foot_R.stitches == true
end
local function run(p, n) for _ = 1, n do step(p); local a = head(p); if a and a.Type ~= "ISQueueActionsAction" then act(a) end end end

-- Bandage practice -------------------------------------------------------------------------------------------------------------

test("bandage practice: a spare dressing on each healthy part for the game's 5 XP, off again each time, and back to its bag", function()
    reset()
    options.bandage = true
    local p = survivor()
    local inner = bag(p)
    -- Six bandages in the bag: one spare beyond the last five.
    for _ = 1, 6 do T.add(inner, bandage()) end
    start(p, "firstaid|alternate")
    -- By hand: the first healthy part with its latch set is the first of the body's list, the left hand: 5 XP, then the dressing off.
    assert(until_(p, function() return p.xpOf.Doctor == 5 and not p.parts.Hand_L.cover end, 200), "one cycle: " .. p.xpOf.Doctor .. " " .. history(p))
    assert(p.parts.Hand_L.latch == false, "the game's latch is cleared by the dressing")
    -- Each of the 17 parts pays once: 85; then the game pays nothing more and nothing more is tried.
    local function bare() for _, part in pairs(p.parts) do if part.cover then return false end end return true end
    -- One spare is out of the bag at a time: the one brought out goes on part after part.
    local most = 0
    assert(until_(p, function()
        most = math.max(most, count(p.inventory, "Base.Bandage"))
        return p.xpOf.Doctor == 85 and bare()
    end, 3000), "every part: " .. p.xpOf.Doctor)
    assert(most == 1, "bandages out of the bag at once: " .. most)
    local tries = #p.history
    run(p, 40)
    assert(p.xpOf.Doctor == 85 and #p.history == tries, "no more dressings once the game stops paying: " .. history(p, tries + 1))
    for name, part in pairs(p.parts) do assert(not part.cover, name .. " has no practice dressing left on") end
    local reason = C.status(p).plan.entries[1].reason or ""
    assert(reason:find("No healthy body part pays bandage XP", 1, true), reason)
    C.stop(p)
    ISTimedActionQueue.clear(p)
    until_(p, function() return not Receipt.owed(p) and #C.loans(p) == 0 end, 400)
    assert(count(inner, "Base.Bandage") == 6 and count(p.inventory, "Base.Bandage") == 0,
        "the dressing went back to its bag: " .. count(inner, "Base.Bandage") .. " in it, " .. count(p.inventory, "Base.Bandage") .. " out")
end)

test("bandage practice keeps the last five of a kind, a favourite among them, and uses nothing then", function()
    reset()
    options.bandage = true
    local p = survivor()
    for _ = 1, 4 do T.add(p.inventory, bandage()) end
    T.add(p.inventory, bandage({favorite = true}))
    start(p, "firstaid|alternate")
    run(p, 20)
    assert(p.xpOf.Doctor == 0 and count(p.inventory, "Base.Bandage") == 5 and not index(p, "ISApplyBandage"), history(p))
    local reason = C.status(p).plan.entries[1].reason or ""
    assert(reason:find("No spare bandage or rag", 1, true), reason)
    C.stop(p)
end)

test("with both off, First Aid cannot be started and says where to turn it on", function()
    reset()
    local p = survivor()
    local ok, why = C.start(p, "plan", false, "firstaid|alternate")
    assert(not ok and tostring(why):find("Settings", 1, true), tostring(why))
end)

-- The glass loop ------------------------------------------------------------------------------------------------------------------

test("the glass loop: socks and shoes off, glass out until health 80, step off, the same socks and shoes on, then patched once", function()
    reset()
    options.glass = true
    local p = survivor()
    kit(p)
    glassAt(102, 100)
    start(p, "firstaid|alternate")
    -- By hand: stepping on cuts both feet (100 - 8 = 92); each pull cuts that foot again (88, 84, 80); at 80 the round stops after
    -- three pulls, 45 XP, five cuts.
    assert(until_(p, function() local round = GlassLoop.round(p); return round ~= nil and round.stop ~= nil end, 400), "the round stops: " .. history(p))
    assert(GlassLoop.round(p).stop == "health is down to 80", GlassLoop.round(p).stop)
    assert(p.xpOf.Doctor == 45 and W.cuts == 5, "three pulls: " .. p.xpOf.Doctor .. " XP, " .. W.cuts .. " cuts")
    -- Only glass out between pulls, though Autopilot's first aid is on and the feet bleed: no dressing, disinfecting or stitching.
    assert(Options.firstAid() == true)
    for _, kind in ipairs(p.history) do
        assert(kind ~= "ISApplyBandage" and kind ~= "ISDisinfect" and kind ~= "ISStitch", "nothing between pulls: " .. history(p))
    end
    assert(until_(p, function() return patched(p) end, 800), "patched: " .. history(p))
    -- The order the user asked for: off, glass out, step off, socks then shoes on, and only then the patch-up.
    local shoesOff, socksOff = index(p, "ISUnequipAction", 1), index(p, "ISUnequipAction", 2)
    local firstPull, thirdPull = index(p, "ISRemoveGlass", 1), index(p, "ISRemoveGlass", 3)
    local stepOff, socksOn, shoesOn = index(p, "ISWalkToTimedAction", 2), index(p, "ISWearClothing", 1), index(p, "ISWearClothing", 2)
    local care = math.min(index(p, "ISApplyBandage") or 1e9, index(p, "ISDisinfect") or 1e9, index(p, "ISStitch") or 1e9)
    assert(shoesOff < socksOff and socksOff < firstPull and thirdPull < stepOff and stepOff < socksOn and socksOn < shoesOn and shoesOn < care,
        history(p))
    assert(p.worn.Socks == p.socks and p.worn.Shoes == p.shoes, "the same socks and shoes, in their own slots")
    assert(at(p, 101, 100) and not p:getSquare().glass, "off the glass, beside it")
    for _, name in ipairs({"Foot_L", "Foot_R"}) do
        local foot = p.parts[name]
        assert(not foot.glass and foot.stitches and foot.cover and (foot.alcohol or 0) > 0, name .. " glass out, disinfected, stitched and dressed")
    end
    run(p, 30)
    assert(not index(p, "ISUnequipAction", 3), "no second round on wounded feet: " .. history(p))
    local reason = C.status(p).plan.entries[1].reason or ""
    assert(reason:find("Waits", 1, true), reason)
    C.stop(p)
end)

test("the glass loop stops at once on an infected wound and patches up", function()
    reset()
    options.glass = true
    local p = survivor()
    kit(p)
    glassAt(102, 100)
    -- The third cut (the first after a pull) comes infected.
    W.onCut = function(foot) if W.cuts == 3 then foot.infected = true end end
    start(p, "firstaid|alternate")
    assert(until_(p, function() return patched(p) end, 800), history(p))
    assert(p.xpOf.Doctor >= 15 and index(p, "ISRemoveGlass", 1) and not (index(p, "ISRemoveGlass", 2) and index(p, "ISRemoveGlass", 2) < index(p, "ISWearClothing", 1)),
        "one pull, then off: " .. history(p))
    C.stop(p)
end)

test("the glass loop stops when the next First Aid book is due", function()
    reset()
    options.glass = true
    local p = survivor()
    kit(p)
    glassAt(102, 100)
    -- Volume 1 is due at the start; once 30 XP is in, volume 2 is, with pages to read.
    Books.volumeFor = function() return p.xpOf.Doctor >= 30 and {volume = 2, info = {}} or {volume = 1} end
    start(p, "firstaid|alternate")
    assert(until_(p, function() local round = GlassLoop.round(p); return round ~= nil and round.stop ~= nil end, 400), history(p))
    assert(GlassLoop.round(p).stop == "the next First Aid book is due" and p.xpOf.Doctor == 30, GlassLoop.round(p).stop .. " " .. p.xpOf.Doctor)
    assert(until_(p, function() return patched(p) end, 800), history(p))
    C.stop(p)
end)

test("the glass loop never starts while you are away, and a round stops when you go away", function()
    reset()
    options.glass = true
    local p = survivor()
    kit(p)
    glassAt(102, 100)
    W.present = false
    Presence.pin(p, true)
    start(p, "firstaid|alternate")
    run(p, 20)
    assert(not index(p, "ISUnequipAction") and p.worn.Shoes == p.shoes, history(p))
    local reason = C.status(p).plan.entries[1].reason or ""
    assert(reason:find("only while you are at the controls", 1, true), reason)
    C.stop(p)
    ISTimedActionQueue.clear(p)
    run(p, 5)
    reset()
    options.glass = true
    p = survivor()
    kit(p)
    glassAt(102, 100)
    start(p, "firstaid|alternate")
    assert(until_(p, function() return p.xpOf.Doctor >= 15 end, 400), history(p))
    W.present = false
    Presence.pin(p, true)
    assert(until_(p, function() return patched(p) end, 800), history(p))
    assert(p.worn.Shoes == p.shoes and not p:getSquare().glass, "off the glass with the shoes on")
    C.stop(p)
end)

test("Stop in the middle of a round: off the glass, the socks and shoes back on, and first aid sees to the feet", function()
    reset()
    options.glass, options.health = true, 60
    local p = survivor()
    kit(p)
    glassAt(102, 100)
    start(p, "firstaid|alternate")
    assert(until_(p, function() return p.xpOf.Doctor >= 15 end, 400), history(p))
    C.stop(p)
    ISTimedActionQueue.clear(p)
    assert(until_(p, function() return patched(p) end, 800), history(p))
    assert(p.worn.Socks == p.socks and p.worn.Shoes == p.shoes and not p:getSquare().glass, "off the glass, socks and shoes on")
    C.stop(p)
end)

test("a zombie in view: the survivor steps off the glass at once, and the round ends with the patch-up once it is gone", function()
    reset()
    options.glass, options.health = true, 60
    local p = survivor()
    kit(p)
    glassAt(102, 100)
    start(p, "firstaid|alternate")
    assert(until_(p, function() return p.xpOf.Doctor >= 15 end, 400), history(p))
    p.zombies = 1
    assert(until_(p, function() return not p:getSquare().glass end, 60), "stepped off: " .. history(p))
    p.zombies = 0
    local back = false
    assert(until_(p, function() back = back or p:getSquare().glass == true; return patched(p) end, 800), history(p))
    assert(not back, "the round did not go back onto the glass: " .. history(p))
    assert(p.worn.Socks == p.socks and p.worn.Shoes == p.shoes, "socks and shoes back on")
    C.stop(p)
end)

test("a hungry, bored survivor with food and a book still finishes the round first: no other care while it stands on the glass", function()
    reset()
    options.glass = true
    local p = survivor()
    kit(p)
    glassAt(102, 100)
    -- After the first pull: bored, and peckish (the first hunger moodle, due, not critical), with a book and a snack carried.
    W.onCut = function()
        if W.cuts ~= 3 then return end
        p.values.BOREDOM, p.values.HUNGER, p.hungerMoodle = 80, 0.2, 1
        T.add(p.inventory, T.item("Literature", {name = "Magazine", boredom = -30}))
        T.add(p.inventory, T.item("Food", {name = "Crisps", hunger = -0.1, calories = 200}))
    end
    -- At the controls but not touching them (away only after ten minutes): Autopilot's small help is allowed after ten seconds.
    local awayMs = Options.awayMs
    Options.awayMs = function() return 600000 end
    W.present = false
    Presence.touch(p, T.now)
    start(p, "firstaid|alternate")
    local ok = until_(p, function() return patched(p) end, 800)
    Options.awayMs = awayMs
    assert(ok, history(p))
    local firstPull, stepOff = index(p, "ISRemoveGlass", 1), index(p, "ISWalkToTimedAction", 2)
    for i = firstPull, stepOff do assert(p.history[i] ~= "read" and p.history[i] ~= "eat", "nothing else on the glass: " .. history(p)) end
    assert(p.xpOf.Doctor >= 45, "the round ran to the stop: " .. p.xpOf.Doctor)
    C.stop(p)
end)

print("PASS " .. passes .. " first aid practice cases")
