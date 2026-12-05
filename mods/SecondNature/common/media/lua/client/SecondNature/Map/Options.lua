-- Map's settings: the options in the core settings schema (Core/Data/Settings, page `SecondNature`, option ids `map.<id>`;
-- Feature.lua hands `Options.schema` over) and the layers Map keeps on top of the page. Nothing here touches the game until
-- a value is read or changed. The page itself, its Mod Options screen, its key binding and its saving are the core's.
--
-- A value is looked up in layers: this session's own value if the player set one (never saved), then this world's own value
-- (kept with the world's files), then the value on the Mod Options page, then the default. The session and the world layer are
-- `Settings.override`s of the core page, so Settings.get already answers with the value in force and nothing is stored in Mod
-- Options for them. Some settings are allowed only where the game allows what they do (`allowed` returns false and why).
--
-- A profile is a named set of values, kept in a file every world shares (Files, `shared/profiles`), made from the values in
-- force and applied to one layer after the player has seen what it would change.
--
-- The page is built in one section, in the order of `Options.schema`; a setting's group (`menus`, `map`, `trip`, `memory`, `look`,
-- `find`, `data`) is kept on it for the search on the world map (`Options.groupLabel`) and not shown on the page.
-- A combo's value is the name of its choice (`Options.get("log")` is "detailed"), as on the core page.
local Settings = require "SecondNature/Core/Data/Settings"
local Log = require "SecondNature/Core/Runtime/Log"
local Clock = require "SecondNature/Core/Runtime/Clock"
local Sort = require "SecondNature/Core/Lang/Sort"
local Files = require "SecondNature/Map/Files"
local log = Log.module("map")

local Options = { world = {}, worldLoaded = false, session = {}, profiles = {}, profileRows = {}, profilesLoaded = false, lastApplied = nil,
    -- Moves on with every change to the profiles or to what was last applied, so what shows them is made again.
    profilesVersion = 0 }
Options.about = "Search the map for items, containers and places, plan a route and follow it, and remember what you see. Every setting here can also be found by searching for it on the world map, where it can be reset or kept for one world or this session only."

local PREFIX = "map."

-- Whether the server allows revealing the whole map, asked of the adapter (Game sets Options.env as it loads). Looked up
-- once, not on every call: Options.get("unexplored") runs on per-frame paths, and the engine's require scans its list of
-- loaded files each time (javap: LuaManager.RunLua).
local function revealAllowed()
    local env = Options.env
    if not env then
        env = { revealAllowed = require("SecondNature/Map/Game").revealAllowed }
        Options.env = env
    end
    return env.revealAllowed()
end

-- The groups of settings, for the search (the page has one section).
Options.GROUPS = { menus = "Menus", map = "Map", trip = "Following a route", memory = "Memory and log", look = "Look", find = "Search",
    data = "Your data" }

-- Options.schema: the core's schema entries, in page order, each also carrying what Map's own code reads: `group`, `everywhere`
-- (no value of its own for a world), `allowed`, a slider's `min`, `max`, `step` and a combo's `items` (the names of its choices).
-- A combo's position is what Mod Options stores, so a list is only ever added to at its end.
local schema = {}
Options.schema = schema
Options.byId = {}

