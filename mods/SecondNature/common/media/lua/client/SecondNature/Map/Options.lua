-- Every setting, described once. The game's Mod Options page is built from this list,
-- search finds the settings by name, and each can be reset, kept for one world only or
-- for this session only.
--
-- A value is looked up in layers (PRD section 13): this session's own value if the player set
-- one (never saved: it is gone when the world is left), then this world's own value, then the
-- value on the Mod Options page, then the default. Some settings are allowed only where the game
-- allows what they do (`allowed` returns false and why).
--
-- A profile is a named set of values, kept in a file every world shares, made from the values in
-- force and applied to one layer after the player has seen what it would change.
local Options = { world = {}, worldLoaded = false, session = {}, profiles = {}, profileRows = {}, profilesLoaded = false, lastApplied = nil,
    -- Moves on with every change to the profiles or to what was last applied, so what shows them is made again.
    profilesVersion = 0 }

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

-- kind = tick | slider | combo | key. Advanced ones come after the basic ones on the page.
Options.schema = {
    { id = "search", kind = "tick", default = true, group = "menus" },
    { id = "world", kind = "tick", default = true, group = "menus" },
    { id = "inventory", kind = "tick", default = true, group = "menus" },
    { id = "key", kind = "key", default = 0, group = "menus", everywhere = true },
    { id = "unexplored", kind = "tick", default = false, group = "map", allowed = revealAllowed },
    { id = "layerSaved", kind = "tick", default = true, group = "map" },
    { id = "layerBuildings", kind = "tick", default = true, group = "map" },
    { id = "layerSightings", kind = "tick", default = false, group = "map" },
    { id = "minimap", kind = "tick", default = true, group = "map" },
    { id = "hud", kind = "tick", default = true, group = "trip" },
    { id = "voice", kind = "tick", default = true, group = "trip" },
    { id = "arrive", kind = "slider", default = 15, min = 5, max = 60, step = 5, group = "trip" },
    { id = "sightings", kind = "tick", default = true, group = "trip" },
    { id = "riskMap", kind = "tick", default = true, group = "trip", advanced = true },
    { id = "remember", kind = "tick", default = true, group = "memory" },
    { id = "log", kind = "combo", default = 3, items = { "off", "normal", "detailed" }, group = "memory", everywhere = true },

    { id = "labels", kind = "tick", default = true, group = "look", advanced = true },
    { id = "pins", kind = "slider", default = 60, min = 10, max = 120, step = 10, group = "look", advanced = true },
    { id = "size", kind = "combo", default = 1, items = { "normal", "large" }, group = "look", advanced = true, everywhere = true },
    { id = "contrast", kind = "combo", default = 1, items = { "normal", "high" }, group = "look", advanced = true, everywhere = true },
    { id = "typos", kind = "tick", default = true, group = "find", advanced = true },
    { id = "results", kind = "slider", default = 60, min = 20, max = 200, step = 20, group = "find", advanced = true },
    { id = "delay", kind = "slider", default = 120, min = 50, max = 500, step = 10, group = "find", advanced = true, everywhere = true },
    { id = "reroute", kind = "slider", default = 3, min = 1, max = 10, step = 1, group = "trip", advanced = true },
    { id = "sightingLife", kind = "slider", default = 48, min = 6, max = 336, step = 6, group = "trip", advanced = true },
    { id = "journal", kind = "slider", default = 28, min = 7, max = 364, step = 7, group = "memory", advanced = true },
    { id = "containers", kind = "slider", default = 6000, min = 1000, max = 20000, step = 1000, group = "memory", advanced = true },
    { id = "vehicles", kind = "tick", default = true, group = "memory", advanced = true },
    { id = "budget", kind = "combo", default = 2, items = { "low", "normal", "high" }, group = "speed", advanced = true, everywhere = true },
}

Options.byId = {}
for _, s in ipairs(Options.schema) do Options.byId[s.id] = s end

-- Kept for the direction strip's position; not a setting on the page.
Options.hud = nil

local handle = nil

-- Is a value one this setting can hold?
function Options.valid(s, value)
    if s.kind == "tick" then return type(value) == "boolean" end
    if type(value) ~= "number" or value ~= math.floor(value) then return false end
    if s.kind == "slider" then return value >= s.min and value <= s.max and (value - s.min) % s.step == 0 end
    if s.kind == "combo" then return value >= 1 and value <= #s.items end
    return true
end

