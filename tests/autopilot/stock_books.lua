-- What the skill-book code assumes of the installed game, run on its own files: XPSystem_SkillBook.lua (the
-- multipliers) and ISReadABook.lua (what a read does to pages and multiplier), loaded unchanged over item and
-- character doubles. The doubles only hold state and answer the calls the action makes; every rule (the levels a
-- volume reads for, how the multiplier steps with the pages, what a stop keeps) is the game's. Pass the game's
-- media directory. The expectations are worked out by hand from that code, not from Second Nature's.
package.path = "mods/SecondNature/common/media/lua/client/?.lua;" .. package.path
next = nil
local media = assert(arg and arg[1], "Pass the installed game media directory")
for _, name in ipairs({"TimedActions/ISTimedActionQueue", "TimedActions/ISDrinkFluidAction", "TimedActions/ISWaitWhileGettingUp",
        "ISUI/ISWorldObjectContextMenu", "ISUI/ISInventoryPaneContextMenu", "TimedActions/ISInventoryTransferUtil",
        "TimedActions/ISDropWorldItemAction", "Fluids/ISFluidContainer", "Fluids/ISFluidUtil", "Fluids/ISFluidTransferAction",
        "Vehicles/TimedActions/ISPathFindAction", "TimedActions/WalkToTimedAction", "TimedActions/ISQueueActionsAction"}) do
    package.preload[name] = function() return true end
end
package.loaded["SecondNature/Autopilot/WaterSources"] = {scan = function() return {} end, choose = function() return nil end}
package.loaded["SecondNature/Autopilot/Options"] = {searchRadius = function() return 10 end}
local passes = 0
local function test(name, fn) fn(); passes = passes + 1; print("PASS " .. name) end

-- Globals the game's Lua expects ---------------------------------------------------------------------------------------
local clock = {multiplier = 1}
Perks = {Reloading = {id = "Reloading", getId = function() return "Reloading" end, getName = function() return "Reloading" end,
    getTotalXpForLevel = function(_, n) return ({[0] = 0, 75, 225, 525, 1275, 2775, 5775, 10275, 16275, 23775, 32775})[n] end}}
local multipliers = {}
function addXpMultiplier(character, perk, value, from, to) multipliers[perk] = {value = value, from = from, to = to} end
CharacterTrait = {ILLITERATE = "illiterate", FAST_READER = "fast", SLOW_READER = "slow"}
ItemTag = {FAST_READ = "fastread"}
ItemBodyLocation = {EYES = "eyes"}
CharacterStat = {}
CharacterActionAnims = {Read = 1}
HaloTextHelper = {addBadText = function() end, addGoodText = function() end}
function isClient() return false end
function isServer() return false end
function getText(key) return key end
function ZombRand() return 0 end
function sendSyncPlayerFields() end
function syncItemFields() end
function instanceof(item, kind) return item and item.kind == kind end
function getGameTime() return {getMultiplier = function() return clock.multiplier end, getMinutesPerDay = function() return 60 end} end
function getSandboxOptions() return {getOptionByName = function() return {getValue = function() return 2.0 end} end} end
ISBaseTimedAction = {}
function ISBaseTimedAction:derive(name)
    local class = {Type = name}
    class.__index = class
    return setmetatable(class, {__index = self})