local function put(spec)
    if spec.kind == "slider" then
        spec.range = { spec.min, spec.max, spec.step }
    elseif spec.kind == "combo" then
        spec.items = {}
        for i, choice in ipairs(spec.choices) do
            choice.text = choice.text or choice.label
            spec.items[i] = choice.name
        end
    end
    schema[#schema + 1] = spec
    Options.byId[spec.id] = spec
    return spec
end
local function tick(id, group, label, tooltip, default, extra)
    local s = { id = id, kind = "tick", default = default, group = group, label = label, tooltip = tooltip }
    for k, v in pairs(extra or {}) do s[k] = v end
    return put(s)
end
local function slider(id, group, label, tooltip, default, min, max, step, extra)
    local s = { id = id, kind = "slider", default = default, min = min, max = max, step = step, group = group, label = label, tooltip = tooltip }
    for k, v in pairs(extra or {}) do s[k] = v end
    return put(s)
end
local function combo(id, group, label, tooltip, default, choices, extra)
    local s = { id = id, kind = "combo", default = default, choices = choices, group = group, label = label, tooltip = tooltip }
    for k, v in pairs(extra or {}) do s[k] = v end
    return put(s)
end
local function button(id, label, tooltip, action)
    return put({ id = id, kind = "button", group = "data", label = label, tooltip = tooltip, action = action })
end

-- The settings, in the order of the page: the ones most used first, then the finer ones.
tick("search", "menus", "Map search and menus", "The search field and right-click menu on the world map.", true)
tick("world", "menus", "World right-click", "Adds an entry only for containers you have seen inside, vehicles, and the doors of buildings.", true)
tick("inventory", "menus", "Item right-click: Find more", "Adds \"Find more\" to items.", true)
put({ id = "key", kind = "key", default = 0, group = "menus", everywhere = true, label = "Find key",
    tooltip = "Opens the map with the search field ready." })
tick("unexplored", "map", "Full map", "Shows the whole map and lets search and routes use places you have not discovered. What you have explored stays as it was. In multiplayer only where the server makes the whole map known.", false,
    { allowed = revealAllowed })
tick("layerSaved", "map", "Show saved places and vehicles", "Also in the map's right-click menu.", true)
tick("layerBuildings", "map", "Show searched buildings", "Also in the map's right-click menu.", true)
tick("layerSightings", "map", "Show where I saw zombies", "Marks the places where you saw zombies, fainter as they age. Only zombies you actually saw; also in the map's right-click menu.", false)
tick("minimap", "map", "Draw the route on the minimap", "Also draws nearby search pins.", true)
tick("hud", "trip", "Show the direction strip", "A strip with the next turn, only while following a route.", true)
tick("voice", "trip", "Chime before turns", "A short sound when a turn is coming up.", true)
slider("arrive", "trip", "Arrival distance (tiles)", "How close counts as arriving.", 15, 5, 60, 5)
tick("sightings", "trip", "Remember zombies I see", "The Fewest zombies route also avoids places where you saw zombies, as well as the map's own danger. Only zombies in sight are noted; none are looked for.", true)
tick("remember", "memory", "Remember what I see", "Remembers the contents of containers you open, buildings you enter and where you leave vehicles.", true)
combo("log", "memory", "Log", "Written to Zomboid/Lua/SecondNature/log/map/ for improving the mod.", "detailed", {
    { name = "off", label = "Errors only" }, { name = "normal", label = "Interactions" }, { name = "detailed", label = "Everything" } },
    { everywhere = true })
tick("labels", "look", "Names on the map", "Names next to saved places and stops.", true)
slider("pins", "look", "Most search pins", "How many places a search pins on the map at once.", 60, 10, 120, 10)
combo("size", "look", "Text size", "The size of Second Nature text and panels. It is the one size for every part of the mod.", "normal", {
    { name = "normal", label = "Normal" }, { name = "large", label = "Large" } }, { everywhere = true })
combo("contrast", "look", "Contrast", "High contrast makes panels darker and text and lines brighter. It is the one look for every part of the mod.", "normal", {
    { name = "normal", label = "Normal" }, { name = "high", label = "High" } }, { everywhere = true })
tick("typos", "find", "Allow close spellings", "When nothing matches as typed, look for names one or two letters away.", true)
slider("results", "find", "Results shown", "How many results the search lists at once.", 60, 20, 200, 20)
slider("delay", "find", "Wait before searching (ms)", "How long after you stop typing the search starts.", 120, 50, 500, 10, { everywhere = true })
tick("riskMap", "trip", "Use the map's own zombie danger", "The Fewest zombies route avoids where the map was made with more zombies. A place this cannot be read for counts as half dangerous, not as safe.", true)
slider("reroute", "trip", "Off the route before a new way (s)", "How long you can be off the route before a new way is worked out.", 3, 1, 10, 1)
slider("sightingLife", "trip", "How long a sighting counts (hours)", "A sighting counts for less as it ages, about a third after this long. A guess, not a measure of how zombies move.", 48, 6, 336, 6)
slider("journal", "memory", "Keep changes for (days)", "How long the journal keeps changes found between visits. At most 500 are kept.", 28, 7, 364, 7)
slider("containers", "memory", "Containers remembered", "About how many containers are remembered. Past this, those looked into longest ago are let go; your own never are.", 6000, 1000, 20000, 1000)
tick("vehicles", "memory", "Remember vehicles you drive", "Remembers where you leave a vehicle you drove.", true)

-- What the work scheduler may use of a frame is the core's (Runtime/Work): there is no setting for it here any more.

-- Buttons: what each does is Game's; a question first where it cannot be undone (the core's dialogs, which never pause the game).
local function confirm(intent, text, yes)
    local Kit = require "SecondNature/Core/UI/Kit"
    local Body = require "SecondNature/Core/Body/Body"
    local body = Body.fromInput()
    Kit.confirm({ text = text, player = body and body.num or 0, intent = intent, module = "map", yes = yes })
end
local function game() return require "SecondNature/Map/Game" end
local function words(id) return require("SecondNature/Map/Words").t(id) end

button("startOver", "Start this world over", "For a server that was wiped. Forgets everything remembered about this world, including saved places and routes, and begins again with an empty history.", function()
    local Game = game()
    if not Game.loaded then return end
    confirm("map.history.startOver", words("startOverAsk"), function() return Game.startOver() end)
end)
-- What the player made, in a file they can keep or take to another world.
button("export", "Export saved places", "Writes your saved places, routes and collections to a new file in Zomboid/Lua/SecondNature/map/. You choose whether notes, tags, folders and hidden places go in.", function()
    local Game = game()
    if Game.loaded then Game.exportPlaces() end
end)
button("import", "Import saved places", "Reads Zomboid/Lua/SecondNature/map/import.txt (an export renamed), says how many places, routes and collections it would add and how many it leaves out, and adds them only on yes.", function()
    local Game = game()
    if Game.loaded then Game.importPlaces() end
end)
-- Settings profiles: saved from the values in force, and kept in a file of their own to take elsewhere.
button("saveProfile", "Save settings as a profile", "Keeps the settings in force now under a name, in a file every world shares. Search for the profile's name to apply it.", function()
    local Game = game()
    if Game.loaded then Game.saveProfile() end
end)
button("exportProfiles", "Export settings profiles", "Writes the settings profiles, and nothing else, to a new file in Zomboid/Lua/SecondNature/map.", function()
    local Game = game()
    if Game.loaded then Game.exportProfiles() end
end)
button("importProfiles", "Import settings profiles", "Reads Zomboid/Lua/SecondNature/map/import-profiles.txt and asks before adding the profiles in it.", function()
    local Game = game()
    if Game.loaded then Game.importProfiles() end
end)
button("resetAll", "Reset all settings", "Puts every Second Nature Map setting back to its default, on this page and in the world you are in.", function()
    local Game = game()
    confirm("map.options.reset", words("resetAllAsk"), function()
        if Options.resetAll() then return true end
        Game.tell("saveFailed")
        return false
    end)
end)

