-- Data/Owner with the game's world, mod data, server options and player boundaries as doubles. Expected keys are worked
-- by hand from the contract: "sp-" + the save name + "-" + the id; the id is the wall seconds then four random digits;
-- every byte but a letter or digit becomes _xxxx.
local S = (loadTest and loadTest("core/support.lua")) or assert(loadfile("tests/core/support.lua"))()
local eq, check = S.eq, S.check
local game = S.game()

local function fresh()
    for _, name in ipairs({ "Runtime/Clock", "Runtime/Log", "Runtime/Work", "Data/Store", "Data/Owner" }) do
        S.fresh("SecondNature/Core/" .. name)
    end
    return require "SecondNature/Core/Data/Owner"
end

-- The world the game says it is in.
local world = { name = "My Save", client = false, data = {}, random = 1234, reset = nil, age = 100 }
function getWorld() return world.name and { getWorld = function() return world.name end } or nil end
function isClient() return world.client end
ModData = { getOrCreate = function(name)
    world.data[name] = world.data[name] or {}
    return world.data[name]
end }
function ZombRand(n) return world.random end
function getServerOptions()
    return { getOptionByName = function(_, option)
        if option ~= "ResetID" or world.reset == nil then return nil end
        return { getValue = function() return world.reset end }
    end }
end
function getGameTime() return { getWorldAgeHours = function() return world.age end } end
local function player(user, forename, surname, number)
    return {
        getUsername = function() return user end,
        getDescriptor = function() return { getForename = function() return forename end, getSurname = function() return surname end } end,
        getPlayerNum = function() return number end,
    }
end

