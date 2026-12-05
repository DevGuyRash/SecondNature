-- Settings in layers and settings profiles (PRD section 13, UX-06): "Configuration is layered: global defaults -> optional world
-- profile -> temporary session choices. Export presets separately from private observations. Switching a profile must show which
-- settings changed." Expected values come from that text, from AGENTS.md (a choice that cannot be honoured is kept and flagged; the
-- player's data survives anything) and from values worked out by hand from the schema in Options.lua (its defaults, ranges and
-- which settings are the same in every world), never from the code under test.
--   lua5.1 tests/run.lua settings_profiles
package.path = "tests/?.lua;" .. package.path
local T = require "lib"
local test, eq = T.test, T.eq

local Json = require "KnoxAtlas/Json"
local Route = require "KnoxAtlas/Route"
local Trip = require "KnoxAtlas/Trip"
T.quietLog()
local files = {}
T.installGame({ files = function() return files end })
T.installFonts()
local routeEnv, tripEnv = Route.env, Trip.env

local english
do
    local f = assert(io.open("Contents/mods/KnoxAtlas/42/media/lua/shared/Translate/EN/UI.json"))
    english = assert(Json.decode(f:read("*a")))
    f:close()
end
getText = function(key, ...)
    local text = english[key]
    if not text then return key end
    local args = { ... }
    return (string.gsub(text, "%%(%d)", function(n) return tostring(args[tonumber(n)]) end))
end
local function none() return nil end
local function stand(methods, fields)
    local o = fields or {}
    for _, name in ipairs(methods) do if o[name] == nil then o[name] = none end end
    return o
end
local PANEL = { "setWidth", "setX", "setY", "setHeight", "setVisible", "isVisible", "isMouseOver", "bringToTop", "drawTextureScaledAspect" }
local function class()
    local c = stand(PANEL, {})
    c.__index = c
    function c:derive(name) local d = setmetatable({ Type = name }, { __index = self }) d.__index = d return d end
    return c
end
for _, name in ipairs({ "ISPanelJoypad", "ISPanel", "ISTextEntryBox", "ISButton" }) do
    package.preload["ISUI/" .. name] = function() _G[name] = _G[name] or class() end
end
getTexture = function() return nil end
getTimestampMs = function() return 1000 end
getGameTime = function() return { getWorldAgeHours = function() return 10 end } end

-- The game's Mod Options page as PZAPI.ModOptions gives it (its Lua: an option per id, getValue and setValue; a combo box's
-- choice is `selected`), and how many times the page was saved.
local page, saves = {}, 0
local function option(kind, value)
    local o = { type = kind, value = value }
    function o:getValue() return self.value end
    function o:setValue(v) if self.type == "combobox" then self.selected = v else self.value = v end end
    return o
end
local handle = {
    addTickBox = function(_, id, _, default) page[id] = option("tickbox", default) end,
    addSlider = function(_, id, _, _, _, _, default) page[id] = option("slider", default) end,
    addKeyBind = function(_, id, _, default) page[id] = option("keybind", default) end,
    addComboBox = function(_, id)
        local o = option("combobox")
        local n = 0
        function o:addItem(_, selected) n = n + 1 if selected then self.selected = n end end
        page[id] = o
        return o
    end,
    addTitle = none, addDescription = none, addButton = none,
    getOption = function(_, id) return page[id] end,
}
PZAPI = { ModOptions = { create = function() return handle end, save = function() saves = saves + 1 end } }

local Game = T.loadKeepingEnv("KnoxAtlas/Game")
local Actions = require "KnoxAtlas/ui/Actions"
Route.env, Trip.env = routeEnv, tripEnv
local Store = require "KnoxAtlas/Store"
local Options = require "KnoxAtlas/Options"
Options.register()

local PROFILES = "KnoxAtlas/shared/profiles.txt"

-- A world opened afresh, the page at its defaults, no profiles.
local function fresh()
    files, saves = {}, 0
    Store.open(1)
    for _, s in ipairs(Options.schema) do if page[s.id] then page[s.id]:setValue(s.default) end end
    Options.loadWorld()
    Options.loadProfiles()
end

