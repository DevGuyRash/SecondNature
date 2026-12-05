-- Data/Owner with the game's world, mod data, server options and player boundaries as doubles. Expected keys are worked
-- by hand from the contract: "sp-" + the save name + "-" + the id; the id is the wall seconds then four random digits;
-- letters and digits stay and every other character becomes _xx (two hex digits of its code).
local S = (loadTest and loadTest("core/support.lua")) or assert(loadfile("tests/core/support.lua"))()
local eq, check = S.eq, S.check
local game = S.game()

local function fresh()
    for _, name in ipairs({ "Runtime/Clock", "Runtime/Log", "Runtime/Work", "Data/Store", "Data/Owner" }) do
        S.fresh("SecondNature/Core/" .. name)
    end
    return require "SecondNature/Core/Data/Owner"
end

-- The world the game says it is in. `age` is the server clock; `synced` says whether the clock has arrived: an unsynced
-- client clock reads 0 (and stays there), a synced one advances.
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
        getDescriptor = function()
            if forename == false then return nil end
            return { getForename = function() return forename end, getSurname = function() return surname end }
        end,
        getPlayerNum = function() return number end,
    }
end
-- Asks for the world at the start, then every second for `seconds`, the way a caller waiting for it would; the clock `age`
-- moves by 1 hour at the first second when `sync` is true.
local function wait(Owner, seconds, sync)
    local key = Owner.world()
    for second = 1, seconds do
        game.now = game.now + 1000
        if sync and second == 1 then world.age = world.age + 1 end
        key = Owner.world()
    end
    return key
end

