-- What a survivor keeps across saves. Modules declare their keys; a value is kept in a client file per world (through
-- Data/Store, one entry per character key) and mirrored in the character's local mod data, where readers read it. It is
-- never sent: transmitting a player's mod data replaces the server's copy whole, which can roll back the game's own
-- Fitness and Strength decay timers and wipe other mods' keys.
--
--   State.declare(module, key)        the key is `<Name>`; its mod data key is `SecondNature<Name>` (returned). A key two
--                                     modules both declare stays with the first; the second gets nil.
--   State.get(owner, key)             `owner` is a character (reads the mirror) or an Owner.character key (reads the file)
--   State.set(owner, key, value)      false when nothing changed or the key is not declared; true when it was stored. The
--                                     file is written in the background (one queued save per world, through Work), and
--                                     State.flush() writes what is waiting at once (call it on save and on disconnect).
--                                     A value set before the character's keys are settled stays in the mirror and is
--                                     written by State.restore.
--   State.restore(character)          once per character: what the file holds goes into the mirror (the file wins), and a
--                                     value only the mirror has (left by an older version, or set early) goes into the
--                                     file. Returns true when done, false while Owner.ready(character) is not.
--
-- A value is what Data/Store's tagged codec accepts: strings, finite numbers, booleans and tables of them whose keys are
-- strings or positive integers. One the codec refuses is logged and stays in the mirror only.
-- Built from Autopilot's `Saved`.
local Owner = require "SecondNature/Core/Data/Owner"
local Store = require "SecondNature/Core/Data/Store"
local Log = require "SecondNature/Core/Runtime/Log"
local Work = require "SecondNature/Core/Runtime/Work"
local Safe = require "SecondNature/Core/Lang/Safe"
local Tables = require "SecondNature/Core/Lang/Tables"

local State = {}

local PREFIX = "SecondNature"
local declared = {}                                  -- key -> module
local files = {}                                     -- world key -> { path, rows, queued, dirty }
local restored = setmetatable({}, { __mode = "k" })
local waiting = setmetatable({}, { __mode = "k" })   -- character -> { key = true }: set before it could be filed

local log
local function logger()
    if not log then log = Log.module("core") end
    return log
end

function State.declare(module, key)
    if type(key) ~= "string" or not key:match("^[%w_]+$") then return nil end
    if declared[key] and declared[key] ~= module then
        logger():warn("state.declared", { key = key, by = declared[key], also = tostring(module) })
        return nil
    end
    declared[key] = module
    return PREFIX .. key
end

local function open(world)
    local file = files[world]
    if file then return file end
    local rows = Store.load(world .. "/state")
    file = { path = world .. "/state", rows = rows or {} }
    files[world] = file
    return file
end

local function schedule(file)
    if file.queued then return end
    file.queued, file.dirty = true, false
    Store.queueSave(file.path, file.rows, nil, function()
        file.queued = false
        if file.dirty then schedule(file) end
    end)
end

local function put(world, ownerKey, key, value)
    local file = open(world)
    local mine = file.rows[ownerKey]
    local stored = Tables.copy(value)
    if stored ~= nil then
        -- One value the codec refuses would stop the whole world's file from being saved.
        local body, why = Store.tagged.encode({ stored })
        if not body then
            logger():warn("state.refused", { key = key, why = why })
            return
        end
        if mine and mine[key] == stored and type(stored) ~= "table" then return end
        if not mine then mine = {} file.rows[ownerKey] = mine end
        mine[key] = stored
    elseif mine and mine[key] ~= nil then
        mine[key] = nil
        if Tables.isEmpty(mine) then file.rows[ownerKey] = nil end
    else
        return
    end
    file.dirty = true
    schedule(file)
end

local function mirror(character)
    local data = Safe.call(character, "getModData")
    return type(data) == "table" and data or nil
end

function State.get(owner, key)
    if type(owner) == "string" then
        local world = Owner.world()
        local mine = world and open(world).rows[owner]
        return mine and mine[key]
    end
    local data = mirror(owner)
    return data and data[PREFIX .. key]
end

function State.set(owner, key, value)
    if not declared[key] then return false end
    if type(owner) == "string" then
        local world = Owner.world()
        if not world then return false end
        put(world, owner, key, value)
        return true
    end
    local data = mirror(owner)
    if data then
        if data[PREFIX .. key] == value and type(value) ~= "table" then return false end
        data[PREFIX .. key] = value
    end
    local world = Owner.world()
    if not world or not Owner.ready(owner) then
        waiting[owner] = waiting[owner] or {}
        waiting[owner][key] = true
        return true
    end
    put(world, Owner.character(owner), key, value)
    return true
end

function State.restore(character)
    if restored[character] then return true end
    if not Owner.ready(character) then return false end
    local data = mirror(character)
    if not data then return false end
    restored[character] = true
    local world, ownerKey = Owner.world(), Owner.character(character)
    local mine = open(world).rows[ownerKey] or {}
    local early = waiting[character] or {}
    for key in pairs(declared) do
        local dataKey = PREFIX .. key
        if early[key] then
            put(world, ownerKey, key, data[dataKey])
        elseif mine[key] ~= nil then
            data[dataKey] = Tables.copy(mine[key])
        elseif data[dataKey] ~= nil then
            put(world, ownerKey, key, data[dataKey])
        end
    end
    waiting[character] = nil
    return true
end

function State.flush()
    for _, file in pairs(files) do
        if file.queued or file.dirty then
            Work.cancel("store:save:" .. file.path)
            file.queued, file.dirty = false, false
            if not Store.save(file.path, file.rows) then file.dirty = true end
        end
    end
end

return State