-- Single player: save name plus an id made once, kept in the mod data.
game.now = 1700000000000
local Owner = fresh()
eq(Owner.world(), "sp-My_0020Save-17000000001234", "world key: save name escaped, wall seconds, four random digits")
eq(world.data.SecondNature.world, "17000000001234", "the id is kept in ModData.getOrCreate('SecondNature').world")
game.now = game.now + 5000
world.random = 4321
eq(Owner.world(), "sp-My_0020Save-17000000001234", "made once: later calls give the same key")
check(Owner.ready(), "ready at once in single player")
-- A new game (the world's mod data is new) with the same save name gets another id.
world.data = {}
eq(Owner.world(), "sp-My_0020Save-17000000054321", "a new game has a new id")
-- The same game after a restart of the session keeps it: the mod data came back with the save.
Owner = fresh()
eq(Owner.world(), "sp-My_0020Save-17000000054321", "the id survives a new session")
-- Nothing to say before a world exists.
local name = world.name
world.name = nil
eq(Owner.world(), nil, "no world, no key")
check(not Owner.ready(), "not ready")
world.name = name

-- Characters: user name, forename and surname, player number.
local bob = player("bob", "Ann", "Lee", 0)
eq(Owner.character(bob), "bob-Ann-Lee-0", "user, forename, surname and number, escaped")
eq(Owner.character(player("bob", "Ann", "Lee", 1)), "bob-Ann-Lee-1", "a second local player differs")
eq(Owner.character(nil), nil, "no character, no key")
check(Owner.character(player("a-b", "c", "d", 0)) ~= Owner.character(player("a", "b-c", "d", 0)), "separators cannot be faked by a name")
eq(Owner.character(player("a", "b c", "d", 0)), "a-b_0020c-d-0", "a space is escaped")
check(Owner.character(player("a", "b c", "d", 0)) ~= Owner.character(player("a", "b", "c d", 0)), "a space in a name stays a space")
local odd = Owner.character(player("Zoë|x\t\n/..\\", "Zoë", "漢字", 3))
check(odd:match("^[%w_%-]+$"), "any name makes a path-safe key: " .. odd)
check(not odd:find("..", 1, true), "no dots at all")
check(Owner.character(player("Zoe", "Zoe", "X", 0)) ~= Owner.character(player("Zoë", "Zoe", "X", 0)), "accented names stay different")
eq(Owner.character(player(nil, nil, nil, nil)), "-_003f-_003f-0", "unreadable parts give a stable key")
eq(Owner.character({}), "-_003f-_003f-0", "a thing with no methods does not throw")
check(Owner.ready(bob), "single player: a character with a descriptor is ready")
check(not Owner.ready({}), "but not one without")

-- A server: the key waits for the server's clock.
world.client, world.name, world.data = true, "srv1", {}
Owner = fresh()
game.now = 5000000
eq(Owner.world(), nil, "nothing at first")
check(not Owner.ready(), "not ready")
game.now = game.now + 11999
eq(Owner.world(), nil, "still nothing 11.999 s on")
game.now = game.now + 1
eq(Owner.world(), "mp-srv1", "12 s on: the server's folder name, generation 0 has no suffix")
check(Owner.ready(), "ready")
local Store = require "SecondNature/Core/Data/Store"
local meta = Store.load("worlds/mp-srv1")
eq(meta.generation, 0, "the generation is recorded")
eq(meta.age, 100, "with the server clock")
check(meta.reset == nil, "and no reset id when the server has none")
-- The user name arrives later.
local late = player("", "Ann", "Lee", 0)
check(not Owner.ready(late), "not ready until the server gives the user name")
local named = player("ann", "Ann", "Lee", 0)
check(Owner.ready(named), "ready with it")
eq(Owner.character(late), "-Ann-Lee-0", "the key before the user name differs ...")
eq(Owner.character(named), "ann-Ann-Lee-0", "... from the key after it")

-- A new ResetID is a new generation; the old files stay under the old key.
world.reset = 7
Owner = fresh()
game.now = game.now + 100000
Owner.world()
game.now = game.now + 12000
eq(Owner.world(), "mp-srv1", "a first ResetID on record: the same history")
world.reset = 8
Owner.begin()
game.now = game.now + 1
Owner.world()
game.now = game.now + 12000
eq(Owner.world(), "mp-srv1-1", "a different ResetID: generation 1")
Owner = fresh()
Owner.world()
game.now = game.now + 12000
eq(Owner.world(), "mp-srv1-1", "and it stays generation 1 in the next session")
world.reset = 9
Owner = fresh()
Owner.world()
game.now = game.now + 12000
eq(Owner.world(), "mp-srv1-2", "another reset: generation 2")

-- Without a reset id the server clock tells: under half of what it was and 24 hours less is a wipe.
world.name, world.reset, world.age = "srv2", nil, 100
local function session(age)
    world.age = age
    Owner = fresh()
    Owner.world()
    game.now = game.now + 12000
    return Owner.world()
end
eq(session(100), "mp-srv2", "first visit")
eq(session(60), "mp-srv2", "60 is under 100-24 but not under half of 100: a restored backup (60 is now on record)")
eq(session(20), "mp-srv2-1", "20 is under 60-24 and under 60/2: a wipe (20 is now on record)")
eq(session(500), "mp-srv2-1", "later, the clock far ahead: same history (500 on record)")
eq(session(300), "mp-srv2-1", "300 is under 476 but not under 250: a restored backup (300 on record)")
eq(session(10), "mp-srv2-2", "10 is under 276 and under 150: wipe again")
-- Owner.stamp keeps the clock current between joins.
Owner.stamp()
world.age = 650
check(Owner.stamp(), "stamp works once settled")
eq(Store.load("worlds/mp-srv2").age, 650, "the clock on record moves")
Owner = fresh()
check(not Owner.stamp(), "stamp before the world is settled does nothing")

-- Not settled while the record cannot be read or begun: no key is better than a wrong one.
world.name, world.reset = "srv3", 5
Owner = fresh()
Owner.world()
game.now = game.now + 12000
Owner.world()
world.reset = 6
Owner = fresh()
Owner.world()
game.now = game.now + 12000
-- (the support double's `refuse` also hides files from readers, so only the writer is made to fail here)
local realWriter = getFileWriter
getFileWriter = function() return nil end
eq(Owner.world(), nil, "a new generation that cannot be recorded is not used")
getFileWriter = realWriter
game.now = game.now + 4999
eq(Owner.world(), nil, "and it is not tried again for 5 s")
game.now = game.now + 1
eq(Owner.world(), "mp-srv3-1", "then it is, and settles")
-- A record written by a newer version: no key.
world.name = "srv4"
game.files["SecondNature/worlds/mp-srv4.a.txt"] = "SN|9|3|1|-\nxx\n#end"
Owner = fresh()
Owner.world()
game.now = game.now + 12000
eq(Owner.world(), nil, "a record of a newer version is not guessed at")

S.pass("core/data/owner")
