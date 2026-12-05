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

local world = { name = "Save", client = false, data = { SecondNature = { world = "77" } }, age = 10 }
function getWorld() return { getWorld = function() return world.name end } end
function isClient() return world.client end
ModData = { getOrCreate = function(name) world.data[name] = world.data[name] or {} return world.data[name] end }
function getServerOptions() return { getOptionByName = function() return nil end } end
function getGameTime() return { getWorldAgeHours = function() return world.age end } end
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
local WORLD = "sp-Save-77"
local FILE = "SecondNature/" .. WORLD .. "/state"
local function filed(Store) return Store.load(WORLD .. "/state") end
-- Start a session: fresh modules; the single-player id is in the mod data already.
local State, Owner, Store, Work = fresh()
-- The single player id is on its copy too, so the key needs no write beyond it.

-- declare
eq(State.declare("autopilot", "Receipt"), "SecondNatureReceipt", "declare gives the mod data key")
eq(State.declare("autopilot", "Receipt"), "SecondNatureReceipt", "the same module may declare again")
eq(State.declare("logistics", "Receipt"), nil, "a key another module has is refused")
eq(State.declare("autopilot", "Receipt", { filed = false }), nil, "and so is the same key with another kind")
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
check(Work.busy("store:save:" .. WORLD .. "/state"), "one save is waiting")
Work.tick(0, 4)
eq(game.files[FILE .. ".b.txt"], nil, "one batch: a single write for all those sets")
check(game.files[FILE .. ".a.txt"]:find("^SN|1|1|1|"), "revision 1")
local rows = filed(Store)
local key = Owner.character(ann)
eq(key, "-Ann-Doe-0", "the character key: no user name in single player")
eq(rows[key].Loops, 7, "the file holds the last value")
eq(rows[key].Receipt.n, 4, "and the table as changed in place")
eq(rows[key].Receipt.item, "Apple", "whole")
check(not Work.busy("store:save:" .. WORLD .. "/state"), "done")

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
State.set(bo, "Receipt", "changed")
eq(State.flush(), true, "flush says everything was written")
eq(filed(Store)[Owner.character(bo)].Receipt, "changed", "flush writes what is waiting at once")
check(not Work.busy("store:save:" .. WORLD .. "/state"), "and leaves nothing queued")
eq(State.flush(), true, "with nothing waiting it is true too")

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
local other = player("", "Bo", 1)
State.restore(other)
eq(other.data.SecondNatureReceipt, "changed", "the other character has its own")

-- Mirror-only keys: mirrored, never filed, never restored.
State, Owner, Store, Work = fresh()
State.declare("autopilot", "Receipt")
eq(State.declare("autopilot", "Resume", { filed = false }), "SecondNatureResume", "a mirror-only key")
local solo = player("", "Eve", 0, { SecondNatureResume = "server's newer word" })
State.restore(solo)
eq(solo.data.SecondNatureResume, "server's newer word", "restore leaves a mirror-only key alone")
eq(State.set(solo, "Resume", "new job"), true, "set mirrors it")
eq(solo.data.SecondNatureResume, "new job", "in the mod data")
eq(State.set(solo, "Resume", "new job"), false, "and says false when it did not change")
State.set(solo, "Receipt", "r")
State.flush()
eq(filed(Store)[Owner.character(solo)].Resume, nil, "it is not in the file")
eq(filed(Store)[Owner.character(solo)].Receipt, "r", "though the filed key is")