local function page(id)
    local option = handle and handle:getOption(id)
    if not option then return nil end
    if option.type == "combobox" then return option.selected end
    return option:getValue()
end

function Options.allowed(id)
    local s = Options.byId[id]
    if s and s.allowed then return s.allowed() end
    return true
end

-- A key is bound on the Mod Options page, where the game checks it against its own keys: it has
-- no session value and is in no profile.
local function layered(s) return s.kind ~= "key" end

-- Where the value in force comes from: "session", "world", "page" or "default".
function Options.source(id)
    local s = Options.byId[id]
    if s and layered(s) and Options.session[id] ~= nil then return "session" end
    if s and not s.everywhere and Options.world[id] ~= nil then return "world" end
    if page(id) ~= nil then return "page" end
    return "default"
end

function Options.get(id)
    local s = Options.byId[id]
    if not s then return nil end
    if s.allowed and not s.allowed() then return s.default end
    if layered(s) and Options.session[id] ~= nil then return Options.session[id] end
    if not s.everywhere and Options.world[id] ~= nil then return Options.world[id] end
    local value = page(id)
    -- What the page file holds is checked too: it can be edited by hand.
    if value == nil or not Options.valid(s, value) then return s.default end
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
    if not s or not Options.valid(s, value) then return false end
    if s.allowed and value ~= s.default then
        local ok, why = s.allowed()
        if not ok then
            require("SecondNature/Core/Runtime/Log").info("options", { what = "setting refused", id = id, value = value, why = why or "not allowed", scope = scope or "page" })
            return false, why or "not allowed"
        end
    end
    if scope == "session" then
        if not layered(s) then return false, "not for a session" end
        Options.session[id] = value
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
    else
        if Options.world[id] ~= nil then
            Options.world[id] = nil
            if not Options.saveWorld() then
                Options.rereadWorld()
                Options.changed(id)
                require("SecondNature/Core/Runtime/Log").info("options", { what = "setting refused", id = id, value = value, why = "this world's own value could not be taken out: its file was not saved", scope = "page" })
                return false, "not saved"
            end
        end
        Options.session[id] = nil
        local option = handle and handle:getOption(id)
        if option then
            if option.type == "combobox" then option:setValue(value) else option:setValue(value) end
            PZAPI.ModOptions:save()
        end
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
            require("SecondNature/Core/Runtime/Log").error("options", { what = "settings not reset: this world's settings file was not saved, so nothing was reset", kept = Options.world })
            return false
        end
    else
        Options.world = {}
    end
    Options.session = {}
    Options.lastApplied = nil
    Options.profilesVersion = Options.profilesVersion + 1
    for _, s in ipairs(Options.schema) do
        local option = handle and handle:getOption(s.id)
        if option then option:setValue(s.default) end
    end
    if handle then PZAPI.ModOptions:save() end
    for _, s in ipairs(Options.schema) do Options.changed(s.id) end
    require("SecondNature/Core/Runtime/Log").info("options", { what = "settings reset", page = handle ~= nil, world = Options.worldLoaded })
    return true
end

-- This world's own values as its file holds them.
function Options.rereadWorld()
    local Store = require "SecondNature/Map/Store"
    Options.world = {}
    for _, row in ipairs(Store.load("settings") or {}) do
        local s = type(row.id) == "string" and Options.byId[row.id]
        if s and not s.everywhere and Options.valid(s, row.value) then Options.world[row.id] = row.value end
    end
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
    for _, s in ipairs(Options.schema) do Options.changed(s.id) end
end