-- Hud: kept for the direction strip's position; not a setting on the page.
Options.hud = nil

-- The core page is built from Feature.lua's declaration at OnGameBoot; reading a setting before that (a test, a loader that
-- brings the mod in late) declares it the same way, once.
local declared
local function ready()
    if not declared then
        declared = true
        Settings.register({ { id = "map", title = "Map", about = Options.about, settings = schema } })
    end
end

-- Words for the search and the menus, from the schema.
function Options.label(id) local s = Options.byId[id]; return s and s.label or tostring(id) end
function Options.tip(id) local s = Options.byId[id]; return s and s.tooltip or "" end
function Options.groupLabel(id)
    local s = Options.byId[id]
    return s and Options.GROUPS[s.group] or ""
end

-- A button is on the page and nothing else; a key is bound there, where the game checks it against its own keys: neither has a
-- session value or a place in a profile.
local function layered(s) return s.kind ~= "key" and s.kind ~= "button" end

-- A combo's value as its name: a position (what a menu loop gives) is taken for the choice there.
local function named(s, value)
    if s.kind == "combo" and type(value) == "number" then return s.items[value] end
    return value
end

-- Is a value one this setting can hold?
function Options.valid(s, value)
    if s.kind == "tick" then return type(value) == "boolean" end
    if s.kind == "combo" then
        if type(value) ~= "string" then return false end
        for _, name in ipairs(s.items) do if name == value then return true end end
        return false
    end
    if type(value) ~= "number" or value ~= math.floor(value) then return false end
    if s.kind == "slider" then return value >= s.min and value <= s.max and (value - s.min) % s.step == 0 end
    if s.kind == "key" then return value >= 0 end
    return false
end

-- What is in force for the page alone, as Settings holds it: the session and world values are overrides, put aside for the look.
local forced = {}      -- id -> the value this module has put in force over the page's
local function page(id)
    ready()
    local full = PREFIX .. id
    local held = forced[id]
    if held == nil then return Settings.get(full) end
    Settings.override(full, nil)
    local value = Settings.get(full)
    Settings.override(full, held)
    return value
end

-- Puts the layers in force: this session's value, else this world's, else the page's (no override).
local function force(id)
    local s = Options.byId[id]
    if not s or not layered(s) then return end
    ready()
    local value = Options.session[id]
    if value == nil and not s.everywhere then value = Options.world[id] end
    if value ~= nil and not Options.valid(s, value) then value = nil end
    Settings.override(PREFIX .. id, value)
    forced[id] = value
end

function Options.allowed(id)
    local s = Options.byId[id]
    if s and s.allowed then return s.allowed() end
    return true
end

-- Where the value in force comes from: "session", "world", "page" (changed on the Mod Options page) or "default".
function Options.source(id)
    local s = Options.byId[id]
    if s and layered(s) and Options.session[id] ~= nil then return "session" end
    if s and not s.everywhere and Options.world[id] ~= nil then return "world" end
    local value = page(id)
    if s and value ~= nil and value ~= s.default then return "page" end
    return "default"
end

function Options.get(id)
    local s = Options.byId[id]
    if not s then return nil end
    if s.allowed and not s.allowed() then return s.default end
    ready()
    local value = Settings.get(PREFIX .. id)
    if value == nil then return s.default end
    return value
end

-- `scope` "session" keeps the value for this session only; "world" for this world only (and replaces this session's
-- own value); otherwise it goes on the page, for every world (and replaces this world's and this session's own values).
-- Returns false, and why, when it is refused: a value
-- that is not one the setting can hold, or one that is not the default where the setting is not allowed (the
-- server does not allow revealing the map: Options.get ignores a stored value there, so keeping one would only say
-- it took). The default itself is always accepted, so a value kept before the server changed can be cleared.
function Options.set(id, value, scope)
    local s = Options.byId[id]
    if not s then return false end
    value = named(s, value)
    if not Options.valid(s, value) then return false end
    if s.allowed and value ~= s.default then
        local ok, why = s.allowed()
        if not ok then
            log:event("options.refused", { what = "setting refused", id = id, value = value, why = why or "not allowed", scope = scope or "page" })
            return false, why or "not allowed"
        end
    end
    if scope == "session" then
        if not layered(s) then return false, "not for a session" end
        Options.session[id] = value
        force(id)
        Options.changed(id)
        return true
    end
    if scope == "world" and not s.everywhere then
        Options.world[id] = value
        if not Options.saveWorld() then
            -- What the file holds now is what a later session reads (Store.save may have written one copy before failing),
            -- so it is read again rather than guessed; the session's own value is kept.
            Options.rereadWorld()
            Options.changed(id)
            return false, "not saved"
        end
        Options.session[id] = nil
        force(id)
    else
        if Options.world[id] ~= nil then
            Options.world[id] = nil
            if not Options.saveWorld() then
                Options.rereadWorld()
                Options.changed(id)
                log:event("options.refused", { what = "setting refused", id = id, value = value, why = "this world's own value could not be taken out: its file was not saved", scope = "page" })
                return false, "not saved"
            end
        end
        Options.session[id] = nil
        force(id)
        ready()
        Settings.set(PREFIX .. id, value)
    end
    Options.changed(id)
    return true
end

-- The layer a change made from a setting's own menu goes to: the one its value comes from.
function Options.scope(id)
    local source = Options.source(id)
    return (source == "world" or source == "session") and source or nil
