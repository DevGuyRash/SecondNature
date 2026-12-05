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

local recordOf
local ours = {}      -- option id -> the value this copy put in memory (an unsaved one is not the player's choice)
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

-- A binding of the game's key file, whole: `{ key, alt, shift, ctrl, altKey }`. The file has `Name=key:NN;altCode:NN;shift:true;
-- ctrl:true;alt:true` (only what is set), or the older `Name=key/alt`. A key of 0 is a real value: the player unbound it.
local function keyFileBindings()
    local out = {}
    local lines = linesOf("keysB42.ini") or linesOf("keys.ini")
    for _, line in ipairs(lines or {}) do
        local name, rest = line:match("^([^=]+)=(.*)$")
        if name and Former.keyBindings[name] then
            local key = rest:match("key:(%d+)")
            local alt = rest:match("altCode:(%d+)")
            if not key then key, alt = rest:match("^(%d+)/?(%d*)") end
            if key then
                out[name] = { key = tonumber(key), alt = tonumber(alt) or 0, shift = rest:find("shift:true", 1, true) ~= nil,
                    ctrl = rest:find("ctrl:true", 1, true) ~= nil, altKey = rest:find(";alt:true", 1, true) ~= nil }
            end
        end
    end
    return out
end

local function bindingLine(name, b)
    return "keybinding|LootBox|" .. name .. "|" .. table.concat({ string.format("%d", b.key), string.format("%d", b.alt or 0),
        b.shift and "1" or "0", b.ctrl and "1" or "0", b.altKey and "1" or "0" }, "|")
end

local function parse(lines)
    local out = {}
    for index = 2, #lines - 1 do
        local kind, page, id, value = lines[index]:match("^(%a+)|([^|]*)|([^|]*)|(.*)$")
        if kind then out[#out + 1] = { type = kind, page = page, id = id, value = value } end
    end
    return out
end

local function ledgerIdOf(line)
    local kind, page, id = line:match("^(%a+)|([^|]*)|([^|]*)|")
    if kind == "keybinding" then return "key:" .. id, "keybinding|" .. id end
    if kind then return "option:" .. page .. ":" .. id, kind .. "|" .. page .. "|" .. id end
end

-- The former mods' lines as they are now: the Mod Options records of the four pages and the key bindings, in lines of the
-- snapshot's own form.
local function currentLines()
    local lines = {}
    for _, physical in ipairs(linesOf("ModOptions.ini") or {}) do
        for _, record in ipairs(records(physical)) do
            local page = record:match("^%a+|([^|]*)|")
            if Former.pages[page] then lines[#lines + 1] = record end
        end
    end
    -- The key file is read here too: the game drops the lines of bindings it does not know when it saves it. A binding it
    -- has no line for but still knows (its mod is enabled) answers through its key API.
    local fromFile = keyFileBindings()
    for _, name in ipairs(Former.keyBindingOrder) do
        local binding = fromFile[name]
        if not binding then
            local key = Safe.read(function() return Num.of(getCore():getKey(name), 0) end, 0)
            if key and key > 0 then
                binding = { key = key, alt = Safe.read(function() return Num.of(getCore():getAltKey(name), 0) end, 0) or 0 }
            end
        end
        if binding then lines[#lines + 1] = bindingLine(name, binding) end
    end
    return lines
end

-- The snapshot is taken once, at the first load; after that a line is renewed from the files while its item is not carried
-- over yet (the former mod may still be enabled, and the player changes things), never from a line that cannot be told apart.
function Legacy.snapshot()
    if items then return true end
    local fresh = currentLines()
    local have = linesOf(Legacy.SNAPSHOT)
    local lines
    if have and have[1] == HEADER and have[#have] == END then
        lines = { HEADER }
        local position, pending = {}, recordOf()
        for index = 2, #have - 1 do
            lines[#lines + 1] = have[index]
            local id, key = ledgerIdOf(have[index])
            if key then position[key] = #lines end
        end
        local changed = false
        for _, line in ipairs(fresh) do
            local id, key = ledgerIdOf(line)
            -- (Without the record, nothing is renewed: what was carried is not known.)
            if id and pending and not pending[id] then
                if position[key] then
                    if lines[position[key]] ~= line then lines[position[key]], changed = line, true end
                else
                    lines[#lines + 1], position[key], changed = line, #lines, true
                end
            end
        end
        lines[#lines + 1] = END
        if not changed then
            items = parse(have)
            return true
        end
    else
        lines = { HEADER }
        for _, line in ipairs(fresh) do lines[#lines + 1] = line end
        lines[#lines + 1] = END
    end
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

recordOf = function()
    if ledger then return ledger end
    local value, info = Store.load(Legacy.LEDGER)
    if info.error or info.readOnly then return nil end
    ledger = type(value) == "table" and value or {}
    return ledger
end

-- Writes the record with `ids` added (`values[id]` is what is kept for one, true otherwise); false (and nothing remembered)
-- when it could not be.
local function record(ids, values)
    local have = recordOf()
    if not have then return false end
    local next = {}
    for id, value in pairs(have) do next[id] = value end
    for _, id in ipairs(ids) do next[id] = values and values[id] or true end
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
    elseif kind == "keybind" then
        local n = toNumber(item.value)
        if n and n >= 0 and n == math.floor(n) then return n end
    elseif kind == "keybinding" then
        local n = toNumber((item.value:match("^(%d+)")))
        if n then return n end
    elseif kind == "combobox" then
        return comboName(newId, module, item.id, item.value)
    end
    return nil
end

-- KnoxAtlas kept a single player world's id in the world's own mod data, and named its folders by it. Called when the world's
-- mod data has just been loaded (OnInitGlobalModData), before any key is made from it. Not while KnoxAtlas itself is enabled:
-- Map stays off then and the id is not its to take.
function Legacy.adoptWorld()
    if Legacy.conflict("map") then return false end
    local old = Safe.read(function()
        if isClient and isClient() then return nil end
        if not (ModData and ModData.exists and ModData.exists("KnoxAtlas")) then return nil end
        return ModData.get("KnoxAtlas").world
    end)
    if old ~= nil and tostring(old) ~= "" and Owner.adopt(tostring(old)) then
        logger():event("legacy.world", { id = tostring(old) })
        return true
    end
    return false
end

-- A game that is new has nothing of the former mods: whatever survivor it will have, the former files' rows with the same
-- names are not theirs. Recorded under its world key.
function Legacy.newGame()
    local world = Owner.world()
    local have = world and recordOf()
    if not have or have["world:" .. world] then return end
    record({ "world:" .. world }, { ["world:" .. world] = "new" })
end

function Legacy.settings()
    if not items then Legacy.snapshot() end
    local done = recordOf()
    if not done or not items then return false end
    local settled, carried, ok = {}, {}, true
    for _, item in ipairs(items) do
        local module = Former.pages[item.page]
        local ledgerId = item.type == "keybinding" and ("key:" .. item.id) or ("option:" .. item.page .. ":" .. item.id)
        local newId
        if item.type == "keybinding" then newId = Former.keyBindings[item.id]
        elseif module then newId = module .. "." .. ((Former.renames[module] or {})[item.id] or item.id) end
        local mod = newId and newId:match("^([^.]+)%.")
        -- (An option that is not on the page, because its module is off, has no former mod's value waiting for it.)
        if newId and not done[ledgerId] and not Legacy.conflict(mod) and Settings.option(newId) ~= nil then
            local value = converted(item, newId, mod)
            local current = Settings.get(newId)
            if value == nil then
                logger():warn("legacy.setting.skipped", { id = newId, was = item.value })
                settled[#settled + 1] = ledgerId
            elseif current ~= Settings.default(newId) and ours[newId] ~= current then
                -- Already chosen on the new page (not a value this copy set in memory and could not save): not overwritten.
                settled[#settled + 1] = ledgerId
            elseif current ~= value and not Settings.set(newId, value, { save = false }) then
                logger():warn("legacy.setting.refused", { id = newId, value = tostring(value) })
                settled[#settled + 1] = ledgerId
            else
                ours[newId] = value
                carried[#carried + 1] = { id = newId, ledger = ledgerId, value = value, item = item }
            end
        end
    end
    -- A key binding's alternate key and modifiers go with it.
    local waiting = {}
    for _, entry in ipairs(carried) do
        if entry.item.type == "keybinding" then
            local _, alt, shift, ctrl, altKey = entry.item.value:match("^(%d+)|(%d+)|(%d)|(%d)|(%d)")
            local extra = alt and (tonumber(alt) > 0 or shift == "1" or ctrl == "1" or altKey == "1")
                and { alt = tonumber(alt), shift = shift == "1" or nil, ctrl = ctrl == "1" or nil, altKey = altKey == "1" or nil } or nil
            if not Settings.setExtra(entry.id, extra) then
                ok = false
            else
                waiting[#waiting + 1] = entry
            end
        else
            waiting[#waiting + 1] = entry
        end
    end
    -- The new values are saved first, and read back from the file: only what is there is recorded.
    if #waiting > 0 then
        Settings.save()
        local ids = {}
        for _, entry in ipairs(waiting) do ids[#ids + 1] = entry.id end
        local onDisk = Settings.onDisk(ids)
        for _, entry in ipairs(waiting) do
            if onDisk[entry.id] then
                settled[#settled + 1] = entry.ledger
                logger():event("legacy.setting", { id = entry.id, value = tostring(entry.value) })
            else
                ok = false
            end
        end
    end
    if #settled > 0 and not record(settled) then ok = false end
    return ok
end

-- Files ----------------------------------------------------------------------------------------------------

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

-- Autopilot's saved.txt: the values of this survivor's rows (or an older version's mod data) into Data/State. Done when
-- everything State holds has been written to its file (a value that is only in memory, from an earlier try, is not done).
local function importSaved(source, ctx)
    local character = ctx.character
    if not State.restore(character) then return false end
    local rows = Former.savedRows(source.lines(), Former.owner(character))
    local data = Safe.call(character, "getModData")
    for _, old in ipairs(Former.savedKeys) do
        local name = Former.name(old)
        if State.get(character, name) == nil then
            local value = rows[old]
            if value == nil and type(data) == "table" then value = data[old] end
            if value ~= nil then State.set(character, name, value, { now = true }) end
        end
    end
    return State.flush() == true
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

-- Whether the former files hold anything for this survivor (their rows start with the former owner string).
local function formerRows(character)
    local owner = Former.owner(character)
    for _, path in ipairs({ "AutoMindful/saved.txt", "AutoMindful/opened.txt" }) do
        for _, line in ipairs(linesOf(path) or {}) do
            if line:sub(1, #owner + 1) == owner .. "\t" then return true, owner end
        end
    end
    return false, owner
end

local mirrored = setmetatable({}, { __mode = "k" })
local owes = setmetatable({}, { __mode = "k" })

-- What the mod data kept only there (and an older Saved's adoption) moves to the new key names. It needs no key, so it is done
-- as soon as the character is there, before anything reads or makes the new ones; the record (once the keys are known) stops a
-- later session copying it again.
function Legacy.mirror(character)
    if character == nil or mirrored[character] then return end
    local world, characterKey = Owner.world(), Owner.character(character)
    local have = world and characterKey and recordOf()
    if have and have["file:autopilot.mirror@" .. world .. "/" .. characterKey] then mirrored[character] = true return end
    local data = Safe.call(character, "getModData")
    if type(data) ~= "table" then return end
    mirrored[character] = true
    for _, old in ipairs(Former.mirrorKeys) do
        local new = "SecondNature" .. Former.name(old)
        if data[new] == nil and data[old] ~= nil then data[new] = data[old] end
    end
end

-- Whether a survivor's migration is still to come and the former files hold something for them: what the module decides once,
-- such as the job to carry on with, waits for it.
function Legacy.waiting(character)
    if character == nil or settled[character] then return false end
    if owes[character] == nil then
        if Owner.world() == nil or Owner.character(character) == nil then
            -- The survivor's name is not known yet, so whose rows these are is not either: any row could be theirs.
            local lines = linesOf("AutoMindful/saved.txt")
            owes[character] = lines ~= nil and #lines > 0
        else
            owes[character] = (formerRows(character))
        end
    end
    return owes[character]
end

function Legacy.character(character)
    if character == nil then return true end
    Legacy.mirror(character)
    if settled[character] then return true end
    local world, characterKey = Owner.world(), Owner.character(character)
    if not world or not characterKey then return false end
    local done = recordOf()
    if not done then return false end
    -- A game that is new, and a world other than the one the former rows were first carried to, have none of them: a recreated
    -- save or a new survivor with the same names is not the one the former files knew.
    local rows, owner = formerRows(character)
    local claim = done["claim:" .. owner]
    if done["world:" .. world] == "new" or (claim ~= nil and claim ~= world) then
        settled[character] = true
        return true
    end
    local ctx = { world = world, character = character, characterKey = characterKey, playerKey = Owner.player(character) }
    registered.autopilot = registered.autopilot or {}
    registered.autopilot.saved = registered.autopilot.saved or importSaved
    registered.autopilot.opened = registered.autopilot.opened or importOpened
    local all = run("character", ctx)
    local playerAll = run("player", ctx)
    if all and playerAll then
        local ids = { "file:autopilot.mirror@" .. world .. "/" .. characterKey }
        local values = {}
        if rows and claim == nil then
            ids[#ids + 1] = "claim:" .. owner
            values["claim:" .. owner] = world
        end
        if not record(ids, values) then return false end
        settled[character] = true
    end
    return all and playerAll
end

-- A fresh start, for tests: forget what this session read.
function Legacy.reset()
    items, ledger, registered, ours = nil, nil, {}, {}
    settled = setmetatable({}, { __mode = "k" })
    mirrored = setmetatable({}, { __mode = "k" })
    owes = setmetatable({}, { __mode = "k" })
end

return Legacy
