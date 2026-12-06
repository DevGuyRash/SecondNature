-- World/Memory user records: what the player set about a container is kept per person and world through Data/Schema, a
-- container's fields read together as one record with provenance `user`, a key that changed takes its fields along, and an
-- older saved shape is brought up by Schema's steps. Expected values are worked out by hand from the contract in User.lua's
-- header (one table per field by key; save then open again gives the same tables).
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
local function player(forename, number)
    return { getUsername = function() return "" end, getPlayerNum = function() return number or 0 end,
        getDescriptor = function() return { getForename = function() return forename end, getSurname = function() return "Doe" end } end,
        getModData = function() return {} end }
end
local function modules()
    for _, name in ipairs({ "Runtime/Clock", "Runtime/Log", "Runtime/Hooks", "Runtime/Work", "Data/Store", "Data/Owner", "Data/Schema",
            "World/Memory/User" }) do
        S.fresh("SecondNature/Core/" .. name)
    end
    return require "SecondNature/Core/World/Memory/User"
end

local User = modules()
local ann = player("Ann")
local store = assert(User.open(ann))
check(User.open(ann) == store, "the same person opens the same store")

store:field("labels")["world:1:2:0:#0:crate:0:crate"] = { "native:Food" }
store:field("details")["world:1:2:0:#0:crate:0:crate"] = { name = "Pantry", order = "first" }
store:field("bins")["world:5:5:0:#0:bin:0:bin"] = 20
local record = store:get("world:1:2:0:#0:crate:0:crate")
eq(record.prov, "user", "a user record says where it came from")
eq(record.labels[1], "native:Food", "its labels")
eq(record.details.name, "Pantry", "its details")
eq(record.bins, nil, "a field set on another container is not on this one")
eq(store:get("nothing"), nil, "nothing set is no record")
eq(#store:keys(), 2, "two containers have something set")
eq(store:keys()[1], "world:1:2:0:#0:crate:0:crate", "keys are in order")

check(store:save(), "saved")
User.reset()
local again = assert(User.open(ann))
check(again ~= store, "a store read again is a new one")
eq(again:field("labels")["world:1:2:0:#0:crate:0:crate"][1], "native:Food", "the labels came back")
eq(again:field("details")["world:1:2:0:#0:crate:0:crate"].order, "first", "the details came back")
eq(again:field("bins")["world:5:5:0:#0:bin:0:bin"], 20, "the bin came back")

-- Another person of the same world has a store of their own.
local other = assert(User.open(player("Bea", 1)))
eq(other:get("world:1:2:0:#0:crate:0:crate"), nil, "another seat does not see these")

-- A container whose key changed takes its fields along, and a cleared one loses them.
check(again:move("world:1:2:0:#0:crate:0:crate", "world:3:3:0:#0:crate:0:crate"), "moved")
eq(again:get("world:1:2:0:#0:crate:0:crate"), nil, "nothing is left at the old key")
eq(again:get("world:3:3:0:#0:crate:0:crate").details.name, "Pantry", "all fields went to the new key")
eq(again:move("nothing", "also nothing"), false, "moving nothing changes nothing")
check(again:clear("world:3:3:0:#0:crate:0:crate"), "cleared")
eq(again:get("world:3:3:0:#0:crate:0:crate"), nil, "no record once cleared")
eq(again:clear("world:3:3:0:#0:crate:0:crate"), false, "clearing again changes nothing")

-- Taking over values an older shape kept elsewhere: only where the field has none, and as copies.
local legacy = { ["world:9:9:0:#0:shelf:0:shelf"] = { "native:Tool" }, ["world:3:3:0:#0:crate:0:crate"] = { "native:Old" } }
again:field("labels")["world:3:3:0:#0:crate:0:crate"] = { "native:Food" }
eq(again:adopt("labels", legacy), 1, "one value adopted: the other key already had labels")
eq(again:field("labels")["world:3:3:0:#0:crate:0:crate"][1], "native:Food", "what was set stays")
eq(again:field("labels")["world:9:9:0:#0:shelf:0:shelf"][1], "native:Tool", "what was missing is taken")
legacy["world:9:9:0:#0:shelf:0:shelf"][1] = "changed"
eq(again:field("labels")["world:9:9:0:#0:shelf:0:shelf"][1], "native:Tool", "a copy, not the old table")

-- A damaged value costs only itself.
Store = require "SecondNature/Core/Data/Store"
local path = User.pathOf(ann)
check(Store.save(path, { v = 1, value = { labels = { good = { "native:Food" }, [5] = { "x" } }, junk = 7, details = "bad" } }) == true, "a file with damage")
User.reset()
local healed = assert(User.open(ann))
eq(healed:field("labels").good[1], "native:Food", "the readable entry is kept")
eq(healed:field("labels")[5], nil, "a key that is not text is dropped")
eq(#healed:keys(), 1, "a field that is not a table is dropped: only the one readable entry is left")

-- A file a newer version wrote is never written over.
check(Store.save(path, { v = 2, value = { labels = {} } }) == true, "a newer file")
User.reset()
local newer = assert(User.open(ann))
eq(newer.readOnly, true, "read only")
local ok = newer:save()
eq(ok, nil, "and never written over")
S.pass("core/world/user")