end

function Options.toggle(id) return Options.set(id, not Options.get(id), Options.scope(id)) end

-- Back to the default, here and on the page.
-- A value kept for this world (or this session) goes back to the default there only.
function Options.reset(id)
    local s = Options.byId[id]
    if not s then return false end
    return Options.set(id, s.default, Options.scope(id))
end

-- This session follows the world's or the page's value again.
function Options.unsetSession(id)
    if Options.session[id] == nil then return true end
    Options.session[id] = nil
    force(id)
    Options.changed(id)
    return true
end

-- This world follows the shared value again.
function Options.unsetWorld(id)
    local before = Options.world[id]
    if before == nil then return true end
    Options.world[id] = nil
    if not Options.saveWorld() then
        Options.rereadWorld()
        Options.changed(id)
        return false, "not saved"
    end
    force(id)
    Options.changed(id)
    return true
end

-- All or nothing: this world's own values are taken out first, and if its file cannot be saved nothing
-- else is reset (the page, the session, the undo), and false is returned.
function Options.resetAll()
    -- Before a world is loaded (the main menu's Mod Options) there is no world's file to write.
    if Options.worldLoaded then
        Options.world = {}
        if not Options.saveWorld() then
            Options.rereadWorld()
            log:error("options.resetFailed", { what = "settings not reset: this world's settings file was not saved, so nothing was reset" })
            return false
        end
    else
        Options.world = {}
    end
    Options.session = {}
    Options.lastApplied = nil
    Options.profilesVersion = Options.profilesVersion + 1
    ready()
    for _, s in ipairs(schema) do
        if s.kind ~= "button" then
            force(s.id)
            Settings.set(PREFIX .. s.id, s.default, { save = false })
        end
    end
    Settings.save()
    for _, s in ipairs(schema) do
        if s.kind ~= "button" then Options.changed(s.id) end
    end
    log:event("options.reset", { what = "settings reset", world = Options.worldLoaded })
    return true
end

-- This world's own values as its file holds them.
function Options.rereadWorld()
    Options.world = {}
    local rows = Files.load("settings", function(row) return type(row) == "table" and row or nil end)
    for _, row in ipairs(rows or {}) do
        local s = type(row.id) == "string" and Options.byId[row.id]
        if s and layered(s) and not s.everywhere and Options.valid(s, row.value) then Options.world[row.id] = row.value end
    end
    for _, s in ipairs(schema) do force(s.id) end
end

-- This world's own values, kept with the rest of what is remembered about it. `world` names the
-- game's world: another world is another session, so what this session kept is gone (the game also
-- loads its Lua afresh on the way back to the main menu). The same world loaded again (Start over
-- begins a new history in it) keeps the session, but not the undo of a profile applied to the world's
-- old values.
function Options.loadWorld(world)
    if world == nil or world ~= Options.sessionWorld then Options.session, Options.lastApplied = {}, nil
    elseif Options.lastApplied and Options.lastApplied.scope == "world" then Options.lastApplied = nil end
    Options.sessionWorld = world
    Options.profilesVersion = Options.profilesVersion + 1
    Options.rereadWorld()
    Options.worldLoaded = true
    for _, s in ipairs(schema) do
        if s.kind ~= "button" then Options.changed(s.id) end
    end
end

