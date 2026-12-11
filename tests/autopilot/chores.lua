-- Tailoring and the inventory chores as plan entries, end to end: the real Controller, Recovery, Runner, Registry entries,
-- Receipt and Saved over the contract doubles. The game is a double where the chores touch it: tests/autopilot/chores_game.lua holds the
-- numbers read from the installed scripts, the clothing rules of Clothing.addPatch and removePatch, and a crafting logic made
-- from the installed recipes; tests/autopilot/stock_chores.lua checks those against the installed files and runs the installed timed
-- actions. Every expectation is worked out from those numbers or by hand, never read back from the code under test.
SecondNatureContractHarnessOnly = true
if loadTest then loadTest("autopilot/contracts.lua") else assert(loadfile("tests/autopilot/contracts.lua"))() end
SecondNatureContractHarnessOnly = nil
local G = loadTest and loadTest("autopilot/chores_game.lua") or assert(loadfile("tests/autopilot/chores_game.lua"))()
local T, C, Q = SecondNatureTest, SecondNatureTest.controller, ISTimedActionQueue
local Options = require "SecondNature/Autopilot/Options"
local Presence = SecondNatureTest.presence
local Recovery = require "SecondNature/Autopilot/Recovery"
local Receipt = require "SecondNature/Autopilot/Receipt"
local Registry = require "SecondNature/Autopilot/Registry"
local IdleTraining = require "SecondNature/Autopilot/IdleTraining"

Options.practiceCare = function() return false end
Options.strictRecoveryTier = function() return false end
function getGameSpeed() return 1 end
Presence.policy.idle, Recovery.dangerQuietMs = 0, 0
CharacterStat.STRESS, CharacterStat.UNHAPPINESS = "STRESS", "UNHAPPINESS"
Perks.Tailoring = {name = "Tailoring", getName = function() return "Tailoring" end, getXpForLevel = function() return 100 end,
    getTotalXpForLevel = function(_, level) return level * 100 end}
for _, name in ipairs({"THREAD", "SEWING_NEEDLE", "SCISSORS", "SHARP_KNIFE", "RIP_CLOTHING_COTTON", "RIP_CLOTHING_DENIM", "RIP_CLOTHING_LEATHER"}) do ItemTag[name] = name end
G.crafting(T)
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

-- The world ----------------------------------------------------------------------------------------------------------------
local W = {luck = true}
local function head(p) return Q.getTimedActionQueue(p).queue[1] end
local function step(p, ms) T.now = T.now + (ms or 1000); C.update(p) end
local function act(a)
    if a.isValid and a:isValid() == false then a:stop() return end
    a:perform()
end

-- The installed actions, as the game runs their complete(): checked against the installed files by tests/autopilot/stock_chores.lua.
local function inMain(p, item) return item:getContainer() == p.inventory end
ISRepairClothing = {new = function(_, p, clothing, part, fabric, thread, needle)
    local a = T.action(p, "ISRepairClothing", function()
        clothing:addPatch(p, part, fabric)
        T.remove(fabric:getContainer(), fabric)
        thread.uses = thread.uses - 1
        if thread.uses <= 0 then T.remove(thread:getContainer(), thread) end
        p.xpOf.Tailoring = p.xpOf.Tailoring + G.patchXp
    end)
    a.clothing, a.part = clothing, part
    function a:isValid()
        return inMain(p, clothing) and inMain(p, fabric) and inMain(p, needle) and inMain(p, thread) and clothing:getPatchType(part) == nil
    end
    return a
end}
ISRemovePatch = {new = function(_, p, clothing, part, needle)
    local a = T.action(p, "ISRemovePatch", function()
        local patch = clothing.patches[part:index()]
        local fabric = ClothingPatchFabricType.fromIndex(patch.fabricIndex):toString()
        clothing:removePatch(part)
        if W.luck then
            T.add(p.inventory, G.item(T, G.strips[fabric], {fabricType = fabric}))
            p.xpOf.Tailoring = p.xpOf.Tailoring + G.unpickXp
        end
    end)
    function a:isValid() return inMain(p, clothing) and inMain(p, needle) and clothing:getPatchType(part) ~= nil end
    return a
end}
ISInventoryPaneContextMenu.removePatch = function(p, clothing, part, needle)
    if clothing:getContainer() ~= p.inventory then
        ISTimedActionQueue.add(ISInventoryTransferUtil.newInventoryTransferAction(p, clothing, clothing:getContainer(), p.inventory))
    end
    if needle:getContainer() ~= p.inventory then
        ISTimedActionQueue.add(ISInventoryTransferUtil.newInventoryTransferAction(p, needle, needle:getContainer(), p.inventory))
    end
    ISTimedActionQueue.add(ISRemovePatch:new(p, clothing, part, needle))
end
ISInventoryPaneContextMenu.transferIfNeeded = function(player, item)
    if item:getContainer() ~= player:getInventory() then
        ISTimedActionQueue.add(ISInventoryTransferUtil.newInventoryTransferAction(player, item, item:getContainer(), player:getInventory()))
    end
end
ISUnequipAction = {new = function(_, p, item)
    local a = T.action(p, "ISUnequipAction", function() item.worn = false end)
    a.item = item
    return a
end}
ISWearClothing = {new = function(_, p, item)
    local a = T.action(p, "ISWearClothing", function() item.worn = true end)
    a.item = item
    function a:isValid() return inMain(p, item) end
    return a
end}

-- A survivor in an empty room, Tailoring at the given level.
local function survivor(spec)
    spec = spec or {}
    Presence.policy.idle = 0
    local p = T.playerNew()
    T.now = T.now + 200000
    Presence.touch(p, T.now - 200000)
    p.noXP, p.sitting = true, false
    p.meditation, p.yoga = 0, {0, 0, 100}
    p.level, p.xpOf = spec.level or 0, {Tailoring = 0}
    local levelOf = p.getPerkLevel
    function p:getPerkLevel(which)
        if which == Perks.Tailoring then return self.level end
        return levelOf(self, which)
    end
    function p:getXp()
        return {getXP = function(_, which) return which == Perks.Tailoring and p.xpOf.Tailoring or p.xp end, getMultiplier = function() return 0.25 end}
    end
    function p:isTimedActionInstant() return false end
    function p:getPrimaryHandItem() return self.primary end
    function p:getSecondaryHandItem() return self.secondary end
    function p:getAlreadyReadPages() return 0 end
    function p:getPainEffect() return 0 end
    function p:getPainDelta() return 0 end
    return p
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
local function reset()
    files = {}
    IdleTraining.reload()
end

-- Things ------------------------------------------------------------------------------------------------------------------
local function needle(container)
    local item = G.item(T, "Base.Needle", {tags = {SEWING_NEEDLE = true}})
    return T.add(container, item)
end
local function thread(container, uses)
    local item = G.item(T, "Base.Thread", {tags = {THREAD = true}, uses = uses})
    function item:getCurrentUses() return self.uses end
    return T.add(container, item)