-- Single player: save name plus an id made once, kept in the mod data and in a copy.
game.now = 1700000000000
local Owner = fresh()
eq(Owner.world(), "sp-My_20Save-17000000001234", "world key: save name escaped, wall seconds, four random digits")
eq(world.data.SecondNature.world, "17000000001234", "the id is kept in ModData.getOrCreate('SecondNature').world")
local Store = require "SecondNature/Core/Data/Store"
eq(Store.load("ids/My_20Save").id, "17000000001234", "and in a copy, written before the key was given out")
game.now = game.now + 5000
world.random = 4321
eq(Owner.world(), "sp-My_20Save-17000000001234", "made once: later calls give the same key")
check(Owner.ready(), "ready at once in single player")
-- A new game (the world's mod data is new, the runtime says so) with the same save name gets another id.
world.data = {}
Owner.begin(true)
eq(Owner.world(), "sp-My_20Save-17000000054321", "a new game has a new id, though a copy of an old one is there")
eq(Store.load("ids/My_20Save").id, "17000000054321", "and the copy now holds it")
-- The same game after a restart of the session keeps it: the mod data came back with the save.
Owner = fresh()
eq(Owner.world(), "sp-My_20Save-17000000054321", "the id survives a new session")
-- A crash in the first session: the game never saved the mod data, but the copy is there.
world.data = {}
Owner = fresh()
eq(Owner.world(), "sp-My_20Save-17000000054321", "without the game's own record, the copy gives the id back")
-- Legacy brings a former id before anyone asks.
world.data = {}
Owner = fresh()
Owner.begin(true)
eq(Owner.adopt("sp-old-id"), true, "an id is adopted while the world has none")
eq(Owner.adopt("another"), false, "and only then")
eq(Owner.world(), "sp-My_20Save-sp_2dold_2did", "the adopted id is the world's id")
eq(Store.load("ids/My_20Save").id, "sp-old-id", "and it is on the copy before the key is given out")
Owner = fresh()
eq(Owner.adopt("late"), false, "an id is not adopted over one the world already has")
-- If the copy cannot be written the key is not given out.
world.data = {}
Owner = fresh()
Owner.begin(true)
local realWriter = getFileWriter
getFileWriter = function() return nil end
eq(Owner.world(), nil, "no key while the id cannot be made safe")
getFileWriter = realWriter
check(Owner.world(), "and one when it can")
-- Nothing to say before a world exists.
local name = world.name
world.name = nil
eq(Owner.world(), nil, "no world, no key")
check(not Owner.ready(), "not ready")
world.name = name

-- The escaping: letters and digits stay, one character each; the rest is two hex digits; long text is cut with a checksum.
eq(Owner.safe("Abc123"), "Abc123", "ASCII letters and digits are one character each")
eq(Owner.safe("a b-c_d"), "a_20b_2dc_5fd", "every other character is _ and two hex digits")
local long = Owner.safe(string.rep("x", 100))
eq(#long, 40, "text past the limit is cut to it")
check(long:find("^x+~%x%x%x%x%x%x%x%x$"), "and ends in ~ and a checksum: " .. long)
check(Owner.safe(string.rep("x", 100)) ~= Owner.safe(string.rep("x", 99) .. "y"), "texts that differ only in the cut part differ")
eq(Owner.safe(string.rep("x", 100)), Owner.safe(string.rep("x", 100)), "and the same text gives the same key")
check(#Owner.safe(string.rep("é漢 ", 60)) <= 40 and #Owner.safe(string.rep("é漢 ", 60)) >= 36, "escapes are cut at a boundary: within the limit")
check(Owner.safe(string.rep("é漢 ", 60)):match("^[%w_~]+$"), "and only path-safe characters")
world.name = string.rep("n", 300)
Owner = fresh()
world.data = {}
local key = Owner.world()
check(#key <= 120, "a very long save name gives a key under the filesystem's limit: " .. #key)
world.name = "My Save"

-- Characters: user name, forename and surname, player number.
world.data = {}
Owner = fresh()
local bob = player("bob", "Ann", "Lee", 0)
eq(Owner.character(bob), "bob-Ann-Lee-0", "user, forename, surname and number")
eq(Owner.player(bob), "bob-0", "the player key: user and number only")
eq(Owner.player(player("bob", "Zed", "Moe", 0)), "bob-0", "it does not change with the survivor")
eq(Owner.character(player("bob", "Ann", "Lee", 1)), "bob-Ann-Lee-1", "a second local player differs")
eq(Owner.character(nil), nil, "no character, no key")
eq(Owner.player(nil), nil, "no character, no player key")
check(Owner.character(player("a-b", "c", "d", 0)) ~= Owner.character(player("a", "b-c", "d", 0)), "separators cannot be faked by a name")
eq(Owner.character(player("a", "b c", "d", 0)), "a-b_20c-d-0", "a space is escaped")
local odd = Owner.character(player("Zoë|x\t\n/..\\", "Zoë", "漢字", 3))
check(odd:match("^[%w_~%-]+$"), "any name makes a path-safe key: " .. odd)
check(not odd:find("..", 1, true), "no dots at all")
check(Owner.character(player("Zoe", "Zoe", "X", 0)) ~= Owner.character(player("Zoë", "Zoe", "X", 0)), "accented names stay different")
check(#Owner.character(player(string.rep("u", 500), string.rep("f", 500), string.rep("s", 500), 0)) <= 120, "long names are bounded")
eq(Owner.character(player("bob", false, nil, 0)), nil, "no descriptor: not settled, no key")
eq(Owner.character(player("bob", nil, nil, 0)), nil, "a descriptor with no names: no key")
eq(Owner.character({}), nil, "a thing with no methods does not throw, and has no key")
check(Owner.ready(bob), "single player: a character with a descriptor is ready")
check(not Owner.ready({}), "but not one without")

-- A server: the key waits for the server's clock to be live.
world.client, world.name, world.data = true, "srv1", {}
world.age = 0
Owner = fresh()
game.now = 5000000
eq(Owner.world(), nil, "nothing at first")
check(not Owner.ready(), "not ready")
eq(wait(Owner, 11, false), nil, "a clock that has not changed does not settle the world, even after 12 s")
eq(wait(Owner, 40, false), nil, "nor at 51 s")
world.age = 100
eq(Owner.world(), "mp-srv1", "once the clock has moved (and 12 s have passed) the key is the folder name: generation 0 has no suffix")
local meta = Store.load("worlds/mp-srv1")
eq(meta.generation, 0, "the generation is recorded")
eq(meta.age, 100, "with the server clock")
check(meta.reset == nil, "and no reset id when the server has none")
-- A clock that moved but not yet 12 s: not yet.
world.name, world.age, world.data = "srv5", 10, {}
Owner = fresh()
Owner.world()
game.now = game.now + 5000
world.age = 11
eq(Owner.world(), nil, "the clock moved but 12 s have not passed")
game.now = game.now + 7000
eq(Owner.world(), "mp-srv5", "and now they have")
-- No change ever seen: after a minute the key is settled by ResetID alone, and the clock is not recorded.
world.name, world.age, world.reset, world.data = "srv6", 0, 3, {}
Owner = fresh()
eq(wait(Owner, 59, false), nil, "59 s with a frozen clock: nothing")
eq(wait(Owner, 1, false), "mp-srv6", "60 s: settled without the clock")
meta = Store.load("worlds/mp-srv6")
check(meta.age == nil and meta.reset == "3", "the frozen clock was not recorded; the reset id was")
world.reset = nil
-- The user name arrives later.
world.name, world.age, world.data = "srv1", 100, {}
Owner = fresh()
local late = player("", "Ann", "Lee", 0)
check(not Owner.ready(late), "not ready until the server gives the user name")
eq(Owner.character(late), nil, "no character key before it")
eq(Owner.player(late), nil, "and no player key")
wait(Owner, 13, true)
local named = player("ann", "Ann", "Lee", 0)
check(Owner.ready(named), "ready with it")
eq(Owner.character(named), "ann-Ann-Lee-0", "the character key once it is there")
eq(Owner.player(named), "ann-0", "and the player key")

-- A new ResetID is a new generation; the old files stay under the old key.
local function session(age, reset, name)
    world.name, world.age, world.reset = name or world.name, age, reset
    Owner = fresh()
    return wait(Owner, 13, true)
end
world.name, world.data = "srv7", {}
eq(session(100, 7), "mp-srv7", "a first ResetID on record: the same history")
eq(session(101, 8), "mp-srv7-1", "a different ResetID: generation 1")
eq(session(102, 8), "mp-srv7-1", "and it stays generation 1 in the next session")
eq(session(103, 9), "mp-srv7-2", "another reset: generation 2")
-- A record never loses a good value to a missing one: a session where the server option cannot be read keeps the ResetID.
eq(session(104, nil), "mp-srv7-2", "no ResetID readable: same generation")
eq(Store.load("worlds/mp-srv7").reset, "9", "and the ResetID on record is still 9")
eq(session(105, 10), "mp-srv7-3", "so a later change is still noticed")

-- Without a reset id the server clock tells: under half of what it was and 24 hours less is a wipe.
world.reset = nil
eq(session(100, nil, "srv2"), "mp-srv2", "first visit")
eq(session(60, nil), "mp-srv2", "60 is under 100-24 but not under half of 100 (once the clock moves: 61 is recorded)")
eq(session(10, nil), "mp-srv2-1", "10 is under 61-24 and under half: a wipe")
eq(session(500, nil), "mp-srv2-1", "later, the clock far ahead: same history")
eq(session(300, nil), "mp-srv2-1", "300 is under 501-24 but not under half of it: a restored backup")
eq(session(10, nil), "mp-srv2-2", "10 is under 301-24 and under half: wipe again")
-- Owner.stamp keeps the clock current between joins.
world.age = 650
check(Owner.stamp(), "stamp works once settled")
eq(Store.load("worlds/mp-srv2").age, 650, "the clock on record moves")
Owner = fresh()
check(not Owner.stamp(), "stamp before the world is settled does nothing")

-- Not settled while the record cannot be read, is damaged or was written by a newer version, and not on an older copy.
session(100, 5, "srv3")
local realWrite = getFileWriter
world.reset = 6
Owner = fresh()
-- (the support double's `refuse` also hides files from readers, so only the writer is made to fail here)
local attempts = 0
getFileWriter = function(name) if name:find("worlds/", 1, true) then attempts = attempts + 1 end return nil end
eq(wait(Owner, 13, true), nil, "a new generation that cannot be recorded is not used")
eq(attempts, 1, "it was tried once, at 12 s")
eq(wait(Owner, 3, false), nil, "and not again for 5 s")
eq(attempts, 1, "still once at 16 s")
getFileWriter = realWrite
eq(wait(Owner, 1, false), "mp-srv3-1", "at 17 s it is tried again, and settles")

local function record(nameOfWorld, a, b)
    game.files["SecondNature/worlds/mp-" .. nameOfWorld .. ".a.txt"] = a
    game.files["SecondNature/worlds/mp-" .. nameOfWorld .. ".b.txt"] = b
end
world.reset = nil
world.name = "srv4"
record("srv4", "SN|9|3|1|-\nxx\n#end", nil)
Owner = fresh()
eq(wait(Owner, 13, true), nil, "a record of a newer version is not guessed at")
-- Newer-format copy beside an older readable one: still nothing (the older may be a generation behind).
record("srv4", "SN|9|3|1|-\nxx\n#end", "SN|1|2|1|10e402fe\nm1:r1:xd1;\n#end")
Owner = fresh()
eq(wait(Owner, 13, true), nil, "nor on the older copy beside it")
-- Both copies damaged: not generation 0.
record("srv4", "garbage", "more garbage")
Owner = fresh()
eq(wait(Owner, 13, true), nil, "a damaged record is not read as 'no record'")
-- Corrupt newest copy with an older whole copy: not the older one's generation either.
record("srv4", "SN|1|4|1|00000000\nm1:r1:xd1;\n#end", "SN|1|2|1|10e402fe\nm1:r1:xd1;\n#end")
Owner = fresh()
eq(wait(Owner, 13, true), nil, "a corrupt newest copy is not replaced by an older one")
-- A torn newest write beside a whole older copy is just an interrupted record: the older is used, the generation recomputed.
record("srv4", "SN|1|4|1|10e402fe\nm1:r1:xd1;", "SN|1|2|1|10e402fe\nm1:r1:xd1;\n#end")
Owner = fresh()
check(wait(Owner, 13, true), "a torn write of the record does not leave the world unsettled")

S.pass("core/data/owner")