-- The settings a profile carries: all but the key, which is bound on the page only (counted by hand in the schema: 29 settings,
-- one of them the key).
local CARRIED = 28

-- Layers ------------------------------------------------------------------------------------------------------------------------

test("a value is this session's, else this world's, else the page's, else the default", function()
    fresh()
    eq(Options.get("arrive"), 15) eq(Options.source("arrive"), "page", "the page holds the default once registered")
    eq(Options.set("arrive", 30), true) eq(Options.get("arrive"), 30)
    eq(Options.set("arrive", 40, "world"), true) eq(Options.get("arrive"), 40) eq(Options.source("arrive"), "world")
    eq(Options.set("arrive", 50, "session"), true) eq(Options.get("arrive"), 50) eq(Options.source("arrive"), "session")
    eq(Options.unsetSession("arrive"), true) eq(Options.get("arrive"), 40, "the world's value again")
    eq(Options.unsetWorld("arrive"), true) eq(Options.get("arrive"), 30, "the page's value again")
end)

test("a session's value is never written, and is gone when a world is loaded again", function()
    fresh()
    Options.set("voice", true, "world")
    Options.set("arrive", 50, "session")
    local written = files["KnoxAtlas/" .. Store.world .. "/settings.txt"]
    assert(written and written:find('"voice"', 1, true), "the world's value is written")
    eq(written:find('"arrive"', 1, true), nil, "the session's value is not")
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
    -- A value set on the page replaces this world's own (as Options.set has said since 2.0) and this session's.
    eq(Options.get("pins"), 20) eq(Options.world.pins, nil) eq(Options.session.pins, nil)
end)

