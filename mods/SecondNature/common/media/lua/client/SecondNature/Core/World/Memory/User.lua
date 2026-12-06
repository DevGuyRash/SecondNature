-- What the player set about a container: the labels on it, the name and order it was given, a bin remembered with its
-- capacity. These are the `user` records of World/Memory (provenance `user`): the player said so, nothing was seen or
-- inferred, so they are never dropped to make room and never rewritten from what a look at the container finds.
--
-- A store belongs to one person at one seat of one world (Owner.world and Owner.player: it outlives a survivor). It holds one
-- table per field, by container key (Items/ContainerKey), and the fields are the module's to name: Logistics keeps `labels`
-- (a list of label ids), `details` ({name, order}) and `bins` (a capacity). A field's table is the live one, so a reader walks
-- it and a writer changes it and calls `store:save()`; `store:get(key)` reads a container's fields together as one record,
-- `{key, prov = "user", labels = ..., details = ...}`.
--
--   User.open(player)                  -> store, or nil and why while the world or the seat is not settled (the same store
--                                         for the same person every time); read from the disk through Data/Schema once
--   store:field(name)                  -> the table of that field, by key (made when asked)
--   store:get(key)                     -> the record of a container, or nil when nothing is set on it
--   store:keys()                       -> every key with something set, in order
--   store:move(from, to)               -> whether anything moved (a container whose key changed takes its fields along)
--   store:clear(key)                   -> whether anything was cleared
--   store:adopt(field, legacy)         -> how many values were taken from `legacy` (a table by key) where the field had none
--   store:save()                       -> true, or nil and why (a newer version's file is never written over)
-- Saved at `memory/<world>/<seat>` through Data/Schema, version 1; nothing is read or written before the keys are settled.
local Owner = require "SecondNature/Core/Data/Owner"
local Schema = require "SecondNature/Core/Data/Schema"
local Log = require "SecondNature/Core/Runtime/Log"
local Sort = require "SecondNature/Core/Lang/Sort"
local Tables = require "SecondNature/Core/Lang/Tables"

local User = { SPEC = { version = 1, steps = {} }, PROV = "user" }
local Store = {}
Store.__index = Store
local stores = {}

local log
local function logger()
    if not log then log = Log.module("core") end
    return log
end

-- The tables of a file's fields, read back: only tables by text keys are kept, so one damaged value costs nothing else.
local function clean(value)
    local fields = {}
    for name, entries in pairs(type(value) == "table" and value or {}) do
        if type(name) == "string" and type(entries) == "table" then
            local kept = {}
            for key, entry in pairs(entries) do
                if type(key) == "string" and entry ~= nil then kept[key] = entry end
            end
            fields[name] = kept
        end
    end
    return fields
end

function User.pathOf(player)
    local world, seat = Owner.world(), Owner.player(player)
    if not world or not seat then return nil end
    return "memory/" .. world .. "/" .. seat
end

function User.open(player)
    local path = User.pathOf(player)
    if not path then return nil, "the world is still loading" end
    local store = stores[path]
    if store then return store end
    local value, info = Schema.load(path, User.SPEC)
    store = setmetatable({ path = path, fields = clean(value), readOnly = info.readOnly }, Store)
    if info.error then
        store.warning = info.error
        logger():warn("memory.user.unreadable", { path = path, error = info.error })
    end
    stores[path] = store
    return store
end

-- A store forgotten, so that the next open reads the file again (a world was left; the tests).
function User.reset() stores = {} end

function Store:field(name)
    local entries = self.fields[name]
    if not entries then
        entries = {}
        self.fields[name] = entries
    end
    return entries
end

function Store:get(key)
    local record
    for name, entries in pairs(self.fields) do
        if entries[key] ~= nil then
            record = record or { key = key, prov = User.PROV }
            record[name] = entries[key]
        end
    end
    return record
end

function Store:keys()
    local seen, keys = {}, {}
    for _, entries in pairs(self.fields) do
        for key in pairs(entries) do
            if not seen[key] then seen[key] = true keys[#keys + 1] = key end
        end
    end
    return Sort.sort(keys, Sort.lower, nil)
end

function Store:move(from, to)
    local changed = false
    for _, entries in pairs(self.fields) do
        if entries[from] ~= nil or entries[to] ~= nil then
            entries[to], entries[from] = entries[from], nil
            changed = true
        end
    end
    return changed
end

function Store:clear(key)
    local changed = false
    for _, entries in pairs(self.fields) do
        if entries[key] ~= nil then entries[key], changed = nil, true end
    end
    return changed
end

function Store:adopt(name, legacy)
    local entries, n = self:field(name), 0
    for key, value in pairs(type(legacy) == "table" and legacy or {}) do
        if type(key) == "string" and entries[key] == nil and value ~= nil then
            entries[key] = Tables.copy(value)
            n = n + 1
        end
    end
    return n
end

function Store:save()
    local ok, why = Schema.save(self.path, self.fields, User.SPEC)
    if not ok then logger():warn("memory.user.save.failed", { path = self.path, error = why }) end
    return ok, why
end

return User
