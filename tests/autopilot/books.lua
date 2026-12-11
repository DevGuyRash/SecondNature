-- Skill books end to end: the real Controller, Recovery, Idle, Runner, Books, Supplies and loans over the
-- contract doubles. The read action is a double that does what ISReadABook does when it finishes (pages
-- all read, the volume's multiplier set); tests/autopilot/stock_books.lua runs the installed one. Expected values
-- are worked out by hand from the game's data, not from the mod:
--   * volumes (media/scripts/generated/items/literature.txt): Reloading Vol 1 to 5 are levels 1, 3, 5, 7, 9
--     for two levels each, 220, 260, 300, 340 and 380 pages;
--   * multipliers (XPSystem_SkillBook.lua): Reloading 1.5, 2.5, 4, 6, 8;
--   * XP to reach level n (docs/research/rules-physical-combat.md): 75, 225, 525, 1275, 2775, 5775, ...;
--   * reading takes 2 game minutes a page (ISReadABook, sandbox MinutesPerPage), a 60-minute day makes a
--     game minute 2.5 real seconds; no boost points make XP x0.25 (IsoGameCharacter.XP.AddXP).
SecondNatureContractHarnessOnly = true
if loadTest then loadTest("autopilot/contracts.lua") else assert(loadfile("tests/autopilot/contracts.lua"))() end
SecondNatureContractHarnessOnly = nil
local T, C, Q = SecondNatureTest, SecondNatureTest.controller, ISTimedActionQueue
local Options = require "SecondNature/Autopilot/Options"
local Presence = SecondNatureTest.presence
local Recovery = require "SecondNature/Autopilot/Recovery"
local Supplies = require "SecondNature/Autopilot/Supplies"
local Books = require "SecondNature/Autopilot/Books"
local Wants = require "SecondNature/Core/Items/Wants"

Options.practiceCare = function() return false end
Options.strictRecoveryTier = function() return false end
Options.idleStudy = function() return true end
Options.idleBooks = function() return true end
function getGameSpeed() return 1 end
Presence.policy.idle, Recovery.dangerQuietMs = 0, 0
CharacterStat.STRESS, CharacterStat.UNHAPPINESS = "STRESS", "UNHAPPINESS"
local world = {hours = 100}
function getGameTime()
    return {getNightsSurvived = function() return T.nights end, getMinutesPerDay = function() return 60 end,
        getWorldAgeHours = function() return world.hours end, getTimeOfDay = function() return 12 end}
end
local totals = {75, 225, 525, 1275, 2775, 5775, 10275, 16275, 23775, 32775}
local function perk(id)
    return {id = id, getId = function() return id end, getName = function() return id end,
        getXpForLevel = function(_, n) return totals[n] - (totals[n - 1] or 0) end,
        getTotalXpForLevel = function(_, n) return n == 0 and 0 or totals[n] end}
end
Perks.Reloading, Perks.Aiming = perk("Reloading"), perk("Aiming")
local function book(skill, mult)
    local t = {perk = Perks[skill]}
    for index, value in ipairs(mult) do t["maxMultiplier" .. index] = value end
    return t
end
SkillBook.Reloading = book("Reloading", {1.5, 2.5, 4, 6, 8})
SkillBook.Aiming = book("Aiming", {1.5, 2.5, 4, 6, 8})
local pagesOf, levelOf = {220, 260, 300, 340, 380}, {1, 3, 5, 7, 9}
local scripts = {}
for _, skill in ipairs({"Reloading", "Aiming"}) do
    for volume = 1, 5 do
        scripts[#scripts + 1] = {getSkillTrained = function() return skill end, getFullName = function() return "Base.Book" .. skill .. volume end,
            getLevelSkillTrained = function() return levelOf[volume] end, getMaxLevelTrained = function() return levelOf[volume] + 2 end, -- Item.getMaxLevelTrained: start + count
            getNumberOfPages = function() return pagesOf[volume] end}
    end
end
function getScriptManager()
    return {getAllItems = function() return T.list(scripts) end}
end
function getSandboxOptions() return {getOptionByName = function() return {getValue = function() return 2.0 end} end} end
Books.reset()
local passes = 0
local function test(name, fn) fn(); passes = passes + 1; print("PASS " .. name) end

-- The world --------------------------------------------------------------------------------------------
local function head(p) return Q.getTimedActionQueue(p).queue[1] end
local function act(a) if a.isValid and a:isValid() == false then a:stop() return end a:perform() end
local function step(p, ms) T.now = T.now + (ms or 1000); C.update(p) end
local function count(p, kind) local n = 0; for _, entry in ipairs(p.history) do if entry == kind then n = n + 1 end end; return n end
local function runUntil(p, done, limit)
    for _ = 1, limit or 120 do
        step(p)
        if done() then return true end
        local a = head(p)
        if a then act(a) end
    end
    return done()
end

local function survivor(skill, level)
    local p = T.playerNew()
    p.noXP, p.sitting = true, true
    p.levels = {Reloading = 0, Aiming = 0}
    p.levels[skill or "Reloading"] = level or 0
    p.xps = {}
    for id, lvl in pairs(p.levels) do p.xps[id] = lvl > 0 and totals[lvl] or 0 end
    p.mults, p.pages, p.boost = {}, {}, 0
    local base = p.getPerkLevel
    function p:getPerkLevel(which) if type(which) == "table" and self.levels[which.id] then return self.levels[which.id] end return base(self, which) end
    function p:getXp()
        return {getXP = function(_, which) return self.xps[which.id] or 0 end,
            getMultiplier = function(_, which) return self.mults[which.id] or 1 end,
            getPerkBoost = function() return self.boost end}
    end
    function p:getAlreadyReadPages(fullType) return self.pages[fullType] or 0 end
    function p:getPrimaryHandItem() return nil end
    function p:getSecondaryHandItem() return nil end
    function p:getPainEffect() return 0 end
    function p:getPainDelta() return 0 end
    return p
end
local function volume(skill, n, holder)
    local item = T.item("Literature", {skill = skill, fullType = "Base.Book" .. skill .. n, name = skill .. " Vol " .. n})
    item.pages, item.read = pagesOf[n], 0
    function item:getNumberOfPages() return self.pages end
    function item:getLvlSkillTrained() return levelOf[n] end
    function item:getMaxLevelTrained() return levelOf[n] + 1 end
    function item:getAlreadyReadPages() return self.read end
    T.add(holder, item)
    return item
end
-- ISReadABook:complete: all the pages read, the volume's maximum multiplier set when it is higher than the one now.
ISReadABook = {new = function(_, p, item)
    local a = T.action(p, "ISReadABook", function()
        item.read = item.pages
        p.pages[item:getFullType()] = item.pages
        local skill = item:getSkillTrained()
        local slot = (item:getLvlSkillTrained() + 1) / 2
        local value = SkillBook[skill]["maxMultiplier" .. slot]
        if value > (p.mults[skill] or 1) then p.mults[skill] = value end
    end)
    function a:isValid() return not p:tooDarkToRead() and p.inventory:contains(item) end
    return a
end}
ISInventoryPaneContextMenu.transferIfNeeded = function(player, item)
    if item:getContainer() ~= player:getInventory() then
        ISTimedActionQueue.add(ISInventoryTransferUtil.newInventoryTransferAction(player, item, item:getContainer(), player:getInventory()))
    end
end

-- Reloading by filling and emptying a magazine: only what a plan needs to have something to train with.
local M9, CLIP = "Base.Bullets9mm", "Base.9mmClip"
local function ammo(key) return {getItemKey = function() return key end} end
local function trainable(p)
    local m = T.item("InventoryItem", {fullType = CLIP})
    m.max, m.count, m.key = 15, 0, M9
    function m:getMaxAmmo() return self.max end
    function m:getCurrentAmmoCount() return self.count end
    function m:getAmmoType() return ammo(M9) end
    function m:setCurrentAmmoCount(n) self.count = n end
    T.add(p.inventory, m)
    for _ = 1, 15 do T.add(p.inventory, T.item("InventoryItem", {fullType = M9})) end
    return m
end
local function round(p) for _, i in ipairs(p.inventory.items) do if i.fullType == M9 then T.remove(p.inventory, i); return true end end end
ISLoadBulletsInMagazine = {new = function(_, p, mag)
    local a = T.action(p, "ISLoadBulletsInMagazine", function() while mag.count < mag.max and round(p) do mag.count = mag.count + 1 end end)
    function a:isValid() return p.inventory:contains(mag) end
    return a
end}
ISUnloadBulletsFromMagazine = {new = function(_, p, mag)
    return T.action(p, "ISUnloadBulletsFromMagazine", function()
        while mag.count > 0 do mag.count = mag.count - 1; T.add(p.inventory, T.item("InventoryItem", {fullType = M9})) end
    end)
end}
local function start(p) local ok, why = C.start(p, "reloading", false); assert(ok, why) end

-- Outside in: the plan -------------------------------------------------------------------------------------

test("Reloading 5 with Vol 3 on a shelf beside the survivor: read before any training, the x4 multiplier set, the book put back", function()
    local p = survivor("Reloading", 5)
    local shelf = T.container(1, 0)
    p.available, p.nearby = {shelf}, {shelf}
    local vol3 = volume("Reloading", 3, shelf)
    trainable(p)
    start(p)
    assert(runUntil(p, function() return p.mults.Reloading == 4 end), "the multiplier is the game's 4 for Vol 3: " .. tostring(p.mults.Reloading))
    assert(count(p, "ISLoadBulletsInMagazine") == 0, "nothing was trained before the book was read")
    assert(runUntil(p, function() return vol3:getContainer() == shelf end), "the book went back to its shelf")
    assert(runUntil(p, function() return count(p, "ISLoadBulletsInMagazine") > 0 end), "then it trained")
    C.stop(p)
end)

test("a book borrowed from a worn bag is on the survivor's record while it is read, and goes back to the bag", function()
    local p = survivor("Reloading", 5)
    local inner = T.container(0, 0)
    inner.root = p.inventory
    local pack = T.item("InventoryContainer", {fullType = "Base.Bag_pack", inventory = inner})
    inner.containingItem = pack
    T.add(p.inventory, pack)
    local vol3 = volume("Reloading", 3, inner)
    trainable(p)
    start(p)
    assert(runUntil(p, function() return head(p) and head(p).Type == "ISReadABook" end), "it reads first")
    local saved = p:getModData().SecondNatureReceipt
    assert(saved and #saved.loans == 1 and saved.loans[1].activity == "books" and saved.loans[1].fullType == "Base.BookReloading3"
        and saved.loans[1].origin.bag == pack:getID(), "the loan is on record, naming the bag it came from")
    assert(runUntil(p, function() return vol3:getContainer() == inner and p.mults.Reloading == 4 end), "read, and back in the bag")
    assert(runUntil(p, function() local r = p:getModData().SecondNatureReceipt; return not r or #r.loans == 0 end, 30), "and the loan is off the record")
    C.stop(p)
end)

test("Reloading 0 with Vol 1: not read while training is fast (reading costs 18 min, saves about 3), read once training must wait", function()
    local p = survivor("Reloading", 0)
    local shelf = T.container(1, 0)
    p.available, p.nearby = {shelf}, {shelf}
    volume("Reloading", 1, shelf)
    local mag = trainable(p)
    start(p)
    assert(runUntil(p, function() return count(p, "ISLoadBulletsInMagazine") > 0 end), "it trains first")
    assert(count(p, "ISReadABook") == 0, "and never read: the book does not pay at level 0")
    -- Training can no longer run (no rounds, no magazine): the wait is the time to read.
    T.remove(p.inventory, mag)
    for _, i in ipairs({unpack(p.inventory.items)}) do if i.fullType == M9 then T.remove(p.inventory, i) end end
    assert(runUntil(p, function() return p.mults.Reloading == 1.5 end, 200), "read during the wait, setting 1.5: " .. tostring(p.mults.Reloading))
    C.stop(p)
end)

test("too dark to read: no book is picked up, and the row says so", function()
    local p = survivor("Reloading", 5)
    p.dark = true
    local shelf = T.container(1, 0)
    p.available, p.nearby = {shelf}, {shelf}
    volume("Reloading", 3, shelf)
    trainable(p)
    start(p)
    runUntil(p, function() return count(p, "ISLoadBulletsInMagazine") > 0 end)
    assert(count(p, "ISReadABook") == 0 and p.mults.Reloading == nil, "no reading in the dark")
    assert(Books.line(p, "Reloading").text:find("Too dark to read", 1, true), "the row says why: " .. Books.line(p, "Reloading").text)
    C.stop(p)
end)

test("idle: a perk trained by hand in the last day has its book read; one that was not is not asked for", function()
    local p = survivor("Aiming", 0)
    local shelf = T.container(1, 0)
    p.available, p.nearby = {shelf}, {shelf}
    volume("Aiming", 1, shelf)
    Books.poll(p, T.now)
    p.xps.Aiming = 40                      -- gained XP by hand
    world.hours = 101
    Books.poll(p, T.now + 60000)
    local recent = Books.recent(p, T.now + 60000)
    assert(#recent == 1 and recent[1].id == "Aiming", "Aiming gained XP; Reloading did not")
    world.hours = 101 + 24.5               -- a game day and a bit on
    assert(#Books.recent(p, T.now + 120000) == 0, "after 24 game hours it is forgotten")
    world.hours = 102
    p.xps.Aiming = 80                      -- trained again
    Books.poll(p, T.now + 180000)
    assert(#Books.recent(p, T.now + 180000) == 1)
    local ok = C.start(p, "recovery", false)
    assert(ok)
    -- Reloading's Vol 1 is on the shelf too, and would save more (225 XP left against Aiming's 185): Aiming comes first.
    volume("Reloading", 1, shelf)
    assert(runUntil(p, function() return p.mults.Aiming == 1.5 or p.mults.Reloading == 1.5 end, 80))
    assert(p.mults.Aiming == 1.5 and p.mults.Reloading == nil, "read for the skill trained by hand first: " .. tostring(p.mults.Aiming))
    C.stop(p)
end)

-- Integration --------------------------------------------------------------------------------------------------

test("the chooser: a started volume first, then the most saved; a finished or multiplied one never; the want matches the same", function()
    local p = survivor("Reloading", 5)
    local shelf = T.container(1, 0)
    p.available, p.nearby = {shelf}, {shelf}
    local vol3 = volume("Reloading", 3, shelf)
    volume("Reloading", 2, shelf)           -- levels 3 and 4: past
    assert(Supplies.skillBook(p).item == vol3)
    local want = Wants.get("book:Reloading:5")
    assert(want.match(p, vol3) and not want.match(p, volume("Aiming", 3, shelf)), "a want for Reloading takes Reloading books only")
    p.pages["Base.BookReloading3"] = 300
    assert(select(2, Supplies.skillBookInfo(p, vol3)) == "finished")
    p.pages["Base.BookReloading3"] = 120
    p.mults.Reloading = 4
    assert(select(2, Supplies.skillBookInfo(p, vol3)) == "multiplied", "the multiplier is already the volume's maximum")
    p.mults.Reloading = 2                  -- partly read: 10% steps of the maximum
    assert(Supplies.skillBookInfo(p, vol3).read == 120)
end)

-- Units: hand-worked numbers ---------------------------------------------------------------------------------

test("benefit test at Reloading 0, Vol 1: 225 XP at 0.4 XP/s saves 187.5 s, reading 220 pages costs 18 min 20 s", function()
    local p = survivor("Reloading", 0)
    p.sitting = false
    local info = Supplies.volumeInfo(p, {fullType = "Base.BookReloading1", skill = "Reloading", from = 1, to = 2, pages = 220})
    -- 220 pages x 2 game minutes x 2.5 real seconds.
    assert(Books.readMs(p, info) == 220 * 2 * 2500, Books.readMs(p, info))
    -- 1.6 raw XP/s (2 XP a round, 1250 ms a round) x 0.25 = 0.4 XP/s = 0.0004 XP/ms.
    local ok, saved, cost = Books.worth(p, info, 0.0004, 10)
    assert(math.abs(saved - 225 / 0.0004 * (1 - 1 / 1.5)) < 1 and math.abs(saved - 187500) < 1, saved)
    assert(not ok and cost == 1100000)
end)

test("benefit test at Reloading 5, Vol 3: 3000 XP at 0.065 XP/s saves hours, reading costs 25 min", function()
    local p = survivor("Reloading", 5)
    p.sitting = false
    local info = Supplies.volumeInfo(p, {fullType = "Base.BookReloading3", skill = "Reloading", from = 5, to = 6, pages = 300})
    local ok, saved, cost = Books.worth(p, info, 0.000065, 10)
    assert(ok and cost == 1500000 and math.abs(saved - 3000 / 0.000065 * 0.75) < 1, saved)
    -- A plan that stops at level 5 gains nothing inside Vol 3's levels.
    assert(not (Books.worth(p, info, 0.000065, 5)))
end)

test("the reading time follows the game's modifiers: Fast Reader x0.7, sitting x0.9, a page already read is not read again", function()
    local p = survivor("Reloading", 5)
    p.sitting = false
    CharacterTrait.FAST_READER = "fast"
    p.traits.fast = true
    local info = Supplies.volumeInfo(p, {fullType = "Base.BookReloading3", skill = "Reloading", from = 5, to = 6, pages = 300})
    assert(math.abs(Books.readMinutes(p, info) - 300 * 2 * 0.7) < 1e-9)
    p.pages["Base.BookReloading3"] = 100
    info = Supplies.volumeInfo(p, {fullType = "Base.BookReloading3", skill = "Reloading", from = 5, to = 6, pages = 300})
    assert(math.abs(Books.readMinutes(p, info) - 200 * 2 * 0.7) < 1e-9)
    CharacterTrait.FAST_READER, p.traits.fast = nil, nil
end)

test("the XP-side receipt: pages or multiplier rising is progress; boredom is never the judge", function()
    local p = survivor("Reloading", 5)
    local item = volume("Reloading", 3, p.inventory)
    local study = {item = item, read = 0, pages = 300, perk = Perks.Reloading, fullType = "Base.BookReloading3", multiplier = 1}
    assert(not Books.receipt(p, study).progressed)
    p.mults.Reloading = 1.6
    assert(Books.receipt(p, study).progressed)
    p.mults.Reloading = nil
    p.pages["Base.BookReloading3"] = 30
    local r = Books.receipt(p, study)
    assert(r.progressed and not r.finished)
    p.pages["Base.BookReloading3"] = 300
    assert(Books.receipt(p, study).finished)
end)

test("the row: read and working, part read, next to read and where, none found", function()
    local p = survivor("Reloading", 5)
    p.mults.Reloading = 4
    p.pages["Base.BookReloading3"] = 300
    assert(Books.line(p, "Reloading").text == "Vol 2 read, x4 until level 6" or Books.line(p, "Reloading").text == "Vol 3 read, x4 until level 6")
    assert(Books.line(p, "Reloading").text == "Vol 3 read, x4 until level 6", Books.line(p, "Reloading").text)
    p.mults.Reloading, p.pages["Base.BookReloading3"] = nil, 150
    T.now = T.now + 10000
    assert(Books.line(p, "Reloading").text == "Vol 3 part read, 50%", Books.line(p, "Reloading").text)
    p.pages["Base.BookReloading3"] = nil
    T.now = T.now + 10000
    assert(Books.line(p, "Reloading").text == "No Vol 3 found", Books.line(p, "Reloading").text)
    assert(Books.line(p, "Meditation") == nil, "a skill with no book has no line")
end)


-- Review fixes ---------------------------------------------------------------------------------------------------

test("a multiplier of 1 or below is none: a few pages of Vol 1 (x0.15) never put the book ahead of training", function()
    local p = survivor("Reloading", 0)
    p.mults.Reloading = 0.15
    p.pages["Base.BookReloading1"] = 25
    assert(Supplies.multiplierOf(p, Perks.Reloading) == 1, "the game applies book multipliers only above 1")
    local shelf = T.container(1, 0)
    p.available, p.nearby = {shelf}, {shelf}
    volume("Reloading", 1, shelf)
    trainable(p)
    start(p)
    assert(runUntil(p, function() return count(p, "ISLoadBulletsInMagazine") > 0 end), "it trained")
    assert(count(p, "ISReadABook") == 0, "without reading first")
    C.stop(p)
end)

test("a book in a vehicle's trunk is not borrowed to read: its loan could not be named in the record after a quit", function()
    local p = survivor("Reloading", 5)
    local trunk = T.container(1, 0)
    trunk.getVehiclePart = function() return {} end
    p.available, p.nearby = {trunk}, {trunk}
    volume("Reloading", 3, trunk)
    assert(Supplies.skillBook(p) == nil, "not chosen")
    local shelf = T.container(1, 0)
    p.available, p.nearby = {shelf}, {shelf}
    local ok = volume("Reloading", 3, shelf)
    assert(Supplies.skillBook(p).item == ok, "a shelf book is")
end)

test("the row and the walk use the book's own top level: at Reloading 2 the next volume is Vol 2, not Vol 1", function()
    local p = survivor("Reloading", 2)
    local v = Books.volumeFor(p, Perks.Reloading)
    assert(v and v.volume == 2 and v.record.to == 4, "Vol 2 reads for levels 3 and 4 (start 3 + 2 levels - 1)")
end)

test("too dark is the game's test: the light there evened out with the worn items' vision, under 0.43", function()
    local p = survivor("Reloading", 0)
    function p:getWornItemsVisionModifier() return 1 end
    local function square(light) return {getLightLevel = function() return light end} end
    assert(Books.dark(p, square(0.4)) and not Books.dark(p, square(0.45)), "0.4 is dark, 0.45 is not")
    function p:getWornItemsVisionModifier() return 0.5 end
    -- (0.2 / 0.5 + 0.2) / 2 = 0.3 is dark; (0.3 / 0.5 + 0.3) / 2 = 0.45 is not.
    assert(Books.dark(p, square(0.2)) and not Books.dark(p, square(0.3)))
end)

-- Walking, as tests/autopilot/contracts.lua doubles it: a walk ends on the square it was asked for.
ISWalkToTimedAction = {new = function(_, p, square)
    local action = T.action(p, "ISWalkToTimedAction", function() p.square = square end)
    action.location = square
    return action
end}
luautils = luautils or {}
function luautils.walkAdj(p, square)
    ISTimedActionQueue.add(ISWalkToTimedAction:new(p, T.square(square:getX() - 1, square:getY(), square:getZ())))
    return true
end

local Nearby = require "SecondNature/Autopilot/Nearby"
local function known(squareOf, light)
    -- What a scan of the loaded place finds: the wanted books, by want id.
    Nearby.scan = function(_, _, _, _, ids)
        if not ids then return nil end
        local wanted = {}
        for _, id in ipairs(ids) do
            local at = squareOf(id)
            if at then wanted[id] = {{square = at, item = {}, container = {}}} end
        end
        return {wanted = wanted}
    end
end
local function lit(z, light)
    local at = T.square(5, 0, z or 0)
    at.getLightLevel = function() return light or 1 end
    return at
end

test("Reloading 5 with Vol 3 on a shelf across the room: walks there, reads it where it lies, puts it back, walks home, then trains", function()
    local p = survivor("Reloading", 5)
    function p:getWornItemsVisionModifier() return 1 end
    local home = p:getSquare()
    local shelf = T.container(6, 0)
    p.available = {shelf}
    local vol3 = volume("Reloading", 3, shelf)
    trainable(p)
    Options.searchNearby = function() return true end
    known(function(id) return id:find("^book:Reloading") and lit(0) or nil end)
    local find = Nearby.find
    Nearby.find = function(_, kind) if kind:find("^book:") then return {square = shelf.square, key = "book:6:0:0", container = shelf} end end
    start(p)
    assert(runUntil(p, function() return p.mults.Reloading == 4 end, 200), "read at the shelf: " .. tostring(p.mults.Reloading))
    assert(count(p, "ISLoadBulletsInMagazine") == 0, "before any training")
    assert(runUntil(p, function() return vol3:getContainer() == shelf and count(p, "ISLoadBulletsInMagazine") > 0 end, 200), "put back, then trained")
    assert(p:getSquare() == home, "and it is home")
    C.stop(p)
    Nearby.find, Options.searchNearby = find, function() return false end
end)

test("the row asks for one scan for every skill, not one each", function()
    local p = survivor("Reloading", 5)
    function p:getWornItemsVisionModifier() return 1 end
    local scans = 0
    known(function(id) return id:find("^book:Reloading") and lit(1) or nil end)
    local inner = Nearby.scan
    Nearby.scan = function(...) scans = scans + 1; return inner(...) end
    T.now = T.now + 100000
    assert(Books.line(p, "Reloading").text == "Reads Vol 3 next (upstairs)", Books.line(p, "Reloading").text)
    assert(Books.line(p, "Aiming").text == "No Vol 1 found")
    assert(scans == 1, "one scan served both rows: " .. scans)
end)

test("plan and idle each keep their own memory of what is in reach: two rounds, two looks, not four", function()
    local p = survivor("Reloading", 5)
    local state = C.stateFor(p)
    local looks, real = 0, Supplies.skillBook
    Supplies.skillBook = function(...) looks = looks + 1; return real(...) end
    Books.bind({readBook = function() return true end, supply = function() return false end})
    T.now = T.now + 100000
    for _ = 1, 2 do
        Books.advance(p, state, T.now, {source = "plan", plan = {Perks.Reloading}})
        Books.advance(p, state, T.now, {source = "idle", plan = {Perks.Reloading}, others = true})
    end
    Supplies.skillBook = real
    assert(looks == 2, "each looked once: " .. looks)
end)

test("a walk that was not allowed yet is asked again soon, not after ten minutes; one that started waits", function()
    local p = survivor("Reloading", 5)
    local state = C.stateFor(p)
    function p:getWornItemsVisionModifier() return 1 end
    known(function(id) return id:find("^book:Reloading") and lit(1) or nil end)
    local asked, allowed = 0, false
    Books.bind({readBook = function() return true end, supply = function() asked = asked + 1; return allowed end})
    T.now = T.now + 100000
    local opts = {source = "plan", plan = {Perks.Reloading}, trips = true}
    assert(not Books.advance(p, state, T.now, opts) and asked == 1)
    T.now = T.now + 31000
    assert(not Books.advance(p, state, T.now, opts) and asked == 2, "asked again after half a minute")
    allowed = true
    T.now = T.now + 31000
    assert(Books.advance(p, state, T.now, opts) and asked == 3)
    T.now = T.now + 120000
    assert(not Books.advance(p, state, T.now, opts) and asked == 3, "after a start it waits ten minutes")
end)

test("a book in a room too dark to read in is not walked to", function()
    local p = survivor("Reloading", 5)
    local state = C.stateFor(p)
    function p:getWornItemsVisionModifier() return 1 end
    known(function(id) return id:find("^book:Reloading") and lit(1, 0.1) or nil end)
    local asked = 0
    Books.bind({readBook = function() return true end, supply = function() asked = asked + 1; return true end})
    T.now = T.now + 100000
    assert(not Books.advance(p, state, T.now, {source = "plan", plan = {Perks.Reloading}, trips = true}) and asked == 0)
end)

test("what a walk was for is what is read at the shelf: an idle walk stays idle while a plan exists", function()
    local p = survivor("Reloading", 5)
    local state = C.stateFor(p)
    function p:getWornItemsVisionModifier() return 1 end
    known(function(id) return id:find("^book:Reloading") and lit(1) or nil end)
    Books.bind({readBook = function() return true end, supply = function() return true end})
    T.now = T.now + 100000
    assert(Books.advance(p, state, T.now, {source = "idle", plan = {Perks.Reloading}, trips = true}))
    assert(Books.tripSource(state) == "idle")
end)

test("idle goes for the book of the skill trained by hand before reading an unrelated one it carries; Cooking practice counts", function()
    local p = survivor("Aiming", 0)
    local state = C.stateFor(p)
    function p:getWornItemsVisionModifier() return 1 end
    volume("Reloading", 1, p.inventory)                      -- carried, not asked for
    known(function(id) return id:find("^book:Aiming") and lit(1) or nil end)
    local walked, read
    Books.bind({readBook = function() read = true; return true end, supply = function(_, _, id) walked = id; return true end})
    T.now = T.now + 100000
    assert(Books.advance(p, state, T.now, {source = "idle", plan = {Perks.Aiming}, others = true, trips = true}))
    assert(walked and walked:find("^book:Aiming") and not read, "walked for Aiming first: " .. tostring(walked))
    Perks.Cooking = perk("Cooking")
    SkillBook.Cooking = book("Cooking", {3, 5, 8, 12, 16})
    local list = Books.addPerk({}, "Cooking")
    assert(#list == 1 and list[1] == Perks.Cooking and #Books.addPerk(list, "Cooking") == 1, "Cooking joins once")
end)

print("BOOKS PASS " .. passes .. " cases")