function Options.saveWorld()
    if not Options.worldLoaded then return false end
    local Store = require "SecondNature/Map/Store"
    local rows = {}
    for _, s in ipairs(Options.schema) do
        if Options.world[s.id] ~= nil then rows[#rows + 1] = { id = s.id, value = Options.world[s.id] } end
    end
    return Store.save("settings", rows)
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
    for _, s in ipairs(Options.schema) do
        if layered(s) and not (s.allowed and not s.allowed()) then values[s.id] = Options.get(s.id) end
    end
    return values
end

-- The profiles file: a row saying its format, profile rows, and rows this version does not read (a
-- newer version's, or edited by hand), which are kept as they are and written back with the rest.
-- Lines that cannot be read at all are set aside by Store before anything is written over them, and
-- if that fails nothing is written (Store.blocked). A file of a newer format is only read.
function Options.loadProfiles()
    local Store = require "SecondNature/Map/Store"
    local rows, damaged = Store.load(Options.PROFILES, function(row) return type(row) == "table" and row or nil end)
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
    require("SecondNature/Core/Runtime/Log").info("options", { what = "profiles read", profiles = #Options.profiles, kept = #Options.profileRows, damaged = damaged or false,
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

-- Saves the profiles: true, or false and why. When the save fails, Store.save may still have written one whole copy (the
-- one it writes first), which is the one a later read takes, so the profiles are read back from the file: what is in
-- memory is then what the file says, whether or not the change took, never a guess that it did not.
local function saveProfiles()
    if Options.profilesNewer then return false, "newer" end
    local Store = require "SecondNature/Map/Store"
    local rows = { { t = "format", format = Options.PROFILES_FORMAT } }
    for _, p in ipairs(Options.profiles) do rows[#rows + 1] = profileRow(p) end
    for _, row in ipairs(Options.profileRows) do rows[#rows + 1] = row end
    Options.profilesVersion = Options.profilesVersion + 1
    if Store.save(Options.PROFILES, rows) then return true end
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
    require("SecondNature/Core/Runtime/Log").info("options", entry)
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
    require("SecondNature/Core/Runtime/Log").info("options", { what = "profile saved", name = clean, replaced = there ~= nil, settings = n })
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
    require("SecondNature/Core/Runtime/Log").info("options", { what = "profile renamed", from = before, to = clean })
    return true
end

function Options.deleteProfile(profile)
    if Options.profilesNewer then return refuse("profile not deleted", "newer", { name = profile.name }) end
    local i = held(profile)
    if not i then return refuse("profile not deleted", "not there", { name = profile.name }) end
    table.remove(Options.profiles, i)
    local ok, failed = saveProfiles()
    if not ok then return refuse("profile not deleted", failed, { name = profile.name }) end
    require("SecondNature/Core/Runtime/Log").info("options", { what = "profile deleted", name = profile.name })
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
    for _, s in ipairs(Options.schema) do
        local value = values[s.id]
        if value == nil then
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
    table.sort(unknown)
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
        if not handle then return false, "no page" end
        for _, e in ipairs(entries) do
            local option = handle:getOption(e.id)
            if option and e.value ~= nil then option:setValue(e.value) end
        end
        PZAPI.ModOptions:save()
    end
    for _, e in ipairs(entries) do Options.changed(e.id) end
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
    require("SecondNature/Core/Runtime/Log").info("options", { what = "profile applied", name = profile.name, scope = scope, ok = ok, why = why,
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
    require("SecondNature/Core/Runtime/Log").info("options", { what = "profile undone", name = plan.name, scope = plan.scope, ok = ok, why = why,
        restored = described(plan.restore, "from", "to"), kept = #plan.kept })
    if not ok then return nil, why end
    Options.lastApplied = nil
    Options.profilesVersion = Options.profilesVersion + 1
    return plan
end

-- Profiles as rows of a file to keep or take to another computer: settings only, nothing of what
-- was seen or saved in any world.
Options.EXPORT_KIND = "KnoxAtlas settings profiles"
-- `withDates`: the date each was saved goes too (the player chooses; Game.exportProfiles asks).
-- Returns the rows and, for the log, what of the profiles as kept they leave out, counted apart: `settings`, values that are
-- not a number or yes/no (or not under a name); `fields`, fields of a row this version does not read; `dates`, the dates of
-- profiles that have one, when the dates were not chosen.
function Options.exportRowsCounted(withDates)
    local rows, left = { { kind = Options.EXPORT_KIND, format = 1 } }, { settings = 0, fields = 0, dates = 0 }
    for _, p in ipairs(Options.profiles) do
        local values = {}
        for k, v in pairs(p.values) do
            if type(k) == "string" and (type(v) == "number" or type(v) == "boolean") then values[k] = v else left.settings = left.settings + 1 end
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
    require("SecondNature/Core/Runtime/Log").info("options", { what = "profiles imported", added = #now.add, renamed = now.renamed, bad = now.bad, over = now.over })
    return true
end

-- Things that follow a setting the moment it changes.
Options.watchers = {}
function Options.changed(id)
    for _, fn in ipairs(Options.watchers) do
        local ok, problem = pcall(fn, id)
        if not ok then require("SecondNature/Core/Runtime/Log").error("options", { what = "follow a setting", id = id, problem = tostring(problem) }) end
    end
end

-- What a value looks like in a menu or a result.
function Options.text(id, value)
    local s = Options.byId[id]
    if value == nil then value = Options.get(id) end
    if s.kind == "tick" then return getText(value and "UI_SecondNature_map_on" or "UI_SecondNature_map_off") end
    if s.kind == "combo" then return getText("UI_SecondNature_map_opt_" .. s.id .. "_" .. s.items[value]) end
    if s.kind == "key" then return value == 0 and getText("UI_SecondNature_map_off") or Keyboard.getKeyName(value) end
    return tostring(value)
end

function Options.register()
    if handle or not (PZAPI and PZAPI.ModOptions) then return end
    handle = PZAPI.ModOptions:create("KnoxAtlas", "KnoxAtlas")
    local group = nil
    local function add(s)
        local name, tip = "UI_SecondNature_map_opt_" .. s.id, "UI_SecondNature_map_opt_" .. s.id .. "_tip"
        if s.kind == "tick" then handle:addTickBox(s.id, name, s.default, tip)
        elseif s.kind == "slider" then handle:addSlider(s.id, name, s.min, s.max, s.step, s.default, tip)
        elseif s.kind == "key" then handle:addKeyBind(s.id, name, s.default, tip)
        else
            local combo = handle:addComboBox(s.id, name, tip)
            for i, item in ipairs(s.items) do combo:addItem(name .. "_" .. item, i == s.default) end
        end
    end
    for _, advanced in ipairs({ false, true }) do
        if advanced then handle:addTitle("UI_SecondNature_map_opt_advanced") handle:addDescription("UI_SecondNature_map_opt_advanced_tip") end
        group = nil
        for _, s in ipairs(Options.schema) do
            if (s.advanced or false) == advanced then
                if s.group ~= group then
                    group = s.group
                    handle:addTitle("UI_SecondNature_map_opt_group_" .. group)
                end
                add(s)
            end
        end
    end
    handle:addTitle("UI_SecondNature_map_opt_group_data")
    handle:addButton("startOver", "UI_SecondNature_map_opt_startOver", "UI_SecondNature_map_opt_startOver_tip", function()
        local Game = require "SecondNature/Map/Game"
        if not Game.loaded then return end
        require("SecondNature/Map/UI/Ask").confirm("history.startOver", getText("UI_SecondNature_map_startOverAsk"), function() return Game.startOver() end)
    end)
    -- What the player made, in a file they can keep or take to another world.
    handle:addButton("export", "UI_SecondNature_map_opt_export", "UI_SecondNature_map_opt_export_tip", function()
        local Game = require "SecondNature/Map/Game"
        if Game.loaded then Game.exportPlaces() end
    end)
    handle:addButton("import", "UI_SecondNature_map_opt_import", "UI_SecondNature_map_opt_import_tip", function()
        local Game = require "SecondNature/Map/Game"
        if Game.loaded then Game.importPlaces() end
    end)
    -- Settings profiles: saved from the values in force, and kept in a file of their own to take elsewhere.
    handle:addButton("saveProfile", "UI_SecondNature_map_opt_saveProfile", "UI_SecondNature_map_opt_saveProfile_tip", function()
        local Game = require "SecondNature/Map/Game"
        if Game.loaded then Game.saveProfile() end
    end)
    handle:addButton("exportProfiles", "UI_SecondNature_map_opt_exportProfiles", "UI_SecondNature_map_opt_exportProfiles_tip", function()
        local Game = require "SecondNature/Map/Game"
        if Game.loaded then Game.exportProfiles() end
    end)
    handle:addButton("importProfiles", "UI_SecondNature_map_opt_importProfiles", "UI_SecondNature_map_opt_importProfiles_tip", function()
        local Game = require "SecondNature/Map/Game"
        if Game.loaded then Game.importProfiles() end
    end)
    handle:addButton("resetAll", "UI_SecondNature_map_opt_resetAll", "UI_SecondNature_map_opt_resetAll_tip", function()
        require("SecondNature/Map/UI/Ask").confirm("options.reset", getText("UI_SecondNature_map_resetAllAsk"), function()
            if Options.resetAll() then return true end
            require("SecondNature/Map/Game").tell("saveFailed")
            return false
        end)
    end)
    handle.apply = function() for _, s in ipairs(Options.schema) do Options.changed(s.id) end end
end

function Options.applyLog()
    local Log = require "SecondNature/Core/Runtime/Log"
    local level = Options.get("log")
    Log.enabled = level ~= 1
    Log.detailed = level == 3
end

table.insert(Options.watchers, function(id) if id == "log" then Options.applyLog() end end)

return Options
