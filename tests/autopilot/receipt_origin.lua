-- A loan's shelf is named by its container key (Core/Items/ContainerKey); a receipt saved before that, with the shelf as
-- {x, y, z, suffix}, is brought up to date when the survivor's file is read (the key's version 2), and one that reaches the
-- code unconverted (a mirror left by an older version) still resolves. Over the real Receipt, State, Store and Owner; the
-- keys are worked out by hand from the old identity: slot 1, type "crate", sprite "furniture_a".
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
local modData = { SecondNature = { world = "9" } }
ModData = { getOrCreate = function(name) modData[name] = modData[name] or {} return modData[name] end }
local meta = getWorld and getWorld()
function getWorld() return { getWorld = function() return "Save" end, getMetaGrid = function() return meta and meta:getMetaGrid() end } end
function getServerOptions() return { getOptionByName = function() return nil end } end
function getGameTime() return { getWorldAgeHours = function() return 1 end } end
isClient = function() return false end
function getCell() return { getGridSquare = function() return nil end } end

local Receipt = require "SecondNature/Autopilot/Receipt"
local Keys = require "SecondNature/Autopilot/Keys"
local State = require "SecondNature/Core/Data/State"
local Store = require "SecondNature/Core/Data/Store"

local OLD = ":storage:1:5:crate11:furniture_a9:IsoObject5:Fancy1:S"
local KEY = "world:3:4:0:#0:furniture_a:1:crate|IsoObject|Fancy|S"

-- The step alone: a shelf becomes its key, a bag and a floor spot are left, and a second run changes nothing.
local value = {v = 1, receipts = {}, loans = {
    {activity = "reloading", origin = {x = 3, y = 4, z = 0, suffix = OLD}},
    {activity = "reloading", origin = {bag = 12}},
    {activity = "reloading", origin = {floor = {x = 1, y = 2, z = 0}}},
    {activity = "reloading", origin = {x = 3, y = 4, z = 0, suffix = ":storage:0:x"}}}}
Keys.upgradeReceipt(value)
eq(value.loans[1].origin.key, KEY, "the shelf is its key")
eq(value.loans[1].origin.suffix, nil, "and no longer the old identity")
eq(value.loans[2].origin.bag, 12, "a carried bag is as it was")
eq(value.loans[3].origin.floor.x, 1, "a floor spot is as it was")
eq(value.loans[4].origin.suffix, ":storage:0:x", "an identity that cannot be read is left, to resolve as missing")
Keys.upgradeReceipt(value)
eq(value.loans[1].origin.key, KEY, "run again it changes nothing")

-- Through the file: version 1 on the disk, version 2 after the survivor's file is read.
local p = T.playerNew()
function p:getUsername() return "" end
function p:getDescriptor() return { getForename = function() return "Ann" end, getSurname = function() return "Doe" end } end
Store.save("sp-Save-9/state", {["-Ann-Doe-0"] = {Receipt = {v = 1, receipts = {}, loans = {
    {activity = "reloading", fungible = true, fullType = "Base.Bullets38", count = 3, want = "rounds:Base.Bullets38",
        origin = {x = 3, y = 4, z = 0, suffix = OLD}}}}}})
check(State.restore(p), "the survivor's file is read")
eq(State.get(p, "Receipt").loans[1].origin.key, KEY, "the loan's shelf is its key once read")
State.flush()
local rows = Store.load("sp-Save-9/state")
eq(rows["-Ann-Doe-0"]["#v"].Receipt, 2, "and the file holds version 2")
eq(rows["-Ann-Doe-0"].Receipt.loans[1].origin.key, KEY, "with the key in it")

-- An unconverted record still resolves: unloaded while its square is not in the world, missing once it is and nothing is there.
local container, why = Receipt.resolveOrigin(p, {x = 3, y = 4, z = 0, suffix = OLD})
eq(container, nil, "nothing to find yet")
eq(why, "unloaded", "its square is not in the world")
local _, malformed = Receipt.resolveOrigin(p, {x = 3, y = 4, z = 0, suffix = ":storage:0:x"})
eq(malformed, "unloaded", "a malformed identity waits for its square the same way")
function getCell() return { getGridSquare = function() return {getObjects = function() return {size = function() return 0 end} end,
    getX = function() return 3 end, getY = function() return 4 end, getZ = function() return 0 end} end } end
local _, loaded = Receipt.resolveOrigin(p, {key = KEY})
eq(loaded, "missing", "a loaded square with no such shelf is missing")
S.pass("receipt origin")
