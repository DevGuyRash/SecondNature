-- Data/State: per-character values filed per world and mirrored in the character's mod data, never transmitted.
local S = (loadTest and loadTest("core/support.lua")) or assert(loadfile("tests/core/support.lua"))()
local eq, check = S.eq, S.check
local game = S.game()

local function fresh()
    for _, name in ipairs({ "Runtime/Clock", "Runtime/Log", "Runtime/Work", "Data/Store", "Data/Owner", "Data/State" }) do
        S.fresh("SecondNature/Core/" .. name)
    end
    return require "SecondNature/Core/Data/State", require "SecondNature/Core/Data/Owner", require "SecondNature/Core/Data/Store",
        require "SecondNature/Core/Runtime/Work"
end

local world = { name = "Save", client = false, data = { SecondNature = { world = "77" } } }
function getWorld() return { getWorld = function() return world.name end } end
function isClient() return world.client end
ModData = { getOrCreate = function(name) world.data[name] = world.data[name] or {} return world.data[name] end }
function getServerOptions() return { getOptionByName = function() return nil end } end
function getGameTime() return { getWorldAgeHours = function() return 10 end } end
local transmitted = 0
-- A character: its own mod data, and a transmitModData that must never be called.
local function player(user, forename, number, data)
    data = data or {}
    return {
        getUsername = function() return user end,
        getDescriptor = function() return { getForename = function() return forename end, getSurname = function() return "Doe" end } end,
        getPlayerNum = function() return number end,
        getModData = function() return data end,
        transmitModData = function() transmitted = transmitted + 1 end,
        data = data,
    }
end
local FILE = "SecondNature/sp-Save-77/state"
local function filed(Store) return Store.load("sp-Save-77/state") end

local State, Owner, Store, Work = fresh()
-- declare
eq(State.declare("autopilot", "Receipt"), "SecondNatureReceipt", "declare gives the mod data key")
eq(State.declare("autopilot", "Receipt"), "SecondNatureReceipt", "the same module may declare again")
eq(State.declare("logistics", "Receipt"), nil, "a key another module has is refused")
check(State.declare("autopilot", "Loops"), "a second key")
eq(State.declare("autopilot", ""), nil, "an empty key")
eq(State.declare("autopilot", "has space"), nil, "a key with a space")
eq(State.declare("autopilot", 5), nil, "a number")

-- set mirrors at once; the file is written once, in the background, as one batch.
local ann = player("", "Ann", 0)
eq(State.restore(ann), true, "restore in single player")
eq(State.set(ann, "Receipt", { item = "Apple", n = 3 }), true, "set stores")
eq(ann.data.SecondNatureReceipt.n, 3, "the mirror holds it at once")
eq(State.get(ann, "Receipt").item, "Apple", "get reads the mirror")
eq(State.set(ann, "Loops", 5), true, "a number")
eq(State.set(ann, "Loops", 5), false, "the same plain value is no news")
eq(State.set(ann, "Loops", 6), true, "a changed one is")
eq(State.set(ann, "Loops", 7), true, "and again")
local tbl = ann.data.SecondNatureReceipt
tbl.n = 4
eq(State.set(ann, "Receipt", tbl), true, "a table changed in place is news")
eq(State.set(ann, "Undeclared", 1), false, "an undeclared key is refused")
eq(ann.data.SecondNatureUndeclared, nil, "and not mirrored")
eq(game.files[FILE .. ".a.txt"], nil, "nothing is written before the background tick")
check(Work.busy("store:save:sp-Save-77/state"), "one save is waiting")
Work.tick(0, 4)
eq(game.files[FILE .. ".b.txt"], nil, "one batch: a single write for all those sets")
check(game.files[FILE .. ".a.txt"]:find("^SN|1|1|1|"), "revision 1")
local rows = filed(Store)
local key = Owner.character(ann)
eq(rows[key].Loops, 7, "the file holds the last value")
eq(rows[key].Receipt.n, 4, "and the table as changed in place")
eq(rows[key].Receipt.item, "Apple", "whole")
check(not Work.busy("store:save:sp-Save-77/state"), "done")

-- Values: remove.
State.set(ann, "Loops", nil)
eq(ann.data.SecondNatureLoops, nil, "removed from the mirror")
Work.tick(0, 4)
eq(filed(Store)[key].Loops, nil, "and from the file")
check(filed(Store)[key].Receipt, "the other key stays")

