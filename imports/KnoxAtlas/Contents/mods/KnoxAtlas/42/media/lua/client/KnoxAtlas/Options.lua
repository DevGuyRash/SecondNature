-- Every setting, described once. The game's Mod Options page is built from this list,
-- search finds the settings by name, and each can be reset or kept for one world only.
--
-- A value is looked up in layers: this world's own value if the player set one, then the
-- value on the Mod Options page, then the default. Some settings are allowed only where
-- the game allows what they do (`allowed` returns false and why).
local Options = { world = {}, worldLoaded = false }

local function revealAllowed()
    -- Revealing the whole map is the server's to allow. In multiplayer only where the
    -- server already makes the whole map known.
    if not isClient() then return true end
    local o = getSandboxOptions():getOptionByName("Map.MapAllKnown")
    if o and o:getValue() == true then return true end
    return false, "server"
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

-- Where the value in force comes from: "world", "page" or "default".
function Options.source(id)
    local s = Options.byId[id]
    if s and not s.everywhere and Options.world[id] ~= nil then return "world" end
    if page(id) ~= nil then return "page" end
    return "default"
end

function Options.get(id)
    local s = Options.byId[id]
    if not s then return nil end
    if s.allowed and not s.allowed() then return s.default end
    if not s.everywhere and Options.world[id] ~= nil then return Options.world[id] end
    local value = page(id)
    -- What the page file holds is checked too: it can be edited by hand.
    if value == nil or not Options.valid(s, value) then return s.default end
    return value
end

