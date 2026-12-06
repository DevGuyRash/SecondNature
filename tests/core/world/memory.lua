-- World/Memory (the seen records): every record says where it came from, a consumer takes the provenances it trusts, the nearest
-- containers holding an item are asked for within a radius and a floor, and what is saved and read back is seen whatever a
-- row says. Expected values are worked out by hand (distances on a plane; an item count is what the records were given).
local S = (loadTest and loadTest("core/support.lua")) or assert(loadfile("tests/core/support.lua"))()
local P = S.load("core/data/pzapi.lua")
local eq, check = S.eq, S.check
local game = S.game()
P.install(game)

local world = { data = { SecondNature = { world = "7" } } }
function getWorld() return { getWorld = function() return "Save" end } end
function isClient() return false end
ModData = { getOrCreate = function(name) world.data[name] = world.data[name] or {} return world.data[name] end }
function getServerOptions() return { getOptionByName = function() return nil end } end
function getGameTime() return { getWorldAgeHours = function() return 1 end } end
for _, name in ipairs({ "Runtime/Clock", "Runtime/Log", "Runtime/Hooks", "Runtime/Work", "Data/Store", "Data/Owner", "Data/Rows", "World/Memory" }) do
    S.fresh("SecondNature/Core/" .. name)
end
local Memory = require "SecondNature/Core/World/Memory"
local Rows = require "SecondNature/Core/Data/Rows"
local Work = require "SecondNature/Core/Runtime/Work"

local function seen(items, at, extra)
    local n = 0
    for _, v in pairs(items) do n = n + v end
    local r = { key = "10,10,0:crate:0", x = 10, y = 10, z = 0, type = "crate", building = "b1", items = items, count = n, at = at }
    for k, v in pairs(extra or {}) do r[k] = v end
    return r
end

Memory.reset()
local a = Memory.observe(seen({ Axe = 1 }, 1))
local b = Memory.observe(seen({ Axe = 3 }, 2, { key = "k2", x = 40, y = 10 }))
local upstairs = Memory.observe(seen({ Axe = 2 }, 3, { key = "k3", x = 12, y = 10, z = 1 }))
eq(Memory.provenance(a), "seen", "a record of what the character looked at is seen")
eq(a.prov, nil, "and costs no field to say so")
eq(Memory.provenance({ prov = "user" }), "user", "a record says otherwise when it is")
check(Memory.accepts(a, nil), "seen is taken when nothing is said")
check(not Memory.accepts({ prov = "hint" }, nil), "a hint is not taken by default")
check(Memory.accepts({ prov = "hint" }, { seen = true, hint = true }), "unless the consumer says so")
check(not Memory.accepts(a, { hint = true }), "a consumer that takes only hints does not take seen")

-- The nearest holders of an item: from (10, 10), the crate on this floor is 0 away, the one upstairs 2, the far one 30.
local rows, total = Memory.holding({ "Axe" }, 10, 10)
eq(total, 3, "three containers hold an axe")
eq(rows[1].record, a, "the nearest first")
eq(rows[2].record, upstairs, "then the one 2 away")
eq(rows[3].count, 3, "its axes counted")
rows, total = Memory.holding({ "Axe" }, 10, 10, nil, { radius = 5 })
eq(total, 2, "within 5 tiles: two")
rows = Memory.holding({ "Axe" }, 10, 10, nil, { z = 0 })
eq(#rows, 2, "on the ground floor: two")
rows = Memory.holding({ "Axe" }, 10, 10, nil, { accept = { hint = true } })
eq(#rows, 0, "a consumer that takes hints only finds no seen container")
eq(select(1, Memory.seenOf("Axe")), 6, "six axes in all")

-- What is saved is read back as seen, whatever a row says (a hint is never saved, a user record has a file of its own).
check(Memory.save(), "saved")
Memory.reset()
Memory.load()
eq(Memory.total, 3, "three containers read back")
eq(Memory.find("k2", 40, 10).count, 3, "with what they held")
local files = Rows.at("map")
local step, out = files.saveJob("seen-0_0", { '{"key":"k9","x":9,"y":9,"z":0,"type":"crate","held":"Axe=1","count":1,"at":4,"prov":"hint"}' }, nil, true)
Work.finish(step)
check(out.ok, "a file by hand with a row that says hint")
Memory.reset()
Memory.load()
local odd = Memory.find("k9", 9, 9)
check(odd ~= nil, "the row was read")
eq(Memory.provenance(odd), "seen", "and it is seen: a file of seen records holds seen records")
S.pass("core/world/memory")
