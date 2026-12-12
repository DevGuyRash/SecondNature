-- A server gives the player a fresh mirror on rejoin. The client's world file
-- still holds this survivor's choices and receipts. No player mod data is sent.
package.path = "mods/SecondNature/common/media/lua/client/?.lua;" .. package.path
SecondNatureContractHarnessOnly = true
if loadTest then loadTest("autopilot/contracts.lua") else assert(loadfile("tests/autopilot/contracts.lua"))() end
SecondNatureContractHarnessOnly = nil
local T = SecondNatureTest
local S = (loadTest and loadTest("core/support.lua")) or assert(loadfile("tests/core/support.lua"))()
local eq, check = S.eq, S.check
local clock = getTimestampMs
S.game()
getTimestampMs = clock
T.client = true
local age, timestamp = 20, 100
function getWorld() return {getWorld = function() return "Lab" end} end
function getGameTime() return {getWorldAgeHours = function() return age end, getNightsSurvived = function() return 7 end} end
function getTimestamp() return timestamp end
function getServerIP() return "127.0.0.1" end
function getServerPort() return 16261 end
local function survivor(name, hours)
    local player = T.playerNew()
    function player:getUsername() return "Account" end
    function player:getDescriptor() return {getForename = function() return name end, getSurname = function() return "Doe" end} end
    function player:getHoursSurvived() return hours end
    function player:transmitModData() error("player mod data must stay local") end
    return player
end

local Recovery = require "SecondNature/Autopilot/Recovery"
local Preferences = require "SecondNature/Autopilot/Preferences"
local Pain = require "SecondNature/Autopilot/PainCare"
local Bags = require "SecondNature/Autopilot/BagPark"
local Supplies = require "SecondNature/Autopilot/Supplies"
local State = require "SecondNature/Core/Data/State"
local Store = require "SecondNature/Core/Data/Store"
local p = survivor("Bea", 12)
Events.OnPlayerUpdate.callback(p)
age, T.now = 21, T.now + 13000
Events.OnPlayerUpdate.callback(p)
local options = require "SecondNature/Autopilot/Options"
options.setSearchNearby = function(walk) check(not walk, "restrict collection") end
Preferences.setRange(p, "carried")
Preferences.setFolded(p, "health", true)
local book = T.item("Literature")
book.id = 401
Supplies.markRead(p, book)
Pain.observeForeign(p, {}, {{Type = "ISTakePillAction", item = T.item("InventoryItem")}}, T.now)
Recovery.rememberJob(p, "meditateTo", 2)
State.set(p, "LastCompleted", "yoga")
Bags.save(p, {bags = {{id = 303, fullType = "Base.Bag_Schoolbag", slot = "Back", at = {x = 4, y = 2, z = 0}}}})
local rows = Store.load("mp-Lab/state")
local row = rows and rows["Account-Bea-Doe-0"]
check(row and row.Bags and row.Bags.bags[1].id == 303, "bag receipt filed immediately for the right survivor")
eq(row.Preferences.collectNearby, false, "collection range")
eq(row.Preferences.folded.health, true, "a later edit to the same settings")
eq(row.PainCare.phase, "uncertain", "the changed latch, not its initial value")
eq(row.ReadHistory["item:401"], 7, "night last read")
eq(row.LastCompleted, "yoga", "last turn")
eq(row.Resume, "meditateTo:2", "job and tier")
eq(row.ResumeAt, 100, "choice time")

local other = survivor("Ann", 15)
check(Recovery.restore(other), "second survivor ready")
eq(Bags.load(other), nil, "a different survivor has no bags to recover")
check(Preferences.collectNearby(other), "a different survivor has default preferences")
local back = survivor("Bea", 13)
Preferences.setFolded(back, "sleep", true)
local secondBook = T.item("Literature")
secondBook.id = 402
Supplies.markRead(back, secondBook)
Pain.observeForeign(back, {}, {}, T.now)
eq(State.get(back, "PainCare"), nil, "no early initial latch over the unread one")
check(Recovery.restore(back), "survivor restored without server data")
check(not Preferences.collectNearby(back) and Preferences.folded(back, "health"), "both preferences survived")
check(Preferences.folded(back, "sleep"), "a login edit survives alongside the older card")
eq(State.get(back, "ReadHistory")["item:401"], 7, "keep the older cooldown")
eq(State.get(back, "ReadHistory")["item:402"], 7, "keep the early cooldown")
eq(Bags.load(back).bags[1].at.x, 4, "find the parked bag after reconnect")
local mode, tier = Recovery.rememberedJob(back)
eq(mode, "meditateTo", "remembered mode")
eq(tier, 2, "remembered tier")
eq(State.get(back, "PainCare").phase, "uncertain", "the latch stays conservative")
Bags.forget(back)
timestamp = 120
-- Stop before the next world file has opened. The immediate copy must
-- reconcile on rejoin, even if another character then takes its place.
Recovery.rememberJob(survivor("Bea", 13), nil)
local rejoined = survivor("Bea", 14)
check(Recovery.restore(rejoined), "load the stop recorded before disconnect")
eq(Recovery.rememberedJob(rejoined), nil, "the immediate Stop wins")
check(State.flush(), "file the stop")
Recovery.rememberJob(other, "yoga")
local stale = survivor("Bea", 14)
stale.data.SecondNatureResume, stale.data.SecondNatureResumeAt = "yoga", 110
check(Recovery.restore(stale), "restore after Stop")
eq(Recovery.rememberedJob(stale), nil, "a stale mirror cannot undo Stop")
eq(Bags.load(stale), nil, "closed bag receipt stays closed")
local newer = survivor("Bea", 15)
newer.data.SecondNatureResume, newer.data.SecondNatureResumeAt = "meditation", 130
check(Recovery.restore(newer), "a newer choice exists")
eq(Recovery.rememberedJob(newer), "meditation", "honour the newer choice")
local reborn = survivor("Bea", 1)
check(Recovery.restore(reborn), "new life")
eq(Recovery.rememberedJob(reborn), nil, "a namesake does not take over the old job")
S.pass("Autopilot survivor state survives a fresh multiplayer mirror")
