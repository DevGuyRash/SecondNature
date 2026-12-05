-- The job a survivor left running is chosen once, after their former values have come over: on a server the survivor's name
-- and account can arrive after the player, and the former Autopilot-on key (AutoMindfulRecovery, in the former saved file) comes
-- with the migration. Over the real Controller, State, Legacy and Owner.
SecondNatureContractHarnessOnly = true
if loadTest then loadTest("contracts.lua") else assert(loadfile("tests/contracts.lua"))() end
SecondNatureContractHarnessOnly = nil
local T, C, Q = SecondNatureTest, SecondNatureTest.controller, ISTimedActionQueue
local S = (loadTest and loadTest("core/support.lua")) or assert(loadfile("tests/core/support.lua"))()
local F = (loadTest and loadTest("core/data/former.lua")) or assert(loadfile("tests/core/data/former.lua"))()
local eq, check = S.eq, S.check
local Options = require "SecondNature/Autopilot/Options"
local Presence = require "SecondNature/Autopilot/Presence"
local Facts = require "SecondNature/Autopilot/WellnessFacts"
for key, value in pairs(T.presencePolicy) do Presence.policy[key] = value end
function getModInfoByID() return { getModVersion = function() return Facts.version end } end
Options.practiceCare = function() return true end
Options.searchNearby = function() return false end

local clock = getTimestampMs
local game = S.game()
getTimestampMs = clock
local modData = { SecondNature = { world = "9" } }
ModData = { getOrCreate = function(name) modData[name] = modData[name] or {} return modData[name] end }
local meta = getWorld and getWorld()
function getWorld() return { getWorld = function() return "Save" end, getMetaGrid = function() return meta and meta:getMetaGrid() end } end
function getServerOptions() return { getOptionByName = function() return nil end } end
function getGameTime() return { getWorldAgeHours = function() return 1 end } end
isClient = function() return false end
local function step(p, n) for _ = 1, n do T.now = T.now + 250; Events.OnPlayerUpdate.callback(p) end end

local p = T.playerNew()
p.sitting = true
function p:getPrimaryHandItem() end
function p:getSecondaryHandItem() end
function p:getUsername() return "" end
local descriptor = { getForename = function() return "Ann" end, getSurname = function() return "Doe" end }
local named = false
function p:getDescriptor() if named then return descriptor end end
-- The former file says Autopilot was on for this survivor (the owner string is the former one, from the former writer).
named = true
F.writeSaved("AutoMindful/saved.txt", { [F.ownerOf(p)] = { AutoMindfulRecovery = true } })
named = false

p.data.AutoMindfulPainCare = { attempted = true }
step(p, 1)
check(p.data.SecondNaturePainCare and p.data.SecondNaturePainCare.attempted == true,
    "the mod data keys of the former names are copied at once, before any key is known and before a reader makes the new one")
step(p, 79)
check(not C.status(p).active, "the identity is not settled: the job to carry on with is not chosen yet")
named = true
step(p, 80)
check(C.status(p).active and C.status(p).mode == "recovery", "once it is, the former Autopilot-on key has come over and Autopilot is on again: "
    .. tostring(C.status(p).mode))
S.pass("the one-shot resume waits for the survivor's migration")
