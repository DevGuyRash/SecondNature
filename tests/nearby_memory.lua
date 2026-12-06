-- Autopilot's supply search asks World/Memory (the real one, with its real holding job) for containers seen to hold what a
-- want matches. Expected values are worked out by hand from the stand-ins: hammers in the crates at x 101 and 120 (loaded), 130 and
-- 131 (not loaded), 140 (loaded, but a record that says it is gone); an axe at 102. Admission here is "within 10 tiles".
package.path = "mods/SecondNature/common/media/lua/client/?.lua;" .. package.path
local S = loadTest and loadTest("core/support.lua") or dofile("tests/core/support.lua")
local now = 1000000
function getTimestampMs() return now end
function isClient() return false end
function instanceof() return false end
local made = 0
function instanceItem(fullType) made = made + 1 return { getFullType = function() return fullType end } end
package.loaded["SecondNature/Autopilot/Consumables"] = { inspect = function() return {} end }
package.loaded["SecondNature/Autopilot/Supplies"] = { scoutProbe = function() return function() return true end end, literatureInfo = function() return false end }
package.loaded["SecondNature/Autopilot/Fluids"] = { inspect = function() return {} end }

local squares = {}
local function java(list) return { size = function() return #list end, get = function(_, i) return list[i + 1] end } end
function getCell() return { getGridSquare = function(_, x, y, z) return squares[x .. ":" .. y .. ":" .. z] end } end
local Memory = S.fresh "SecondNature/Core/World/Memory"
local Wants = require "SecondNature/Core/Items/Wants"
local Nearby = require "SecondNature/Autopilot/Nearby"

-- A crate on a loaded square, remembered as holding `item`.
local function crate(x, y, item, loaded, gone)
    local sq = { getX = function() return x end, getY = function() return y end, getZ = function() return 0 end }
    local c = { getType = function() return "crate" end, getContainingItem = function() return nil end, getVehiclePart = function() return nil end,
        getSourceGrid = function() return sq end }
    local o
    o = { getSquare = function() return sq end, getContainerCount = function() return 1 end, getContainerByIndex = function() return c end,
        getSpriteName = function() return "furn_crate" end, getObjectIndex = function() return 0 end, getContainerIndex = function() return 0 end }
    c.getParent = function() return o end
    sq.getObjects = function() return java({ o }) end
    local key = Memory.keyOf(c)
    if loaded then squares[x .. ":" .. y .. ":0"] = sq end
    local record = Memory.observe({ key = key, x = x, y = y, z = 0, type = "crate", items = { [item] = 1 }, count = 1, at = 1 }, true)
    if gone then Memory.setGone(record) end
    return record
end
Memory.reset()
crate(101, 200, "Base.Hammer", true)
crate(120, 200, "Base.Hammer", true)
crate(130, 200, "Base.Hammer", false)
crate(131, 200, "Base.Hammer", false)
crate(140, 200, "Base.Hammer", true, true)
crate(102, 200, "Base.Axe", true)
Wants.define { id = "hammerish", label = "a hammer", match = function(_, item) return item:getFullType() == "Base.Hammer" end }
local want = Wants.get("hammerish")
local origin = { getX = function() return 100 end, getY = function() return 200 end, getZ = function() return 0 end }
local function near(square) if math.abs(square:getX() - 100) <= 10 then return nil end return false end

-- The nearest few that pass the live checks: only the loaded hammer within 10 tiles; the far one, the unloaded ones, the one
-- seen to be gone and the axe do not.
local hints = {}
local found = Nearby.remembered({}, want, "hammerish", origin, 10, hints, near)
S.eq(#found, 1, "one remembered container passes")
S.eq(found[1].square:getX(), 101, "the loaded hammer crate within the distance")
S.eq(made, 2, "each type in memory is judged once, by an item made of it")

-- The answer is kept (no new job), and is read again when stale.
local jobs, holdingJob = 0, Memory.holdingJob
Memory.holdingJob = function(...) jobs = jobs + 1 return holdingJob(...) end
now = now + 1000
Nearby.remembered({}, want, "hammerish", origin, 10, hints, near)
S.eq(jobs, 0, "a second call within 30 s starts no job")
now = now + 31000
S.eq(#Nearby.remembered({}, want, "hammerish", origin, 10, hints, near), 1, "after it is stale the records are read again")
S.eq(jobs, 1, "by one new job")

-- Records written by Map meanwhile do not start the job again: it gets to its end however busy the memory is.
local busy = {}
for i = 1, 400 do crate(1000 + i, 5, "Base.Hammer", false) end
local record = crate(103, 200, "Base.Saw", true)
Memory.HOLDING_STEP = 20
local fresh, calls = {}, 0
repeat
    calls = calls + 1
    Memory.setFlag(record, "note", "n" .. calls)
    found = Nearby.remembered({}, want, "hammerish", origin, 10, fresh, near)
until #found > 0 or calls > 60
S.check(#found > 0, "the search ends though the memory changes at every call (" .. calls .. " calls)")
S.pass("nearby memory")
