-- Settings in layers and settings profiles (PRD section 13, UX-06): "Configuration is layered: global defaults -> optional world
-- profile -> temporary session choices. Export presets separately from private observations. Switching a profile must show which
-- settings changed." Expected values come from that text, from AGENTS.md (a choice that cannot be honoured is kept and flagged; the
-- player's data survives anything) and from values worked out by hand from the schema in Options.lua (its defaults, ranges and
-- which settings are the same in every world), never from the code under test.
-- The page is the core's (Core/Data/Settings over the game's Mod Options code, the core's double of it); the world's own values live in
-- the world's `settings` file and the profiles in the one file every world shares, both through Files over the core's Store, which
-- keeps two checked copies of a file (the newest whole one is what is read); the dialogs are the core's.
--   lua5.1 tests/map/settings_profiles.lua
local T = loadTest and loadTest("map/lib.lua") or dofile("tests/map/lib.lua")
local test, eq = T.test, T.eq
local S = T.S

local logger = T.quietLog()
local game = T.installGame()
local P = S.load("core/data/pzapi.lua")
P.install(game)
local D = T.installUI() -- after the Mod Options double, which has a getText of its own
local stamp = 1700000000
function getTimestamp() return stamp end

local Json = require "SecondNature/Map/Json"
local Owner = require "SecondNature/Core/Data/Owner"
local Store = require "SecondNature/Core/Data/Store"
local Settings = require "SecondNature/Core/Data/Settings"
local Kit = require "SecondNature/Core/UI/Kit"
local Options = require "SecondNature/Map/Options"
local Game = require "SecondNature/Map/Game"
local Actions = require "SecondNature/Map/UI/Actions"

-- The English the checks below read, written out here: the sentences the player is shown (the mod's own UI.json is held to them by the
-- last tests of this file in plain Lua), and the settings' own labels, which the schema gives.
local EN = {
    on = "On", off = "Off",
    settingSession = "Only for this session", profileSave = "Save all settings as a profile...",
    profileApplyAsk_page = "Apply the settings profile %1 on the Mod Options page, for every world?",
    profileApplyAsk_world = "Apply the settings profile %1 to this world only?",
    profileApplyAsk_session = "Apply the settings profile %1 for this session only? Its values go when you leave this world.",
    profileChange = "%1: %2 to %3", profileChanges = "%1 would change: %2.", profileNoChange = "No setting in force would change.",
    profileHeldWorld = "Written for every world, but this world keeps its own value of these, so here they stay as they are: %1.",
    profileFlagged = "Not used, and kept in the profile as they are: %1",
    profileFlag_invalid = "%1 (a value this setting cannot hold)",
    profileAbsent = "Not in the profile, so left as they are: %1",
    profileUndoAsk_world = "Undo applying the settings profile %1 to this world?",
    profileUndoBack = "Put back: %1.",
    profileUndoKept = "Changed again since it was applied, so left as you set them: %1",
    profileUndoFollows_world = "(this world follows the value for every world again)",
    profileUnknownMore = "and %1 more settings this version does not know",
    profileFlag_unknown = "%1 (not a setting of this version)",
    profileRefused_not_there = "That profile is not there any more.",
    profileApply_page = "Apply for every world", profileApply_world = "Apply to this world only", profileApply_session = "Apply for this session only",
    profileUndo = "Undo applying %1",
    profileValue = "%1: %2",
    profilesExportAskOne = "Export %1 settings profile to a new file? It holds the profile's name and settings, nothing seen or saved in any world. The date it was saved can go too.",
    profilesExportAsk = "Export %1 settings profiles to a new file? It holds each profile's name and settings, nothing seen or saved in any world. The dates they were saved can go too.",
    profilesExportPlain = "Names and settings", profilesExportDates = "With the dates",
}
for id, text in pairs(EN) do D.texts["UI_SecondNature_map_" .. id] = text end
local LABEL = { arrive = "Arrival distance (tiles)", voice = "Chime before turns", pins = "Most search pins", labels = "Names on the map", size = "Text size" }
-- Every on/off setting, with the label the player reads (counted by hand: 16).
local TICKS = { search = "Map search and menus", world = "World right-click", inventory = "Item right-click: Find more", unexplored = "Full map",
    layerSaved = "Show saved places and vehicles", layerBuildings = "Show searched buildings", layerSightings = "Show where I saw zombies",
    minimap = "Draw the route on the minimap", hud = "Show the direction strip", voice = "Chime before turns", sightings = "Remember zombies I see",
    remember = "Remember what I see", labels = "Names on the map", typos = "Allow close spellings", riskMap = "Use the map's own zombie danger",
    vehicles = "Remember vehicles you drive" }