-- `scope` "world" keeps the value for this world only; otherwise it goes on the page,
-- for every world (and replaces this world's own value). Returns false, and why, when it is refused: a value
-- that is not one the setting can hold, or one that is not the default where the setting is not allowed (the
-- server does not allow revealing the map: Options.get ignores a stored value there, so keeping one would only say
-- it took). The default itself is always accepted, so a value kept before the server changed can be cleared.
function Options.set(id, value, scope)
    local s = Options.byId[id]
    if not s or not Options.valid(s, value) then return false end
    if s.allowed and value ~= s.default then
        local ok, why = s.allowed()
        if not ok then
            require("KnoxAtlas/Log").info("options", { what = "setting refused", id = id, value = value, why = why or "not allowed", scope = scope or "page" })
            return false, why or "not allowed"
        end
    end
    if scope == "world" and not s.everywhere then
        local before = Options.world[id]
        Options.world[id] = value
        if not Options.saveWorld() then
            Options.world[id] = before
            return false
        end
    else
        if Options.world[id] ~= nil then
            Options.world[id] = nil
            Options.saveWorld()
        end
        local option = handle and handle:getOption(id)
        if option then
            if option.type == "combobox" then option:setValue(value) else option:setValue(value) end
            PZAPI.ModOptions:save()
        end
    end
    Options.changed(id)
    return true
end

function Options.toggle(id) return Options.set(id, not Options.get(id), Options.source(id) == "world" and "world" or nil) end

-- Back to the default, here and on the page.
-- A value kept for this world goes back to the default for this world only.
function Options.reset(id)
    local s = Options.byId[id]
    if not s then return false end
    return Options.set(id, s.default, Options.source(id) == "world" and "world" or nil)
end

-- This world follows the shared value again.
function Options.unsetWorld(id)
    local before = Options.world[id]
    if before == nil then return true end
    Options.world[id] = nil
    if not Options.saveWorld() then
        Options.world[id] = before
        return false
    end
    Options.changed(id)
    return true
end

function Options.resetAll()
    Options.world = {}
    Options.saveWorld()
    for _, s in ipairs(Options.schema) do
        local option = handle and handle:getOption(s.id)
        if option then option:setValue(s.default) end
    end
    if handle then PZAPI.ModOptions:save() end
    for _, s in ipairs(Options.schema) do Options.changed(s.id) end
end

-- This world's own values, kept with the rest of what is remembered about it.
function Options.loadWorld()
    local Store = require "KnoxAtlas/Store"
    Options.world = {}
    for _, row in ipairs(Store.load("settings") or {}) do
        local s = type(row.id) == "string" and Options.byId[row.id]
        if s and not s.everywhere and Options.valid(s, row.value) then Options.world[row.id] = row.value end
    end
    Options.worldLoaded = true
    for _, s in ipairs(Options.schema) do Options.changed(s.id) end
end

function Options.saveWorld()
    if not Options.worldLoaded then return false end
    local Store = require "KnoxAtlas/Store"
    local rows = {}
    for _, s in ipairs(Options.schema) do
        if Options.world[s.id] ~= nil then rows[#rows + 1] = { id = s.id, value = Options.world[s.id] } end
    end
    return Store.save("settings", rows)
end

-- Things that follow a setting the moment it changes.
Options.watchers = {}
function Options.changed(id)
    for _, fn in ipairs(Options.watchers) do
        local ok, problem = pcall(fn, id)
        if not ok then require("KnoxAtlas/Log").error("options", { what = "follow a setting", id = id, problem = tostring(problem) }) end
    end
end

-- What a value looks like in a menu or a result.
function Options.text(id, value)
    local s = Options.byId[id]
    if value == nil then value = Options.get(id) end
    if s.kind == "tick" then return getText(value and "UI_KnoxAtlas_on" or "UI_KnoxAtlas_off") end
    if s.kind == "combo" then return getText("UI_KnoxAtlas_opt_" .. s.id .. "_" .. s.items[value]) end
    if s.kind == "key" then return value == 0 and getText("UI_KnoxAtlas_off") or Keyboard.getKeyName(value) end
    return tostring(value)
end

function Options.register()
    if handle or not (PZAPI and PZAPI.ModOptions) then return end
    handle = PZAPI.ModOptions:create("KnoxAtlas", "KnoxAtlas")
    local group = nil
    local function add(s)
        local name, tip = "UI_KnoxAtlas_opt_" .. s.id, "UI_KnoxAtlas_opt_" .. s.id .. "_tip"
        if s.kind == "tick" then handle:addTickBox(s.id, name, s.default, tip)
        elseif s.kind == "slider" then handle:addSlider(s.id, name, s.min, s.max, s.step, s.default, tip)
        elseif s.kind == "key" then handle:addKeyBind(s.id, name, s.default, tip)
        else
            local combo = handle:addComboBox(s.id, name, tip)
            for i, item in ipairs(s.items) do combo:addItem(name .. "_" .. item, i == s.default) end
        end
    end
    for _, advanced in ipairs({ false, true }) do
        if advanced then handle:addTitle("UI_KnoxAtlas_opt_advanced") handle:addDescription("UI_KnoxAtlas_opt_advanced_tip") end
        group = nil
        for _, s in ipairs(Options.schema) do
            if (s.advanced or false) == advanced then
                if s.group ~= group then
                    group = s.group
                    handle:addTitle("UI_KnoxAtlas_opt_group_" .. group)
                end
                add(s)
            end
        end
    end
    handle:addTitle("UI_KnoxAtlas_opt_group_data")
    handle:addButton("startOver", "UI_KnoxAtlas_opt_startOver", "UI_KnoxAtlas_opt_startOver_tip", function()
        local Game = require "KnoxAtlas/Game"
        if not Game.loaded then return end
        require("KnoxAtlas/ui/Ask").confirm("history.startOver", getText("UI_KnoxAtlas_startOverAsk"), function() return Game.startOver() end)
    end)
    -- What the player made, in a file they can keep or take to another world.
    handle:addButton("export", "UI_KnoxAtlas_opt_export", "UI_KnoxAtlas_opt_export_tip", function()
        local Game = require "KnoxAtlas/Game"
        if Game.loaded then Game.exportPlaces() end
    end)
    handle:addButton("import", "UI_KnoxAtlas_opt_import", "UI_KnoxAtlas_opt_import_tip", function()
        local Game = require "KnoxAtlas/Game"
        if Game.loaded then Game.importPlaces() end
    end)
    handle:addButton("resetAll", "UI_KnoxAtlas_opt_resetAll", "UI_KnoxAtlas_opt_resetAll_tip", function()
        require("KnoxAtlas/ui/Ask").confirm("options.reset", getText("UI_KnoxAtlas_resetAllAsk"), function() Options.resetAll() end)
    end)
    handle.apply = function() for _, s in ipairs(Options.schema) do Options.changed(s.id) end end
end

function Options.applyLog()
    local Log = require "KnoxAtlas/Log"
    local level = Options.get("log")
    Log.enabled = level ~= 1
    Log.detailed = level == 3
end

table.insert(Options.watchers, function(id) if id == "log" then Options.applyLog() end end)

return Options