end
function ISBaseTimedAction.new(self, character) return setmetatable({character = character}, self) end
function ISBaseTimedAction:getJobDelta() return self.delta or 0 end
function ISBaseTimedAction:setCurrentTime(t) self.delta = t / self.maxTime end
function ISBaseTimedAction:setActionAnim() end
function ISBaseTimedAction:setAnimVariable() end
function ISBaseTimedAction:setOverrideHandModels() end
function ISBaseTimedAction:forceStop() self.forceStopped = true end
function ISBaseTimedAction:perform() end
function ISBaseTimedAction:stop() end
package.loaded["TimedActions/ISBaseTimedAction"] = true
assert(loadfile(media .. "/lua/server/XpSystem/XPSystem_SkillBook.lua"))()
-- (The game's file builds SkillBook from the real Perks; the entries this test reads are re-pointed at the double.)
for _, entry in pairs(SkillBook) do entry.perk = entry.perk or Perks.Reloading end
SkillBook.Reloading.perk = Perks.Reloading
assert(loadfile(media .. "/lua/shared/TimedActions/ISReadABook.lua"))()

local function newCharacter(level)
    local ch = {level = level, pages = {}, traits = {}, xp = 0}
    function ch:getPerkLevel() return self.level end
    function ch:hasTrait(trait) return self.traits[trait] end
    function ch:getXp()
        return {getMultiplier = function(_, perk) return multipliers[perk] and multipliers[perk].value or 1 end,
            getXP = function() return self.xp end}
    end
    function ch:setAlreadyReadPages(fullType, n) self.pages[fullType] = n end
    function ch:getAlreadyReadPages(fullType) return self.pages[fullType] or 0 end
    function ch:isTimedActionInstant() return false end
    function ch:getWornItems() return {getItem = function() return nil end} end
    function ch:isSitting() return false end
    function ch:tooDarkToRead() return self.dark or false end
    function ch:getVehicle() return nil end
    function ch:getInventory() return {contains = function() return true end} end
    function ch:getPlayerNum() return 0 end
    function ch:setReading() end
    function ch:reportEvent() end
    function ch:playSound() end
    function ch:getBodyDamage() return {} end
    function ch:getStats() return {get = function() return 0 end} end
    return ch
end
local function newBook(volume)
    local lvl, pages = ({1, 3, 5, 7, 9})[volume], ({220, 260, 300, 340, 380})[volume]
    local item = {read = 0, jobDelta = 0}
    function item:getSkillTrained() return "Reloading" end
    function item:getLvlSkillTrained() return lvl end
    function item:getMaxLevelTrained() return lvl + 1 end
    function item:getNumberOfPages() return pages end
    function item:getAlreadyReadPages() return self.read end
    function item:setAlreadyReadPages(n) self.read = n end
    function item:getFullType() return "Base.BookReloading" .. volume end
    function item:getID() return volume end
    function item:getName() return "Book" end
    function item:setJobDelta(d) self.jobDelta = d end
    function item:setJobType() end
    function item:getType() return "BookReloading" .. volume end
    function item:hasTag() return false end
    function item:getReadType() return nil end
    function item:hasModData() return false end
    function item:getLearnedRecipes() return nil end
    function item:getUnhappyChange() return 0 end
    function item:getContainer() return {setDrawDirty = function() end} end
    return item
end
-- The action, at a point in the read: what update does with the job delta the game has reached.
local function readTo(ch, item, delta)
    local a = ISReadABook:new(ch, item)
    a:start()
    a.delta = delta
    a:update()
    return a
end
local function reset() multipliers = {} end

-- The rules ---------------------------------------------------------------------------------------------------------
test("the multipliers and pages Second Nature's volume rule reads are the installed game's", function()
    local Supplies = require "SecondNature/Autopilot/Supplies"
    reset()
    local expected = {1.5, 2.5, 4, 6, 8}
    for volume = 1, 5 do
        local item = newBook(volume)
        local ch = newCharacter(item:getLvlSkillTrained() - 1)
        local info = Supplies.volumeInfo(ch, {fullType = item:getFullType(), skill = "Reloading", from = item:getLvlSkillTrained(),
            to = item:getMaxLevelTrained(), pages = item:getNumberOfPages()})
        assert(info and info.multiplier == expected[volume], "Vol " .. volume .. " sets " .. tostring(info and info.multiplier))
        -- ... and the action sets that very number when the volume is finished.
        local a = ISReadABook:new(ch, item)
        assert(a.maxMultiplier == expected[volume], "ISReadABook:new picks " .. tostring(a.maxMultiplier))
    end
end)

test("a volume reads for the levels the game says: too hard above level + 1, obsolete below it, both reset the pages and stop", function()
    local Supplies = require "SecondNature/Autopilot/Supplies"
    reset()
    local item = newBook(3)
    local hard, past = newCharacter(3), newCharacter(7)
    for _, ch in ipairs({hard, past}) do
        ch.pages["Base.BookReloading3"] = 120
        local a = ISReadABook:new(ch, item)
        a:start()
        a.pageTimer = 200
        a:update()
        assert(a.forceStopped and ch.pages["Base.BookReloading3"] == 0, "the game stops it and zeroes the saved pages")
    end
    local info, why = Supplies.volumeInfo(hard, {fullType = "Base.BookReloading3", skill = "Reloading", from = 5, to = 6, pages = 300})
    assert(not info and why == "too-advanced")
    info, why = Supplies.volumeInfo(past, {fullType = "Base.BookReloading3", skill = "Reloading", from = 5, to = 6, pages = 300})
    assert(not info and why == "already-past")
end)

test("the multiplier steps with the pages, a tenth of the maximum per tenth of the book, and the receipt sees it", function()
    local Books = require "SecondNature/Autopilot/Books"
    reset()
    local ch, item = newCharacter(5), newBook(3)
    local study = {item = item, read = 0, pages = 300, perk = Perks.Reloading, fullType = item:getFullType(), multiplier = 1}
    readTo(ch, item, 0.55)
    -- floor(0.55 * 300) = 165 pages; floor(55 / 10) = 5 tenths of 4 = 2.
    assert(item:getAlreadyReadPages() == 165 and ch:getAlreadyReadPages("Base.BookReloading3") == 165)
    assert(multipliers[Perks.Reloading].value == 2.0, tostring(multipliers[Perks.Reloading].value))
    local r = Books.receipt(ch, study)
    assert(r.progressed and not r.finished and r.pagesAfter == 165 and r.multAfter == 2.0)
end)

test("finishing sets the volume's whole multiplier and every page; a re-read of a finished volume is not asked for", function()
    local Supplies = require "SecondNature/Autopilot/Supplies"
    reset()
    local ch, item = newCharacter(5), newBook(3)
    readTo(ch, item, 1.0)
    local a = ISReadABook:new(ch, item)
    a:complete()
    assert(multipliers[Perks.Reloading].value == 4 and multipliers[Perks.Reloading].from == 5 and multipliers[Perks.Reloading].to == 6)
    assert(item:getAlreadyReadPages() == 300)
    ch.pages["Base.BookReloading3"] = 300
    assert(select(2, Supplies.volumeInfo(ch, {fullType = "Base.BookReloading3", skill = "Reloading", from = 5, to = 6, pages = 300})) == "finished")
end)

test("a stop keeps the pages, and the next read starts from them and takes only the rest", function()
    reset()
    local ch, item = newCharacter(5), newBook(3)
    readTo(ch, item, 0.5)
    assert(ch:getAlreadyReadPages("Base.BookReloading3") == 150)
    local full = ISReadABook:new(newCharacter(5), newBook(3))
    local resumed = ISReadABook:new(ch, item)
    -- getDuration counts the whole book; the read begins at the saved page (setCurrentTime in start).
    resumed:start()
    assert(resumed.startPage == 150 and math.abs(resumed.delta - 0.5) < 1e-9, "starts at half: " .. tostring(resumed.delta))
    assert(resumed.maxTime == full.maxTime, "the action's length is the whole book, entered at the saved page")
end)

test("the reading time Second Nature works out is the game's: pages x 2 minutes, and the game's own modifiers", function()
    local Books = require "SecondNature/Autopilot/Books"
    local Supplies = require "SecondNature/Autopilot/Supplies"
    reset()
    local ch = newCharacter(5)
    local rec = {fullType = "Base.BookReloading3", skill = "Reloading", from = 5, to = 6, pages = 300}
    local info = Supplies.volumeInfo(ch, rec)
    -- The action's time is pages x minutesPerPage / f, f = 1 / minutesPerDay / 2 (here 60 minutes a day).
    local a = ISReadABook:new(ch, newBook(3))
    assert(a.maxTime == 300 * 2 / (1 / 60 / 2), a.maxTime)
    local ratio = a.maxTime / Books.readMinutes(ch, info)
    ch.traits.fast = true
    local fast = ISReadABook:new(ch, newBook(3))
    assert(math.abs(fast.maxTime / a.maxTime - 0.7) < 1e-9 and math.abs(Books.readMinutes(ch, info) - 300 * 2 * 0.7) < 1e-9, "Fast Reader x0.7 in both")
    assert(math.abs(fast.maxTime / Books.readMinutes(ch, info) - ratio) < 1e-9, "one conversion from game minutes to action time")
end)

print("STOCK BOOKS PASS " .. passes .. " cases")
