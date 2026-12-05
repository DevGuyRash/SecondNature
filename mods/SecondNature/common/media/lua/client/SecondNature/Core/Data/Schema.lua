-- Versioned data: what the merged mod keeps carries the version of its shape, and a module that changes a shape registers the
-- steps that bring an older one up to date. A step runs once, when an older version is read; the value is then saved at the
-- current version. Nothing here reads data of any other mod.
--
--   spec = { version = 3, steps = { [1] = fn, [2] = fn } }
--       `steps[from](value) -> value` makes version `from + 1` of a value from version `from`. Steps run in order from the stored
--       version to `spec.version`. A step must give the same answer when it is run again (a save can be interrupted, and then the
--       next read runs it again from the old file), and must not raise for a value of its own version.
--
--   Schema.load(path, spec)           value, info: a file kept through Data/Store, read and brought up to date. `info.version`
--                                     is the version stored; `info.upgraded` says steps ran, and `info.saved` whether the new
--                                     version reached the disk (when not, the file still holds the old one and the steps run
--                                     again at the next read). A file with no version is version 1. `info.error` is set (and no
--                                     value given, nothing written) when a step is missing or raises. A version newer than
--                                     `spec.version` was written by a newer Second Nature: its value is given as it is, with
--                                     `info.newer` and `info.readOnly`, and the file is never written over (Schema.save refuses).
--   Schema.save(path, value, spec)    true, or nil and why. The value is kept with `spec.version`.
--   Schema.upgrade(value, from, spec) value, error: the steps alone, for a value that is not in a file (State's, a page's).
--
-- The file's own format (Data/Store's header) says how it is written; the version here says what the value in it means.
local Store = require "SecondNature/Core/Data/Store"
local Log = require "SecondNature/Core/Runtime/Log"

local Schema = { readOnly = {} }

local log
local function logger()
    if not log then log = Log.module("core") end
    return log
end

function Schema.upgrade(value, from, spec)
    for version = from, spec.version - 1 do
        local step = spec.steps and spec.steps[version]
        if type(step) ~= "function" then return nil, "no step from version " .. version end
        local ok, result = pcall(step, value)
        if not ok or result == nil then return nil, "step from version " .. version .. " failed: " .. tostring(result) end
        value = result
    end
    return value
end

local function wrapped(stored)
    return type(stored) == "table" and type(stored.v) == "number" and stored.value ~= nil
end

function Schema.load(path, spec)
    local stored, info = Store.load(path)
    local out = { revision = info.revision, missing = info.missing, damaged = info.damaged, error = info.error }
    if stored == nil then
        if info.readOnly then out.readOnly = true end
        return nil, out
    end
    local version, value = 1, stored
    if wrapped(stored) then version, value = stored.v, stored.value end
    out.version = version
    if version > spec.version then
        out.newer, out.readOnly = version, true
        Schema.readOnly[path] = version
        return value, out
    end
    Schema.readOnly[path] = nil
    if version == spec.version then return value, out end
    local upgraded, why = Schema.upgrade(value, version, spec)
    if upgraded == nil then
        out.error = why
        logger():warn("schema.upgrade.failed", { path = path, why = why })
        return nil, out
    end
    out.upgraded = true
    out.saved = Store.save(path, { v = spec.version, value = upgraded }) == true
    if out.saved then
        logger():event("schema.upgraded", { path = path, from = version, to = spec.version })
    else
        logger():warn("schema.upgrade.unsaved", { path = path })
    end
    return upgraded, out
end

function Schema.save(path, value, spec)
    if Schema.readOnly[path] then return nil, "written by a newer version (" .. Schema.readOnly[path] .. "); nothing will be written" end
    return Store.save(path, { v = spec.version, value = value })
end

return Schema