test("the key has no session value", function()
    fresh()
    local ok, why = Options.set("key", 30, "session")
    eq(ok, false) eq(why, "not for a session")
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
    assert(files[PROFILES], "written to the file every world shares")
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
    Store.blocked["shared/profiles"] = true
    Options.set("arrive", 60)
    eq(select(2, Options.saveProfile("Night")), "not saved") eq(#Options.profiles, 1)
    eq(select(2, Options.saveProfile("Day", true)), "not saved") eq(Options.profiles[1].values.arrive, held)
    eq(select(2, Options.renameProfile(Options.profiles[1], "Dawn")), "not saved") eq(Options.profiles[1].name, "Day")
    eq(select(2, Options.deleteProfile(Options.profiles[1])), "not saved") eq(#Options.profiles, 1)
    Store.blocked["shared/profiles"] = nil
end)

-- Store.save writes the copy that cannot be trusted first (".new"), then the main file. A main file that does not reach its end
-- marker leaves the new copy whole, and that is the one a later read takes.
local function failMainOnce(path)
    local real = getFileWriter
    getFileWriter = function(at, ...)
        local w = real(at, ...)
        if at ~= path then return w end
        getFileWriter = real
        local inner = w.write
        return { write = function(self, text) if text ~= "#end" then inner(self, text) end end, close = w.close }
    end
end

test("a deletion whose save failed after the first copy is said as not saved, and what is shown is what the file now holds", function()
    fresh()
    assert(Options.saveProfile("Keep")) assert(Options.saveProfile("Drop"))
    failMainOnce(PROFILES)
    local ok, why = Options.deleteProfile(Options.findProfile("Drop"))
    eq(ok, nil) eq(why, "not saved")
    local shown = #Options.profiles
    Options.loadProfiles()
    eq(#Options.profiles, shown, "what is shown is what a later read finds")
    eq(Options.findProfile("Drop"), nil, "the copy written first held the deletion")
end)

test("a session's value moved to the world is kept in the session when the world could not be saved", function()
    fresh()
    Options.set("arrive", 50, "session")
    Store.readOnly = true
    local ok, why = Options.set("arrive", 50, "world")
    Store.readOnly = false
    eq(ok, false) eq(why, "not saved")
    eq(Options.get("arrive"), 50) eq(Options.source("arrive"), "session")
end)

test("fields of a profile row this version does not know are kept when the profiles are saved", function()
    fresh()
    files[PROFILES] = '{"t":"profile","name":"Future","values":{"arrive":20},"futureField":{"keep":"history"}}\n#end'
    Options.loadProfiles()
    assert(Options.saveProfile("Other"))
    assert(files[PROFILES]:find('"futureField":{"keep":"history"}', 1, true), "kept")
    Options.loadProfiles()
    eq(Options.findProfile("Future").values.arrive, 20)
end)

test("profiles are saved while this world is read-only: the file is not this world's", function()
    fresh()
    Store.readOnly = true
    assert(Options.saveProfile("Any world"), "saved")
    Store.readOnly = false
end)

test("rows of the profiles file this version does not read are kept as they are and written back", function()
    fresh()
    files[PROFILES] = '{"t":"profile","name":"Old","values":{"arrive":20,"futureThing":7}}\n{"t":"group","name":"from a newer version"}\nnot json at all\n#end'
    Options.loadProfiles()
    eq(#Options.profiles, 1) eq(#Options.profileRows, 1)
    assert(files["KnoxAtlas/shared/profiles.damaged.txt"], "the line that could not be read is set aside before anything is written")
    assert(Options.saveProfile("New"))
    local text = files[PROFILES]
    assert(text:find('"futureThing":7', 1, true), "a setting this version does not know stays in its profile")
    assert(text:find('"t":"group"', 1, true), "a row this version does not read stays in the file")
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

test("a value the server does not allow is flagged, not applied", function()
    fresh()
    local wasClient, wasSandbox = isClient, getSandboxOptions
    isClient = function() return true end
    getSandboxOptions = function() return { getOptionByName = function() return { getValue = function() return false end } end } end
    local plan = Options.profilePlan({ name = "Spoil", values = { unexplored = true } }, "page")
    isClient, getSandboxOptions = wasClient, wasSandbox
    eq(#plan.apply, 0) eq(plan.flagged[1].id, "unexplored") eq(plan.flagged[1].why, "not allowed")
end)

test("what is asked before applying names each change in the player's words", function()
    fresh()
    Options.set("labels", false) Options.set("labels", false, "world")
    local profile = { name = "Quiet", values = { voice = false, arrive = 30, labels = true, size = 3 } }
    local text = Actions.profileText(profile, "page", Options.profilePlan(profile, "page"))
    local lines = {}
    for line in (text:gsub("\\n", "\n") .. "\n"):gmatch("(.-)\n") do lines[#lines + 1] = line end
    eq(lines[1], "Apply the settings profile Quiet on the Mod Options page, for every world?")
    eq(lines[3], "2 would change: " .. getText("UI_KnoxAtlas_opt_voice") .. ": On to Off; " .. getText("UI_KnoxAtlas_opt_arrive") .. ": 15 to 30.")
    eq(lines[5], "Written for every world, but this world keeps its own value of these, so here they stay as they are: " .. getText("UI_KnoxAtlas_opt_labels") .. ": Off to On.")
    eq(lines[7], "Not used, and kept in the profile as they are: " .. getText("UI_KnoxAtlas_opt_size") .. " (a value this setting cannot hold)")
    assert(lines[9]:find("^Not in the profile, so left as they are: "), "and what it says nothing of")
end)

test("every change is named, however many there are", function()
    fresh()
    -- Every on/off setting turned the other way: 16 of them in the schema (counted by hand), each a change.
    local values, n = {}, 0
    for _, st in ipairs(Options.schema) do if st.kind == "tick" then values[st.id] = not st.default n = n + 1 end end
    eq(n, 16)
    local profile = { name = "Flip", values = values }
    local text = Actions.profileText(profile, "page", Options.profilePlan(profile, "page"))
    assert(text:find("16 would change: ", 1, true))
    for id in pairs(values) do assert(text:find(getText("UI_KnoxAtlas_opt_" .. id) .. ": ", 1, true), id) end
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
    eq(page.arrive:getValue(), 30) eq(page.labels:getValue(), true, "written on the page")
    eq(Options.get("labels"), false, "this world's own value kept") eq(Options.world.labels, false)
    eq(saves, before + 1, "the page saved once")
    assert(Options.undoProfile())
    eq(page.arrive:getValue(), 15) eq(page.labels:getValue(), false, "what the page held before")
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
    Store.readOnly = true
    local done, why = Options.applyProfile({ name = "W", values = { arrive = 30, voice = false } }, "world")
    Store.readOnly = false
    eq(done, nil) eq(why, "world not saved")
    eq(Options.get("arrive"), 15) eq(Options.get("voice"), true) eq(Options.lastApplied, nil)
end)

test("a profile's menu applies to each layer after asking, and offers undo only for the last one applied", function()
    fresh()
    local p = assert(Options.saveProfile("Menu"))
    local asked
    local Ask = require "KnoxAtlas/ui/Ask"
    local was = Ask.confirm
    Ask.confirm = function(_, text, fn) asked = text fn() end
    local function row(id) for _, r in ipairs(Actions.profileMenu(p)) do if r.id == id then return r end end end
    eq(row("apply.page").label, "Apply for every world") eq(row("apply.world").label, "Apply to this world only") eq(row("apply.session").label, "Apply for this session only")
    eq(row("undo").when(), false)
    row("apply.session").run()
    Ask.confirm = was
    assert(asked:find("for this session only", 1, true), "asked before applying")
    eq(Options.lastApplied.scope, "session") eq(row("undo").when(), true)
end)

-- Found by review ---------------------------------------------------------------------------------------------------------------

test("opening the world again (Start over) keeps the guard on a profiles file that could not be set aside", function()
    fresh()
    Store.blocked["shared/profiles"] = true
    Store.broken["shared/profiles"] = "main"
    Store.open(1)
    eq(Store.blocked["shared/profiles"], true) eq(Store.broken["shared/profiles"], "main")
    eq(select(2, Options.saveProfile("After")), "not saved", "still refused")
    Store.blocked["shared/profiles"], Store.broken["shared/profiles"] = nil, nil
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
    page.unexplored:setValue(true) -- chosen in single player
    local wasClient, wasSandbox = isClient, getSandboxOptions
    isClient = function() return true end
    getSandboxOptions = function() return { getOptionByName = function() return { getValue = function() return false end } end } end
    local p = assert(Options.saveProfile("On a server"))
    local plan = Options.profilePlan({ name = "X", values = { unexplored = false } }, "page")
    isClient, getSandboxOptions = wasClient, wasSandbox
    eq(p.values.unexplored, nil, "not recorded as if chosen")
    eq(#plan.apply, 0) eq(plan.flagged[1].why, "not allowed")
    eq(page.unexplored:getValue(), true, "the page keeps the single player choice")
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
    assert(text:find("Put back: " .. getText("UI_KnoxAtlas_opt_arrive") .. ": 30 to 15.", 1, true), text)
    assert(text:find("so left as you set them: " .. getText("UI_KnoxAtlas_opt_pins"), 1, true), text)
    assert(Options.undoProfile())
    eq(Options.get("arrive"), 15) eq(Options.get("pins"), 90, "the later choice kept")
end)

test("a profiles file of a newer format is read and not written over", function()
    fresh()
    files[PROFILES] = '{"t":"format","format":2}\n{"t":"profile","name":"From later","values":{"arrive":20}}\n#end'
    Options.loadProfiles()
    eq(#Options.profiles, 1)
    local before = files[PROFILES]
    eq(select(2, Options.saveProfile("Mine")), "newer")
    eq(select(2, Options.deleteProfile(Options.profiles[1])), "newer")
    eq(files[PROFILES], before, "the file is as it was")
end)

test("the file this version writes says its format, and reads back", function()
    fresh()
    assert(Options.saveProfile("F"))
    assert(files[PROFILES]:find('^{"format":1,"t":"format"}') or files[PROFILES]:find('^{"t":"format","format":1}'), files[PROFILES])
    Options.loadProfiles()
    eq(Options.profilesNewer, false) eq(#Options.profiles, 1) eq(#Options.profileRows, 0)
end)

test("a menu row of a profile deleted since says it is not there and does nothing", function()
    fresh()
    local p = assert(Options.saveProfile("Gone"))
    local rows = Actions.profileMenu(p)
    assert(Options.deleteProfile(p))
    local Ask = require "KnoxAtlas/ui/Ask"
    local told, wasTell, wasText = nil, Ask.tell, Ask.text
    Ask.tell = function(_, text) told = text end
    Ask.text = function() error("no name should be asked for a profile that is not there") end
    for _, r in ipairs(rows) do if r.id == "rename" then r.run() end end
    Ask.tell, Ask.text = wasTell, wasText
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
    local plan = assert(Options.importPlan({ { kind = "KnoxAtlas settings profiles", format = 1 }, { t = "profile", name = "Late", values = {} } }))
    assert(Options.saveProfile("Late"))
    eq(select(2, Options.importApply(plan)), "changed") eq(#Options.profiles, 1)
end)

test("two exports in the same second go to two files", function()
    fresh()
    assert(Options.saveProfile("E"))
    local stamp = getTimestamp
    getTimestamp = function() return 1700000000 end
    HaloTextHelper = { addGoodText = none, addBadText = none }
    getSpecificPlayer = function() return nil end
    eq(Game.writeProfiles(false), true) eq(Game.writeProfiles(false), true)
    getTimestamp = stamp
    assert(files["KnoxAtlas/profiles-1700000000.txt"]) assert(files["KnoxAtlas/profiles-1700000000-2.txt"])
end)

test("a refused rename or deletion in a newer file changes nothing in memory either", function()
    fresh()
    files[PROFILES] = '{"t":"format","format":2}\n{"t":"profile","name":"Future","values":{"arrive":20}}\n#end'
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
    page.pins:setValue(120) -- changed on the Mod Options page meanwhile
    eq(select(2, Options.applyProfile(profile, "page", shown)), "changed")
    eq(page.pins:getValue(), 120)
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

test("a world save that failed after its first copy still offers undo for what reached the file", function()
    fresh()
    failMainOnce("KnoxAtlas/" .. Store.world .. "/settings.txt")
    local done, why = Options.applyProfile({ name = "Half", values = { arrive = 30 } }, "world")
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
    Store.readOnly = true
    local ok, why = Options.set("arrive", 20)
    Store.readOnly = false
    eq(ok, false) eq(why, "not saved")
    eq(Options.get("arrive"), 40) eq(page.arrive:getValue(), 15, "the page was not written")
end)

test("replacing a profile keeps what cannot be read here: a setting the server does not allow, one this version does not know", function()
    fresh()
    page.unexplored:setValue(true)
    assert(Options.saveProfile("Mine"))
    Options.findProfile("Mine").values.futureThing = 7
    local wasClient, wasSandbox = isClient, getSandboxOptions
    isClient = function() return true end
    getSandboxOptions = function() return { getOptionByName = function() return { getValue = function() return false end } end } end
    local p = assert(Options.saveProfile("Mine", true))
    isClient, getSandboxOptions = wasClient, wasSandbox
    eq(p.values.unexplored, true) eq(p.values.futureThing, 7)
end)

test("an export goes past a file of its name that is there but not whole", function()
    fresh()
    assert(Options.saveProfile("E"))
    local stamp = getTimestamp
    getTimestamp = function() return 1700000777 end
    HaloTextHelper = { addGoodText = none, addBadText = none }
    getSpecificPlayer = function() return nil end
    files["KnoxAtlas/profiles-1700000777.txt"] = "half a line"
    eq(Game.writeProfiles(false), true)
    getTimestamp = stamp
    eq(files["KnoxAtlas/profiles-1700000777.txt"], "half a line", "not written over")
    assert(files["KnoxAtlas/profiles-1700000777-2.txt"])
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
    eq(ok, true, tostring(err)) eq(page.arrive:getValue(), 15)
end)

test("a profile save that failed keeps the undo of the profile applied", function()
    fresh()
    local a = assert(Options.saveProfile("A"))
    assert(Options.applyProfile(a, "session"))
    failMainOnce(PROFILES)
    eq(select(2, Options.saveProfile("B")), "not saved")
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
    assert(text:find(getText("UI_KnoxAtlas_opt_arrive") .. ": 45 to 30 (this world follows the value for every world again)", 1, true), text)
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
    local stamp = getTimestamp
    getTimestamp = function() return 1700000999 end
    HaloTextHelper = { addGoodText = none, addBadText = none }
    getSpecificPlayer = function() return nil end
    local real = getFileWriter
    getFileWriter = function(at, ...)
        local w = real(at, ...)
        local inner = w.write
        return { write = function(self, text) if text ~= "#end" then inner(self, text) end end, close = w.close }
    end
    local ok = Game.writeProfiles(false)
    getFileWriter, getTimestamp = real, stamp
    eq(ok, false)
    local n = 0
    for path in pairs(files) do if path:find("profiles%-1700000999") then n = n + 1 end end
    eq(n, 1)
end)

test("reset all resets nothing when this world's file cannot be saved", function()
    fresh()
    Options.set("pins", 30) Options.set("arrive", 40, "world") Options.set("voice", false, "session")
    Store.readOnly = true
    local ok = Options.resetAll()
    Store.readOnly = false
    eq(ok, false)
    eq(Options.get("arrive"), 40) eq(page.pins:getValue(), 30) eq(Options.get("voice"), false)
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
    eq(#rows, 2) eq(rows[1].kind, "KnoxAtlas settings profiles") eq(rows[2].t, "profile") eq(rows[2].name, "One")
    for _, r in ipairs(rows) do for k in pairs(r) do assert(({ kind = 1, format = 1, t = 1, name = 1, values = 1, at = 1 })[k], "only profile fields: " .. k) end end
end)

-- The profile rows of an export file as written (Store's lines of JSON, ended by #end).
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
    local Ask = require "KnoxAtlas/ui/Ask"
    local asked, choices, was = nil, nil, Ask.choose
    Ask.choose = function(_, text, l1, f1, l2, f2) asked, choices = text, { { l1, f1 }, { l2, f2 } } end
    local ok = Game.exportProfiles()
    Ask.choose = was
    eq(ok, true, "asked")
    return asked, choices
end

test("exporting asks first, writes nothing until answered, and the dates go only when chosen", function()
    fresh()
    local stamp = getTimestamp
    getTimestamp = function() return 1690000000 end
    assert(Options.saveProfile("Dated"))
    getTimestamp = function() return 1700000100 end
    HaloTextHelper = { addGoodText = none, addBadText = none }
    getSpecificPlayer = function() return nil end
    local before = {}
    for path, text in pairs(files) do before[path] = text end
    local asked, choices = askExport()
    for path, text in pairs(files) do eq(before[path], text, "written by asking alone: " .. path) end
    eq(asked, "Export 1 settings profile to a new file? It holds the profile's name and settings, nothing seen or saved in any world. The date it was saved can go too.")
    eq(choices[1][1], "Names and settings") eq(choices[2][1], "With the dates")
    -- The first answer takes the time's name, the second (the same second) the next free one.
    eq(choices[1][2](), true)
    local plain = profileRows(files["KnoxAtlas/profiles-1700000100.txt"])
    eq(#plain, 1) eq(plain[1].name, "Dated") eq(plain[1].at, nil, "no date unless chosen")
    eq(choices[2][2](), true)
    local dated = profileRows(files["KnoxAtlas/profiles-1700000100-2.txt"])
    eq(#dated, 1) eq(dated[1].name, "Dated") eq(dated[1].at, 1690000000, "the date it was saved")
    getTimestamp = stamp
end)

-- The export's log line, as the log writes it, from what `fn` does.
local function exportLine(fn)
    local Log = require "KnoxAtlas/Log"
    local sink, line = Log.sink, nil
    Log.sink = function(text) if text:find('"what":"profiles exported"', 1, true) then line = assert(Json.decode(text)) end end
    fn()
    Log.sink = sink
    return assert(line, "the export's log line")
end

test("the answer writes the profiles the question counted, not ones saved, changed or deleted while it was open", function()
    fresh()
    local stamp = getTimestamp
    getTimestamp = function() return 1690000000 end
    local keep = assert(Options.saveProfile("Asked about"))
    local gone = assert(Options.saveProfile("Deleted since"))
    getTimestamp = function() return 1700000200 end
    HaloTextHelper = { addGoodText = none, addBadText = none }
    getSpecificPlayer = function() return nil end
    local asked, choices = askExport()
    eq(asked:find("Export 2 settings profiles", 1, true) ~= nil, true, asked)
    -- While the question is open: one saved, one imported, one deleted, one renamed.
    assert(Options.saveProfile("Saved since"))
    assert(Options.importApply(assert(Options.importPlan({ { kind = Options.EXPORT_KIND, format = 1 }, { t = "profile", name = "Imported since", values = { arrive = 30 }, at = 1650000000 } }))))
    assert(Options.deleteProfile(gone))
    assert(Options.renameProfile(keep, "Renamed since"))
    local line = exportLine(function() eq(choices[2][2](), true) end)
    local rows = profileRows(files["KnoxAtlas/profiles-1700000200.txt"])
    eq(#rows, 2) eq(rows[1].name, "Asked about") eq(rows[2].name, "Deleted since")
    eq(rows[1].at, 1690000000) eq(rows[2].at, 1690000000)
    eq(line.profiles, 2) eq(line.dates, true) eq(line.changedSinceAsked, true)
    -- Asked and answered with nothing changed in between: not said.
    asked, choices = askExport()
    line = exportLine(function() eq(choices[1][2](), true) end)
    eq(line.profiles, 3) eq(line.changedSinceAsked, nil)
    getTimestamp = stamp
end)

test("the export's log line counts the settings, row fields and dates it left out, each apart", function()
    fresh()
    local stamp = getTimestamp
    getTimestamp = function() return 1700000300 end
    HaloTextHelper = { addGoodText = none, addBadText = none }
    getSpecificPlayer = function() return nil end
    -- By hand: values account (a string), observations (a table) and [1] (no name) are 3 settings a file cannot carry; the row's
    -- account, path, address and observations are 4 fields this version does not read; it has a date.
    local planted = { t = "profile", name = "Portable", at = 1700000000,
        account = "AliceAccount", path = "/home/alice/private", address = "198.51.100.7", observations = { x = 123, y = 456 },
        values = { arrive = 30, voice = false, account = "AliceAccount", observations = { x = 123 }, [1] = 99 } }
    assert(Options.importApply(assert(Options.importPlan({ { kind = Options.EXPORT_KIND, format = 1 }, planted }))))
    local _, choices = askExport()
    local line = exportLine(function() eq(choices[1][2](), true) end)
    eq(line.dates, false) eq(line.leftOut.settings, 3) eq(line.leftOut.fields, 4) eq(line.leftOut.dates, 1, "the date not chosen")
    line = exportLine(function() eq(choices[2][2](), true) end)
    eq(line.dates, true) eq(line.leftOut.settings, 3) eq(line.leftOut.fields, 4) eq(line.leftOut.dates, 0, "the date went")
    getTimestamp = stamp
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
    assert(files[PROFILES]:find('"account":"AliceAccount"', 1, true), "local save preserves unknown fields")
    assert(files[PROFILES]:find('"observations":{"x":123,"y":456}', 1, true), "local save preserves observations")
    assert(Store.writeFile("redacted-profiles.txt", rows))
    local written = files["KnoxAtlas/redacted-profiles.txt"]
    for _, secret in ipairs({ "AliceAccount", "/home/alice", "198.51.100.7", "observations" }) do
        eq(written:find(secret, 1, true), nil, "private field in the file: " .. secret)
    end
end)

test("an import adds under a new name where the name is taken, counts what it cannot read, and stops at 50", function()
    fresh()
    assert(Options.saveProfile("Night"))
    local long = string.rep("b", 40)
    assert(Options.saveProfile(long))
    local rows = { { kind = "KnoxAtlas settings profiles", format = 1 },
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
    eq(select(2, Options.importPlan({ { kind = "KnoxAtlas settings profiles", format = 2 } })), "newer")
    local plan = assert(Options.importPlan({ { kind = "KnoxAtlas settings profiles", format = 1 }, { t = "profile", name = "A", values = {} } }))
    Store.blocked["shared/profiles"] = true
    eq(Options.importApply(plan), nil) eq(#Options.profiles, 0)
    Store.blocked["shared/profiles"] = nil
end)

test("exported, the file reads back as the same profiles in another world", function()
    fresh()
    Options.set("arrive", 35)
    assert(Options.saveProfile("Travel"))
    eq(Store.writeFile("out.txt", Options.exportRows()), true)
    local written = files["KnoxAtlas/out.txt"]
    fresh()
    files["KnoxAtlas/import-profiles.txt"] = written
    local rows = Store.readFile("import-profiles.txt")
    local plan = assert(Options.importPlan(rows))
    eq(#plan.add, 1) eq(plan.add[1].name, "Travel") eq(plan.add[1].values.arrive, 35)
end)

-- Every reason a profile can be refused or a value flagged has words.
test("every refusal and every flag has its words", function()
    for _, why in ipairs({ "still loading", "no name", "too long", "taken", "too many", "not saved", "nothing to undo", "no page", "not there" }) do
        assert(english["UI_KnoxAtlas_profileRefused_" .. why:gsub(" ", "_")], why)
    end
    for _, why in ipairs({ "unknown", "key", "invalid", "everywhere", "not allowed" }) do
        assert(english["UI_KnoxAtlas_profileFlag_" .. why:gsub(" ", "_")], why)
    end
    for _, scope in ipairs({ "page", "world", "session" }) do
        assert(english["UI_KnoxAtlas_profileApply_" .. scope] and english["UI_KnoxAtlas_profileApplyAsk_" .. scope] and english["UI_KnoxAtlas_profileApplied_" .. scope], scope)
    end
end)

-- The save-collection action of the picked list (ui/Actions.lua), with its name asked for later --------------------------------

test("a collection is saved from what is picked when its name is given, not when it was asked for", function()
    fresh()
    local Places, Picked = require "KnoxAtlas/Places", require "KnoxAtlas/Picked"
    Places.load()
    local loaded = Game.loaded
    Game.loaded = true
    HaloTextHelper = { addGoodText = none, addBadText = none }
    getSpecificPlayer = function() return nil end
    local g = Places.add("Garage", 50, 60, 0)
    -- The Garage is in a collection already, so a rename writes the collections and lets go of what they said before.
    assert(Places.saveCollection("C0", { { key = "saved:" .. g.id, kind = "saved", id = g.id, title = "Garage", x = 50, y = 60 } }, nil, 1))
    Picked.clear()
    Picked.toggle(assert(Picked.entry({ kind = "saved", title = "Garage", place = g, x = 50, y = 60 })))
    local Ask = require "KnoxAtlas/ui/Ask"
    local text, named = Ask.text, nil
    Ask.text = function(_, _, _, fn) named = fn end
    local action
    for _, a in ipairs(Actions.picked) do if a.id == "collection" then action = a end end
    eq(action.run(), "asked for a name")
    Ask.text = text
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
end)

test("picks cleared while the name is asked for save no collection and replace none", function()
    fresh()
    local Places, Picked = require "KnoxAtlas/Places", require "KnoxAtlas/Picked"
    Places.load()
    local loaded = Game.loaded
    Game.loaded = true
    local told = {}
    HaloTextHelper = { addGoodText = none, addBadText = function(_, text) told[#told + 1] = text end }
    getSpecificPlayer = function() return {} end
    local g = Places.add("Garage", 50, 60, 0)
    local member = { key = "saved:" .. g.id, kind = "saved", id = g.id, title = "Garage", x = 50, y = 60 }
    assert(Places.saveCollection("Mine", { member }, nil, 1))
    Picked.clear()
    Picked.toggle(assert(Picked.entry({ kind = "saved", title = "Garage", place = g, x = 50, y = 60 })))
    local Ask = require "KnoxAtlas/ui/Ask"
    local text, confirm, named, replace = Ask.text, Ask.confirm, nil, nil
    Ask.text = function(_, _, _, fn) named = fn end
    Ask.confirm = function(_, _, fn) replace = fn end
    local action
    for _, a in ipairs(Actions.picked) do if a.id == "collection" then action = a end end
    eq(action.run(), "asked for a name")
    Picked.clear()
    named("Mine")
    Ask.text, Ask.confirm = text, confirm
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
    Ask.text = function(_, _, _, fn) named = fn end
    eq(action.run(), "asked for a name")
    Ask.text = text
    named("Empty")
    local empty
    for _, c in ipairs(Places.collections) do if c.name == "Empty" then empty = c end end
    eq(#assert(empty, "an empty collection saved on purpose").members, 0)
    eq(#told, 1, "and nothing said")
    Game.loaded = loaded
end)

T.finish()