-- A second character is another entry in the same file.
local bo = player("", "Bo", 1)
State.restore(bo)
State.set(bo, "Receipt", "bo's")
Work.tick(0, 4)
rows = filed(Store)
eq(rows[Owner.character(bo)].Receipt, "bo's", "the second character")
eq(rows[key].Receipt.item, "Apple", "the first is untouched")
-- Setting while a save is under way is saved too (the job started from the live rows, and a later set queues again).
State.set(bo, "Receipt", "changed")
State.flush()
eq(filed(Store)[Owner.character(bo)].Receipt, "changed", "flush writes what is waiting at once")
eq(game.files[FILE .. ".a.txt"] ~= nil, true, "")
check(not Work.busy("store:save:sp-Save-77/state"), "and leaves nothing queued")

-- Reading by owner key.
eq(State.get(Owner.character(bo), "Receipt"), "changed", "an Owner.character key reads the file")
eq(State.set(Owner.character(bo), "Receipt", "by key"), true, "and sets it")
eq(State.get(Owner.character(bo), "Receipt"), "by key", "read back")
State.flush()

-- A new session: a new character object with an empty mirror gets the file's values; the file wins over a stale mirror.
State, Owner, Store, Work = fresh()
State.declare("autopilot", "Receipt")
State.declare("autopilot", "Loops")
local again = player("", "Ann", 0, { SecondNatureReceipt = "stale", SecondNatureLoops = 99 })
eq(State.get(again, "Receipt"), "stale", "before restore the mirror is what the save kept")
eq(State.restore(again), true, "restore")
eq(again.data.SecondNatureReceipt.item, "Apple", "the file wins over the mirror")
eq(again.data.SecondNatureLoops, 99, "a key the file lacks keeps the mirror's value")
Work.tick(0, 4)
eq(filed(Store)[Owner.character(again)].Loops, 99, "and that value is adopted into the file")
again.data.SecondNatureReceipt = "changed after"
eq(State.restore(again), true, "restore again")
eq(again.data.SecondNatureReceipt, "changed after", "restore is once per character: it does not overwrite later changes")
-- State.get on a different local player of the same world stays separate.
local other = player("", "Bo", 1)
State.restore(other)
eq(other.data.SecondNatureReceipt, "by key", "the other character has its own")

-- An older version's value in the mirror (never filed) is adopted.
State, Owner, Store, Work = fresh()
State.declare("autopilot", "Kitchen")
local cook = player("", "Cy", 2, { SecondNatureKitchen = { a = 1 } })
State.restore(cook)
State.flush()
eq(filed(Store)[Owner.character(cook)].Kitchen.a, 1, "adopted")

-- A value the codec refuses stays in the mirror, and the rest of the file is still written.
State.declare("autopilot", "Loops")
State.set(cook, "Kitchen", { f = function() end })
eq(cook.data.SecondNatureKitchen.f ~= nil, true, "in the mirror")
State.set(cook, "Loops", 3)
State.flush()
eq(filed(Store)[Owner.character(cook)].Kitchen.a, 1, "the file keeps the last value it could hold")
eq(filed(Store)[Owner.character(cook)].Loops, 3, "and the rest of the file is still written")

-- On a server: values set before the user name arrives wait, and are written once the keys are settled.
world.client, world.name = true, "srvX"
State, Owner, Store, Work = fresh()
game.now = 9000000
State.declare("autopilot", "Receipt")
local early = player("", "Di", 0)
eq(State.set(early, "Receipt", "before name"), true, "set before the keys are settled")
eq(early.data.SecondNatureReceipt, "before name", "mirrored at once")
eq(State.restore(early), false, "restore waits")
game.now = game.now + 12000
eq(State.restore(early), false, "the world is settled but the user name is not there yet")
local named = player("di", "Di", 0, early.data)
eq(State.restore(named), true, "with the user name, restore goes through")
State.flush()
local mp = Store.load("mp-srvX/state")
eq(mp[Owner.character(named)].Receipt, "before name", "the early value was filed under the settled key")
-- ... and the file wins only for values not set early.
State, Owner, Store, Work = fresh()
State.declare("autopilot", "Receipt")
local late = player("di", "Di", 0, { SecondNatureReceipt = "new mirror" })
game.now = game.now + 100000
Owner.world()
game.now = game.now + 12000
State.set(late, "Receipt", "set again")
State.flush()
eq(Store.load("mp-srvX/state")[Owner.character(late)].Receipt, "set again", "a set once settled goes straight to the file")

eq(transmitted, 0, "the mod never transmits a character's mod data")
S.pass("core/data/state")
