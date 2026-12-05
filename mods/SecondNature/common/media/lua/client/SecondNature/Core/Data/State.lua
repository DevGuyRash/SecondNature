-- What a survivor keeps across saves. Modules declare their keys; a value is kept in a client file per world (through
-- Data/Store, one entry per character key) and mirrored in the character's local mod data, where readers read it. It is
-- never sent: transmitting a player's mod data replaces the server's copy whole, which can roll back the game's own
-- Fitness and Strength decay timers and wipe other mods' keys.
--
--   State.declare(module, key[, { filed = false }])
--                                     the key is `<Name>`; its mod data key is `SecondNature<Name>` (returned). A key two
--                                     modules both declare stays with the first; the second gets nil. A key declared
--                                     `filed = false` is only mirrored in the mod data (the game saves it with the
--                                     character, and a server's newer value wins): never written to the file, never
--                                     restored from it. Autopilot's resume job is one.
--   State.get(character, key)         reads the mirror
--   State.set(character, key, value[, { now = true }])
--                                     false when nothing changed or the key is not declared; true when it was stored (and,
--                                     with `now`, a second result: whether the file has been written, for a value that is
--                                     owed, such as a receipt). The file is otherwise written in the background, one queued
--                                     save per world through Work, and a save that waited longer than State.MAX_WAIT_MS
--                                     (15 s: front jobs can hold background ones back) is written at once by the next
--                                     set or `State.tick()`. A value set before State.restore has run waits in the mirror;
--                                     restore files it (a clear included: a cleared value is not brought back).
--   State.restore(character)          once per character: what the file holds goes into the mirror (the file wins), and a
--                                     value only the mirror has (left by an older version, or set early) goes into the
--                                     file. Returns true when done, false while Owner.character(character) or the world
--                                     file is not available (call it again).
--   State.flush()                     writes what is waiting at once and says whether everything was written (call it on
--                                     save and on disconnect). A batch that failed stays waiting and is retried by the next
--                                     set, `State.tick()` (every State.RETRY_MS) or flush.
--
-- A world's file is read before anything is filed in it, and only a file that was read (or is confirmed not to exist) is used:
-- a read that failed is retried, never taken for an empty file, so filing one survivor cannot erase another's values. A
-- file with no usable copy at all is taken for empty; Data/Store keeps its damaged copies whole before replacing them.
-- A value is what Data/Store's tagged codec accepts: strings, finite numbers, booleans and tables of them whose keys are
-- strings, finite numbers or booleans. One the codec refuses is logged and stays in the mirror only.
local Owner = require "SecondNature/Core/Data/Owner"
local Store = require "SecondNature/Core/Data/Store"
local Log = require "SecondNature/Core/Runtime/Log"
local Work = require "SecondNature/Core/Runtime/Work"
local Clock = require "SecondNature/Core/Runtime/Clock"
local Safe = require "SecondNature/Core/Lang/Safe"
local Tables = require "SecondNature/Core/Lang/Tables"

local Schema = require "SecondNature/Core/Data/Schema"

local State = { MAX_WAIT_MS = 15000, RETRY_MS = 5000 }

local PREFIX = "SecondNature"
local declared = {}                                  -- key -> { module, filed }
local files = {}                                     -- world key -> { path, rows, queued, dirty, since, retryAt }
local attempts = {}                                  -- world key -> when its file may be read again
local restored = setmetatable({}, { __mode = "k" })
local waiting = setmetatable({}, { __mode = "k" })   -- character -> { key = true }: set before it could be filed

local log
local function logger()
    if not log then log = Log.module("core") end
    return log
end

function State.declare(module, key, opts)
    if type(key) ~= "string" or not key:match("^[%w_]+$") then return nil end
    local filed = not (type(opts) == "table" and opts.filed == false)
    local was = declared[key]
    if was and (was.module ~= module or was.filed ~= filed) then
        logger():warn("state.declared", { key = key, by = tostring(was.module), also = tostring(module) })
        return nil
    end
    -- `version` and `upgrade` (`{ [from] = fn(value) -> value }`, see Data/Schema): the shape of the value and the steps from
    -- older ones. A value is filed with its version; an older one is brought up to date when it is read, a newer one (written
    -- by a newer Second Nature) is left in the file as it is and never written over.
    local spec = { version = 1, steps = {} }
    if type(opts) == "table" and type(opts.version) == "number" and opts.version > 1 then
        spec.version, spec.steps = opts.version, opts.upgrade or {}
    end
    declared[key] = { module = module, filed = filed, spec = spec }
    return PREFIX .. key
end

-- The world's file, read; nil while it cannot be (retried every State.RETRY_MS).
local function open(world)
    local file = files[world]
    if file then return file end
    local now = Clock.wallMs()
    if attempts[world] and now < attempts[world] then return nil end
    local rows, info = Store.load(world .. "/state")
    if rows == nil and (info.error or info.readOnly) then
        attempts[world] = now + State.RETRY_MS
        logger():warn("state.unreadable", { world = world, why = info.error or "newer version" })
        return nil
    end
    file = { path = world .. "/state", rows = rows or {} }
    files[world] = file
    return file
end

local schedule

local function failed(file)
    file.dirty, file.retryAt = true, Clock.wallMs() + State.RETRY_MS
end

schedule = function(file)
    if file.queued then return end
    file.queued, file.dirty, file.since = true, false, Clock.wallMs()
    Store.queueSave(file.path, file.rows, nil, function(out)
        file.queued = false
        if out.cancelled then
            -- Cancelled by someone else: what it held is not known to be written.
            file.dirty = true
            if not file.flushing then schedule(file) end
        elseif not out.ok then
            failed(file)
        elseif file.dirty then
            schedule(file)
        end
    end)
end

-- Writes one file now.
local function flushFile(file)
    file.flushing = true
    Work.cancel("store:save:" .. file.path)
    file.flushing = false
    file.queued, file.dirty = false, false
    if Store.save(file.path, file.rows) then return true end
    failed(file)
    return false
end

local VERSIONS = "#v"   -- in a survivor's row: key -> the version of its value, when that is not 1
local locked = {}        -- ownerKey .. "/" .. key -> true: the file holds a version this code cannot use, so it is not touched

local function put(file, ownerKey, key, value)
    if locked[ownerKey .. "/" .. key] then return false end
    local mine = file.rows[ownerKey]
    local stored = Tables.copy(value)
    if stored ~= nil then
        -- One value the codec refuses would stop the whole world's file from being saved.
        local body, why = Store.tagged.encode({ stored })
        if not body then
            logger():warn("state.refused", { key = key, why = why })
            return false
        end
        if mine and mine[key] == stored and type(stored) ~= "table" then return false end
        if not mine then mine = {} file.rows[ownerKey] = mine end
        mine[key] = stored
        local version = declared[key].spec.version
        if version > 1 then
            mine[VERSIONS] = mine[VERSIONS] or {}
            mine[VERSIONS][key] = version
        elseif mine[VERSIONS] then
            mine[VERSIONS][key] = nil
        end
    elseif mine and mine[key] ~= nil then
        mine[key] = nil
        if mine[VERSIONS] then
            mine[VERSIONS][key] = nil
            if Tables.isEmpty(mine[VERSIONS]) then mine[VERSIONS] = nil end
        end
        if Tables.isEmpty(mine) then file.rows[ownerKey] = nil end
    else
        return false
    end
    file.dirty = true
    schedule(file)
    return true
end

local function mirror(character)
    local data = Safe.call(character, "getModData")
    return type(data) == "table" and data or nil
end

function State.get(character, key)
    local data = mirror(character)
    return data and data[PREFIX .. key]
end

function State.tick()
    local now = Clock.wallMs()
    for _, file in pairs(files) do
        if file.queued then
            if now - file.since > State.MAX_WAIT_MS then flushFile(file) end
        elseif file.dirty and now >= (file.retryAt or 0) then
            schedule(file)
        end
    end
end

function State.set(character, key, value, opts)
    local declaration = declared[key]
    if not declaration then return false end
    local settled = restored[character]
    local data = mirror(character)
    if data then
        if settled and data[PREFIX .. key] == value and type(value) ~= "table" then return false end
        data[PREFIX .. key] = value
    end
    if not declaration.filed then return true end
    local world, ownerKey = Owner.world(), Owner.character(character)
    local file = settled and world and ownerKey and files[world]
    if not file then
        waiting[character] = waiting[character] or {}
        waiting[character][key] = true
        return true
    end
    put(file, ownerKey, key, value)
    State.tick()
    if type(opts) == "table" and opts.now then
        local written = true
        if file.queued or file.dirty then written = flushFile(file) end
        return true, written
    end
    return true
end

function State.restore(character)
    if restored[character] then return true end
    local world, ownerKey = Owner.world(), Owner.character(character)
    if not world or not ownerKey then return false end
    local data = mirror(character)
    if not data then return false end
    local file = open(world)
    if not file then return false end
    restored[character] = true
    local mine = file.rows[ownerKey] or {}
    local early = waiting[character] or {}
    for key, declaration in pairs(declared) do
        if declaration.filed then
            local dataKey = PREFIX .. key
            if early[key] then
                put(file, ownerKey, key, data[dataKey])
            elseif mine[key] ~= nil then
                local stored = (mine[VERSIONS] or {})[key] or 1
                if stored > declaration.spec.version then
                    -- Written by a newer version: not read, not written over.
                    locked[ownerKey .. "/" .. key] = true
                    logger():warn("state.newer", { key = key, version = stored })
                elseif stored < declaration.spec.version then
                    local value, why = Schema.upgrade(Tables.copy(mine[key]), stored, declaration.spec)
                    if value == nil then
                        locked[ownerKey .. "/" .. key] = true
                        logger():warn("state.upgrade.failed", { key = key, why = why })
                    else
                        data[dataKey] = value
                        mine[key] = nil -- (so that a value the steps left as it was is still filed with its new version)
                        -- Filed at the current version: until that is written the old version stays in the file and the
                        -- steps run again.
                        put(file, ownerKey, key, value)
                        logger():event("state.upgraded", { key = key, from = stored, to = declaration.spec.version })
                    end
                else
                    data[dataKey] = Tables.copy(mine[key])
                end
            elseif data[dataKey] ~= nil then
                put(file, ownerKey, key, data[dataKey])
            end
        end
    end
    waiting[character] = nil
    return true
end

function State.flush()
    local all = true
    for _, file in pairs(files) do
        if file.queued or file.dirty then
            if not flushFile(file) then all = false end
        end
    end
    return all
end

return State
