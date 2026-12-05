-- Versioned data (Data/Schema for files, Data/State for survivors' keys, Data/Settings for the page): an older version is brought up
-- to date by ordered steps, once, and the result is saved at the current version; an interrupted save runs them again from the
-- old file; a newer version than the code knows is left as it is and never written over. Expected values are worked by hand from
-- the steps given here; the files are the game's, as the support double has them (refusing writes on request).
local S = (loadTest and loadTest("core/support.lua")) or assert(loadfile("tests/core/support.lua"))()
local P = S.load("core/data/pzapi.lua")
local eq, check = S.eq, S.check
local game = S.game()
local stock = P.install(game)

local world = { data = { SecondNature = { world = "7" } } }
function getWorld() return { getWorld = function() return "Save" end } end
function isClient() return false end
ModData = { getOrCreate = function(name) world.data[name] = world.data[name] or {} return world.data[name] end }
function getServerOptions() return { getOptionByName = function() return nil end } end
function getGameTime() return { getWorldAgeHours = function() return 1 end } end
local function player(forename, data)
    data = data or {}
    return { getUsername = function() return "" end, getPlayerNum = function() return 0 end,
        getDescriptor = function() return { getForename = function() return forename end, getSurname = function() return "Doe" end } end,
        getModData = function() return data end, data = data }
end
local function modules()
    for _, name in ipairs({ "Runtime/Clock", "Runtime/Log", "Runtime/Hooks", "Runtime/Work", "Data/Store", "Data/Owner", "Data/Schema",
            "Data/State", "Data/Settings" }) do
        S.fresh("SecondNature/Core/" .. name)
    end
    return require "SecondNature/Core/Data/Schema", require "SecondNature/Core/Data/Store", require "SecondNature/Core/Data/State",
        require "SecondNature/Core/Data/Settings"
end

-- Files ---------------------------------------------------------------------------------------------------------------------
local Schema, Store, State, Settings = modules()
local ran = {}
local v1 = { version = 1, steps = {} }
local v3 = { version = 3, steps = {
    [1] = function(value) ran[#ran + 1] = 1 return { name = value.name, count = value.count or 0 } end,
    [2] = function(value) ran[#ran + 1] = 2 return { title = value.name, count = value.count + 1 } end } }
check(Schema.save("things", { name = "a" }, v1), "a file is saved at version 1")
eq(Store.load("things").v, 1, "it carries its version")
local value, info = Schema.load("things", v3)
eq(table.concat(ran, ","), "1,2", "the steps run in order, from the stored version to the current one")
eq(value.title, "a", "the second step saw the first one's result")
eq(value.count, 1, "and added its own")
check(info.upgraded and info.saved and info.version == 1, "the upgrade is saved")
eq(Store.load("things").v, 3, "at the current version")
value = Schema.load("things", v3)
eq(#ran, 2, "once: the next read runs nothing")
eq(value.title, "a", "and gives the same value")

-- A file with no version is version 1.
Store.save("plain", { name = "p" })
ran = {}
value = Schema.load("plain", v3)
eq(table.concat(ran, ","), "1,2", "an unversioned file is taken for version 1")
eq(value.title, "p", "and upgraded")

-- An interrupted save: the file is still the old one, so the steps run again, and then once more only until it is saved.
Schema.save("shaky", { name = "s" }, v1)
ran = {}
game.broken = "SecondNature/shaky"
value, info = Schema.load("shaky", v3)
eq(value.title, "s", "the value is upgraded in memory")
eq(info.saved, false, "the new version did not reach the disk")
eq(Store.load("shaky").v, 1, "the file is still version 1")
game.broken = nil
value, info = Schema.load("shaky", v3)
eq(table.concat(ran, ","), "1,2,1,2", "so the steps ran again, from the old file")
check(info.saved, "and this time it is saved")
Schema.load("shaky", v3)
eq(#ran, 4, "after which they do not run")

-- A step that is missing or fails writes nothing.
Schema.save("broken", { name = "b" }, v1)
value, info = Schema.load("broken", { version = 2, steps = {} })
eq(value, nil, "no step: no value")
check(info.error and info.error:find("no step from version 1", 1, true), "and the reason")
value, info = Schema.load("broken", { version = 2, steps = { [1] = function() error("boom") end } })
eq(value, nil, "a step that raises: no value")
eq(Store.load("broken").v, 1, "and the file is as it was")

-- A newer version than the code knows is left as it is.
Schema.save("future", { name = "f" }, { version = 5, steps = {} })
local before = game.files["SecondNature/future.a.txt"] .. "|" .. tostring(game.files["SecondNature/future.b.txt"])
ran = {}
value, info = Schema.load("future", v3)
check(info.newer == 5 and info.readOnly, "it is known to be newer")
eq(value.name, "f", "its value is given as it is")
eq(#ran, 0, "no step runs on it")
eq(Schema.save("future", { name = "g" }, v3), nil, "and nothing can be saved over it")
eq(game.files["SecondNature/future.a.txt"] .. "|" .. tostring(game.files["SecondNature/future.b.txt"]), before, "the files are as they were")

-- Survivors' keys ---------------------------------------------------------------------------------------------------------------
Schema, Store, State, Settings = modules()
local ann = player("Ann")
State.declare("m", "Name")
check(State.restore(ann), "restored")
State.set(ann, "Name", "x", { now = true })
eq(Store.load("sp-Save-7/state")["-Ann-Doe-0"].Name, "x", "a key declared without a version is filed as version 1 (no version kept)")
eq(Store.load("sp-Save-7/state")["-Ann-Doe-0"]["#v"], nil, "")
local steps = 0
local function declareV2(State)
    State.declare("m", "Name", { version = 2, upgrade = { [1] = function(value) steps = steps + 1 return value .. "!" end } })
end
Schema, Store, State, Settings = modules()
declareV2(State)
local again = player("Ann")
State.restore(again)
eq(State.get(again, "Name"), "x!", "an older value is upgraded when it is read")
eq(steps, 1, "by one step")
State.flush()
eq(Store.load("sp-Save-7/state")["-Ann-Doe-0"]["#v"].Name, 2, "and filed with its new version")
Schema, Store, State, Settings = modules()
declareV2(State)
local third = player("Ann")
State.restore(third)
eq(State.get(third, "Name"), "x!", "read again")
eq(steps, 1, "no step runs for a value that is current")
-- Interrupted: the file keeps the old version until a write gets through.
Store.save("sp-Save-7/state", { ["-Ann-Doe-0"] = { Name = "y" } })
Schema, Store, State, Settings = modules()
declareV2(State)
steps = 0
local fourth = player("Ann")
game.broken = "SecondNature/sp-Save-7/state"
State.restore(fourth)
eq(State.get(fourth, "Name"), "y!", "upgraded in memory")
eq(State.flush(), false, "the write is refused")
game.broken = nil
Schema, Store, State, Settings = modules()
declareV2(State)
local fifth = player("Ann")
State.restore(fifth)
eq(State.get(fifth, "Name"), "y!", "the next session runs the step again from the old file")
eq(steps, 2, "(twice in all)")
State.flush()
Schema, Store, State, Settings = modules()
declareV2(State)
steps = 0
State.restore(player("Ann"))
eq(steps, 0, "and once it is saved, never again")
-- A newer version is not read and not written over.
Store.save("sp-Save-7/state", { ["-Ann-Doe-0"] = { Name = "z", ["#v"] = { Name = 9 } } })
Schema, Store, State, Settings = modules()
declareV2(State)
local newer = player("Ann")
State.restore(newer)
eq(State.get(newer, "Name"), nil, "a value of a newer version is not taken")
eq(State.set(newer, "Name", "mine", { now = true }), true, "(the mirror takes a new one)")
State.flush()
eq(Store.load("sp-Save-7/state")["-Ann-Doe-0"].Name, "z", "but the file keeps the newer version's value")
eq(Store.load("sp-Save-7/state")["-Ann-Doe-0"]["#v"].Name, 9, "and its version")

-- The settings page ---------------------------------------------------------------------------------------------------------------
Schema, Store, State, Settings = modules()
PZAPI.ModOptions.Data, PZAPI.ModOptions.Dict, PZAPI.ModOptions.OtherOptions = {}, {}, {}
local decls = { { id = "alpha", title = "Alpha", settings = {
    { id = "fresh", kind = "tick", default = true, label = "New name" },
    { id = "level", kind = "combo", default = "b", label = "Level", choices = { "a", "b", "c" } } } } }
-- A new player: the current version is recorded and nothing runs.
Settings.VERSION = 2
local pageSteps = 0
Settings.steps[1] = function(old, api)
    pageSteps = pageSteps + 1
    api.rename("alpha.stale", "alpha.fresh")
end
game.files["ModOptions.ini"] = ""
Settings.register(decls)
Settings.load()
check(Settings.upgrade(), "a new player's page is at the current version")
eq(pageSteps, 0, "no step ran")
eq(Store.load("settings-version").version, 2, "and the version is recorded")
-- A page of version 1 whose option was renamed.
Store.save("settings-version", { version = 1 })
game.files["ModOptions.ini"] = "tickbox|SecondNature|alpha.stale|false\r\ntickbox|SecondNature|alpha.fresh|true\r\n"
PZAPI.ModOptions.Data, PZAPI.ModOptions.Dict, PZAPI.ModOptions.OtherOptions = {}, {}, {}
Schema, Store, State, Settings = modules()
Settings.VERSION = 2
Settings.steps[1] = function(old, api) pageSteps = pageSteps + 1 api.rename("alpha.stale", "alpha.fresh") end
Settings.register(decls)
Settings.load()
game.broken = "ModOptions"
eq(Settings.upgrade(), false, "an upgrade whose page cannot be saved is not done")
eq(Store.load("settings-version").version, 1, "and not recorded")
game.broken = nil
check(Settings.upgrade(), "tried again")
eq(pageSteps, 2, "(the step ran again, once more)")
eq(Store.load("settings-version").version, 2, "and recorded after the page is saved")
PZAPI.ModOptions.Data, PZAPI.ModOptions.Dict, PZAPI.ModOptions.OtherOptions = {}, {}, {}
Schema, Store, State, Settings = modules()
Settings.register(decls)
Settings.load()
eq(Settings.get("alpha.fresh"), false, "a fresh registry loaded from the disk has the value the old option held")
Settings.VERSION = 2
Settings.steps[1] = function() pageSteps = pageSteps + 1 end
check(Settings.upgrade(), "current")
eq(pageSteps, 2, "no step runs again")
-- A page of a newer version is left as it is.
Store.save("settings-version", { version = 9 })
Schema, Store, State, Settings = modules()
PZAPI.ModOptions.Data, PZAPI.ModOptions.Dict = {}, {}
Settings.register(decls)
Settings.load()
eq(Settings.upgrade(), nil, "a newer page is recognised")
eq(Settings.set("alpha.fresh", true), false, "nothing is changed in it")
eq(Settings.save(), false, "and it is not saved")
eq(Store.load("settings-version").version, 9, "its version stays")

S.pass("core/data/versioned" .. (stock and " (the game's own Mod Options code)" or ""))