-- Every kind of table key survives the file (the keys Autopilot's old codec accepted).
State.declare("autopilot", "Keyed")
local keyed = { [0] = "zero", [-2] = "neg", [0.25] = "frac", [true] = "yes", [false] = "no", [1] = "one", word = "w" }
State.set(solo, "Keyed", keyed)
State.flush()
local back = filed(Store)[Owner.character(solo)].Keyed
eq(back[0], "zero", "zero key")
eq(back[-2], "neg", "negative key")
eq(back[0.25], "frac", "fractional key")
eq(back[true], "yes", "true key")
eq(back[false], "no", "false key")

-- A value the codec refuses stays in the mirror, and the rest of the file is still written.
State.declare("autopilot", "Kitchen")
State.set(solo, "Kitchen", { a = 1 })
State.flush()
State.set(solo, "Kitchen", { f = function() end })
eq(solo.data.SecondNatureKitchen.f ~= nil, true, "in the mirror")
State.declare("autopilot", "Loops")
State.set(solo, "Loops", 3)
State.flush()
eq(filed(Store)[Owner.character(solo)].Kitchen.a, 1, "the file keeps the last value it could hold")
eq(filed(Store)[Owner.character(solo)].Loops, 3, "and the rest of the file is still written")

-- A read that fails is never an empty world: restore waits, nothing is written, and when reads work again nobody's values are lost.
State, Owner, Store, Work = fresh()
State.declare("autopilot", "Receipt")
local realReader = getFileReader
local failing = true
getFileReader = function(name, create)
    if failing and name:find("/state.", 1, true) then error("disk hiccup") end
    return realReader(name, create)
end
local was = { a = game.files[FILE .. ".a.txt"], b = game.files[FILE .. ".b.txt"] }
local fay = player("", "Fay", 3, { SecondNatureReceipt = "mirror" })
eq(State.restore(fay), false, "restore waits while the world's file cannot be read")
eq(State.set(fay, "Receipt", "set meanwhile"), true, "a set meanwhile is kept in the mirror")
eq(State.flush(), true, "there is nothing filed to flush")
eq(game.files[FILE .. ".a.txt"], was.a, "nothing was written (a)")
eq(game.files[FILE .. ".b.txt"], was.b, "nothing was written (b)")
failing = false
game.now = game.now + 4000
eq(State.restore(fay), false, "and the read is not retried before State.RETRY_MS")
game.now = game.now + 1000
eq(State.restore(fay), true, "then it is, and restore goes through")
State.flush()
rows = filed(Store)
check(rows[Owner.character(solo)] and rows[Owner.character(solo)].Receipt == "r", "another survivor's values are still in the file")
eq(rows[Owner.character(fay)].Receipt, "set meanwhile", "and the value set meanwhile was filed once the file was read")
getFileReader = realReader

-- A clear made before restore is not undone by it.
State, Owner, Store, Work = fresh()
State.declare("autopilot", "Receipt")
local gus = player("", "Gus", 4, {})
State.restore(gus)
State.set(gus, "Receipt", "owed")
State.flush()
State, Owner, Store, Work = fresh()
State.declare("autopilot", "Receipt")
local gus2 = player("", "Gus", 4, {})
eq(State.set(gus2, "Receipt", nil), true, "a clear before restore is recorded even though the mirror is empty already")
eq(State.restore(gus2), true, "restore")
eq(gus2.data.SecondNatureReceipt, nil, "the cleared value is not brought back")
State.flush()
eq(filed(Store)[Owner.character(gus2)], nil, "and it is gone from the file")

-- Failed background batches stay dirty; flush says so, and writes them when it can.
State, Owner, Store, Work = fresh()
State.declare("autopilot", "Receipt")
local hal = player("", "Hal", 5, {})
State.restore(hal)
local realWriter = getFileWriter
getFileWriter = function(name, create, append)
    if name:find("/state.", 1, true) then return nil end
    return realWriter(name, create, append)
end
State.set(hal, "Receipt", "owed to Hal")
Work.tick(0, 4)
check(not Work.busy("store:save:" .. WORLD .. "/state"), "the background job ended")
eq(State.flush(), false, "flush says the batch could not be written")
getFileWriter = realWriter
eq(State.flush(), true, "and writes it once the disk works: the failed batch stayed waiting")
eq(filed(Store)[Owner.character(hal)].Receipt, "owed to Hal", "it is in the file")
-- A failed background batch is retried by tick after State.RETRY_MS.
getFileWriter = function(name, create, append)
    if name:find("/state.", 1, true) then return nil end
    return realWriter(name, create, append)
end
State.set(hal, "Receipt", "second")
Work.tick(0, 4)
getFileWriter = realWriter
State.tick()
eq(filed(Store)[Owner.character(hal)].Receipt, "owed to Hal", "tick does not retry at once")
game.now = game.now + 5000
State.tick()
Work.tick(0, 4)
eq(filed(Store)[Owner.character(hal)].Receipt, "second", "but after State.RETRY_MS it queues the batch again")

-- A prompt write: set with now writes before it returns, and says whether it did.
State.declare("autopilot", "Loops")
local stored, written = State.set(hal, "Loops", 11, { now = true })
eq(stored, true, "stored")
eq(written, true, "and written")
eq(filed(Store)[Owner.character(hal)].Loops, 11, "the file holds it at once, with no background tick")
getFileWriter = function(name, create, append)
    if name:find("/state.", 1, true) then return nil end
    return realWriter(name, create, append)
end
stored, written = State.set(hal, "Loops", 12, { now = true })
getFileWriter = realWriter
check(stored and written == false, "a prompt write that failed says so")
eq(State.flush(), true, "and flush completes it")
eq(filed(Store)[Owner.character(hal)].Loops, 12, "")

-- A save that waits behind front jobs for more than State.MAX_WAIT_MS is written by the next tick.
State.set(hal, "Loops", 13)
check(Work.busy("store:save:" .. WORLD .. "/state"), "queued")
game.now = game.now + 14000
State.tick()
eq(filed(Store)[Owner.character(hal)].Loops, 12, "not yet at 14 s")
game.now = game.now + 2000
State.tick()
eq(filed(Store)[Owner.character(hal)].Loops, 13, "written at once past 15 s, though no background tick ever ran")
check(not Work.busy("store:save:" .. WORLD .. "/state"), "and nothing is left queued")

-- A queued job cancelled by someone else does not leave the world unsaved or stuck.
State.set(hal, "Loops", 14)
Work.cancel("store:save:" .. WORLD .. "/state")
check(Work.busy("store:save:" .. WORLD .. "/state"), "the batch was queued again")
Work.tick(0, 4)
eq(filed(Store)[Owner.character(hal)].Loops, 14, "and written")

-- On a server: values set before the user name arrives wait, and are written once the keys are settled.
world.client, world.name, world.age = true, "srvX", 0
State, Owner, Store, Work = fresh()
game.now = 9000000
State.declare("autopilot", "Receipt")
local early = player("", "Di", 0)
eq(State.set(early, "Receipt", "before name"), true, "set before the keys are settled")
eq(early.data.SecondNatureReceipt, "before name", "mirrored at once")
eq(State.restore(early), false, "restore waits")
Owner.world()
for _ = 1, 13 do game.now = game.now + 1000 world.age = world.age + 1 Owner.world() end
eq(State.restore(early), false, "the world is settled but the user name is not there yet")
local named = player("di", "Di", 0, early.data)
eq(State.restore(named), true, "with the user name, restore goes through")
State.flush()
local mp = Store.load("mp-srvX/state")
eq(mp[Owner.character(named)].Receipt, "before name", "the early value was filed under the settled key")

eq(transmitted, 0, "the mod never transmits a character's mod data")
S.pass("core/data/state")
