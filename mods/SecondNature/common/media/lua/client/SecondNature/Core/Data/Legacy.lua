-- Carries the former mods' data over, once per item, and is the one place their names appear (Legacy/Former holds them).
-- It never deletes or changes a former file. What it copied is recorded in `legacy` (Data/Store: Zomboid/Lua/SecondNature/
-- legacy.a.txt and .b.txt) AFTER the new copy is written, so nothing is copied twice and an interrupted copy is retried.
-- An item whose new copy already exists (the player used the new version first) is recorded without copying.
--
--   Legacy.snapshot()           at file load, before anything else: the former Mod Options pages' lines of ModOptions.ini and
--                               the former LootBox key bindings go into Zomboid/Lua/SecondNature/legacy-options.txt, once
--                               (the game rewrites ModOptions.ini, and its key file, without line breaks between the lines of
--                               pages it does not know the moment its options screen saves). Settings migrate from it.
--   Legacy.conflict(module)     the former mod's id while that mod is enabled (the module stays off, nothing of it is
--                               migrated); nil otherwise. Autopilot's former id was this mod's own: never a conflict.
--   Legacy.machine()            files that need no key (Autopilot's rejoin, window geometry ...): at OnGameBoot
--   Legacy.settings()           at a world's start: each former page's values to the new option ids, combos by label,
--                               key bindings included. Skips an option that is not on the page yet (its module has not
--                               landed) and one the player has already changed on the new page. Also hands KnoxAtlas's
--                               former single player world id to Data/Owner.
--   Legacy.character(c)         once the character's identity is settled (call until it says true): Autopilot's saved values and
--                               opened-door ledger, re-keyed from the former owner string to the Owner keys, and the
--                               former mod data keys
--   Legacy.world()              files that need the world key (a module registers them)
--   Legacy.register(module, id, import)
--                               what to do with a former file of Former.files[module]: `import(former, ctx)` with
--                               `former = { path, lines(suffix) }` and `ctx = { world, character, characterKey, playerKey }`,
--                               returning true once the new copy is written (false or nil: tried again later). Logistics,
--                               Defense and Map register theirs when they move onto the core.
local Store = require "SecondNature/Core/Data/Store"
local Owner = require "SecondNature/Core/Data/Owner"
local State = require "SecondNature/Core/Data/State"
local Settings = require "SecondNature/Core/Data/Settings"
local Former = require "SecondNature/Core/Data/Legacy/Former"
local Log = require "SecondNature/Core/Runtime/Log"
local Safe = require "SecondNature/Core/Lang/Safe"
local Num = require "SecondNature/Core/Lang/Num"

local Legacy = { SNAPSHOT = "SecondNature/legacy-options.txt", LEDGER = "legacy" }

local HEADER, END = "SNLO|1", "#end"
local log
local function logger()
    if not log then log = Log.module("core") end
    return log
end

local items          -- the snapshot's lines, parsed; nil until taken or read
local ledger         -- id -> true; nil until read
local registered = {} -- module -> id -> import
local settled = setmetatable({}, { __mode = "k" })

-- Files ---------------------------------------------------------------------------------------------------------------

-- All the lines of a file under Zomboid/Lua/, or nil when there is none or it cannot be read.
local function linesOf(path)
    if type(getFileReader) ~= "function" then return nil end
    local ok, lines = pcall(function()
        local reader = getFileReader(path, false)
        if not reader then return nil end
        local out = {}
        for _ = 1, 100000 do
            local line = reader:readLine()
            if line == nil then break end
            out[#out + 1] = (tostring(line):gsub("\r$", ""))
        end
        reader:close()
        return out
    end)
    if ok then return lines end
    return nil
end

local function writeLines(path, lines)
    if type(getFileWriter) ~= "function" then return false end
    local ok = pcall(function()
        local writer = getFileWriter(path, true, false)
        if not writer then error("no writer") end
        writer:write(table.concat(lines, "\n") .. "\n")
        writer:close()
    end)
    if not ok then return false end
    local back = linesOf(path)
    if not back or #back ~= #lines then return false end
    for index, line in ipairs(lines) do
        if back[index] ~= line then return false end
    end
    return true
end

-- The snapshot -----------------------------------------------------------------------------------------------------------

local TYPES = { "tickbox", "slider", "keybind", "combobox", "textentry", "multipletickbox", "colorpicker" }

-- A line of a page the game did not know, as the game's save leaves it, may have the next line run on to it
-- (`...|trueslider|KnoxAtlas|...`): cut a physical line before every `<type>|`.
local function records(line)
    local cuts = {}
    for _, kind in ipairs(TYPES) do
        local from = 1
        while true do
            local at = line:find(kind .. "|", from, true)
            if not at then break end
            -- A cut only where a record is well formed: type|page|id|
            if line:sub(at):match("^%a+|[^|]+|[^|]+|") then cuts[#cuts + 1] = at end
            from = at + 1
        end
    end
    table.sort(cuts)
    local out = {}
    for index, at in ipairs(cuts) do
        if index == 1 or at ~= cuts[index - 1] then out[#out + 1] = line:sub(at, (cuts[index + 1] or #line + 1) - 1) end
    end
    return out
end

local function keyFileCodes()
    local codes = {}
    local lines = linesOf("keysB42.ini") or linesOf("keys.ini")
    for _, line in ipairs(lines or {}) do
        local name, rest = line:match("^([^=]+)=(.*)$")
        if name and Former.keyBindings[name] then
            local key = rest:match("key:(%d+)") or rest:match("^(%d+)/")
            if key then codes[name] = tonumber(key) end
        end
    end
    return codes
end

local function parse(lines)
    local out = {}
    for index = 2, #lines - 1 do
        local kind, page, id, value = lines[index]:match("^(%a+)|([^|]*)|([^|]*)|(.*)$")
        if kind then out[#out + 1] = { type = kind, page = page, id = id, value = value } end
    end
    return out
end

function Legacy.snapshot()
    if items then return true end
    local have = linesOf(Legacy.SNAPSHOT)
    if have and have[1] == HEADER and have[#have] == END then
        items = parse(have)
        return true
    end
    local lines = { HEADER }
    for _, physical in ipairs(linesOf("ModOptions.ini") or {}) do
        for _, record in ipairs(records(physical)) do
            local page = record:match("^%a+|([^|]*)|")
            if Former.pages[page] then lines[#lines + 1] = record end
        end
    end
    -- The key file is read here too: the game drops the lines of bindings it does not know when it saves it. A binding the
    -- game still knows (its mod is enabled) answers through its key API.
    local fromFile
    for _, name in ipairs(Former.keyBindingOrder) do
        local code = Safe.read(function() return Num.of(getCore():getKey(name), 0) end, 0)
        if not code or code <= 0 then
            fromFile = fromFile or keyFileCodes()
            code = fromFile[name]
        end
        if code and code > 0 then lines[#lines + 1] = "keybinding|LootBox|" .. name .. "|" .. string.format("%d", code) end
    end
    lines[#lines + 1] = END
    if not writeLines(Legacy.SNAPSHOT, lines) then
        logger():warn("legacy.snapshot.failed", {})
        items = parse(lines) -- usable this session; taken again next time
        return false
    end
    items = parse(lines)
    logger():event("legacy.snapshot", { lines = #lines - 2 })
    return true
end

-- Which former mod is enabled -----------------------------------------------------------------------------------------

function Legacy.conflict(module)
    local former = Former.mods[module]
    if not former then return nil end
    local on = Safe.read(function() return getActivatedMods():contains(former) end, false)
    if on == true then return former end
    return nil
end

-- The record --------------------------------------------------------------------------------------------------------------

local function recordOf()
    if ledger then return ledger end
    local value, info = Store.load(Legacy.LEDGER)
    if info.error or info.readOnly then return nil end
    ledger = type(value) == "table" and value or {}
    return ledger
end

-- Writes the record with `ids` added; false (and nothing remembered) when it could not be.
local function record(ids)
    local have = recordOf()
    if not have then return false end
    local next = {}
    for id in pairs(have) do next[id] = true end
    for _, id in ipairs(ids) do next[id] = true end
    if Store.save(Legacy.LEDGER, next) == true then
        ledger = next
        return true
    end
    return false
end

-- Settings ------------------------------------------------------------------------------------------------------------------

local function toNumber(text)
    local n = tonumber(text)
    return n and Num.finite(n) ~= nil and n or nil
end

local function same(a, b) return string.lower(tostring(a)) == string.lower(tostring(b)) end

-- A combo's former position to the new option's choice name.
local function comboName(newId, module, id, text)
    local index = tonumber(text)
    local spec = Former.combos[module] and Former.combos[module][id]
    if not (spec and index and index >= 1 and index == math.floor(index)) then return nil end
    if spec.tiers then
        local name = string.format("%d", index - 1)
        for _, choice in ipairs(Settings.choices(newId)) do
            if choice.name == name then return name end
        end
        return nil
    end
    local label = spec.labels[index]
    if not label then return nil end
    for _, choice in ipairs(Settings.choices(newId)) do
        if same(choice.label, label) or same(choice.name, label) then return choice.name end
    end
    return nil
end

-- The new value for one snapshot line, or nil and whether the line can never be carried.
local function converted(item, newId, module)
    local kind = item.type
    if kind == "tickbox" then
        if item.value == "true" then return true elseif item.value == "false" then return false end
    elseif kind == "slider" then
        return toNumber(item.value)
    elseif kind == "textentry" then
        if item.value ~= "" then return item.value end
    elseif kind == "keybind" or kind == "keybinding" then
        local n = toNumber(item.value)
        if n and n >= 0 and n == math.floor(n) then return n end
    elseif kind == "combobox" then
        return comboName(newId, module, item.id, item.value)
    end
    return nil
end

local function adoptWorldId()
    -- KnoxAtlas kept a single player world's id in the world's own mod data; its folders were named by it.
    local old = Safe.read(function()
        if isClient and isClient() then return nil end
        if not (ModData and ModData.exists and ModData.exists("KnoxAtlas")) then return nil end
        return ModData.get("KnoxAtlas").world
    end)
    if old ~= nil and tostring(old) ~= "" and Owner.adopt(tostring(old)) then
        logger():event("legacy.world", { id = tostring(old) })
    end
end

function Legacy.settings()
    adoptWorldId()
    if not items then Legacy.snapshot() end
    local done = recordOf()
    if not done or not items then return false end
    local fresh, changed = {}, false
    for _, item in ipairs(items) do
        local module = Former.pages[item.page]
        local ledgerId = item.type == "keybinding" and ("key:" .. item.id) or ("option:" .. item.page .. ":" .. item.id)
        local newId
        if item.type == "keybinding" then newId = Former.keyBindings[item.id]
        elseif module then newId = module .. "." .. ((Former.renames[module] or {})[item.id] or item.id) end
        local mod = newId and newId:match("^([^.]+)%.")
        if newId and not done[ledgerId] and not Legacy.conflict(mod) and Settings.get(newId) ~= nil then
            local value = converted(item, newId, mod)
            local current = Settings.get(newId)
            if value == nil then
                logger():warn("legacy.setting.skipped", { id = newId, was = item.value })
                fresh[#fresh + 1] = ledgerId
            elseif current ~= Settings.default(newId) then
                -- Already chosen on the new page: not overwritten.
                fresh[#fresh + 1] = ledgerId
            elseif current == value or Settings.set(newId, value, { save = false }) then
                changed = true
                fresh[#fresh + 1] = ledgerId
                logger():event("legacy.setting", { id = newId, value = tostring(value) })
            else
                logger():warn("legacy.setting.refused", { id = newId, value = tostring(value) })
                fresh[#fresh + 1] = ledgerId
            end
        end
    end
    if #fresh == 0 then return true end
    -- The new values are saved first; only then is the record written.
    if changed and not Settings.save() then return false end
    return record(fresh)
end

-- Files ------------------------------------------------------------------------------------------------------------------------

local function former(path)
    return { path = path, lines = function(suffix) return linesOf(path .. (suffix or "")) or {} end }
end

local function importable(module, item)
    local mine = registered[module] and registered[module][item.id]
    if mine then return mine end
    if item.to and item.read then
        return function(source)
            local value = item.read(source.lines())
            if value == nil then return true end
            local have, info = Store.load(item.to)
            if info.error or info.readOnly then return false end
            if have ~= nil then return true end -- the new version has written it already
            return Store.save(item.to, value) == true
        end
    end
    return nil
end

local function key(module, item, ctx)
    local id = "file:" .. module .. "." .. item.id
    if item.scope == "character" then id = id .. "@" .. tostring(ctx.world) .. "/" .. tostring(ctx.characterKey) end
    if item.scope == "player" then id = id .. "@" .. tostring(ctx.world) .. "/" .. tostring(ctx.playerKey) end
    return id
end

-- Every item of a scope that is not done, in the order of Former.files (modules in install order).
local ORDER = { "autopilot", "logistics", "defense", "map" }
local function run(scope, ctx)
    local done = recordOf()
    if not done then return false end
    local all = true
    for _, module in ipairs(ORDER) do
        if not Legacy.conflict(module) then
            for _, item in ipairs(Former.files[module] or {}) do
                local id = item.scope == scope and key(module, item, ctx)
                if id and not done[id] then
                    local import = importable(module, item)
                    local present
                    if import then
                        if item.always or item.path:sub(-1) == "/" then present = true else present = linesOf(item.path) ~= nil end
                    end
                    if import and present then
                        local ok, result = pcall(import, former(item.path), ctx)
                        if ok and result == true then
                            if record({ id }) then done = recordOf() else all = false end
                            logger():event("legacy.file", { id = id })
                        else
                            all = false
                            if not ok then logger():warn("legacy.file.failed", { id = id, why = tostring(result) }) end
                        end
                    end
                end
            end
        end
    end
    return all
end

function Legacy.register(module, id, import)
    registered[module] = registered[module] or {}
    registered[module][id] = import
end

function Legacy.machine() return run("machine", {}) end

function Legacy.world()
    local world = Owner.world()
    if not world then return false end
    return run("world", { world = world })
end

-- Autopilot's saved.txt: the values of this survivor's rows (or an older version's mod data) into Data/State.
local function importSaved(source, ctx)
    local character = ctx.character
    if not State.restore(character) then return false end
    local rows = Former.savedRows(source.lines(), Former.owner(character))
    local data = Safe.call(character, "getModData")
    local complete = true
    for _, old in ipairs(Former.savedKeys) do
        local name = Former.name(old)
        if State.get(character, name) == nil then
            local value = rows[old]
            if value == nil and type(data) == "table" then value = data[old] end
            if value ~= nil then
                local ok, written = State.set(character, name, value, { now = true })
                if not (ok and written) then complete = false end
            end
        end
    end
    return complete
end

local function importOpened(source, ctx)
    local ledgerOfDoors = Former.openedLedger(source.lines(), Former.owner(ctx.character))
    if #ledgerOfDoors.doors == 0 and #ledgerOfDoors.cars == 0 then return true end
    local path = "autopilot/" .. ctx.world .. "/" .. ctx.characterKey .. "/opened"
    local have, info = Store.load(path)
    if info.error or info.readOnly then return false end
    if have ~= nil then return true end
    return Store.save(path, ledgerOfDoors) == true
end

-- What the mod data kept only there (and an older Saved's adoption) moves to the new key names.
local function copyMirrorKeys(character)
    local data = Safe.call(character, "getModData")
    if type(data) ~= "table" then return end
    for _, old in ipairs(Former.mirrorKeys) do
        local new = "SecondNature" .. Former.name(old)
        if data[new] == nil and data[old] ~= nil then data[new] = data[old] end
    end
end

function Legacy.character(character)
    if character == nil then return true end
    if settled[character] then return true end
    local world, characterKey = Owner.world(), Owner.character(character)
    if not world or not characterKey then return false end
    copyMirrorKeys(character)
    local ctx = { world = world, character = character, characterKey = characterKey, playerKey = Owner.player(character) }
    registered.autopilot = registered.autopilot or {}
    registered.autopilot.saved = registered.autopilot.saved or importSaved
    registered.autopilot.opened = registered.autopilot.opened or importOpened
    local all = run("character", ctx)
    local playerAll = run("player", ctx)
    if all and playerAll then settled[character] = true end
    return all and playerAll
end

-- A fresh start, for tests: forget what this session read.
function Legacy.reset()
    items, ledger, registered = nil, nil, {}
    settled = setmetatable({}, { __mode = "k" })
end

return Legacy
