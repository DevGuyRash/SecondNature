-- A receipt that covers an action is on the disk before the action is queued (the former Saved.set wrote as it was called):
-- when the write fails nothing is queued, and the next try writes it again. Over the real Receipt, State, Store and Owner and the
-- Controller's own batch gate; the file API is the game's as the suites' double has it, refusing writes on request.
package.path = "mods/SecondNature/common/media/lua/client/?.lua;" .. package.path
SecondNatureContractHarnessOnly = true
if loadTest then loadTest("autopilot/contracts.lua") else assert(loadfile("tests/autopilot/contracts.lua"))() end
SecondNatureContractHarnessOnly = nil
local T = SecondNatureTest

local S = (loadTest and loadTest("core/support.lua")) or assert(loadfile("tests/core/support.lua"))()
local eq, check = S.eq, S.check
local clock = getTimestampMs
local game = S.game()
getTimestampMs = clock
local files = game.files
local modData = { SecondNature = { world = "9" } }
ModData = { getOrCreate = function(name) modData[name] = modData[name] or {} return modData[name] end }
local meta = getWorld and getWorld()
function getWorld() return { getWorld = function() return "Save" end, getMetaGrid = function() return meta and meta:getMetaGrid() end } end
function getServerOptions() return { getOptionByName = function() return nil end } end
function getGameTime() return { getWorldAgeHours = function() return 1 end } end
isClient = function() return false end

local Receipt = require "SecondNature/Autopilot/Receipt"
local State = require "SecondNature/Core/Data/State"
local Store = require "SecondNature/Core/Data/Store"

local p = T.playerNew()
function p:getUsername() return "" end
function p:getDescriptor() return { getForename = function() return "Ann" end, getSurname = function() return "Doe" end } end
check(State.restore(p), "the survivor's file is read")
-- Keys worked from the spec: world sp-Save-9, character -Ann-Doe-0.
local STATE = "SecondNature/sp-Save-9/state"
local record = { stage = "work", containers = {} }

check(Receipt.save(p, "mining", record), "a receipt is written")
local rows = Store.load("sp-Save-9/state")
eq(rows["-Ann-Doe-0"].Receipt.receipts.mining.stage, "work", "on the disk at once, under the literal owner key")
check(Receipt.durable(p), "and nothing is waiting")

local queued = 0
local function batch() return T.controller.ownBatch(p, T.controller.stateFor(p), "mining", "Mining.", function() queued = queued + 1 end) end

game.broken = STATE
eq(Receipt.save(p, "carving", { stage = "work" }), false, "a receipt the disk refuses says so")
check(not Receipt.durable(p), "and is not durable")
eq(batch(), false, "so the action it covers is not queued")
eq(queued, 0, "nothing was added to the queue")
game.broken = nil
check(Receipt.durable(p), "the next try writes it")
eq(Store.load("sp-Save-9/state")["-Ann-Doe-0"].Receipt.receipts.carving.stage, "work", "(a fresh read of the file has both)")
batch()
eq(queued, 1, "and the action is queued")
S.pass("a receipt is on the disk before the action it covers is queued")