-- Every dialog the module opens is kept, and still opens (the core's own, over the UI doubles).
local asked = {}
for _, kind in ipairs({ "ask", "confirm", "choose", "tell" }) do
    local real = Kit[kind]
    Kit[kind] = function(opts) asked[#asked + 1] = { kind = kind, text = opts.text, opts = opts } return real(opts) end
end

-- The game's Mod Options file is saved by the page: how many times it was opened for writing.
local saves = 0
do
    local real = getFileWriter
    getFileWriter = function(path, ...)
        if path == "ModOptions.ini" then saves = saves + 1 end
        return real(path, ...)
    end
end

-- The files as the game's disk holds them -----------------------------------------------------------------------------------------

local ROOT = "SecondNature/"
local PROFILES = "shared/map/profiles"
local function world() return Owner.world() end
local function settingsPath() return world() .. "/map/settings" end

-- The newest whole copy of a file of the core's Store, as text (nil when there is none).
local function disk(path)
    local best, newest = nil, -1
    for _, which in ipairs({ "a", "b" }) do
        local text = game.files[ROOT .. path .. "." .. which .. ".txt"]
        local revision = text and tonumber(text:match("^SN|%d+|(%d+)|"))
        if revision and revision > newest then best, newest = text, revision end
    end
    return best
end
-- A copy written by hand: `lines` are the rows of the file, `format` the version of the Store that wrote it.
local function plant(path, lines, format)
    game.files[ROOT .. path .. ".a.txt"] = "SN|" .. (format or 1) .. "|1|" .. #lines .. "|-\n" .. table.concat(lines, "\n") .. (#lines > 0 and "\n" or "") .. "#end"
end
-- Writes under `part` (a path as the game gets it) are refused while it is set, as a disk that cannot be written would.
local function refuse(part) game.broken = part and (ROOT .. part) or nil end
-- Writes under `part` reach the disk whole, but cannot be read back to check, once: a save that says it failed with its copy in place.
local function lostReadBack(part, fn)
    local realWriter, realReader = getFileWriter, getFileReader
    local armed = {}
    getFileWriter = function(path, ...)
        local w = realWriter(path, ...)
        if w and path:find(part, 1, true) then
            return { write = function(_, text) return w.write(w, text) end, close = function() w.close(w) armed[path] = true end }
        end
        return w
    end
    getFileReader = function(path, ...)
        if armed[path] then armed[path] = nil return nil end
        return realReader(path, ...)
    end
    local ok, why = pcall(fn)
    getFileWriter, getFileReader = realWriter, realReader
    assert(ok, why)
end

-- The game's Mod Options page ------------------------------------------------------------------------------------------------------

local function option(id) return Settings.option("map." .. id) end
-- What the page holds for a setting (a combo's is its position).
local function onPage(id) return option(id):getValue() end

-- A world opened afresh, the page at its defaults, no profiles.
local function fresh()
    game.files = { ["ModOptions.ini"] = "" }
    refuse(nil)
    saves, asked = 0, {}
    Store.readOnly, Store.blocked = {}, {}
    D.reset_all()
    Options.get("arrive") -- the page is made on first use
    for _, s in ipairs(Options.schema) do
        local o = s.kind ~= "button" and option(s.id)
        if o then
            if s.kind == "combo" then
                for i, name in ipairs(s.items) do if name == s.default then o:setValue(i) end end
            else o:setValue(s.default) end
        end
    end
    Options.session, Options.world, Options.lastApplied = {}, {}, nil
    Options.loadWorld()
    Options.loadProfiles()
end

-- The settings a profile carries: all but the key, which is bound on the page only (counted by hand in the schema: 28 settings,
-- one of them the key).
local CARRIED = 27

-- Layers ------------------------------------------------------------------------------------------------------------------------

test("a value is this session's, else this world's, else the page's, else the default", function()
    fresh()
    eq(Options.get("arrive"), 15) eq(Options.source("arrive"), "default", "the page holds the default until it is changed")
    eq(Options.set("arrive", 30), true) eq(Options.get("arrive"), 30) eq(Options.source("arrive"), "page")
    eq(Options.set("arrive", 40, "world"), true) eq(Options.get("arrive"), 40) eq(Options.source("arrive"), "world")
    eq(Options.set("arrive", 50, "session"), true) eq(Options.get("arrive"), 50) eq(Options.source("arrive"), "session")
    eq(Options.unsetSession("arrive"), true) eq(Options.get("arrive"), 40, "the world's value again")
    eq(Options.unsetWorld("arrive"), true) eq(Options.get("arrive"), 30, "the page's value again")
end)

test("the layers are what the core's settings answer: the page holds the page's value, the layers above it are overrides", function()
    fresh()
    Options.set("arrive", 30)
    Options.set("arrive", 40, "world")
    eq(Settings.get("map.arrive"), 40, "the world's value is in force for everyone who asks")
    eq(onPage("arrive"), 30, "and the page still holds its own")
    Options.set("arrive", 50, "session")
    eq(Settings.get("map.arrive"), 50) eq(onPage("arrive"), 30)
    Options.unsetSession("arrive") Options.unsetWorld("arrive")
    eq(Settings.get("map.arrive"), 30)
end)

test("a session's value is never written, and is gone when a world is loaded again", function()
    fresh()
    Options.set("voice", false, "world")
    Options.set("arrive", 50, "session")
    local written = disk(settingsPath())
    assert(written and written:find('"voice"', 1, true), "the world's value is written")
    eq(written:find('"arrive"', 1, true), nil, "the session's value is not")
    eq(game.files["ModOptions.ini"]:find("arrive", 1, true), nil, "nor is it on the Mod Options page's file")
    Options.loadWorld()
    eq(Options.get("arrive"), 15) eq(Options.source("arrive") ~= "session", true)
end)

test("a change made where the session holds a value stays in the session; one for the world or the page replaces it", function()
    fresh()
    Options.set("pins", 30, "session")
    eq(Options.scope("pins"), "session")
    Options.toggle("voice") -- a setting with no session value goes to its own layer: the page
    eq(Options.source("voice"), "page") eq(Options.get("voice"), false)
    Options.reset("pins") eq(Options.get("pins"), 60) eq(Options.source("pins"), "session", "reset in the layer it came from")
    Options.set("pins", 90, "world") eq(Options.get("pins"), 90) eq(Options.source("pins"), "world", "the world's value replaces the session's")
    Options.set("pins", 30, "session") Options.set("pins", 20)
    -- A value set on the page replaces this world's own and this session's.
    eq(Options.get("pins"), 20) eq(Options.world.pins, nil) eq(Options.session.pins, nil)
end)

test("the key has no session value", function()
    fresh()
    local ok, why = Options.set("key", 30, "session")
    eq(ok, false) eq(why, "not for a session")
end)

test("a combo is set by the name of its choice, or by its position as a menu gives it; the page stores the position", function()
    fresh()
    eq(Options.get("size"), "normal")
    eq(Options.set("size", "large"), true) eq(Options.get("size"), "large") eq(onPage("size"), 2, "the page holds the position")
    eq(Options.set("size", 1), true) eq(Options.get("size"), "normal", "a position is the choice there")
    eq(Options.set("size", "huge"), false, "a name that is not a choice")
    eq(Options.set("size", 3), false, "nor a position past the list")
end)

test("a setting's menu offers this session only, checked while the session holds it, and saving all as a profile", function()
    fresh()
    local function row(rows, id) for _, r in ipairs(rows) do if r.id == id then return r end end end
    local rows = Actions.settingMenu("arrive")
    local session = row(rows, "session")
    assert(session, "a row for this session only")
    eq(session.label, "Only for this session") eq(session.checked(), false)
    session.run() eq(Options.source("arrive"), "session") eq(session.checked(), true)
    eq(Options.get("arrive"), 15, "the value in force is kept, now in the session")
    session.run() eq(Options.source("arrive") ~= "session", true, "and clicked again it follows the world or the page")
    eq(row(rows, "saveProfile").label, "Save all settings as a profile...")
    eq(row(Actions.settingMenu("key"), "session"), nil, "not for the key")
end)

-- Profiles ----------------------------------------------------------------------------------------------------------------------

test("a profile holds the values in force, whatever layer they come from, and not the key", function()
    fresh()
    Options.set("arrive", 30) Options.set("voice", false, "world") Options.set("pins", 30, "session")
    local p = assert(Options.saveProfile("  Night run  "))
    eq(p.name, "Night run", "trimmed")
    eq(p.values.arrive, 30) eq(p.values.voice, false) eq(p.values.pins, 30) eq(p.values.results, 60, "a default is carried too")
    eq(p.values.key, nil)
    local n = 0
    for _ in pairs(p.values) do n = n + 1 end
    eq(n, CARRIED)
    assert(disk(PROFILES), "written to the file every world shares")
    Options.loadProfiles()
    eq(#Options.profiles, 1) eq(Options.profiles[1].values.pins, 30, "read back")
end)

test("a profile's name: trimmed, not empty, 40 letters at most, not taken unless replacing; 50 at most", function()
    fresh()
    eq(select(2, Options.saveProfile("   ")), "no name")
    eq(select(2, Options.saveProfile(string.rep("a", 41))), "too long")
    assert(Options.saveProfile(string.rep("a", 40)))
    assert(Options.saveProfile("Loot"))
    Options.set("arrive", 45)
    eq(select(2, Options.saveProfile("LOOT")), "taken", "names are the same whatever the case")
    local p = assert(Options.saveProfile("LOOT", true))
    eq(#Options.profiles, 2) eq(p.values.arrive, 45) eq(p.name, "LOOT")
    for i = 3, 50 do assert(Options.saveProfile("p" .. i)) end
    eq(select(2, Options.saveProfile("one more")), "too many")
    assert(Options.saveProfile("p7", true), "replacing one is still allowed")
end)

test("a profile that could not be saved is not kept, and one replaced keeps what it held", function()
    fresh()
    assert(Options.saveProfile("Day"))
    local held = Options.profiles[1].values.arrive
    refuse(PROFILES)
    Options.set("arrive", 60)
    eq(select(2, Options.saveProfile("Night")), "not saved") eq(#Options.profiles, 1)
    eq(select(2, Options.saveProfile("Day", true)), "not saved") eq(Options.profiles[1].values.arrive, held)
    eq(select(2, Options.renameProfile(Options.profiles[1], "Dawn")), "not saved") eq(Options.profiles[1].name, "Day")
    eq(select(2, Options.deleteProfile(Options.profiles[1])), "not saved") eq(#Options.profiles, 1)
    refuse(nil)
end)

test("a deletion whose save failed after its copy was written is said as not saved, and what is shown is what the file now holds", function()
    fresh()
    assert(Options.saveProfile("Keep")) assert(Options.saveProfile("Drop"))
    local ok, why
    lostReadBack(PROFILES, function() ok, why = Options.deleteProfile(Options.findProfile("Drop")) end)
    eq(ok, nil) eq(why, "not saved")
    local shown = #Options.profiles
    Options.loadProfiles()
    eq(#Options.profiles, shown, "what is shown is what a later read finds")
    eq(Options.findProfile("Drop"), nil, "the copy written held the deletion")
    eq(shown, 1)
end)

test("a session's value moved to the world is kept in the session when the world could not be saved", function()
    fresh()
    Options.set("arrive", 50, "session")
    refuse(settingsPath())
    local ok, why = Options.set("arrive", 50, "world")
    refuse(nil)
    eq(ok, false) eq(why, "not saved")
    eq(Options.get("arrive"), 50) eq(Options.source("arrive"), "session")
end)

test("fields of a profile row this version does not know are kept when the profiles are saved", function()
    fresh()
    plant(PROFILES, { '{"t":"profile","name":"Future","values":{"arrive":20},"futureField":{"keep":"history"}}' })
    Options.loadProfiles()
    assert(Options.saveProfile("Other"))
    assert(disk(PROFILES):find('"futureField":{"keep":"history"}', 1, true), "kept")
    Options.loadProfiles()
    eq(Options.findProfile("Future").values.arrive, 20)
end)

test("profiles are saved while this world is read-only: the file is not this world's", function()
    fresh()
    -- This world's own file was written by a newer version: nothing is written over it.
    plant(settingsPath(), {}, 2)
    eq(Options.set("arrive", 40, "world"), false, "the world's own values are refused")
    assert(Options.saveProfile("Any world"), "saved")
    assert(disk(PROFILES):find("Any world", 1, true))
end)

test("rows of the profiles file this version does not read are kept as they are and written back", function()
    fresh()
    plant(PROFILES, { '{"t":"profile","name":"Old","values":{"arrive":20,"futureThing":7}}', '{"t":"group","name":"from a newer version"}', "not json at all" })
    Options.loadProfiles()
    eq(#Options.profiles, 1) eq(#Options.profileRows, 1)
    assert(Options.saveProfile("New"))
    local text = disk(PROFILES)
    assert(text:find('"futureThing":7', 1, true), "a setting this version does not know stays in its profile")
    assert(text:find('"t":"group"', 1, true), "a row this version does not read stays in the file")
    local aside = game.files[ROOT .. PROFILES .. ".damaged.txt"]
    assert(aside and aside:find("not json at all", 1, true), "the line that could not be read is set aside before it is written over")
end)

-- What applying would do --------------------------------------------------------------------------------------------------------

test("the plan of applying says what changes, what a closer layer holds, what is not used and why, and what it leaves", function()
    fresh()
    local profile = { name = "Mixed", values = { arrive = 45, voice = false, pins = 35, delay = 200, key = 30, futureThing = 1, results = 60 } }
    Options.set("voice", true, "session")
    local plan = Options.profilePlan(profile, "world")
    local function ids(list) local out = {} for _, e in ipairs(list) do out[#out + 1] = e.id end return table.concat(out, ",") end
    -- In schema order: voice (held by the session), arrive (changes), pins (not a step of 10 from 10), results (the value the
    -- world already shows, its default, so not written: it keeps following the page), delay (the same in every world, so not
    -- for one world), and key, then the setting this version does not know.
    eq(ids(plan.apply), "voice,arrive")
    eq(ids(plan.changes), "arrive") eq(plan.changes[1].from, 15) eq(plan.changes[1].to, 45)
    eq(ids(plan.held), "voice") eq(plan.held[1].by, "session")
    eq(ids(plan.flagged), "key,pins,delay,futureThing")
    eq(plan.flagged[1].why, "key") eq(plan.flagged[2].why, "invalid") eq(plan.flagged[3].why, "everywhere") eq(plan.flagged[4].why, "unknown")
    eq(#plan.absent, CARRIED - 5, "every setting it says nothing of, the key aside (arrive, voice, pins, delay and results are in it)")
    eq(Options.get("arrive"), 15, "nothing is done by asking")
end)

-- The server's own answer to whether the whole map may be shown (Map.MapAllKnown), as a server that says no gives it.
local function onAServer(fn)
    local wasClient, wasSandbox = isClient, getSandboxOptions
    isClient = function() return true end
    getSandboxOptions = function() return { getOptionByName = function() return { getValue = function() return false end } end } end
    local ok, why = pcall(fn)
    isClient, getSandboxOptions = wasClient, wasSandbox
    assert(ok, why)
end

test("a value the server does not allow is flagged, not applied", function()
    fresh()
    local plan
    onAServer(function() plan = Options.profilePlan({ name = "Spoil", values = { unexplored = true } }, "page") end)
    eq(#plan.apply, 0) eq(plan.flagged[1].id, "unexplored") eq(plan.flagged[1].why, "not allowed")
end)

local function linesOf(text)
    local lines = {}
    for line in (text:gsub("\\n", "\n") .. "\n"):gmatch("(.-)\n") do lines[#lines + 1] = line end
    return lines
end

test("what is asked before applying names each change in the player's words", function()
    fresh()
    Options.set("labels", false) Options.set("labels", false, "world")
    local profile = { name = "Quiet", values = { voice = false, arrive = 30, labels = true, size = 3 } }
    local text = Actions.profileText(profile, "page", Options.profilePlan(profile, "page"))
    local lines = linesOf(text)
    eq(lines[1], "Apply the settings profile Quiet on the Mod Options page, for every world?")
    eq(lines[3], "2 would change: " .. LABEL.voice .. ": On to Off; " .. LABEL.arrive .. ": 15 to 30.")
    eq(lines[5], "Written for every world, but this world keeps its own value of these, so here they stay as they are: " .. LABEL.labels .. ": Off to On.")
    eq(lines[7], "Not used, and kept in the profile as they are: " .. LABEL.size .. " (a value this setting cannot hold)")
    assert(lines[9]:find("^Not in the profile, so left as they are: "), "and what it says nothing of")
end)

test("every change is named, however many there are", function()
    fresh()
    -- Every on/off setting turned the other way: 16 of them in the schema (counted by hand), each a change.
    local values, n = {}, 0
    for id in pairs(TICKS) do
        local default = Options.byId[id].default
        values[id] = not default
        n = n + 1
    end
    eq(n, 16)
    for _, s in ipairs(Options.schema) do if s.kind == "tick" then eq(TICKS[s.id] ~= nil, true, s.id .. " is one of the 16") end end
    local profile = { name = "Flip", values = values }
    local text = Actions.profileText(profile, "page", Options.profilePlan(profile, "page"))
    assert(text:find("16 would change: ", 1, true))
    for id, label in pairs(TICKS) do assert(text:find(label .. ": ", 1, true), id) end
end)

test("no change is said as such", function()
    fresh()
    local profile = { name = "Same", values = { arrive = 15 } }
    local text = Actions.profileText(profile, "session", Options.profilePlan(profile, "session"))
    assert(text:find("No setting in force would change.", 1, true))
end)

-- Applying and undoing ----------------------------------------------------------------------------------------------------------

test("applied on the page, a profile writes the page; the world's own value stays and still holds; undo puts the page back", function()
    fresh()
    Options.set("labels", false) Options.set("labels", false, "world")
    local before = saves
    local plan = assert(Options.applyProfile({ name = "P", values = { arrive = 30, labels = true } }, "page"))
    eq(#plan.changes, 1) eq(#plan.held, 1)
    eq(onPage("arrive"), 30) eq(onPage("labels"), true, "written on the page")
    eq(Options.get("labels"), false, "this world's own value kept") eq(Options.world.labels, false)
    eq(saves, before + 1, "the page saved once")
    assert(Options.undoProfile())
    eq(onPage("arrive"), 15) eq(onPage("labels"), false, "what the page held before")
    eq(select(2, Options.undoProfile()), "nothing to undo")
end)

test("applied to this world, the values are saved with the world; undo takes them out again", function()
    fresh()
    assert(Options.applyProfile({ name = "W", values = { arrive = 30, voice = false } }, "world"))
    eq(Options.source("arrive"), "world") eq(Options.get("voice"), false)
    Options.loadWorld()
    eq(Options.get("arrive"), 30, "kept with the world")
    -- Loading the world began a session: the profile's undo went with the last one.
    eq(select(2, Options.undoProfile()), "nothing to undo")
    assert(Options.applyProfile({ name = "W2", values = { arrive = 45 } }, "world"))
    assert(Options.undoProfile()) eq(Options.get("arrive"), 30, "the world's own value before it")
end)

test("applied for this session, the values hold until the world is loaded again", function()
    fresh()
    assert(Options.applyProfile({ name = "S", values = { pins = 30 } }, "session"))
    eq(Options.source("pins"), "session") eq(Options.get("pins"), 30)
    Options.loadWorld()
    eq(Options.get("pins"), 60)
end)

test("a profile not applied to the world because the world could not be saved changes nothing", function()
    fresh()
    refuse(settingsPath())
    local done, why = Options.applyProfile({ name = "W", values = { arrive = 30, voice = false } }, "world")
    refuse(nil)
    eq(done, nil) eq(why, "world not saved")
    eq(Options.get("arrive"), 15) eq(Options.get("voice"), true) eq(Options.lastApplied, nil)
end)

test("a profile's menu applies to each layer after asking, and offers undo only for the last one applied", function()
    fresh()
    local p = assert(Options.saveProfile("Menu"))
    local text
    local was = Actions.ask.confirm
    Actions.ask.confirm = function(_, question, fn) text = question fn() end
    local function row(id) for _, r in ipairs(Actions.profileMenu(p)) do if r.id == id then return r end end end
    eq(row("apply.page").label, "Apply for every world") eq(row("apply.world").label, "Apply to this world only") eq(row("apply.session").label, "Apply for this session only")
    eq(row("undo").when(), false)
    row("apply.session").run()
    Actions.ask.confirm = was
    assert(text:find("for this session only", 1, true), "asked before applying")
    eq(Options.lastApplied.scope, "session") eq(row("undo").when(), true)
end)

test("a profile's menu asks the question as a dialog, and the answer applies it", function()
    fresh()
    local p = assert(Options.saveProfile("Dialog"))
    Options.set("arrive", 45)
    local function row(id) for _, r in ipairs(Actions.profileMenu(p)) do if r.id == id then return r end end end
    row("apply.page").run()
    local dialog = asked[#asked]
    eq(dialog.kind, "confirm")
    eq(linesOf(dialog.text)[1], "Apply the settings profile Dialog on the Mod Options page, for every world?")
    eq(Options.get("arrive"), 45, "nothing is done until it is answered")
    D.key(Keyboard.KEY_RETURN)
    eq(Options.get("arrive"), 15, "yes applied the profile (the value it held)")
    eq(#D.ui, 0, "and the dialog is gone")
end)

-- Found by review ---------------------------------------------------------------------------------------------------------------

test("opening the world again (Start over) keeps the guard on a profiles file of a newer format", function()
    fresh()
    plant(PROFILES, { '{"t":"format","format":2}', '{"t":"profile","name":"From later","values":{"arrive":20}}' })
    Options.loadProfiles()
    Options.loadWorld(nil)
    eq(select(2, Options.saveProfile("After")), "newer", "still refused")
    eq(#Options.profiles, 1)
end)

test("a profiles file the core's Store keeps for a newer version is read and never written over, and saving says it was not saved", function()
    fresh()
    plant(PROFILES, { '{"t":"format","format":1}', '{"t":"profile","name":"Kept","values":{"arrive":20}}' })
    local older = game.files[ROOT .. PROFILES .. ".a.txt"]
    game.files[ROOT .. PROFILES .. ".b.txt"] = "SN|2|2|0|-\n#end"
    Options.loadProfiles()
    eq(#Options.profiles, 1, "the older whole copy is still read") eq(Options.profiles[1].name, "Kept")
    eq(select(2, Options.saveProfile("After")), "not saved")
    eq(game.files[ROOT .. PROFILES .. ".a.txt"], older, "the copy is as it was") eq(#Options.profiles, 1)
end)

test("the same world loaded again keeps this session's values; another world does not", function()
    fresh()
    Options.loadWorld("Muldraugh")
    Options.set("pins", 30, "session")
    assert(Options.applyProfile({ name = "W", values = { arrive = 30 } }, "world"))
    Options.loadWorld("Muldraugh")
    eq(Options.get("pins"), 30, "Start over in the same world: the session goes on")
    eq(Options.lastApplied, nil, "but not the undo of values written into the world's old history")
    Options.loadWorld("Riverside")
    eq(Options.get("pins"), 60)
end)

test("a setting the server does not allow is left out of a profile saved there, and never written by one, whatever its value", function()
    fresh()
    option("unexplored"):setValue(true) -- chosen in single player
    local p, plan
    onAServer(function()
        p = assert(Options.saveProfile("On a server"))
        plan = Options.profilePlan({ name = "X", values = { unexplored = false } }, "page")
    end)
    eq(p.values.unexplored, nil, "not recorded as if chosen")
    eq(#plan.apply, 0) eq(plan.flagged[1].why, "not allowed")
    eq(onPage("unexplored"), true, "the page keeps the single player choice")
end)

test("applied to this world, only the values that differ are written: the rest go on following the page", function()
    fresh()
    local p = assert(Options.saveProfile("All")) -- every value the page shows now
    Options.set("arrive", 45)
    local plan = assert(Options.applyProfile(p, "world"))
    eq(#plan.apply, 1) eq(plan.apply[1].id, "arrive") eq(plan.changes[1].from, 45) eq(plan.changes[1].to, 15)
    local n = 0
    for _ in pairs(Options.world) do n = n + 1 end
    eq(n, 1, "only arrive is this world's own")
    Options.set("pins", 90) eq(Options.get("pins"), 90, "a setting it agreed with still follows the page")
end)

test("undo leaves a setting changed again since, and says so before it is done", function()
    fresh()
    assert(Options.applyProfile({ name = "U", values = { arrive = 30, pins = 30 } }, "page"))
    Options.set("pins", 90)
    local plan = Options.undoPlan()
    eq(#plan.restore, 1) eq(plan.restore[1].id, "arrive") eq(#plan.kept, 1) eq(plan.kept[1].id, "pins")
    local text = Actions.undoText(plan)
    assert(text:find("Put back: " .. LABEL.arrive .. ": 30 to 15.", 1, true), text)
    assert(text:find("so left as you set them: " .. LABEL.pins, 1, true), text)
    assert(Options.undoProfile())
    eq(Options.get("arrive"), 15) eq(Options.get("pins"), 90, "the later choice kept")
end)

test("a profiles file of a newer format is read and not written over", function()
    fresh()
    plant(PROFILES, { '{"t":"format","format":2}', '{"t":"profile","name":"From later","values":{"arrive":20}}' })
    Options.loadProfiles()
    eq(#Options.profiles, 1)
    local before = game.files[ROOT .. PROFILES .. ".a.txt"]
    eq(select(2, Options.saveProfile("Mine")), "newer")
    eq(select(2, Options.deleteProfile(Options.profiles[1])), "newer")
    eq(game.files[ROOT .. PROFILES .. ".a.txt"], before, "the file is as it was")
    eq(game.files[ROOT .. PROFILES .. ".b.txt"], nil, "and no other copy is made")
end)

test("the file this version writes says its format, and reads back", function()
    fresh()
    assert(Options.saveProfile("F"))
    local first = disk(PROFILES):match("\n([^\n]*)\n")
    assert(first == '{"format":1,"t":"format"}' or first == '{"t":"format","format":1}', first)
    Options.loadProfiles()
    eq(Options.profilesNewer, false) eq(#Options.profiles, 1) eq(#Options.profileRows, 0)
end)

test("a menu row of a profile deleted since says it is not there and does nothing", function()
    fresh()
    local p = assert(Options.saveProfile("Gone"))
    local rows = Actions.profileMenu(p)
    assert(Options.deleteProfile(p))
    local told
    local wasTell, wasText = Actions.ask.tell, Actions.ask.text
    Actions.ask.tell = function(_, text) told = text end
    Actions.ask.text = function() error("no name should be asked for a profile that is not there") end
    for _, r in ipairs(rows) do if r.id == "rename" then r.run() end end
    Actions.ask.tell, Actions.ask.text = wasTell, wasText
    eq(told, "That profile is not there any more.") eq(#Options.profiles, 0)
end)

test("what changed while the question was open is not applied", function()
    fresh()
    local profile = { name = "Q", values = { arrive = 30 } }
    local shown = Options.planKey(Options.profilePlan(profile, "page"))
    Options.set("arrive", 30) -- the player changes it while the question is open
    local done, why = Options.applyProfile(profile, "page", shown)
    eq(done, nil) eq(why, "changed")
end)

test("an import is not added when profiles saved while its question was open change what it would do", function()
    fresh()
    local plan = assert(Options.importPlan({ { kind = Options.EXPORT_KIND, format = 1 }, { t = "profile", name = "Late", values = {} } }))
    assert(Options.saveProfile("Late"))
    eq(select(2, Options.importApply(plan)), "changed") eq(#Options.profiles, 1)
end)

-- A player is there to be told things (the adapter says them above the head).
local told = {}
do
    local B = S.load("core/body/double.lua")
    local player = B.player({ num = 0 })
    function getNumActivePlayers() return 1 end
    function getSpecificPlayer(n) if n == 0 then return player end return nil end
    HaloTextHelper = { addGoodText = function(_, text) told[#told + 1] = text end, addBadText = function(_, text) told[#told + 1] = text end }
end
local function noPlayer() local was = getSpecificPlayer getSpecificPlayer = function() return nil end return function() getSpecificPlayer = was end end

test("two exports in the same second go to two files", function()
    fresh()
    assert(Options.saveProfile("E"))
    stamp = 1700000000
    local back = noPlayer()
    eq(Game.writeProfiles(false), true) eq(Game.writeProfiles(false), true)
    back()
    assert(game.files["SecondNature/map/profiles-1700000000.txt"]) assert(game.files["SecondNature/map/profiles-1700000000-2.txt"])
end)

test("a refused rename or deletion in a newer file changes nothing in memory either", function()
    fresh()
    plant(PROFILES, { '{"t":"format","format":2}', '{"t":"profile","name":"Future","values":{"arrive":20}}' })
    Options.loadProfiles()
    local p = Options.profiles[1]
    eq(select(2, Options.renameProfile(p, "Renamed")), "newer") eq(p.name, "Future")
    eq(select(2, Options.deleteProfile(p)), "newer") eq(#Options.profiles, 1)
end)

test("a page value changed under a world's own value while the question is open is caught", function()
    fresh()
    Options.set("pins", 60) Options.set("pins", 30, "world")
    local profile = { name = "H", values = { pins = 90 } }
    local shown = Options.planKey(Options.profilePlan(profile, "page"))
    option("pins"):setValue(120) -- changed on the Mod Options page meanwhile
    eq(select(2, Options.applyProfile(profile, "page", shown)), "changed")
    eq(onPage("pins"), 120)
end)

test("an undo question answered after another profile was applied undoes nothing", function()
    fresh()
    assert(Options.applyProfile({ name = "A", values = { arrive = 30 } }, "page"))
    local shown = Options.undoKey(Options.undoPlan())
    assert(Options.applyProfile({ name = "B", values = { pins = 90 } }, "page"))
    eq(select(2, Options.undoProfile(shown)), "changed")
    eq(Options.get("arrive"), 30) eq(Options.get("pins"), 90)
end)

test("a profile naming hundreds of settings this version does not know asks a question of bounded length", function()
    fresh()
    local values = { arrive = 30 }
    for i = 1, 150 do values[string.rep("x", 60) .. i] = 1 end
    local profile = { name = "Hostile", values = values }
    local text = Actions.profileText(profile, "page", Options.profilePlan(profile, "page"))
    assert(#text < 2500, "length " .. #text)
    assert(text:find("and 145 more settings this version does not know", 1, true))
end)

test("a world save that failed after its copy was written still offers undo for what reached the file", function()
    fresh()
    local done, why
    lostReadBack(settingsPath(), function() done, why = Options.applyProfile({ name = "Half", values = { arrive = 30 } }, "world") end)
    eq(done, nil) eq(why, "world not saved")
    eq(Options.get("arrive"), 30, "the copy read back holds it") eq(Options.source("arrive"), "world")
    local plan = assert(Options.undoPlan(), "undo offered for it")
    eq(plan.restore[1].id, "arrive")
end)

test("the undo follows a profile through a rename, and a new profile given the old name is not taken for it", function()
    fresh()
    local a = assert(Options.saveProfile("A"))
    local function undoRow(name)
        for _, r in ipairs(Actions.profileMenu(Options.findProfile(name))) do if r.id == "undo" then return r end end
    end
    assert(Options.applyProfile(a, "session"))
    assert(Options.renameProfile(a, "B"))
    eq(undoRow("B").when(), true)
    assert(Options.saveProfile("A"))
    eq(undoRow("A").when(), false)
end)

test("a value set on the page where the world's own could not be taken out is refused, and the world's stays", function()
    fresh()
    Options.set("arrive", 40, "world")
    refuse(settingsPath())
    local ok, why = Options.set("arrive", 20)
    refuse(nil)
    eq(ok, false) eq(why, "not saved")
    eq(Options.get("arrive"), 40) eq(onPage("arrive"), 15, "the page was not written")
end)

test("replacing a profile keeps what cannot be read here: a setting the server does not allow, one this version does not know", function()
    fresh()
    option("unexplored"):setValue(true)
    assert(Options.saveProfile("Mine"))
    Options.findProfile("Mine").values.futureThing = 7
    local p
    onAServer(function() p = assert(Options.saveProfile("Mine", true)) end)
    eq(p.values.unexplored, true) eq(p.values.futureThing, 7)
end)

test("an export goes past a file of its name that is there but not whole", function()
    fresh()
    assert(Options.saveProfile("E"))
    stamp = 1700000777
    local back = noPlayer()
    game.files["SecondNature/map/profiles-1700000777.txt"] = "half a line"
    eq(Game.writeProfiles(false), true)
    back()
    eq(game.files["SecondNature/map/profiles-1700000777.txt"], "half a line", "not written over")
    assert(game.files["SecondNature/map/profiles-1700000777-2.txt"])
end)

test("what a profile deleted since holds says it is not there", function()
    fresh()
    local p = assert(Options.saveProfile("Gone"))
    local rows = Actions.profileMenu(p)
    assert(Options.deleteProfile(p))
    local inner = rows[1].children()
    eq(#inner, 1) eq(inner[1].label, "That profile is not there any more.")
end)

test("reset all before any world is loaded resets the page and does not fail", function()
    fresh()
    Options.set("arrive", 45)
    Options.worldLoaded = false
    local ok, err = pcall(Options.resetAll)
    Options.worldLoaded = true
    eq(ok, true, tostring(err)) eq(onPage("arrive"), 15)
end)

test("a profile save that failed keeps the undo of the profile applied", function()
    fresh()
    local a = assert(Options.saveProfile("A"))
    assert(Options.applyProfile(a, "session"))
    lostReadBack(PROFILES, function() eq(select(2, Options.saveProfile("B")), "not saved") end)
    local undo
    for _, r in ipairs(Actions.profileMenu(Options.findProfile("A"))) do if r.id == "undo" then undo = r end end
    eq(undo.when(), true)
end)

test("line breaks in a name this version does not know do not lengthen the question", function()
    fresh()
    local values = { arrive = 30 }
    for i = 1, 5 do values[string.rep("\n", 23) .. i] = 1 end
    values[string.rep("\\n", 11) .. "x"] = 1
    local profile = { name = "Breaks", values = values }
    local text = Actions.profileText(profile, "page", Options.profilePlan(profile, "page"))
    local _, breaks = text:gsub("\n", "")
    local _, written = text:gsub("\\n", "")
    eq(written, 0, "no \\n left for the dialog to break at")
    assert(breaks <= 8, "line breaks " .. breaks)
end)

test("the undo question says the profile's name now and what a setting goes back to (lab batch 13)", function()
    fresh()
    local p = assert(Options.saveProfile("Night"))
    Options.set("arrive", 15)
    assert(Options.applyProfile({ name = "Night", values = { arrive = 30 } }, "page")) -- a page change to undo later
    Options.lastApplied = nil
    p.values.arrive = 45
    assert(Options.applyProfile(p, "world"))
    assert(Options.renameProfile(p, "Late"))
    local text = Actions.undoText(Options.undoPlan())
    eq(text:match("^[^\n]*"), "Undo applying the settings profile Late to this world?")
    assert(text:find(LABEL.arrive .. ": 45 to 30 (this world follows the value for every world again)", 1, true), text)
end)

test("a session undo goes back to the world's own value, false included", function()
    fresh()
    Options.set("voice", false, "world")
    assert(Options.applyProfile({ name = "S", values = { voice = true } }, "session"))
    local plan = Options.undoPlan()
    eq(plan.restore[1].after, false)
end)

test("an export whose write fails stops at the first name, leaving one file at most", function()
    fresh()
    assert(Options.saveProfile("E"))
    stamp = 1700000999
    local back = noPlayer()
    local real = getFileWriter
    getFileWriter = function(at, ...)
        local w = real(at, ...)
        local inner = w.write
        return { write = function(self, text) if text ~= "#end" then inner(w, text) end end, close = function() w.close(w) end }
    end
    local ok = Game.writeProfiles(false)
    getFileWriter = real
    back()
    eq(ok, false)
    local n = 0
    for path in pairs(game.files) do if path:find("profiles%-1700000999") then n = n + 1 end end
    eq(n, 1)
end)

test("reset all resets nothing when this world's file cannot be saved", function()
    fresh()
    Options.set("pins", 30) Options.set("arrive", 40, "world") Options.set("voice", false, "session")
    refuse(settingsPath())
    local ok = Options.resetAll()
    refuse(nil)
    eq(ok, false)
    eq(Options.get("arrive"), 40) eq(onPage("pins"), 30) eq(Options.get("voice"), false)
end)

test("what a profile holds names at most five settings this version does not know and counts the rest", function()
    fresh()
    local values = {}
    for i = 1, 40 do values["x" .. i] = 1 end
    local p = assert(Options.saveProfile("Many"))
    p.values = values
    local inner = Actions.profileMenu(p)[1].children()
    eq(#inner, 6) eq(inner[6].label, "and 35 more settings this version does not know")
end)

test("every change to the profiles or to what was last applied moves the version the search re-runs on (lab batch 13)", function()
    fresh()
    local function moved(fn) local v = Options.profilesVersion fn() return Options.profilesVersion > v end
    local p
    eq(moved(function() p = assert(Options.saveProfile("V")) end), true, "saved")
    eq(moved(function() assert(Options.applyProfile(p, "session")) end), true, "applied")
    eq(moved(function() assert(Options.undoProfile()) end), true, "undone")
    eq(moved(function() assert(Options.renameProfile(p, "W")) end), true, "renamed")
    eq(moved(function() assert(Options.deleteProfile(p)) end), true, "deleted")
end)

-- Export and import -------------------------------------------------------------------------------------------------------------

test("the export holds the profiles and nothing else", function()
    fresh()
    assert(Options.saveProfile("One"))
    local rows = Options.exportRows()
    eq(#rows, 2) eq(rows[1].kind, "Second Nature map settings profiles") eq(rows[2].t, "profile") eq(rows[2].name, "One")
    for _, r in ipairs(rows) do for k in pairs(r) do assert(({ kind = 1, format = 1, t = 1, name = 1, values = 1, at = 1 })[k], "only profile fields: " .. k) end end
end)

-- The profile rows of an export file as written (lines of JSON, ended by #end).
local function profileRows(text)
    local rows = {}
    for line in string.gmatch(assert(text, "the file was written") .. "\n", "(.-)\n") do
        if line ~= "" and line ~= "#end" then
            local row = assert(Json.decode(line), line)
            if row.t == "profile" then rows[#rows + 1] = row end
        end
    end
    return rows
end

-- Asks for an export of the profiles with the question answered later: returns the question's text and its two choices.
local function askExport()
    local before = #asked
    eq(Game.exportProfiles(), true, "asked")
    local dialog = asked[#asked]
    eq(#asked, before + 1) eq(dialog.kind, "choose")
    return dialog.text, { { dialog.opts.first.label, dialog.opts.first.run }, { dialog.opts.second.label, dialog.opts.second.run } }
end

test("exporting asks first, writes nothing until answered, and the dates go only when chosen", function()
    fresh()
    stamp = 1690000000
    assert(Options.saveProfile("Dated"))
    stamp = 1700000100
    local back = noPlayer()
    local before = {}
    for path, text in pairs(game.files) do before[path] = text end
    local text, choices = askExport()
    for path, now in pairs(game.files) do eq(before[path], now, "written by asking alone: " .. path) end
    eq(text, "Export 1 settings profile to a new file? It holds the profile's name and settings, nothing seen or saved in any world. The date it was saved can go too.")
    eq(choices[1][1], "Names and settings") eq(choices[2][1], "With the dates")
    -- The first answer takes the time's name, the second (the same second) the next free one.
    eq(choices[1][2](), true)
    local plain = profileRows(game.files["SecondNature/map/profiles-1700000100.txt"])
    eq(#plain, 1) eq(plain[1].name, "Dated") eq(plain[1].at, nil, "no date unless chosen")
    eq(choices[2][2](), true)
    local dated = profileRows(game.files["SecondNature/map/profiles-1700000100-2.txt"])
    eq(#dated, 1) eq(dated[1].name, "Dated") eq(dated[1].at, 1690000000, "the date it was saved")
    back()
end)

test("the export's question is answered from the keyboard of the real dialog: 1 writes the names, 2 the dates", function()
    fresh()
    stamp = 1690000000
    assert(Options.saveProfile("Keys"))
    stamp = 1700000150
    local back = noPlayer()
    askExport()
    D.key(Keyboard.KEY_2)
    local rows = profileRows(game.files["SecondNature/map/profiles-1700000150.txt"])
    eq(#rows, 1) eq(rows[1].at, 1690000000, "2 is the answer with the dates")
    eq(#D.ui, 0, "and the dialog is gone")
    back()
end)

-- The export's log line, as the log writes it, from what `fn` does.
local function exportLine(fn)
    logger:setLevel("normal")
    local ok, why = pcall(fn)
    logger:setLevel("off")
    assert(ok, why)
    local lines = logger:recent(10, 'what="profiles exported"')
    return assert(lines[#lines], "the export's log line")
end

test("the answer writes the profiles the question counted, not ones saved, changed or deleted while it was open", function()
    fresh()
    stamp = 1690000000
    local keep = assert(Options.saveProfile("Asked about"))
    local gone = assert(Options.saveProfile("Deleted since"))
    stamp = 1700000200
    local back = noPlayer()
    local text, choices = askExport()
    eq(text:find("Export 2 settings profiles", 1, true) ~= nil, true, text)
    -- While the question is open: one saved, one imported, one deleted, one renamed.
    assert(Options.saveProfile("Saved since"))
    assert(Options.importApply(assert(Options.importPlan({ { kind = Options.EXPORT_KIND, format = 1 }, { t = "profile", name = "Imported since", values = { arrive = 30 }, at = 1650000000 } }))))
    assert(Options.deleteProfile(gone))
    assert(Options.renameProfile(keep, "Renamed since"))
    local line = exportLine(function() eq(choices[2][2](), true) end)
    local rows = profileRows(game.files["SecondNature/map/profiles-1700000200.txt"])
    eq(#rows, 2) eq(rows[1].name, "Asked about") eq(rows[2].name, "Deleted since")
    eq(rows[1].at, 1690000000) eq(rows[2].at, 1690000000)
    assert(line:find(" profiles=2", 1, true), line) assert(line:find(" dates=true", 1, true), line) assert(line:find(" changedSinceAsked=true", 1, true), line)
    -- Asked and answered with nothing changed in between: not said.
    text, choices = askExport()
    line = exportLine(function() eq(choices[1][2](), true) end)
    assert(line:find(" profiles=3", 1, true), line) eq(line:find("changedSinceAsked", 1, true), nil)
    back()
end)

test("the export's log line counts the settings, row fields and dates it left out, each apart", function()
    fresh()
    stamp = 1700000300
    local back = noPlayer()
    -- By hand: values account (a string), observations (a table) and [1] (no name) are 3 settings a file cannot carry; the row's
    -- account, path, address and observations are 4 fields this version does not read; it has a date.
    local planted = { t = "profile", name = "Portable", at = 1700000000,
        account = "AliceAccount", path = "/home/alice/private", address = "198.51.100.7", observations = { x = 123, y = 456 },
        values = { arrive = 30, voice = false, account = "AliceAccount", observations = { x = 123 }, [1] = 99 } }
    assert(Options.importApply(assert(Options.importPlan({ { kind = Options.EXPORT_KIND, format = 1 }, planted }))))
    local _, choices = askExport()
    local line = exportLine(function() eq(choices[1][2](), true) end)
    assert(line:find(" dates=false", 1, true), line)
    assert(line:find("leftOut={dates=1,fields=4,settings=3}", 1, true), line)
    line = exportLine(function() eq(choices[2][2](), true) end)
    assert(line:find(" dates=true", 1, true), line)
    assert(line:find("leftOut={dates=0,fields=4,settings=3}", 1, true), line)
    back()
end)

test("an imported profile exports only scalar settings and approved row fields, while local saves keep unknown fields", function()
    fresh()
    local planted = { t = "profile", name = "Portable", at = 1700000000,
        account = "AliceAccount", path = "/home/alice/private", address = "198.51.100.7", observations = { x = 123, y = 456 },
        values = { arrive = 30, voice = false, futureNumber = 7, futureFlag = true,
            account = "AliceAccount", observations = { x = 123 }, [1] = 99 } }
    assert(Options.importApply(assert(Options.importPlan({ { kind = Options.EXPORT_KIND, format = 1 }, planted }))))
    local rows = Options.exportRows(true)
    eq(#rows, 2) eq(rows[2].t, "profile") eq(rows[2].name, "Portable") eq(rows[2].at, 1700000000)
    local allowed = { t = true, name = true, values = true, at = true }
    for k in pairs(rows[2]) do assert(allowed[k], "unapproved export field: " .. tostring(k)) end
    local want = { arrive = 30, voice = false, futureNumber = 7, futureFlag = true }
    for k, v in pairs(want) do eq(rows[2].values[k], v, k) end
    for k, v in pairs(rows[2].values) do eq(v, want[k], "unapproved setting: " .. tostring(k)) end
    eq(Options.profiles[1].at, 1700000000, "export does not change the local date")
    eq(Options.profiles[1].values.account, "AliceAccount", "export does not change local settings")
    assert(disk(PROFILES):find('"account":"AliceAccount"', 1, true), "local save preserves unknown fields")
    assert(disk(PROFILES):find('"observations":{"x":123,"y":456}', 1, true), "local save preserves observations")
    local Files = require "SecondNature/Map/Files"
    assert(Files.writeFile("redacted-profiles.txt", rows))
    local written = game.files["SecondNature/map/redacted-profiles.txt"]
    for _, secret in ipairs({ "AliceAccount", "/home/alice", "198.51.100.7", "observations" }) do
        eq(written:find(secret, 1, true), nil, "private field in the file: " .. secret)
    end
end)

test("an import adds under a new name where the name is taken, counts what it cannot read, and stops at 50", function()
    fresh()
    assert(Options.saveProfile("Night"))
    local long = string.rep("b", 40)
    assert(Options.saveProfile(long))
    local rows = { { kind = Options.EXPORT_KIND, format = 1 },
        { t = "profile", name = "Night", values = { arrive = 20 } },
        { t = "profile", name = "Night", values = { arrive = 25 } },
        { t = "profile", name = long, values = {} },
        { t = "profile", name = "", values = {} },
        { t = "place", name = "Home" },
        { t = "profile", name = "Fresh", values = { arrive = 5 } } }
    local plan = assert(Options.importPlan(rows, 1))
    eq(#plan.add, 4) eq(plan.renamed, 3) eq(plan.bad, 3, "the line not read, the empty name and the place")
    eq(plan.add[1].name, "Night (2)") eq(plan.add[2].name, "Night (3)")
    eq(plan.add[3].name, string.rep("b", 36) .. " (2)", "cut to fit 40 letters with its number")
    eq(plan.add[4].name, "Fresh")
    eq(Options.importApply(plan), true) eq(#Options.profiles, 6)
    for i = 7, 50 do assert(Options.saveProfile("q" .. i)) end
    local full = assert(Options.importPlan({ rows[1], { t = "profile", name = "Late", values = {} } }))
    eq(#full.add, 0) eq(full.over, 1)
end)

test("a file that is not profiles, or is from a newer version, is refused; an import not saved adds nothing", function()
    fresh()
    eq(select(2, Options.importPlan({ { t = "place" } })), "not ours")
    eq(select(2, Options.importPlan({ { kind = Options.EXPORT_KIND, format = 2 } })), "newer")
    local plan = assert(Options.importPlan({ { kind = Options.EXPORT_KIND, format = 1 }, { t = "profile", name = "A", values = {} } }))
    refuse(PROFILES)
    eq(Options.importApply(plan), nil) eq(#Options.profiles, 0)
    refuse(nil)
end)

test("exported, the file reads back as the same profiles in another world", function()
    fresh()
    Options.set("arrive", 35)
    assert(Options.saveProfile("Travel"))
    local Files = require "SecondNature/Map/Files"
    eq(Files.writeFile("out.txt", Options.exportRows()), true)
    local written = game.files["SecondNature/map/out.txt"]
    fresh()
    game.files["SecondNature/map/import-profiles.txt"] = written
    local rows = Files.readFile("import-profiles.txt")
    local plan = assert(Options.importPlan(rows))
    eq(#plan.add, 1) eq(plan.add[1].name, "Travel") eq(plan.add[1].values.arrive, 35)
end)

test("the import of profiles asks before adding, and the answer adds them", function()
    fresh()
    local Files = require "SecondNature/Map/Files"
    eq(Files.writeFile("import-profiles.txt", { { kind = Options.EXPORT_KIND, format = 1 },
        { t = "profile", name = "Theirs", values = { arrive = 25 } }, { t = "profile", name = "Theirs too", values = { pins = 30 } } }), true)
    Game.importProfiles()
    local dialog = asked[#asked]
    eq(dialog.kind, "confirm")
    eq(#Options.profiles, 0, "nothing added by asking")
    D.key(Keyboard.KEY_RETURN)
    eq(#Options.profiles, 2) eq(Options.findProfile("Theirs").values.arrive, 25)
    assert(disk(PROFILES):find("Theirs too", 1, true), "and kept in the file")
end)

-- The save-collection action of the picked list (ui/Actions.lua), with its name asked for later --------------------------------

test("a collection is saved from what is picked when its name is given, not when it was asked for", function()
    fresh()
    local Places, Picked = require "SecondNature/Map/Places", require "SecondNature/Map/Picked"
    Places.load()
    local loaded = Game.loaded
    Game.loaded = true
    local back = noPlayer()
    local g = Places.add("Garage", 50, 60, 0)
    -- The Garage is in a collection already, so a rename writes the collections and lets go of what they said before.
    assert(Places.saveCollection("C0", { { key = "saved:" .. g.id, kind = "saved", id = g.id, title = "Garage", x = 50, y = 60 } }, nil, 1))
    Picked.clear()
    Picked.toggle(assert(Picked.entry({ kind = "saved", title = "Garage", place = g, x = 50, y = 60 })))
    local text, named = Actions.ask.text, nil
    Actions.ask.text = function(_, _, _, fn) named = fn end
    local action
    for _, a in ipairs(Actions.picked) do if a.id == "collection" then action = a end end
    eq(action.run(), "asked for a name")
    Actions.ask.text = text
    -- While the name is being typed, the Garage is renamed, and written whole.
    eq(Places.change(g, "name", "Workshop"), true)
    named("Mine")
    local function member(name) for _, c in ipairs(Places.collections) do if c.name == name then return c.members[1] end end end
    eq(member("Mine").title, "Workshop", "the place as it is when the name is given")
    -- GPT's sequence on: another collection saved, the place renamed again; read back, both collections say it.
    assert(Places.saveCollection("C2", {}, nil, 0))
    eq(Places.change(g, "name", "New Base"), true)
    Places.load()
    eq(member("Mine").title, "New Base") eq(member("C0").title, "New Base")
    eq(select(2, Places.exportRowsCounted(false)).savedMembers, 0)
    Picked.clear()
    Game.loaded = loaded
    back()
end)

test("picks cleared while the name is asked for save no collection and replace none", function()
    fresh()
    local Places, Picked = require "SecondNature/Map/Places", require "SecondNature/Map/Picked"
    Places.load()
    local loaded = Game.loaded
    Game.loaded = true
    told = {}
    local g = Places.add("Garage", 50, 60, 0)
    local member = { key = "saved:" .. g.id, kind = "saved", id = g.id, title = "Garage", x = 50, y = 60 }
    assert(Places.saveCollection("Mine", { member }, nil, 1))
    Picked.clear()
    Picked.toggle(assert(Picked.entry({ kind = "saved", title = "Garage", place = g, x = 50, y = 60 })))
    local text, confirm, named, replace = Actions.ask.text, Actions.ask.confirm, nil, nil
    Actions.ask.text = function(_, _, _, fn) named = fn end
    Actions.ask.confirm = function(_, _, fn) replace = fn end
    local action
    for _, a in ipairs(Actions.picked) do if a.id == "collection" then action = a end end
    eq(action.run(), "asked for a name")
    Picked.clear()
    named("Mine")
    Actions.ask.text, Actions.ask.confirm = text, confirm
    -- "Mine" exists, so the replace question comes first; agreeing to it with nothing picked still saves nothing.
    assert(replace, "the replace question was asked")
    replace()
    local kept
    for _, c in ipairs(Places.collections) do if c.name == "Mine" then kept = c end end
    eq(#kept.members, 1, "the collection keeps its one member")
    eq(kept.members[1].title, "Garage")
    eq(#told, 1, "the player is told once")
    Places.load()
    kept = nil
    for _, c in ipairs(Places.collections) do if c.name == "Mine" then kept = c end end
    assert(kept, "the collection is still on disk")
    eq(#kept.members, 1, "and it is still one member on disk")
    -- Nothing picked when the save is asked for: an empty collection is saved on purpose, as before.
    named = nil
    Actions.ask.text = function(_, _, _, fn) named = fn end
    eq(action.run(), "asked for a name")
    Actions.ask.text = text
    named("Empty")
    local empty
    for _, c in ipairs(Places.collections) do if c.name == "Empty" then empty = c end end
    eq(#assert(empty, "an empty collection saved on purpose").members, 0)
    eq(#told, 1, "and nothing said")
    Game.loaded = loaded
end)

-- The mod's own English --------------------------------------------------------------------------------------------------------

test("the sentences this spec reads are the mod's own English", function()
    if not T.isPlain then T.skip("reads the mod's translation file: plain Lua only") end
    local file = assert(io.open("mods/SecondNature/common/media/lua/shared/Translate/EN/UI.json", "r"))
    local english = assert(Json.decode(file:read("*a")))
    file:close()
    for id, text in pairs(EN) do eq(english["UI_SecondNature_map_" .. id], text, id) end
    for id, label in pairs(TICKS) do eq(Options.byId[id].label, label, id) end
    for id, label in pairs(LABEL) do eq(Options.byId[id].label, label, id) end
end)

-- Every reason a profile can be refused or a value flagged has words.
test("every refusal and every flag has its words", function()
    if not T.isPlain then T.skip("reads the mod's translation file: plain Lua only") end
    local file = assert(io.open("mods/SecondNature/common/media/lua/shared/Translate/EN/UI.json", "r"))
    local english = assert(Json.decode(file:read("*a")))
    file:close()
    for _, why in ipairs({ "still loading", "no name", "too long", "taken", "too many", "not saved", "nothing to undo", "no page", "not there", "newer", "world not saved", "world loading", "changed" }) do
        assert(english["UI_SecondNature_map_profileRefused_" .. why:gsub(" ", "_")], why)
    end
    for _, why in ipairs({ "unknown", "key", "invalid", "everywhere", "not allowed" }) do
        assert(english["UI_SecondNature_map_profileFlag_" .. why:gsub(" ", "_")], why)
    end
    for _, scope in ipairs({ "page", "world", "session" }) do
        assert(english["UI_SecondNature_map_profileApply_" .. scope] and english["UI_SecondNature_map_profileApplyAsk_" .. scope] and english["UI_SecondNature_map_profileApplied_" .. scope], scope)
    end
    for _, text in ipairs({ "on", "off" }) do assert(english["UI_SecondNature_map_" .. text], text) end
end)

T.finish()
