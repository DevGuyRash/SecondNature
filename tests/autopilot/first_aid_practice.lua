-- 0.30.0's First Aid practice end to end: bandage practice and the glass loop as a plan entry through the real Controller, Recovery,
-- Runner, Registry, Receipt, Saved, FirstAid and Treat over the contract doubles. The ground and walks are tests/autopilot/roam_game.lua's; the
-- body and the timed actions below are transcribed from the installed game (tests/autopilot/stock_first_aid_practice.lua reads those files):
--   * ISApplyBandage:complete pays 5 First Aid XP when the part's getBandageXp latch is set and the dressing is not dirty; the
--     dressing clears the latch (BodyPart.setBandaged); taking it off gives back a new item of its type, used up only when its life
--     ran out, and a healthy part's dressing loses no life.
--   * IsoPlayer.updateFootInjuries: no shoes with condition above 0, standing on broken glass: each update a foot without a deep wound
--     with glass in it gets one (generateDeepShardWound: deep wound, glass, bleeding). Socks do not protect.
--   * ISRemoveGlass:complete pays 15 every time and takes the glass out; ISStitch:complete pays 15 once a part (isGetStitchXp);
--     ISDisinfect pays nothing.
-- What health does is this test world's own rule, so that every count can be worked out by hand: each shard wound takes 4 off
-- overall health (100 - 4 x wounds).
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
local GlassLoop = require "SecondNature/Autopilot/GlassLoop"
local Books = require "SecondNature/Autopilot/Books"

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
    function b:getStitchTime() return self.stitches and (self.stitchTime or 5) or 0 end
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
    if shoes and not shoes.broken then return end
    -- A server sends the cut a moment later: W.cutDelay updates go by first, W.noCut never cuts.
    if W.noCut then return end
    if W.cutDelay and W.cutDelay > 0 then W.cutDelay = W.cutDelay - 1; return end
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
    function i:isBroken() return self.broken == true end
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
    return T.action(doctor, doIt and "ISStitch" or "ISUnstitch", function()
        if doIt and part.stitchLatch then addXp(doctor, Perks.Doctor, 15); part.stitchLatch = false end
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
    -- ISWearClothing:isValid: carried and not broken (W.refuseWear: the game refuses that many tries first).
    function a:isValid()
        if W.refuseWear and W.refuseWear > 0 then W.refuseWear = W.refuseWear - 1; return false end
        return p:getInventory():contains(it) and not it.broken
    end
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
    local stats = p.getStats
    function p:getStats() local s = stats(self); s.getNumVeryCloseZombies = function() return p.close or 0 end; return s end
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

-- What the glass loop and its patch-up take: tweezers, two suture needles, alcohol wipes, seven bandages (two beyond the last five).
local function kit(p)
    T.add(p.inventory, item("Base.Tweezers", {name = "Tweezers"}))
    for _ = 1, 2 do T.add(p.inventory, item("Base.SutureNeedle", {name = "Suture Needle"})) end
    T.add(p.inventory, item("Base.AlcoholWipes", {name = "Alcohol Wipes", drainable = true, alcoholPower = 4}))
    for _ = 1, 7 do T.add(p.inventory, bandage()) end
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
    W.refuseWalk, W.refuseWear, W.noCut, W.cutDelay = nil, nil, nil, nil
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

-- ISWalkToTimedAction:isValid refuses a square it cannot get to (W.unreachable), and every walk while W.refuseWalk is set (as the
-- stock walk does on fast-forward above speed 2).
local walkTo = ISWalkToTimedAction.new
ISWalkToTimedAction.new = function(self, p, square)
    local a = walkTo(self, p, square)
    function a:isValid()
        if W.refuseWalk then return false end
        return not (W.unreachable and W.unreachable[square:getX() .. ":" .. square:getY()])
    end
    return a
end
local advance = Books.advance
local function round(p) return GlassLoop.round(p) end
local function stopped(p) local r = round(p); return r ~= nil and r.stop ~= nil end
-- A glass round on (102, 100), the survivor at (100, 100): the clear square beside it is (101, 100).
local function glassRound(spec)
    reset()
    Books.advance = advance
    options.glass = true
    if spec and spec.health then options.health = spec.health end
    local p = survivor(spec)
    kit(p)
    glassAt(102, 100)
    return p
end

test("the glass loop: walk beside the glass, shoes and socks off there, glass out until health 80, shoes and socks on, step off, patched", function()
    local p = glassRound()
    start(p, "firstaid|alternate")
    -- By hand: stepping on cuts both feet (100 - 8 = 92); each pull cuts that foot again (88, 84, 80); at 80 the round stops after
    -- three pulls, 45 XP, five cuts.
    assert(until_(p, function() return stopped(p) end, 400), "the round stops: " .. history(p))
    assert(round(p).stop == "health is down to 80", round(p).stop)
    assert(p.xpOf.Doctor == 45 and W.cuts == 5, "three pulls: " .. p.xpOf.Doctor .. " XP, " .. W.cuts .. " cuts")
    -- Only glass out between pulls, though Autopilot's first aid is on and the feet bleed: no dressing, disinfecting or stitching.
    assert(Options.firstAid() == true)
    for _, kind in ipairs(p.history) do
        assert(kind ~= "ISApplyBandage" and kind ~= "ISDisinfect" and kind ~= "ISStitch", "nothing between pulls: " .. history(p))
    end
    assert(until_(p, function() return patched(p) end, 800), "patched: " .. history(p))
    -- The order: to the square beside the glass, shoes then socks off there, onto the glass, glass out; then shoes and socks back on
    -- where it stands (no new cut once the shoes are on), off the glass, and only then first aid.
    local approach, shoesOff, socksOff = index(p, "ISWalkToTimedAction", 1), index(p, "ISUnequipAction", 1), index(p, "ISUnequipAction", 2)
    local stepOn, firstPull, thirdPull = index(p, "ISWalkToTimedAction", 2), index(p, "ISRemoveGlass", 1), index(p, "ISRemoveGlass", 3)
    local shoesOn, socksOn, stepOff = index(p, "ISWearClothing", 1), index(p, "ISWearClothing", 2), index(p, "ISWalkToTimedAction", 3)
    local care = math.min(index(p, "ISApplyBandage") or 1e9, index(p, "ISDisinfect") or 1e9, index(p, "ISStitch") or 1e9)
    assert(approach < shoesOff and shoesOff < socksOff and socksOff < stepOn and stepOn < firstPull and thirdPull < shoesOn
        and shoesOn < socksOn and socksOn < stepOff and stepOff < care, history(p))
    assert(W.cuts == 5, "no cut once the shoes went back on: " .. W.cuts)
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

test("round two: healed stitches come out and the dressings come off the healed feet first, then the next round starts", function()
    local p = glassRound()
    start(p, "firstaid|alternate")
    assert(until_(p, function() return patched(p) end, 800), history(p))
    -- Days later: the stitches are good (stitch time past 40) and every wound timer under the dressings is 0; health is back.
    for _, name in ipairs({"Foot_L", "Foot_R"}) do p.parts[name].stitchTime = 50 end
    p.wounds = 0
    -- The first round used both suture needles: two more for the second.
    for _ = 1, 2 do T.add(p.inventory, item("Base.SutureNeedle", {name = "Suture Needle"})) end
    local from = #p.history + 1
    assert(until_(p, function() return index(p, "ISUnequipAction", 3) ~= nil end, 400), "a second round: " .. history(p, from) .. " / " .. tostring(C.status(p).plan.entries[1].reason) .. " bandages " .. count(p.inventory, "Base.Bandage"))
    local h = history(p, from)
    assert(h:find("ISUnstitch,ISUnstitch", 1, true) or h:find("ISUnstitch", 1, true), "the stitches came out: " .. h)
    for _, name in ipairs({"Foot_L", "Foot_R"}) do assert(not p.parts[name].cover and not p.parts[name].stitches, name .. " bare") end
    C.stop(p)
end)

test("the glass loop stops at once on an infected wound and patches up", function()
    local p = glassRound()
    -- The third cut (the first after a pull) comes infected.
    W.onCut = function(foot) if W.cuts == 3 then foot.infected = true end end
    start(p, "firstaid|alternate")
    assert(until_(p, function() return patched(p) end, 800), history(p))
    assert(index(p, "ISRemoveGlass", 1) and not (index(p, "ISRemoveGlass", 2) and index(p, "ISRemoveGlass", 2) < index(p, "ISWearClothing", 1)),
        "one pull, then the way out: " .. history(p))
    C.stop(p)
end)

test("when the next First Aid book is due the round stops, and the book waits until first aid has seen to the feet", function()
    local p = glassRound()
    -- Volume 1 is due at the start; once 30 XP is in, volume 2 is, with pages to read. A book read is a "read" action here.
    Books.volumeFor = function() return p.xpOf.Doctor >= 30 and {volume = 2, info = {perk = Perks.Doctor}} or {volume = 1} end
    Books.advance = function(player)
        ISTimedActionQueue.add(T.action(player, "read"))
        return true
    end
    start(p, "firstaid|alternate")
    assert(until_(p, function() return stopped(p) end, 400), history(p))
    assert(round(p).stop == "the next First Aid book is due" and p.xpOf.Doctor == 30, round(p).stop .. " " .. p.xpOf.Doctor)
    local done
    assert(until_(p, function()
        if not done and patched(p) then done = #p.history end
        return done ~= nil
    end, 800), history(p))
    local read = index(p, "read")
    assert(not read or read > done, "no book before both feet are dressed: " .. history(p))
    C.stop(p)
end)

test("the glass loop never starts while you are away", function()
    local p = glassRound()
    W.present = false
    Presence.pin(p, true)
    start(p, "firstaid|alternate")
    run(p, 20)
    assert(not index(p, "ISWalkToTimedAction") and p.worn.Shoes == p.shoes, history(p))
    local reason = C.status(p).plan.entries[1].reason or ""
    assert(reason:find("only while you are at the controls", 1, true), reason)
    C.stop(p)
end)

test("going away during the walk to the glass ends the round there: the shoes never come off and no foot is cut", function()
    local p = glassRound()
    -- The glass farther off, so the walk takes a while: the survivor goes AFK while it is under way.
    W.squares["102:100:0"].glass = false
    glassAt(106, 100)
    start(p, "firstaid|alternate")
    for _ = 1, 100 do
        step(p)
        local a = head(p)
        if a and a.Type == "ISWalkToTimedAction" then break end
        if a then act(a) end
    end
    assert(head(p) and head(p).Type == "ISWalkToTimedAction", "the walk to the glass: " .. history(p))
    W.present = false
    Presence.pin(p, true)
    local onGlass = false
    until_(p, function() onGlass = onGlass or p:getSquare().glass == true; return round(p) == nil end, 200)
    assert(round(p) == nil and not onGlass and W.cuts == 0, "no glass, no cut: " .. history(p))
    assert(not index(p, "ISUnequipAction") and p.worn.Shoes == p.shoes and p.worn.Socks == p.socks, "the shoes stayed on: " .. history(p))
    C.stop(p)
end)

test("glass it cannot get to: the walk fails twice with the shoes on, and the round ends with a reason", function()
    local p = glassRound()
    W.unreachable = {["101:100"] = true}
    start(p, "firstaid|alternate")
    run(p, 60)
    local reason = C.status(p).plan.entries[1].reason or ""
    assert(round(p) == nil and reason:find("No broken glass it can get to", 1, true), reason .. ": " .. history(p))
    assert(not index(p, "ISWalkToTimedAction", 3), "two walks, then passed over: " .. history(p))
    assert(not index(p, "ISUnequipAction") and p.worn.Shoes == p.shoes and W.cuts == 0, history(p))
    C.stop(p)
end)

test("Stop in the middle of a round, with every walk and the first wear refused: the shoes still go back on and first aid still runs", function()
    local p = glassRound({health = 60})
    start(p, "firstaid|alternate")
    assert(until_(p, function() return p.xpOf.Doctor >= 15 end, 400), history(p))
    -- Fast-forward above speed 2: the game refuses every walk; and the game refuses the first three tries to put the shoes on.
    W.refuseWalk, W.refuseWear = true, 3
    C.stop(p)
    ISTimedActionQueue.clear(p)
    assert(until_(p, function() return patched(p) end, 800), history(p))
    assert(p.worn.Socks == p.socks and p.worn.Shoes == p.shoes, "shoes and socks on")
    local cuts = W.cuts
    run(p, 20)
    assert(W.cuts == cuts, "shoes on: no more cuts, though it is still on the glass")
    C.stop(p)
end)

test("a zombie very close: the round stops at once, shoes on first, off the glass, and it does not go back once the zombie is gone", function()
    local p = glassRound({health = 60})
    start(p, "firstaid|alternate")
    assert(until_(p, function() return p.xpOf.Doctor >= 15 end, 400), history(p))
    p.close = 1
    local cuts
    assert(until_(p, function() cuts = W.cuts; return p.worn.Shoes == p.shoes end, 30), "shoes on at once: " .. history(p))
    p.close = 0
    local back = false
    assert(until_(p, function() back = back or (p:getSquare().glass == true and round(p) == nil); return patched(p) end, 800), history(p))
    assert(not back and W.cuts == cuts, "no cut after the shoes, and not back onto the glass: " .. history(p))
    C.stop(p)
end)

test("health at 50 or below: the round's way out comes before the low-health pause, and the feet are seen to", function()
    local p = glassRound({health = 60})
    start(p, "firstaid|alternate")
    assert(until_(p, function() return p.xpOf.Doctor >= 15 end, 400), history(p))
    -- A sudden fall to 44 (the test world's rule: 4 off for each wound).
    p.wounds = 14
    assert(until_(p, function() return patched(p) end, 800), "patched at low health: " .. history(p))
    assert(p.worn.Shoes == p.shoes and not p:getSquare().glass, "shoes on and off the glass")
    C.stop(p)
end)

test("a server's slow cut: the round keeps the survivor on the glass for it, and ends with the way out when none comes", function()
    local p = glassRound()
    W.cutDelay = 4
    start(p, "firstaid|alternate")
    assert(until_(p, function() return p.xpOf.Doctor >= 15 end, 400), "the late cut is waited for: " .. history(p))
    C.stop(p)
    ISTimedActionQueue.clear(p)
    until_(p, function() return patched(p) end, 800)
    p = glassRound()
    W.noCut = true
    start(p, "firstaid|alternate")
    local why
    until_(p, function() local r = round(p); why = why or (r and r.stop); return why ~= nil and round(p) == nil end, 400)
    assert(why == "the glass did not cut" and p.worn.Shoes == p.shoes and p.worn.Socks == p.socks, tostring(why) .. ": " .. history(p))
    C.stop(p)
end)

test("broken shoes stay on: only the socks come off and go back on", function()
    local p = glassRound()
    p.shoes.broken = true
    start(p, "firstaid|alternate")
    assert(until_(p, function() return patched(p) end, 800), history(p))
    assert(index(p, "ISUnequipAction", 1) and not index(p, "ISUnequipAction", 2), "one item off: " .. history(p))
    assert(p.worn.Shoes == p.shoes and p.worn.Socks == p.socks, "both worn at the end")
    C.stop(p)
end)

test("a round starts only with spares for both feet: two dressings beyond the last five and two stitches", function()
    local p = glassRound()
    -- Six bandages (one spare) and one suture needle.
    local list = p.inventory.items
    for index = #list, 1, -1 do
        local it = list[index]
        if it.fullType == "Base.SutureNeedle" and not p.removedSuture then p.removedSuture = true; table.remove(list, index) end
    end
    for index = #list, 1, -1 do if list[index].fullType == "Base.Bandage" then table.remove(list, index); break end end
    start(p, "firstaid|alternate")
    run(p, 10)
    local reason = C.status(p).plan.entries[1].reason or ""
    assert(not index(p, "ISWalkToTimedAction") and reason:find("two spare clean bandages", 1, true) and reason:find("two suture needles", 1, true), reason)
    C.stop(p)
end)

test("a hungry, bored survivor with food and a book still finishes the round first: no other care while it stands on the glass", function()
    local p = glassRound()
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
    local firstPull, shoesOn = index(p, "ISRemoveGlass", 1), index(p, "ISWearClothing", 1)
    for i = firstPull, shoesOn do assert(p.history[i] ~= "read" and p.history[i] ~= "eat", "nothing else on the glass: " .. history(p)) end
    assert(p.xpOf.Doctor >= 45, "the round ran to the stop: " .. p.xpOf.Doctor)
    C.stop(p)
end)

test("bandage practice takes a dressing off a part whose wound has healed under it, then practises on it", function()
    reset()
    options.bandage = true
    local p = survivor()
    for _ = 1, 6 do T.add(p.inventory, bandage()) end
    -- Autopilot dressed the left hand for a wound that has since healed: the game set its latch again.
    p.parts.Hand_L.cover, p.parts.Hand_L.bandageType, p.parts.Hand_L.life, p.parts.Hand_L.latch = true, "Base.Bandage", 2, true
    start(p, "firstaid|alternate")
    assert(until_(p, function() return p.xpOf.Doctor >= 5 end, 200), history(p))
    -- By hand: the left hand is the first part of the body's list; off (no XP), then on (5 XP, the latch cleared).
    assert(p.xpOf.Doctor == 5 and p.parts.Hand_L.latch == false and history(p):find("^ISApplyBandage,ISApplyBandage"), "the old dressing came off, then the hand paid: " .. history(p))
    C.stop(p)
end)

print("PASS " .. passes .. " first aid practice cases")
