-- Who data belongs to. Two keys, both safe to use in a file path (letters, digits, `_` and `-`):
--   Owner.world()            this world on this server, or nil while it cannot be known yet
--   Owner.character(c)       that character within the world: `<user>-<forename>-<surname>-<player number>`, each part
--                            escaped (so a `-` in a name cannot move a part into the next)
--   Owner.ready([c])         whether the keys are settled: the world's, and with a character also its own
--   Owner.begin()            forget what was learned of the world (a world is starting)
--   Owner.stamp()            on a server, record the server clock now (call it when the game saves and on disconnect)
--   Owner.safe(text)         the escaping both keys use: every byte but a letter or digit becomes `_xxxx` (four hex
--                            digits), so two different names never meet in one key
--
-- Single player: `sp-<save name>-<id>`, the id kept in ModData.getOrCreate("SecondNature").world, which the game saves
-- with the world; it is made once, so a restored backup finds its data and a new game that reuses a save name does not.
-- (KnoxAtlas also kept a copy of the id in a file against a crash in a world's first session; that is not carried over.)
--
-- A server: `mp-<the engine's own server folder name>` (it holds the address, port and a hash of the account), then
-- `-<generation>` after a reset. A server that was wiped keeps its address, so the generation goes up when the server's
-- ResetID option changed or, failing that, when its clock is less than half and 24 hours under what it was; a smaller
-- drop is a restored backup. The last ResetID, clock and generation are kept in `worlds/<mp-folder>` through Data/Store.
-- A server sends its clock every ten seconds, so the world key waits Owner.SETTLE_MS (12 s) after the world is first
-- asked for: until then `Owner.world()` is nil, and it stays nil if the record of generations cannot be read or begun
-- (nothing is then written under a key that might be wrong). A server's user name can also arrive after the player
-- object exists, so `Owner.ready(character)` is false until it is there.
--
-- Built from Autopilot's `ownerOf` (written twice), LootBox's world and player key (it rechecked the user name each use)
-- and KnoxAtlas's `Store.worldKey`, `resetId` and `open`.
local Log = require "SecondNature/Core/Runtime/Log"
local Clock = require "SecondNature/Core/Runtime/Clock"
local Store = require "SecondNature/Core/Data/Store"
local Safe = require "SecondNature/Core/Lang/Safe"
local Num = require "SecondNature/Core/Lang/Num"

local Owner = { SETTLE_MS = 12000, RETRY_MS = 5000 }

local log
local function logger()
    if not log then log = Log.module("core") end
    return log
end

function Owner.safe(text)
    return (string.gsub(tostring(text), "[^A-Za-z0-9]", function(c) return string.format("_%04x", string.byte(c)) end))
end
local safe = Owner.safe

local function onServer() return Safe.read(isClient, false) == true end

local function worldName()
    local name = Safe.read(function() return getWorld():getWorld() end)
    if name == nil then return nil end
    name = tostring(name)
    if name == "" then return nil end
    return name
end

-- Single player ---------------------------------------------------------------------------------------------------------

local function newId()
    local random = Num.of(Safe.try(ZombRand, 10000), nil)
    if random == nil then random = math.random(0, 9999) end
    return string.format("%d%04d", math.floor(Clock.wallMs() / 1000), math.floor(random))
end

local function singlePlayer(name)
    local data = Safe.read(function() return ModData.getOrCreate("SecondNature") end)
    if type(data) ~= "table" then return nil end
    if data.world == nil then data.world = newId() end
    return "sp-" .. safe(name) .. "-" .. safe(data.world)
end

-- A server --------------------------------------------------------------------------------------------------------------

local servers = {}

local function resetId()
    local value = Safe.read(function() return getServerOptions():getOptionByName("ResetID"):getValue() end)
    if value == nil then return nil end
    return tostring(value)
end

local function worldAge()
    return Num.of(Safe.read(function() return getGameTime():getWorldAgeHours() end), nil)
end

local function record(state, age)
    local meta = { generation = state.generation, reset = state.reset, age = age }
    return Store.save("worlds/" .. state.base, meta) == true
end

local function settle(state)
    local meta, info = Store.load("worlds/" .. state.base)
    if meta == nil and (info.readOnly or info.error) then
        logger():warn("owner.unsettled", { reason = info.readOnly and "newer version" or info.error })
        return
    end
    local before = meta and Num.of(meta.generation, 0) or 0
    local generation, reset, age = before, resetId(), worldAge()
    if meta then
        local why
        if reset and meta.reset ~= nil and reset ~= tostring(meta.reset) then why = "reset number"
        elseif age and meta.age and age < meta.age - 24 and age < meta.age / 2 then why = "clock" end
        if why then
            generation = generation + 1
            logger():warn("owner.restarted", { by = why, before = meta.age, now = age, generation = generation })
        end
    end
    state.generation, state.reset = generation, reset
    -- A new history that is not on record would be taken for the old one next time.
    if not record(state, age) and generation > before then
        logger():warn("owner.unsettled", { reason = "could not record the new generation" })
        return
    end
    state.key = generation > 0 and state.base .. "-" .. generation or state.base
end

local function server(name)
    local state = servers[name]
    if not state then
        state = { base = "mp-" .. safe(name), since = Clock.wallMs() }
        servers[name] = state
    end
    if state.key then return state.key end
    local now = Clock.wallMs()
    if now - state.since < Owner.SETTLE_MS then return nil end
    if state.retryAt and now < state.retryAt then return nil end
    state.retryAt = now + Owner.RETRY_MS
    settle(state)
    return state.key
end

function Owner.begin() servers = {} end

function Owner.world()
    local name = worldName()
    if not name then return nil end
    if not onServer() then return singlePlayer(name) end
    return server(name)
end

function Owner.stamp()
    local name = worldName()
    local state = name and servers[name]
    if not (state and state.key) then return false end
    return record(state, worldAge())
end

-- A character ----------------------------------------------------------------------------------------------------------

local function identity(character)
    local descriptor = Safe.call(character, "getDescriptor")
    local user = Safe.call(character, "getUsername")
    local forename, surname = Safe.call(descriptor, "getForename"), Safe.call(descriptor, "getSurname")
    return {
        user = user ~= nil and tostring(user) or "",
        forename = forename ~= nil and tostring(forename) or "?",
        surname = surname ~= nil and tostring(surname) or "?",
        number = Num.of(Safe.call(character, "getPlayerNum"), 0),
        known = descriptor ~= nil,
    }
end

function Owner.character(character)
    if character == nil then return nil end
    local who = identity(character)
    return safe(who.user) .. "-" .. safe(who.forename) .. "-" .. safe(who.surname) .. "-" .. string.format("%d", who.number)
end

function Owner.ready(character)
    if Owner.world() == nil then return false end
    if character == nil then return true end
    local who = identity(character)
    if not who.known then return false end
    return not onServer() or who.user ~= ""
end

return Owner