function Options.saveWorld()
    if not Options.worldLoaded then return false end
    local rows = {}
    for _, s in ipairs(schema) do
        if Options.world[s.id] ~= nil then rows[#rows + 1] = { id = s.id, value = Options.world[s.id] } end
    end
    return Files.save("settings", rows)
end

-- Profiles -------------------------------------------------------------------------------------

Options.PROFILES = "shared/profiles"
Options.PROFILES_FORMAT = 1
Options.MOST_PROFILES = 50
Options.LONGEST_NAME = 40

-- A name as it is kept: trimmed, not empty, not too long. nil and why otherwise.
function Options.profileName(name)
    if type(name) ~= "string" then return nil, "no name" end
    name = string.gsub(string.gsub(name, "^%s+", ""), "%s+$", "")
    if name == "" then return nil, "no name" end
    if #name > Options.LONGEST_NAME then return nil, "too long" end
    return name
end

function Options.findProfile(name)
    local wanted = string.lower(name or "")
    for _, p in ipairs(Options.profiles) do if string.lower(p.name) == wanted then return p end end
    return nil
end

-- Each profile in memory has a number of its own (not saved), so the undo follows it through a rename
-- and a new profile given an old name is not taken for the one that was applied.
local uids = 0
local function stamp(p) uids = uids + 1 p.uid = uids return p end

local function held(profile)
    for i, p in ipairs(Options.profiles) do if p == profile then return i end end
    return nil
end

-- The values in force now, of every setting a profile carries. A setting the server does not allow
-- here is left out: its value in force is the default only because it is not allowed, not a choice.
function Options.current()
    local values = {}
    for _, s in ipairs(schema) do
        if layered(s) and not (s.allowed and not s.allowed()) then values[s.id] = Options.get(s.id) end
    end
    return values
end

-- The profiles file: a row saying its format, profile rows, and rows this version does not read (a
-- newer version's, or edited by hand), which are kept as they are and written back with the rest.
-- Lines that cannot be read at all are set aside by the core Store before anything is written over them, and
-- if that fails nothing is written. A file of a newer format is only read.
function Options.loadProfiles()
    local rows, damaged = Files.load(Options.PROFILES, function(row) return type(row) == "table" and row or nil end)
    Options.profiles, Options.profileRows, Options.profilesNewer = {}, {}, false
    for _, row in ipairs(rows or {}) do
        local name = row.t == "profile" and Options.profileName(row.name)
        if row.t == "format" then
            if type(row.format) ~= "number" or row.format > Options.PROFILES_FORMAT then Options.profilesNewer = true end
        elseif name and type(row.values) == "table" and #Options.profiles < Options.MOST_PROFILES then
            Options.profiles[#Options.profiles + 1] = stamp({ name = name, values = row.values, at = type(row.at) == "number" and row.at or nil, row = row })
        else
            Options.profileRows[#Options.profileRows + 1] = row
        end
    end
    Options.profilesLoaded = true
    Options.profilesVersion = Options.profilesVersion + 1
    log:event("options.profiles.read", { profiles = #Options.profiles, kept = #Options.profileRows, damaged = damaged or false,
        file = rows ~= nil, newer = Options.profilesNewer })
end

-- A profile as a row: the fields of the row it was read from that this version does not know (a newer version's) kept as
-- they were, under the name, values and date it has now.
local function profileRow(p)
    local row = {}
    for k, v in pairs(p.row or {}) do row[k] = v end
    row.t, row.name, row.values, row.at = "profile", p.name, p.values, p.at
    return row
end

-- Saves the profiles: true, or false and why. When the save fails, the Store may still have written one whole copy (the
-- one it writes first), which is the one a later read takes, so the profiles are read back from the file: what is in
-- memory is then what the file says, whether or not the change took, never a guess that it did not.
local function saveProfiles()
    if Options.profilesNewer then return false, "newer" end
    local rows = { { t = "format", format = Options.PROFILES_FORMAT } }
    for _, p in ipairs(Options.profiles) do rows[#rows + 1] = profileRow(p) end
    for _, row in ipairs(Options.profileRows) do rows[#rows + 1] = row end
    Options.profilesVersion = Options.profilesVersion + 1
    if Files.save(Options.PROFILES, rows) then return true end
    -- Read back, a profile keeps the number it had (so the undo still finds it), matched by name: those in memory, and the
    -- one last applied if it is no longer among them (a deletion that may not have reached the file).
    local uidOf = {}
    for _, p in ipairs(Options.profiles) do uidOf[string.lower(p.name)] = p.uid end
    local last = Options.lastApplied
    if last and last.uid and not uidOf[string.lower(last.name)] then
        local present = false
        for _, p in ipairs(Options.profiles) do if p.uid == last.uid then present = true end end
        if not present then uidOf[string.lower(last.name)] = last.uid end
    end
    Options.loadProfiles()
    for _, p in ipairs(Options.profiles) do p.uid = uidOf[string.lower(p.name)] or p.uid end
    return false, "not saved"
end

local function refuse(what, why, extra)
    local entry = { what = what, refused = why }
    -- `extra` is often not passed, and the game's Lua can leave a stale value in a parameter not passed.
    if type(extra) == "table" then for k, v in pairs(extra) do entry[k] = v end end
    log:event("options.refused", entry)
    return nil, why
end

-- Saves the values in force as a profile. One of the same name is replaced only when `replace`
-- says so. Returns the profile, or nil and why ("still loading", "newer", "no name", "too long",
-- "taken", "too many", "not saved"); nothing is changed when it is refused.
function Options.saveProfile(name, replace)
    if not Options.profilesLoaded then return refuse("profile not saved", "still loading") end
    if Options.profilesNewer then return refuse("profile not saved", "newer") end
    local clean, why = Options.profileName(name)
    if not clean then return refuse("profile not saved", why) end
    local there = Options.findProfile(clean)
    if there and not replace then return refuse("profile not saved", "taken", { name = clean }) end
    if not there and #Options.profiles >= Options.MOST_PROFILES then return refuse("profile not saved", "too many", { name = clean }) end
    local profile = { name = clean, values = Options.current(), at = getTimestamp() }
    if there then
        -- What cannot be read here is kept as the profile had it: a setting the server does not allow
        -- here, and one this version does not know.
        for id, value in pairs(there.values) do
            local st = type(id) == "string" and Options.byId[id]
            if not st or (st.allowed and not st.allowed()) then profile.values[id] = value end
        end
        there.values, there.at, there.name = profile.values, profile.at, clean
        profile = there
    else Options.profiles[#Options.profiles + 1] = stamp(profile) end
    local ok, failed = saveProfiles()
    if not ok then return refuse("profile not saved", failed, { name = clean }) end
    local n = 0
    for _ in pairs(profile.values) do n = n + 1 end
    log:event("options.profile.saved", { name = clean, replaced = there ~= nil, settings = n })
    return profile
end

function Options.renameProfile(profile, name)
    if Options.profilesNewer then return refuse("profile not renamed", "newer", { name = profile.name }) end
    if not held(profile) then return refuse("profile not renamed", "not there", { name = profile.name }) end
    local clean, why = Options.profileName(name)
    if not clean then return refuse("profile not renamed", why) end
    local there = Options.findProfile(clean)
    if there and there ~= profile then return refuse("profile not renamed", "taken", { name = clean }) end
    local before = profile.name
    profile.name = clean
    local ok, failed = saveProfiles()
    if not ok then return refuse("profile not renamed", failed, { from = before, to = clean }) end
    -- The undo is said by the profile's name now (lab batch 13: it said the old one).
    if Options.lastApplied and Options.lastApplied.uid == profile.uid then Options.lastApplied.name = clean end
    log:event("options.profile.renamed", { from = before, to = clean })
    return true
end

function Options.deleteProfile(profile)
    if Options.profilesNewer then return refuse("profile not deleted", "newer", { name = profile.name }) end
    local i = held(profile)
    if not i then return refuse("profile not deleted", "not there", { name = profile.name }) end
    table.remove(Options.profiles, i)
    local ok, failed = saveProfiles()
    if not ok then return refuse("profile not deleted", failed, { name = profile.name }) end
    log:event("options.profile.deleted", { name = profile.name })
    return true
end

-- What the page holds for a setting, as Options.get would take it.
local function pageOr(s)
    local v = page(s.id)
    if v == nil or not Options.valid(s, v) then return s.default end
    return v
end

-- What a layer shows for a setting before anything closer: the value it would put in force.
local function layerShows(scope, s)
    if scope == "session" then return Options.get(s.id) end
    if scope == "world" and Options.world[s.id] ~= nil then return Options.world[s.id] end
    return pageOr(s)
end

-- What applying a profile to a layer ("session", "world" or "page") would do, before anything is
-- done. Only values that differ from what the layer shows are written, so a setting the profile
-- agrees with keeps following the layer it follows now. `apply` the values written ({ id, value }),
-- `changes` those whose value in force changes ({ id, from, to }), `held` those written but still
-- overridden by a closer layer ({ id, by, from, to }; together the two are everything written),
-- `flagged` the values that are not applied and why ({ id, value, why }: "unknown" setting, "key",
-- "invalid" for this setting, "everywhere" (a setting with no value per world), or "not allowed"
-- here by the server, whatever the value), and `absent` the settings the profile says nothing of,
-- which stay as they are. A value that cannot be honoured is kept in the profile and flagged, never
-- swapped for one close to it.
function Options.profilePlan(profile, scope)
    local plan = { apply = {}, changes = {}, held = {}, flagged = {}, absent = {} }
    local values = profile.values
    for _, s in ipairs(schema) do
        local value = values[s.id]
        if s.kind == "button" then
            -- Nothing to carry.
        elseif value == nil then
            if layered(s) then plan.absent[#plan.absent + 1] = s.id end
        elseif not layered(s) then plan.flagged[#plan.flagged + 1] = { id = s.id, value = value, why = "key" }
        elseif not Options.valid(s, value) then plan.flagged[#plan.flagged + 1] = { id = s.id, value = value, why = "invalid" }
        elseif scope == "world" and s.everywhere then plan.flagged[#plan.flagged + 1] = { id = s.id, value = value, why = "everywhere" }
        elseif s.allowed and not s.allowed() then plan.flagged[#plan.flagged + 1] = { id = s.id, value = value, why = "not allowed" }
        else
            local shows = layerShows(scope, s)
            if value ~= shows then
                plan.apply[#plan.apply + 1] = { id = s.id, value = value }
                local by = nil
                if scope ~= "session" and Options.session[s.id] ~= nil then by = "session"
                elseif scope == "page" and not s.everywhere and Options.world[s.id] ~= nil then by = "world" end
                if by then plan.held[#plan.held + 1] = { id = s.id, by = by, from = shows, to = value }
                else plan.changes[#plan.changes + 1] = { id = s.id, from = Options.get(s.id), to = value } end
            end
        end
    end
    local unknown = {}
    for id in pairs(values) do if type(id) ~= "string" or not Options.byId[id] then unknown[#unknown + 1] = tostring(id) end end
    Sort.sort(unknown, function(a, b) return a < b end, nil)
    for _, id in ipairs(unknown) do plan.flagged[#plan.flagged + 1] = { id = id, value = values[id], why = "unknown" } end
    return plan
end

-- A plan in one line, to tell whether what would be done is still what the player was shown.
function Options.planKey(plan)
    local parts = {}
    for _, e in ipairs(plan.apply) do parts[#parts + 1] = e.id .. "=" .. tostring(e.value) end
    for _, c in ipairs(plan.changes) do parts[#parts + 1] = "c:" .. c.id .. ":" .. tostring(c.from) .. ">" .. tostring(c.to) end
    for _, h in ipairs(plan.held) do parts[#parts + 1] = "h:" .. h.id .. ":" .. h.by .. ":" .. tostring(h.from) .. ">" .. tostring(h.to) end
    for _, f in ipairs(plan.flagged) do parts[#parts + 1] = "f:" .. f.id .. ":" .. f.why end
    return table.concat(parts, ",")
end

-- The value a layer holds for a setting (nil where it holds none).
local function layerValue(scope, id)
    if scope == "session" then return Options.session[id] end
    if scope == "world" then return Options.world[id] end
    return page(id)
end

-- Writes values into a layer: { { id, value } }. A nil value takes the setting out of the
-- session or world layer. All or nothing: when the world file is not saved, its values are read
-- back from the file (a copy may have been written before the save failed).
local function writeLayer(scope, entries)
    if scope == "session" then
        for _, e in ipairs(entries) do Options.session[e.id] = e.value end
    elseif scope == "world" then
        for _, e in ipairs(entries) do Options.world[e.id] = e.value end
        if not Options.saveWorld() then
            Options.rereadWorld()
            for _, e in ipairs(entries) do Options.changed(e.id) end
            return false, "world not saved"
        end
    else
        ready()
        for _, e in ipairs(entries) do
            if e.value ~= nil then Settings.set(PREFIX .. e.id, e.value, { save = false }) end
        end
        Settings.save()
    end
    for _, e in ipairs(entries) do
        force(e.id)
        Options.changed(e.id)
    end
    return true
end

local function described(list, from, to)
    local out = {}
    for i, e in ipairs(list) do out[i] = string.format("%s=%s>%s", e.id, tostring(e[from]), tostring(e[to])) end
    return table.concat(out, " ")
end

-- Applies a profile to a layer, as `profilePlan` says, and keeps what the layer held before so it
-- can be undone. `shown`, the planKey of the plan the player was shown, refuses ("changed") when
-- what would be done now is not that. Returns the plan, or nil and why.
function Options.applyProfile(profile, scope, shown)
    if scope ~= "session" and scope ~= "world" then scope = "page" end
    if scope == "world" and not Options.worldLoaded then return refuse("profile not applied", "world loading", { name = profile.name, scope = scope }) end
    local plan = Options.profilePlan(profile, scope)
    if shown and Options.planKey(plan) ~= shown then return refuse("profile not applied", "changed", { name = profile.name, scope = scope }) end
    local before = {}
    for i, e in ipairs(plan.apply) do before[i] = { id = e.id, value = layerValue(scope, e.id), applied = e.value } end
    local ok, why = writeLayer(scope, plan.apply)
    -- A world save that failed may still have left the values in the copy read back: what landed can be undone.
    local landed = before
    if not ok then
        landed = {}
        if scope == "world" then for _, b in ipairs(before) do if Options.world[b.id] == b.applied then landed[#landed + 1] = b end end end
    end
    log:event("options.profile.applied", { name = profile.name, scope = scope, ok = ok, why = why,
        changed = described(plan.changes, "from", "to"), held = described(plan.held, "from", "to"), flagged = #plan.flagged, absent = #plan.absent,
        landed = not ok and #landed or nil })
    if ok or #landed > 0 then
        Options.applied = (Options.applied or 0) + 1
        Options.lastApplied = { name = profile.name, uid = profile.uid, scope = scope, before = landed, serial = Options.applied }
        Options.profilesVersion = Options.profilesVersion + 1
    end
    if not ok then return nil, why end
    return plan
end

-- What undoing the last profile would do: `restore` the settings put back ({ id, from, to }, in the
-- layer it went to) and `kept` those changed again since (the layer no longer holds what the
-- profile wrote), which undo leaves as they are. nil when there is nothing to undo.
function Options.undoPlan()
    local last = Options.lastApplied
    if not last then return nil end
    local plan = { name = last.name, scope = last.scope, serial = last.serial, restore = {}, kept = {} }
    for _, b in ipairs(last.before) do
        if layerValue(last.scope, b.id) == b.applied then
            -- `after`, the value in force once it is put back: where the layer held nothing before, the one under it.
            local s, after = Options.byId[b.id], b.value
            if after == nil and s then
                -- Written out in full: a world value of false must not fall through an and/or to the page's.
                if last.scope == "session" and not s.everywhere and Options.world[b.id] ~= nil then after = Options.world[b.id] else after = pageOr(s) end
            end
            plan.restore[#plan.restore + 1] = { id = b.id, value = b.value, from = b.applied, to = b.value, after = after }
        else plan.kept[#plan.kept + 1] = { id = b.id } end
    end
    return plan
end

-- An undo plan in one line, to tell whether what would be undone is still what the player was shown.
function Options.undoKey(plan)
    local parts = { plan.name, plan.scope, tostring(plan.serial) }
    for _, r in ipairs(plan.restore) do parts[#parts + 1] = r.id .. ":" .. tostring(r.from) .. ">" .. tostring(r.to) end
    for _, k in ipairs(plan.kept) do parts[#parts + 1] = "k:" .. k.id end
    return table.concat(parts, ",")
end

-- Puts back what the last profile applied had written over, in the layer it went to, except what was
-- changed again since. `shown`, the undoKey of the plan the player was shown, refuses ("changed") when
-- what would be undone now is not that (another profile applied since, a setting changed again). A world
-- loaded since forgets it (loadWorld).
function Options.undoProfile(shown)
    local plan = Options.undoPlan()
    if not plan then return refuse("profile not undone", "nothing to undo") end
    if shown and Options.undoKey(plan) ~= shown then return refuse("profile not undone", "changed", { name = plan.name }) end
    local ok, why = writeLayer(plan.scope, plan.restore)
    log:event("options.profile.undone", { name = plan.name, scope = plan.scope, ok = ok, why = why,
        restored = described(plan.restore, "from", "to"), kept = #plan.kept })
    if not ok then return nil, why end
    Options.lastApplied = nil
    Options.profilesVersion = Options.profilesVersion + 1
    return plan
end

-- Profiles as rows of a file to keep or take to another computer: settings only, nothing of what
-- was seen or saved in any world.
Options.EXPORT_KIND = "Second Nature map settings profiles"
-- `withDates`: the date each was saved goes too (the player chooses; Game.exportProfiles asks).
-- Returns the rows and, for the log, what of the profiles as kept they leave out, counted apart: `settings`, values that are
-- not a number, a choice of a combo or yes/no (or not under a name); `fields`, fields of a row this version does not read; `dates`, the dates of
-- profiles that have one, when the dates were not chosen.
function Options.exportRowsCounted(withDates)
    local rows, left = { { kind = Options.EXPORT_KIND, format = 1 } }, { settings = 0, fields = 0, dates = 0 }
    for _, p in ipairs(Options.profiles) do
        local values = {}
        for k, v in pairs(p.values) do
            -- A text goes only as the name of a choice of a combo this version has (a combo's value is its choice's name): any other
            -- text under an id could be anything the file's author put there.
            local combo = type(k) == "string" and Options.byId[k]
            local text = type(v) == "string" and combo and combo.kind == "combo" and Options.valid(combo, v)
            if type(k) == "string" and (type(v) == "number" or type(v) == "boolean" or text) then values[k] = v else left.settings = left.settings + 1 end
        end
        for k in pairs(p.row or {}) do if k ~= "t" and k ~= "name" and k ~= "values" and k ~= "at" then left.fields = left.fields + 1 end end
        if withDates ~= true and p.at ~= nil then left.dates = left.dates + 1 end
        rows[#rows + 1] = { t = "profile", name = p.name, values = values, at = withDates == true and p.at or nil }
    end
    return rows, left
end
function Options.exportRows(withDates) return (Options.exportRowsCounted(withDates)) end

-- What importing rows would do: { add = { profile }, renamed = n, bad = n, over = n } or nil and why
-- ("not ours", "newer"). A profile whose name is taken comes in under the name with " (2)", " (3)"...
-- added, never over the one there; past the most profiles the rest are counted in `over`.
function Options.importPlan(rows, unreadable)
    local head = rows[1]
    if type(head) ~= "table" or head.kind ~= Options.EXPORT_KIND then return nil, "not ours" end
    if type(head.format) ~= "number" or head.format > 1 then return nil, "newer" end
    local plan, taken = { add = {}, renamed = 0, bad = unreadable or 0, over = 0, rows = rows, unreadable = unreadable }, {}
    for _, p in ipairs(Options.profiles) do taken[string.lower(p.name)] = true end
    for i = 2, #rows do
        local row = rows[i]
        local name = type(row) == "table" and row.t == "profile" and Options.profileName(row.name)
        if not name or type(row.values) ~= "table" then plan.bad = plan.bad + 1
        elseif #Options.profiles + #plan.add >= Options.MOST_PROFILES then plan.over = plan.over + 1
        else
            local final, n = name, 1
            while taken[string.lower(final)] do
                n = n + 1
                local suffix = " (" .. n .. ")"
                final = string.sub(name, 1, Options.LONGEST_NAME - #suffix) .. suffix
            end
            if final ~= name then plan.renamed = plan.renamed + 1 end
            taken[string.lower(final)] = true
            plan.add[#plan.add + 1] = { name = final, values = row.values, at = type(row.at) == "number" and row.at or nil, row = row }
        end
    end
    return plan
end

local function importKey(plan)
    local names = {}
    for i, p in ipairs(plan.add) do names[i] = p.name end
    return table.concat(names, "\n") .. "|" .. plan.bad .. "|" .. plan.over
end

-- Adds what an import plan says, if it is still what it says (profiles saved or renamed while the
-- question was open would change the names or the count): true, or false and why.
function Options.importApply(plan)
    if Options.profilesNewer then return refuse("profiles not imported", "newer") end
    local now = Options.importPlan(plan.rows or {}, plan.unreadable)
    if not now or importKey(now) ~= importKey(plan) then return refuse("profiles not imported", "changed") end
    for _, p in ipairs(now.add) do Options.profiles[#Options.profiles + 1] = stamp(p) end
    local ok, failed = saveProfiles()
    if not ok then return refuse("profiles not imported", failed) end
    log:event("options.profiles.imported", { added = #now.add, renamed = now.renamed, bad = now.bad, over = now.over })
    return true
end

-- Things that follow a setting the moment it changes.
Options.watchers = {}
local seen = {}   -- id -> the value last told to the watchers
function Options.changed(id)
    local s = Options.byId[id]
    if s and s.kind ~= "button" then seen[id] = Options.get(id) end
    for _, fn in ipairs(Options.watchers) do
        local ok, problem = pcall(fn, id)
        if not ok then log:error("options.watcher", { what = "follow a setting", id = id, problem = tostring(problem) }) end
    end
end

-- A watcher is put in once (a world started again puts it in again), and taken out when the module is switched off.
function Options.watch(fn)
    for _, known in ipairs(Options.watchers) do if known == fn then return fn end end
    Options.watchers[#Options.watchers + 1] = fn
    return fn
end
function Options.unwatch(fn)
    for i = #Options.watchers, 1, -1 do
        if Options.watchers[i] == fn then table.remove(Options.watchers, i) end
    end
end

-- The player changes a setting on the Mod Options page itself, which tells no one: a few times a second the values in force
-- are looked at and the watchers told of what differs from what they were last told. The first look only notes the values.
local timer, noted = nil, false
function Options.poll()
    timer = timer or Clock.every(250)
    if not timer:due() then return end
    local first = not noted
    noted = true
    for _, s in ipairs(schema) do
        if s.kind ~= "button" then
            local value = Options.get(s.id)
            if first then seen[s.id] = value
            elseif seen[s.id] ~= value then Options.changed(s.id) end
        end
    end
end

-- What a value looks like in a menu or a result.
function Options.text(id, value)
    local s = Options.byId[id]
    if value == nil then value = Options.get(id) end
    if s.kind == "tick" then return require("SecondNature/Map/Words").t(value and "on" or "off") end
    if s.kind == "combo" then
        value = named(s, value)
        for _, choice in ipairs(s.choices) do if choice.name == value then return choice.label end end
        return tostring(value)
    end
    if s.kind == "key" then
        if value == 0 then return require("SecondNature/Map/Words").t("off") end
        return Keyboard.getKeyName(value)
    end
    return tostring(value)
end

return Options