end
local function strips(container, fullType, n)
    local fabric = fullType == "Base.RippedSheets" and "Cotton" or fullType == "Base.DenimStrips" and "Denim" or "Leather"
    local list = {}
    for index = 1, n do
        local item = G.item(T, fullType, {fabricType = fabric})
        function item:getFabricType() return self.fabricType end
        list[index] = T.add(container, item)
    end
    return list
end
local function count(container, fullType)
    local n = 0
    for _, item in ipairs(container.items) do if item.fullType == fullType then n = n + 1 end end
    return n
end
local function patches(garment)
    local n = 0
    for _ in pairs(garment.patches) do n = n + 1 end
    return n
end
local function holes(garment)
    local n = 0
    for _ in pairs(garment.holes) do n = n + 1 end
    return n
end
-- Everything in the main inventory by full type: what a stop must leave as it found it.
local function contents(container)
    local list = {}
    for _, item in ipairs(container.items) do list[#list + 1] = item.fullType .. "#" .. item.id end
    table.sort(list)
    return table.concat(list, ",")
end

-- Tailoring ------------------------------------------------------------------------------------------------------------------

test("Tailoring patches a spare garment and unpicks every patch, for the game's XP, and leaves the garment as it began", function()
    reset()
    local p = survivor()
    local shirt = T.add(p.inventory, G.clothing(T, {covered = {0, 1, 2, 3}, name = "Plain shirt"}))
    needle(p.inventory)
    thread(p.inventory, 10)
    strips(p.inventory, "Base.RippedSheets", 9)
    start(p, "tailoring")
    local sewn = 0
    -- Four parts, each patched (2 XP) and unpicked with the strip given back (2 XP): luck is on, so all four strips return.
    assert(until_(p, function() return p.xpOf.Tailoring >= 16 end, 200), "Tailoring XP came: " .. tostring(C.status(p).message))
    sewn = p.xpOf.Tailoring
    assert(sewn == 16 or sewn >= 16 and sewn % 4 == 0, "4 parts x (2 for the patch + 2 for the strip back): " .. sewn)
    stopAll(p)
    assert(patches(shirt) == 0 and holes(shirt) == 0 and shirt:getContainer() == p.inventory, "the garment is as it was: no patch, no hole")
    -- 9 strips, 5 always kept: 4 are spare, so 4 patches a batch; unpicking gave each back (luck is on).
    assert(count(p.inventory, "Base.RippedSheets") == 9, "every strip came back: " .. count(p.inventory, "Base.RippedSheets"))
    -- One use of thread a patch.
    local used = 10 - 0
    for _, item in ipairs(p.inventory.items) do if item.fullType == "Base.Thread" then used = used - item.uses end end
    assert(used % 4 == 0 and used >= 4, "a use of thread per patch: " .. used)
end)

test("Tailoring uses only spare strips: the last five of a kind are kept, so it says what it needs", function()
    reset()
    local p = survivor()
    T.add(p.inventory, G.clothing(T, {}))
    needle(p.inventory)
    thread(p.inventory, 10)
    strips(p.inventory, "Base.RippedSheets", 5)
    start(p, "tailoring")
    for _ = 1, 30 do step(p) end
    local entry = C.status(p).plan.entries[1]
    assert(entry.status == "waiting" and entry.reason:find("cloth strips", 1, true), tostring(entry.reason))
    assert(p.xpOf.Tailoring == 0 and not Receipt.owed(p, "tailoring"), "nothing was sewn, nothing is owed")
    stopAll(p)
end)

test("it never touches a garment that is worn, held or a favourite, and never a part with a hole", function()
    reset()
    local p = survivor()
    local worn = T.add(p.inventory, G.clothing(T, {worn = true}))
    local favourite = T.add(p.inventory, G.clothing(T, {favorite = true}))
    local holed = T.add(p.inventory, G.clothing(T, {covered = {0, 1}, holes = {0, 1}}))
    needle(p.inventory)
    thread(p.inventory, 10)
    strips(p.inventory, "Base.RippedSheets", 12)
    start(p, "tailoring")
    for _ = 1, 40 do step(p) end
    local entry = C.status(p).plan.entries[1]
    assert(entry.status == "waiting" and entry.reason:find("spare garment", 1, true), "no garment it may use: " .. tostring(entry.reason))
    assert(patches(worn) == 0 and patches(favourite) == 0 and patches(holed) == 0 and holes(holed) == 2, "worn, favourite and holed garments were left alone")
    stopAll(p)
end)

-- Stopping at every step ---------------------------------------------------------------------------------------------------
-- The real-game check of the plan, in doubles: a chore stopped after any number of steps leaves nothing unexpected in the main
-- inventory, and every item it changed is restored or listed. build() makes a fresh survivor and the world, verify(p, w) checks
-- the end of a stop, and the run is also done to the end once.
local function everyStop(name, build, verify, limit)
    local longest = 0
    for stopAt = 0, limit or 40 do
        reset()
        local p, w = build()
        w = w or {}
        local ok, why = C.start(p, "plan", true, w.plan)
        assert(ok, why)
        for _ = 1, stopAt do
            step(p)
            local a = head(p)
            if a and a.Type ~= "ISQueueActionsAction" then act(a) end
        end
        local finished = not C.stateFor(p).plan and not C.status(p).active
        stopAll(p)
        assert(not Receipt.owed(p) and #C.loans(p) == 0, name .. ": after " .. stopAt .. " steps it is all put back: " .. tostring(C.status(p).message))
        verify(p, w, stopAt)
        longest = stopAt
        if finished then break end
    end
    return longest
end

test("Tailoring stopped after any step unpicks what it sewed and nothing else, and the garment goes back where it was", function()
    local steps = everyStop("tailoring", function()
        local p = survivor()
        local pack, packInner = G.bag(T, p, "Schoolbag")
        local w = {}
        w.inner = packInner
        w.shirt = T.add(w.inner, G.clothing(T, {covered = {0, 1, 2, 3}}))
        -- A patch the player sewed on part 3 earlier: not the plan's, so never unpicked.
        w.shirt:addPatch(p, {index = function() return 3 end}, G.item(T, "Base.RippedSheets", {getFabricType = function() return "Cotton" end}))
        needle(w.inner)
        w.thread = thread(w.inner, 10)
        strips(w.inner, "Base.RippedSheets", 9)
        w.plan = "tailoring"
        return p, w
    end, function(p, w)
        local patched = {}
        for index in pairs(w.shirt.patches) do patched[#patched + 1] = index end
        assert(#patched == 1 and patched[1] == 3, "only the player's own patch is left: " .. table.concat(patched, ","))
        assert(w.shirt:getContainer() == w.inner, "the shirt is back in the bag")
        for _, item in ipairs(p.inventory.items) do
            assert(item.kind == "InventoryContainer", "nothing but the bag is left in the main inventory: " .. item.fullType)
        end
        assert(count(w.inner, "Base.Needle") == 1, "the needle is in the bag")
        -- Strips: unpicking gives each back (luck is on), so the bag holds what it began with.
        assert(count(w.inner, "Base.RippedSheets") == 9, "every strip is back in the bag: " .. count(w.inner, "Base.RippedSheets"))
    end, 60)
    assert(steps >= 8, "the loop was stopped at many steps: " .. steps)
end)

test("a patch sewn before a quit is unpicked when the game is loaded again, from the receipt alone", function()
    reset()
    local p = survivor()
    local shirt = T.add(p.inventory, G.clothing(T, {covered = {0, 1, 2, 3}}))
    needle(p.inventory)
    thread(p.inventory, 10)
    strips(p.inventory, "Base.RippedSheets", 9)
    start(p, "tailoring")
    -- Two patches sewn, none unpicked: then the game goes away.
    assert(until_(p, function() return patches(shirt) >= 2 end, 100), "two patches were sewn")
    assert(Receipt.owed(p, "tailoring"), "the patches it may have sewn are on the receipt before the first stitch")
    local function copy(value)
        if type(value) ~= "table" then return value end
        local out = {}
        for key, item in pairs(value) do out[key] = copy(item) end
        return out
    end
    local saved = copy(p:getModData().SecondNatureReceipt)
    local after = survivor()
    after.inventory = p.inventory
    after.xpOf = p.xpOf
    T.player = after
    after.data.SecondNatureReceipt = saved
    Options.resumeRecovery = function() return false end
    for _ = 1, 200 do
        T.now = T.now + 250
        Events.OnPlayerUpdate.callback(after)
        local a = head(after)
        if a then act(a) end
        if not Receipt.owed(after) and not C.status(after).active then break end
    end
    Options.resumeRecovery = function() return true end
    assert(patches(shirt) == 0 and holes(shirt) == 0 and not Receipt.owed(after), "the loaded survivor unpicked them: " .. patches(shirt))
end)

test("a garment other than the ledger's is never unpicked, even with a patch on the same part number", function()
    reset()
    local p = survivor()
    local mine = T.add(p.inventory, G.clothing(T, {covered = {0, 1}, name = "Plan shirt"}))
    local theirs = T.add(p.inventory, G.clothing(T, {covered = {0, 1, 2, 3, 4}, name = "Own shirt", favorite = true}))
    theirs:addPatch(survivor(), {index = function() return 0 end}, G.item(T, "Base.RippedSheets", {getFabricType = function() return "Cotton" end}))
    needle(p.inventory)
    thread(p.inventory, 10)
    strips(p.inventory, "Base.RippedSheets", 9)
    start(p, "tailoring")
    assert(until_(p, function() return patches(mine) >= 1 end, 100))
    stopAll(p)
    assert(patches(mine) == 0 and patches(theirs) == 1, "only its own patches came off: " .. patches(mine) .. "/" .. patches(theirs))
end)

-- Mend -----------------------------------------------------------------------------------------------------------------------

local function ended(p) return not C.stateFor(p).plan end

test("Mend patches every hole of a garment in a bag and puts the garment back in the bag", function()
    reset()
    local p = survivor()
    local pack, packInner = G.bag(T, p, "Schoolbag")
    local inner = packInner
    local shirt = T.add(inner, G.clothing(T, {covered = {0, 1, 2, 3}, holes = {0, 1}}))
    needle(p.inventory)
    thread(p.inventory, 5)
    strips(p.inventory, "Base.RippedSheets", 7)
    start(p, "mend")
    assert(until_(p, function() return ended(p) end, 200), "it ended: " .. tostring(C.status(p).message))
    assert(holes(shirt) == 0 and patches(shirt) == 2, "both holes are patched and stay patched: " .. holes(shirt) .. "/" .. patches(shirt))
    assert(p.xpOf.Tailoring == 4, "2 XP a patch: " .. p.xpOf.Tailoring)
    stopAll(p)
    assert(shirt:getContainer() == inner and count(p.inventory, "Base.RippedSheets") == 5, "the shirt is back in the bag, two strips are used and the last five are kept")
    local card = p.cards[#p.cards]
    assert(card and card.detail:find("Patched 2 holes.", 1, true), "the card says what it did: " .. tostring(card and card.detail))
end)

test("Mend takes a worn jacket off, mends it and puts it back on", function()
    reset()
    local p = survivor()
    local jacket = T.add(p.inventory, G.clothing(T, {covered = {0, 1}, holes = {1}, worn = true, name = "Jacket"}))
    needle(p.inventory)
    thread(p.inventory, 5)
    strips(p.inventory, "Base.RippedSheets", 6)
    start(p, "mend")
    assert(until_(p, function() return ended(p) end, 200), "it ended")
    local order = {}
    for _, kind in ipairs(p.history) do
        if kind == "ISUnequipAction" or kind == "ISRepairClothing" or kind == "ISWearClothing" then order[#order + 1] = kind end
    end
    assert(table.concat(order, ",") == "ISUnequipAction,ISRepairClothing,ISWearClothing", table.concat(order, ","))
    assert(jacket.worn and holes(jacket) == 0 and patches(jacket) == 1, "worn again, mended")
    stopAll(p)
end)

test("Mend stopped after any step leaves every garment worn as it was worn, and no strip or thread out of place", function()
    local steps = everyStop("mend", function()
        local p = survivor()
        local w = {}
        w.jacket = T.add(p.inventory, G.clothing(T, {covered = {0, 1, 2}, holes = {0, 2}, worn = true, name = "Jacket"}))
        w.shirt = T.add(p.inventory, G.clothing(T, {covered = {0, 1}, holes = {1}, worn = false}))
        needle(p.inventory)
        thread(p.inventory, 8)
        strips(p.inventory, "Base.RippedSheets", 9)
        w.plan = "mend"
        return p, w
    end, function(p, w)
        assert(w.jacket.worn, "the jacket is back on")
        assert(w.jacket:getContainer() == p.inventory and w.shirt:getContainer() == p.inventory)
        -- Each patch used a strip: no more are gone than there are patches.
        assert(count(p.inventory, "Base.RippedSheets") == 9 - patches(w.jacket) - patches(w.shirt), "strips left match patches made")
        assert(holes(w.jacket) + patches(w.jacket) == 2 and holes(w.shirt) + patches(w.shirt) == 1, "every hole is either still a hole or patched")
    end, 60)
    assert(steps >= 6, "stopped at many steps: " .. steps)
end)

test("from Tailoring 8 a strip of the garment's own fabric mends a hole for good, with no patch left", function()
    reset()
    local p = survivor({level = 8})
    local shirt = T.add(p.inventory, G.clothing(T, {covered = {0, 1}, holes = {0}, fabric = "Cotton"}))
    needle(p.inventory)
    thread(p.inventory, 3)
    strips(p.inventory, "Base.RippedSheets", 6)
    start(p, "mend")
    assert(until_(p, function() return ended(p) end, 100), "it ended")
    assert(holes(shirt) == 0 and patches(shirt) == 0, "mended, with nothing to unpick")
    stopAll(p)
end)

test("Mend without a needle goes to look for one, finds none and ends saying why; nothing is changed", function()
    reset()
    local p = survivor()
    local shirt = T.add(p.inventory, G.clothing(T, {covered = {0, 1}, holes = {0}}))
    thread(p.inventory, 3)
    strips(p.inventory, "Base.RippedSheets", 6)
    start(p, "mend")
    assert(until_(p, function() return ended(p) end, 120), "it ended")
    assert(holes(shirt) == 1 and patches(shirt) == 0)
    local card = p.cards[#p.cards]
    assert(card and card.detail:find("sewing needle", 1, true), "the card says why: " .. tostring(card and card.detail))
    stopAll(p)
end)

-- Rip -------------------------------------------------------------------------------------------------------------------------

local function garment(container, spec) return T.add(container, G.clothing(T, spec)) end
-- Five favourites of the same kind: the last five of a type are kept, so these are what the rest is beyond.
local function keepFive(container, spec)
    for _ = 1, 5 do
        local copy = {}
        for key, value in pairs(spec) do copy[key] = value end
        copy.favorite = true
        garment(container, copy)
    end
end

test("Rip tears up what is carried, with the recipes' own outputs, and leaves favourites, worn and held clothes and the tool alone", function()
    reset()
    local p = survivor()
    local pack, packInner = G.bag(T, p, "Schoolbag")
    local inner = packInner
    local plain = garment(inner, {name = "Plain shirt"})
    local favourite = garment(p.inventory, {name = "Favourite shirt", favorite = true})
    local worn = garment(p.inventory, {name = "Worn shirt", worn = true})
    local held = garment(p.inventory, {name = "Held hat"})
    held.held = true
    local jeans = garment(p.inventory, {name = "Jeans", fullType = "Base.Trousers_Jeans", tags = {RIP_CLOTHING_DENIM = true}})
    local jacket = garment(p.inventory, {name = "Leather jacket", fullType = "Base.Jacket_Leather", tags = {RIP_CLOTHING_LEATHER = true}})
    local scissors = T.add(p.inventory, G.item(T, "Base.Scissors", {tags = {SCISSORS = true}}))
    keepFive(p.inventory, {name = "Kept shirt"})
    keepFive(p.inventory, {name = "Kept jeans", fullType = "Base.Trousers_Jeans", tags = {RIP_CLOTHING_DENIM = true}})
    keepFive(p.inventory, {name = "Kept jacket", fullType = "Base.Jacket_Leather", tags = {RIP_CLOTHING_LEATHER = true}})
    start(p, "rip")
    assert(until_(p, function() return ended(p) end, 200), "it ended: " .. tostring(C.status(p).message))
    assert(plain:getContainer() == nil and jeans:getContainer() == nil and jacket:getContainer() == nil, "the three that could be torn up are gone")
    assert(favourite:getContainer() == p.inventory and worn:getContainer() == p.inventory and held:getContainer() == p.inventory,
        "the favourite, the worn and the held garment stay")
    assert(scissors:getContainer() == p.inventory, "the scissors are kept")
    -- RipClothing makes 1 RippedSheets; RipDenimClothing makes denim strips, or leather strips from a leather garment.
    assert(count(p.inventory, "Base.RippedSheets") == 1 and count(p.inventory, "Base.DenimStrips") == 1 and count(p.inventory, "Base.LeatherStrips") == 1,
        "one of each: " .. count(p.inventory, "Base.RippedSheets") .. "/" .. count(p.inventory, "Base.DenimStrips") .. "/" .. count(p.inventory, "Base.LeatherStrips"))
    stopAll(p)
    local card = p.cards[#p.cards]
    assert(card and card.detail:find("Ripped 3 garments.", 1, true), "the outputs are counted on the card: " .. tostring(card and card.detail))
end)

test("Rip with only denim and no scissors or knife says what it needs and tears nothing", function()
    reset()
    local p = survivor()
    local jeans = garment(p.inventory, {name = "Jeans", fullType = "Base.Trousers_Jeans", tags = {RIP_CLOTHING_DENIM = true}})
    keepFive(p.inventory, {name = "Kept jeans", fullType = "Base.Trousers_Jeans", tags = {RIP_CLOTHING_DENIM = true}})
    start(p, "rip")
    assert(until_(p, function() return ended(p) end, 120), "it ended")
    assert(jeans:getContainer() == p.inventory and count(p.inventory, "Base.DenimStrips") == 0)
    local card = p.cards[#p.cards]
    assert(card and card.detail:find("scissors or a sharp knife", 1, true), tostring(card and card.detail))
    stopAll(p)
end)

test("a craft whose output would not fit in the main inventory is not made (the game would drop it), and the chore says so", function()
    reset()
    local p = survivor()
    local shirt = garment(p.inventory, {name = "Shirt"})
    keepFive(p.inventory, {name = "Kept shirt"})
    T.add(p.inventory, G.item(T, "Base.Scissors", {tags = {SCISSORS = true}}))
    -- Full: the game's room check refuses anything more (ItemContainer.hasRoomFor), and Actions.addOrDropItem would drop the rags.
    p.inventory.full = true
    local crafts = T.crafts or 0
    start(p, "rip")
    assert(until_(p, function() return ended(p) end, 120), "it ended: " .. tostring(C.status(p).message))
    assert(shirt:getContainer() == p.inventory and count(p.inventory, "Base.RippedSheets") == 0 and (T.crafts or 0) == crafts, "nothing was torn")
    local card = p.cards[#p.cards]
    assert(card and card.detail:find("no room in the inventory for what it makes", 1, true), tostring(card and card.detail))
    stopAll(p)
end)

test("a chore the game will not run ends with the game's refusal as its reason, and changes nothing", function()
    reset()
    local p = survivor()
    p.unknownRecipes = true
    local shirt = garment(p.inventory, {name = "Shirt"})
    keepFive(p.inventory, {name = "Kept shirt"})
    start(p, "rip")
    assert(until_(p, function() return ended(p) end, 60), "it ended: " .. tostring(C.status(p).message))
    assert(shirt:getContainer() == p.inventory and count(p.inventory, "Base.RippedSheets") == 0)
    local card = p.cards[#p.cards]
    assert(card and card.detail:find("Rip clothes: The game would not rip what is carried", 1, true), tostring(card and card.detail))
    stopAll(p)
end)

test("Rip stopped after any step: each garment is either whole or torn into exactly what the recipe makes", function()
    everyStop("rip", function()
        local p = survivor()
        local w = {}
        w.a = garment(p.inventory, {name = "A"})
        w.b = garment(p.inventory, {name = "B"})
        w.c = garment(p.inventory, {name = "C", worn = true})
        keepFive(p.inventory, {name = "Kept shirt"})
        w.plan = "rip"
        return p, w
    end, function(p, w)
        local whole = 0
        for _, item in ipairs({w.a, w.b}) do if item:getContainer() == p.inventory then whole = whole + 1 end end
        assert(count(p.inventory, "Base.RippedSheets") == 2 - whole and w.c:getContainer() == p.inventory, "rags match what was torn up")
    end, 30)
end)

-- Open and Repack -----------------------------------------------------------------------------------------------------------

local function rounds(container, fullType, n)
    for _ = 1, n do T.add(container, G.item(T, fullType)) end
end

test("Open opens ammunition boxes and cartons (not nails, not a favourite) into loose rounds", function()
    reset()
    local p = survivor()
    local pack, packInner = G.bag(T, p, "Schoolbag")
    local inner = packInner
    local box9 = T.add(inner, G.item(T, "Base.Bullets9mmBox"))
    local shells = T.add(p.inventory, G.item(T, "Base.ShotgunShellsBox"))
    local carton = T.add(p.inventory, G.item(T, "Base.Bullets45Carton"))
    local nails = T.add(p.inventory, G.item(T, "Base.NailsCarton"))
    local shut = T.add(p.inventory, G.item(T, "Base.Bullets38Box"))
    function shut:isFavorite() return true end
    -- Five favourites of each of the three kinds are the last five that stay shut.
    for _, kind in ipairs({"Base.Bullets9mmBox", "Base.ShotgunShellsBox", "Base.Bullets45Carton"}) do
        for _ = 1, 5 do
            local kept = T.add(p.inventory, G.item(T, kind))
            function kept:isFavorite() return true end
        end
    end
    start(p, "open")
    assert(until_(p, function() return ended(p) end, 400), "it ended: " .. tostring(C.status(p).message))
    -- OpenBoxOfBullets50: 50 rounds; OpenBoxOfShotgunShells: 25; OpenCarton12: 12 boxes, of which the 7 beyond the last five are
    -- opened for 50 each.
    assert(count(p.inventory, "Base.Bullets9mm") == 50 and count(p.inventory, "Base.ShotgunShells") == 25 and count(p.inventory, "Base.Bullets45") == 350,
        "50 + 25 + 7 x 50: " .. count(p.inventory, "Base.Bullets9mm") .. "/" .. count(p.inventory, "Base.ShotgunShells") .. "/" .. count(p.inventory, "Base.Bullets45"))
    assert(nails:getContainer() == p.inventory and shut:getContainer() == p.inventory, "a carton of nails and a favourite box stay shut")
    assert(box9:getContainer() == nil and shells:getContainer() == nil and carton:getContainer() == nil)
    assert(count(p.inventory, "Base.Bullets45Box") == 5, "the last five boxes the carton gave stay shut")
    -- What it opens is what Reloading asks for: loose rounds of the gun's kind (the want its plan fetches them by).
    local want = require("SecondNature/Core/Items/Wants").bind("rounds", "Base.Bullets9mm")
    local round
    for _, item in ipairs(p.inventory.items) do if item.fullType == "Base.Bullets9mm" then round = item; break end end
    assert(want and round and want.match(p, round), "the opened rounds satisfy the rounds want Reloading uses")
    local card = p.cards[#p.cards]
    assert(card and card.detail:find("Opened 10 boxes and cartons; what they held is in your main inventory.", 1, true), "the card counts: " .. tostring(card and card.detail))
    stopAll(p)
end)

test("Open stopped after any step keeps every round: rounds plus boxes at 50 each plus the carton at 12 boxes is what it began with", function()
    everyStop("open", function()
        local p = survivor()
        local w = {}
        w.box = T.add(p.inventory, G.item(T, "Base.Bullets9mmBox"))
        w.carton = T.add(p.inventory, G.item(T, "Base.Bullets9mmCarton"))
        for _, kind in ipairs({"Base.Bullets9mmBox", "Base.Bullets9mmCarton"}) do
            for _ = 1, 5 do
                local kept = T.add(p.inventory, G.item(T, kind))
                function kept:isFavorite() return true end
            end
        end
        w.plan = "open"
        return p, w
    end, function(p)
        local total = count(p.inventory, "Base.Bullets9mm") + 50 * count(p.inventory, "Base.Bullets9mmBox") + 600 * count(p.inventory, "Base.Bullets9mmCarton")
        assert(total == 50 * 6 + 600 * 6, "no round is lost or made: " .. total)
    end, 40)
end)

test("Repack packs loose rounds into boxes of the recipe's size and leaves the rest", function()
    reset()
    local p = survivor()
    rounds(p.inventory, "Base.Bullets9mm", 120)
    rounds(p.inventory, "Base.ShotgunShells", 30)
    rounds(p.inventory, "Base.Bullets45", 49)
    start(p, "repack")
    assert(until_(p, function() return ended(p) end, 200), "it ended: " .. tostring(C.status(p).message))
    -- place_ammo_in_box: 50 of a handgun calibre, 25 of shells, so 2 + 1 boxes and 20 + 5 + 49 left.
    assert(count(p.inventory, "Base.Bullets9mmBox") == 2 and count(p.inventory, "Base.ShotgunShellsBox") == 1 and count(p.inventory, "Base.Bullets45Box") == 0,
        "boxes: " .. count(p.inventory, "Base.Bullets9mmBox") .. "/" .. count(p.inventory, "Base.ShotgunShellsBox"))
    assert(count(p.inventory, "Base.Bullets9mm") == 20 and count(p.inventory, "Base.ShotgunShells") == 5 and count(p.inventory, "Base.Bullets45") == 49, "the rest is left")
    local card = p.cards[#p.cards]
    assert(card and card.detail:find("Packed 3 boxes of rounds.", 1, true), tostring(card and card.detail))
    stopAll(p)
end)

-- Sterilise ----------------------------------------------------------------------------------------------------------------

test("Sterilise makes every clean rag and bandage sterile with the alcohol it carries, 0.1 of a litre each, and keeps the bottle", function()
    reset()
    local p = survivor()
    for _ = 1, 8 do T.add(p.inventory, G.item(T, "Base.RippedSheets")) end
    for _ = 1, 7 do T.add(p.inventory, G.item(T, "Base.Bandage")) end
    T.add(p.inventory, G.item(T, "Base.BandageDirty"))
    local pack, packInner = G.bag(T, p, "Schoolbag")
    local bottle = T.add(packInner, G.bottle(T, "RubbingAlcohol", 1.0))
    start(p, "sterilise")
    assert(until_(p, function() return ended(p) end, 200), "it ended: " .. tostring(C.status(p).message))
    assert(count(p.inventory, "Base.AlcoholRippedSheets") == 3 and count(p.inventory, "Base.AlcoholBandage") == 2 and count(p.inventory, "Base.BandageDirty") == 1
        and count(p.inventory, "Base.RippedSheets") == 5 and count(p.inventory, "Base.Bandage") == 5,
        "five sterile, the last five of each kept, the dirty one untouched")
    assert(math.abs(bottle.fluid.amount - 0.5) < 1e-9, "0.1 a dressing: " .. bottle.fluid.amount)
    assert(bottle:getContainer() == packInner, "the bottle never left its bag")
    local card = p.cards[#p.cards]
    assert(card and card.detail:find("Sterilised 5 dressings.", 1, true), tostring(card and card.detail))
    stopAll(p)
end)

test("Sterilise with the alcohol on a shelf borrows it and puts it back on the shelf however it ends", function()
    for stopAt = 0, 30 do
        reset()
        local p = survivor()
        for _ = 1, 8 do T.add(p.inventory, G.item(T, "Base.RippedSheets")) end
        local shelf = T.container(1, 0)
        p.available, p.nearby = {shelf}, {shelf}
        local bottle = T.add(shelf, G.bottle(T, "RubbingAlcohol", 1.0))
        local ok, why = C.start(p, "plan", true, "sterilise")
        assert(ok, why)
        for _ = 1, stopAt do
            step(p)
            local a = head(p)
            if a and a.Type ~= "ISQueueActionsAction" then act(a) end
        end
        local finished = not C.stateFor(p).plan and not C.status(p).active
        stopAll(p)
        assert(bottle:getContainer() == shelf and not Receipt.owed(p) and #C.loans(p) == 0, "the bottle is back on the shelf after " .. stopAt
            .. " steps: in the main inventory " .. tostring(bottle:getContainer() == p.inventory) .. ", owed " .. tostring(Receipt.owed(p))
            .. ", loans " .. #C.loans(p) .. ", " .. tostring(C.status(p).message))
        for _, item in ipairs(p.inventory.items) do assert(item.fullType ~= "Base.RubbingAlcohol", "no bottle is left with the survivor") end
        assert(count(p.inventory, "Base.AlcoholRippedSheets") + count(p.inventory, "Base.RippedSheets") == 8, "every rag is a rag, sterile or not")
        if finished then
            assert(count(p.inventory, "Base.AlcoholRippedSheets") == 3, "run to the end: the three beyond the last five are sterile")
            break
        end
    end
end)

-- Fill magazines -------------------------------------------------------------------------------------------------------------

local function magazine(container, loaded, max)
    local m = T.item("InventoryItem", {fullType = "Base.9mmClip", name = "9mm magazine"})
    m.count, m.max, m.key = loaded, max, "Base.Bullets9mm"
    function m:getMaxAmmo() return self.max end
    function m:getCurrentAmmoCount() return self.count end
    function m:getAmmoType() return {getItemKey = function() return "Base.Bullets9mm" end} end
    function m:isFavorite() return false end
    return T.add(container, m)
end
ISLoadBulletsInMagazine = {new = function(_, p, mag, target)
    local a = T.action(p, "ISLoadBulletsInMagazine", function()
        local left = W.perAction or 1000
        while mag.count < math.min(mag.max, target) and left > 0 do
            left = left - 1
            local round
            for _, item in ipairs(p.inventory.items) do
                if item.fullType == "Base.Bullets9mm" then round = item; break end
            end
            if not round then break end
            T.remove(p.inventory, round)
            mag.count = mag.count + 1
        end
    end)
    function a:isValid() return mag:getContainer() == p.inventory end
    return a
end}

test("Fill magazines tops up magazines from loose rounds, and the ones from a bag go back there with the rounds that are left", function()
    for stopAt = 0, 30 do
        reset()
        local p = survivor()
        local pack, packInner = G.bag(T, p, "Schoolbag")
        local inner = packInner
        local inBag = magazine(inner, 3, 15)
        local inMain = magazine(p.inventory, 10, 15)
        rounds(inner, "Base.Bullets9mm", 20)
        local ok, why = C.start(p, "plan", true, "fill-magazines")
        assert(ok, why)
        for _ = 1, stopAt do
            step(p)
            local a = head(p)
            if a and a.Type ~= "ISQueueActionsAction" then act(a) end
        end
        local finished = not C.stateFor(p).plan and not C.status(p).active
        stopAll(p)
        assert(not Receipt.owed(p) and #C.loans(p) == 0, "nothing is owed after " .. stopAt .. " steps: " .. tostring(C.status(p).message))
        local total = inBag.count + inMain.count + count(inner, "Base.Bullets9mm") + count(p.inventory, "Base.Bullets9mm")
        assert(total == 3 + 10 + 20, "no round is lost or made: " .. total)
        assert(inBag:getContainer() == inner, "the magazine from the bag is back in it after " .. stopAt .. " steps")
        assert(count(p.inventory, "Base.Bullets9mm") == 0, "no loose round is left in the main inventory after " .. stopAt .. " steps")
        if finished then
            -- 20 rounds, the emptier magazine first: it takes 12 (3 to 15), the other the 5 that fill it (10 to 15): 3 are left.
            assert(inBag.count == 15 and inMain.count == 15, "both full: " .. inBag.count .. "/" .. inMain.count)
            assert(count(inner, "Base.Bullets9mm") == 3, "three rounds are left in the bag: " .. count(inner, "Base.Bullets9mm"))
            break
        end
    end
end)

-- Read recipe magazines -------------------------------------------------------------------------------------------------------

local function recipeMagazine(container, fullType, recipes)
    local m = T.item("Literature", {fullType = fullType, name = fullType})
    function m:getLearnedRecipes() return {size = function() return #recipes end, get = function(_, i) return recipes[i + 1] end, isEmpty = function() return #recipes == 0 end} end
    function m:getSkillTrained() return nil end
    return T.add(container, m)
end

test("Read magazines reads each unread recipe magazine once, a copy of a read title never, and puts a magazine from a bag back", function()
    reset()
    local p = survivor()
    p.knownRecipes, p.readTitles = {}, {}
    function p:isRecipeActuallyKnown(name) return self.knownRecipes[name] == true end
    function p:getAlreadyReadBook() local read = self.readTitles; return {contains = function(_, name) return read[name] == true end} end
    function p:tooDarkToRead() return false end
    function p:hasTrait() return false end
    ISReadABook = {new = function(_, player, item)
        local a = T.action(player, "ISReadABook", function()
            player.readTitles[item:getFullType()] = true
            for index = 0, item:getLearnedRecipes():size() - 1 do player.knownRecipes[item:getLearnedRecipes():get(index)] = true end
        end)
        function a:isValid() return item:getContainer() == player.inventory end
        return a
    end}
    local pack, packInner = G.bag(T, p, "Schoolbag")
    local inner = packInner
    local a = recipeMagazine(inner, "Base.HuntingMag1", {"MakeTrap"})
    local b = recipeMagazine(p.inventory, "Base.HuntingMag2", {"MakeSnare"})
    local twin = recipeMagazine(p.inventory, "Base.HuntingMag2", {"MakeSnare"})
    local known = recipeMagazine(p.inventory, "Base.HuntingMag3", {"MakeKnown"})
    p.knownRecipes.MakeKnown = true
    start(p, "read-magazines")
    assert(until_(p, function() return ended(p) end, 200), "it ended: " .. tostring(C.status(p).message))
    assert(p.readTitles["Base.HuntingMag1"] and p.readTitles["Base.HuntingMag2"] and not p.readTitles["Base.HuntingMag3"], "the two unread titles were read, the known one not")
    local reads = 0
    for _, kind in ipairs(p.history) do if kind == "ISReadABook" then reads = reads + 1 end end
    assert(reads == 2, "one copy of each title, not the twin: " .. reads)
    stopAll(p)
    assert(a:getContainer() == inner, "the magazine from the bag is back in it")
    assert(twin:getContainer() == p.inventory and b:getContainer() == p.inventory and known:getContainer() == p.inventory)
    local card = p.cards[#p.cards]
    assert(card and card.detail:find("Read 2 magazines.", 1, true), tostring(card and card.detail))
end)

-- The Start list and the menus ----------------------------------------------------------------------------------------------

test("chores are listed after everything else, each with an icon of its own", function()
    reset()
    local Jobs = require "SecondNature/Autopilot/Jobs"
    local p = survivor()
    local ids = {}
    for _, entry in ipairs(Registry.all("chore")) do ids[#ids + 1] = entry.id end
    assert(table.concat(ids, ",") == "mend,rip,open,repack,sterilise,fill-magazines,read-magazines,generator,haul,nets,traps,crops,animals,wash,media,mining", table.concat(ids, ","))
    local seen = {}
    for _, entry in ipairs(Registry.all()) do
        if entry.kind ~= "job" and not entry.tierKind then
            local icon = Registry.icon(entry.id)
            assert(icon and not seen[icon], "one icon each: " .. entry.id .. " " .. tostring(icon))
            seen[icon] = true
        end
    end
    local list = Jobs.list(p, C.status(p))
    local firstChore
    for index, job in ipairs(list) do
        if job.chore and not firstChore then firstChore = index end
        assert(not firstChore or job.chore, "the chores come last: " .. job.id)
    end
    assert(firstChore, "chores are listed")
    -- No chore is idle training: they are one-off jobs.
    for _, entry in ipairs(IdleTraining.offered()) do assert(entry.kind ~= "chore", entry.id) end
end)

test("Tailoring fetches a needle and thread from the shelf beside it, and puts both back where they were however it ends", function()
    for stopAt = 0, 80, 3 do
        reset()
        local p = survivor()
        local shirt = T.add(p.inventory, G.clothing(T, {covered = {0, 1}}))
        strips(p.inventory, "Base.RippedSheets", 7)
        local shelf = T.container(1, 0)
        p.available, p.nearby = {shelf}, {shelf}
        local sewn = needle(shelf)
        local reel = thread(shelf, 40)
        local ok, why = C.start(p, "plan", true, "tailoring")
        assert(ok, why)
        for _ = 1, stopAt do
            step(p)
            local a = head(p)
            if a and a.Type ~= "ISQueueActionsAction" then act(a) end
        end
        local sewing = p.xpOf.Tailoring > 0
        stopAll(p)
        assert(sewn:getContainer() == shelf and reel:getContainer() == shelf, "the needle and the thread are on the shelf after " .. stopAt .. " steps: "
            .. tostring(C.status(p).message))
        assert(patches(shirt) == 0 and not Receipt.owed(p) and #C.loans(p) == 0, "nothing is left sewn or owed after " .. stopAt .. " steps")
        assert(count(p.inventory, "Base.RippedSheets") == 7, "every strip is back with the survivor, unpicked luck being on")
        if sewing and stopAt >= 40 then break end
    end
end)

-- The review's fixes -----------------------------------------------------------------------------------------------------------

test("the last five of a kind are never used up: a lone leather jacket, a lone box and exactly one box of rounds are left as they are", function()
    reset()
    local p = survivor()
    local jacket = garment(p.inventory, {name = "Jacket", fullType = "Base.Jacket_Leather", tags = {RIP_CLOTHING_LEATHER = true}})
    T.add(p.inventory, G.item(T, "Base.Scissors", {tags = {SCISSORS = true}}))
    local box = T.add(p.inventory, G.item(T, "Base.Bullets9mmBox"))
    rounds(p.inventory, "Base.Bullets9mm", 50)
    for _, id in ipairs({"rip", "open", "repack"}) do
        local ok = C.check(p, id)
        assert(not ok, id .. " has nothing it may use")
    end
    assert(jacket:getContainer() == p.inventory and box:getContainer() == p.inventory and count(p.inventory, "Base.Bullets9mm") == 50)
    -- Six loose rounds more than a box: packing would leave 6, and is allowed; 5 more leaves exactly 5, also allowed.
    rounds(p.inventory, "Base.Bullets9mm", 5)
    T.now = T.now + 3000
    assert(C.check(p, "repack"), "55 rounds: a box can be packed and 5 stay loose")
end)

test("favourite strips and spools are never sewn, and Rip never uses a favourite knife or pair of scissors", function()
    reset()
    local p = survivor()
    T.add(p.inventory, G.clothing(T, {covered = {0, 1}}))
    needle(p.inventory)
    thread(p.inventory, 10)
    -- Six strips, one a favourite: five that may be used, which are the last five.
    local list = strips(p.inventory, "Base.RippedSheets", 6)
    list[1].isFavorite = function() return true end
    start(p, "tailoring")
    for _ = 1, 30 do step(p) end
    assert(C.status(p).plan.entries[1].status == "waiting" and p.xpOf.Tailoring == 0 and count(p.inventory, "Base.RippedSheets") == 6, "nothing was sewn")
    stopAll(p)
    reset()
    local q = survivor()
    local jeans = garment(q.inventory, {name = "Jeans", fullType = "Base.Trousers_Jeans", tags = {RIP_CLOTHING_DENIM = true}})
    keepFive(q.inventory, {name = "Kept jeans", fullType = "Base.Trousers_Jeans", tags = {RIP_CLOTHING_DENIM = true}})
    local knife = T.add(q.inventory, G.item(T, "Base.Scissors", {tags = {SCISSORS = true}}))
    function knife:isFavorite() return true end
    start(q, "rip")
    assert(until_(q, function() return ended(q) end, 60), "it ended")
    assert(jeans:getContainer() == q.inventory, "the favourite scissors were not used")
    stopAll(q)
end)

test("a patch the player sews on a part after a finished batch is not unpicked by the ledger", function()
    reset()
    W.luck = false
    local p = survivor()
    local shirt = T.add(p.inventory, G.clothing(T, {covered = {0, 1}}))
    needle(p.inventory)
    thread(p.inventory, 10)
    strips(p.inventory, "Base.RippedSheets", 6)
    start(p, "tailoring")
    assert(until_(p, function() return p.xpOf.Tailoring >= 2 and patches(shirt) == 0 and C.status(p).plan.entries[1].status == "waiting" end, 100),
        "one batch finished and the surplus is used up: " .. tostring(C.status(p).message))
    shirt:addPatch(p, {index = function() return 0 end}, G.item(T, "Base.RippedSheets"))
    stopAll(p)
    W.luck = true
    assert(patches(shirt) == 1, "the player's patch stays: " .. patches(shirt))
end)

test("the tailoring and mend restores wait for the plan's own restore: a zombie in view asks only for the gun's quick reseat", function()
    for _, id in ipairs({"tailoring", "mend"}) do
        local def = Registry.get(id)
        local p = survivor()
        local shirt = T.add(p.inventory, G.clothing(T, {covered = {0, 1}, worn = false}))
        needle(p.inventory)
        shirt:addPatch(p, {index = function() return 0 end}, G.item(T, "Base.RippedSheets"))
        local record = {patches = {{garment = shirt.id, part = 0}}, worn = {shirt.id}}
        local ctx = {player = p, entry = def}
        assert(def.restore(ctx, record) ~= nil, id .. " has something to put back")
        assert(def.restore(ctx, record, {quick = true}) == nil, id .. " does nothing quickly")
    end
end)

test("a main inventory that refuses the move ends Fill magazines with its reason instead of trying for ever", function()
    reset()
    local p = survivor()
    local pack, inner = G.bag(T, p, "Schoolbag")
    magazine(inner, 0, 15)
    rounds(inner, "Base.Bullets9mm", 10)
    p.inventory.reject = true
    local ok, why = C.start(p, "plan", true, "fill-magazines")
    assert(ok, why)
    assert(until_(p, function() return ended(p) end, 400), "it ended: " .. tostring(C.status(p).message))
    local card = p.cards[#p.cards]
    assert(card and card.detail:find("main inventory", 1, true), tostring(card and card.detail))
    p.inventory.reject = nil
    stopAll(p)
end)

test("two spools from one bag both get their loan, whatever step it is stopped at", function()
    everyStop("two spools", function()
        local p = survivor()
        local pack, inner = G.bag(T, p, "Schoolbag")
        local w = {inner = inner}
        w.shirt = T.add(inner, G.clothing(T, {covered = {0, 1, 2, 3}}))
        needle(inner)
        thread(inner, 2)
        thread(inner, 2)
        strips(inner, "Base.RippedSheets", 9)
        w.plan = "tailoring"
        return p, w
    end, function(p, w)
        for _, item in ipairs(p.inventory.items) do assert(item.kind == "InventoryContainer", "only the bag is in the main inventory: " .. item.fullType) end
    end, 40)
end)

test("a partly filled magazine returns the right rounds to the bag: the survivor's own rounds are used first", function()
    for stopAt = 0, 30 do
        reset()
        local p = survivor()
        local pack, inner = G.bag(T, p, "Schoolbag")
        W.perAction = 3
        local mag = magazine(p.inventory, 0, 5)
        rounds(p.inventory, "Base.Bullets9mm", 2)
        rounds(inner, "Base.Bullets9mm", 3)
        local ok, why = C.start(p, "plan", true, "fill-magazines")
        assert(ok, why)
        for _ = 1, stopAt do
            step(p)
            local a = head(p)
            if a and a.Type ~= "ISQueueActionsAction" then act(a) end
        end
        stopAll(p)
        W.perAction = nil
        local main, bagged = count(p.inventory, "Base.Bullets9mm"), count(inner, "Base.Bullets9mm")
        assert(mag.count + main + bagged == 5, "no round is lost: " .. mag.count .. "/" .. main .. "/" .. bagged)
        assert(mag.count < 2 and main == 2 - mag.count or mag.count >= 2 and main == 0 and bagged == 5 - mag.count,
            "after " .. stopAt .. " steps: magazine " .. mag.count .. ", main " .. main .. ", bag " .. bagged)
    end
end)

test("a craft's output is weighed as the item its chosen input makes, not the recipe's first possible output", function()
    -- By hand from recipes_ammunition.txt and the item scripts: a box of .45 opens into 50 rounds of 0.025 kg (1.25 kg); the
    -- recipe's first possible output, 9 mm at 0.02 kg, would say 1.0 and let the game drop the rest (Actions.addOrDropItem).
    local function item(weight) return {getActualWeight = function() return weight end} end
    local nine, fortyFive = item(0.02), item(0.025)
    local data
    local output = {getPossibleResultItems = function() return T.list({nine, fortyFive}) end, getIntAmount = function() return 50 end,
        getIntMaxAmount = function() return 50 end, getItem = function(_, given) return given == data and fortyFive or nil end}
    data = {getRecipe = function() return {getOutputs = function() return T.list({output}) end} end}
    local weight = require("SecondNature/Core/Items/Recipes").weight(require("SecondNature/Core/Items/Recipes").ofLogic({getRecipeData = function() return data end}))
    assert(math.abs(weight - 1.25) < 1e-9, tostring(weight))
end)

-- Bags in bags: the walk lists a bag one level past its depth limit as a container (a crafting recipe reads its contents itself)
-- without reading the bag's own items; Chores.firstCarried asks each container's own items before the bags in it, whatever else is read.
do
    local Chores = require "SecondNature/Autopilot/Chores"
    local savedInstanceof = instanceof
    instanceof = function(item, kind) return kind == "InventoryContainer" and item.inner ~= nil end
    local function container(items)
        local c = {items = items}
        function c:getItems() return {size = function() return #items end, get = function(_, i) return items[i + 1] end} end
        return c
    end
    local function bag(inner) return {inner = inner, getInventory = function(self) return self.inner end} end
    local innermost = container({{name = "pin"}})
    local chain = innermost
    for _ = 1, 5 do chain = container({bag(chain)}) end -- main inventory > 4 bags > a fifth, which holds the pin
    local player = {getInventory = function() return chain end}
    local found = Chores.carried(player)
    assert(#found.containers == 6, "the main inventory and five bags, the fifth being the boundary: " .. #found.containers)
    assert(#found.bags == 5, "and the bags: " .. #found.bags)
    for _, entry in ipairs(found.items) do assert(entry.item.name ~= "pin", "the boundary bag's items are not read") end
    assert(Chores.firstCarried(player, function(item) return item.name == "pin" end, 5).name == "pin", "find reads as deep as it is told")
    assert(Chores.firstCarried(player, function(item) return item.name == "pin" end) == nil, "and no deeper than that")
    -- A big bag first, the wanted item after it in the main inventory: found without reading the bag, however big.
    local many = {}
    for i = 1, 5000 do many[i] = {name = "x" .. i} end
    local wanted = {name = "wanted"}
    local main = container({bag(container(many)), wanted})
    assert(Chores.firstCarried({getInventory = function() return main end}, function(item) return item == wanted end, 6) == wanted)
    instanceof = savedInstanceof
end

print("PASS " .. passes .. " chore cases")
