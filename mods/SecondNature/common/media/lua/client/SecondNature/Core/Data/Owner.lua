-- Who data belongs to. Keys are safe to use in a file path: letters, digits, `_`, `-` and `~`, and no component longer
-- than 120 characters.
--   Owner.world()            this world on this server, or nil while it cannot be known yet
--   Owner.character(c)       one survivor: `<user>-<forename>-<surname>-<player number>`; nil until the identity is
--                            settled (the descriptor is there and, on a server, the user name has arrived)
--   Owner.player(c)          the person at that seat: `<user>-<player number>`; it outlives a survivor's death
--   Owner.ready([c])         whether the keys are settled: the world's, and with a character also its own
--   Owner.begin([newGame])   forget what was learned of the world (a world is starting); `true` when it is a new game
--   Owner.adopt(id)          before the world key is first asked for: use this single player id (a former mod's) when the
--                            world has none yet. Returns whether it was taken.
--   Owner.stamp()            on a server, record the server clock now (call it when the game saves and on disconnect)
--   Owner.safe(text[, max])  the escaping the keys use: letters and digits stay, every other character becomes `_xx` (two hex
--                            digits, `_uxxxx` above 255), and what would pass `max` (40) characters is cut and ends in
--                            `~` and a checksum of the whole text, so two different names never meet in one key
--
-- Which key a kind of data uses: world-wide data (Map's memory of containers and roads) the world key; data that belongs to
-- the person at the keyboard and must survive a survivor's death (Logistics' labels and setups, as LootBox keyed them) the
-- world key and the player key; data of one survivor (Autopilot's loans and receipts, everything in Data/State) the world key
-- and the character key.
--
-- Single player: `sp-<save name>-<id>`, the id kept in ModData.getOrCreate("SecondNature").world, which the game saves with
-- the world; it is made once, so a restored backup finds its data and a new game that reuses a save name does not. The game
-- writes that only on a full save, so the id is also kept in `ids/<save name>` (through Data/Store) before the key is first
-- given out: after a crash in a world's first session the copy still knows it (as KnoxAtlas's ids/ file did). The copy is
-- taken up only when the world has no id and `Owner.begin(true)` was not called, so the runtime must say when a new game
-- starts. Data/Legacy calls `Owner.adopt(id)` with KnoxAtlas's former id when a world has none, before anything asks.
--
-- A server: `mp-<the engine's own server folder name>`, then `-<generation>` after a reset. A server that was wiped keeps its
-- address, so the generation goes up when the server's ResetID option changed or, failing that, when its clock is less than
-- half and 24 hours under what it was; a smaller drop is a restored backup. The last ResetID, clock and generation are kept in
-- `worlds/<mp-folder>` through Data/Store. The world key is given out only once the server's clock is known to be live:
-- Owner.SETTLE_MS (12 s) after the world was first asked for, and the world age has changed since then (a server sends its
-- clock every ten seconds, and a clock that never arrived reads as a wipe). If no change is seen in Owner.CLOCK_WAIT_MS
-- (60 s) the key is settled by ResetID alone: the clock is neither compared nor recorded. A world key is not guessed: it
-- stays nil while the record of generations cannot be read, is damaged, or was written by a newer version, and `nil` ResetID
-- or clock values never replace good ones on record. Ask again (`Owner.world()` is cheap); after a failure it retries every
-- Owner.RETRY_MS.
--
-- Built from Autopilot's `ownerOf` (written twice), LootBox's world and player key (it rechecked the user name each use)
-- and KnoxAtlas's `Store.worldKey`, `resetId` and `open`.
local Log = require "SecondNature/Core/Runtime/Log"
local Clock = require "SecondNature/Core/Runtime/Clock"
local Store = require "SecondNature/Core/Data/Store"
local Safe = require "SecondNature/Core/Lang/Safe"
local Num = require "SecondNature/Core/Lang/Num"

local Owner = { SETTLE_MS = 12000, CLOCK_WAIT_MS = 60000, RETRY_MS = 5000, PART = 40 }

local log
local function logger()
    if not log then log = Log.module("core") end
    return log
end

function Owner.safe(text, max)
    text = tostring(text)
    max = max or Owner.PART
    local pieces, size = {}, 0
    for character in text:gmatch(".") do
        local piece = character
        if not character:find("^[A-Za-z0-9]$") then
            local code = string.byte(character)
            piece = code < 256 and string.format("_%02x", code) or string.format("_u%04x", code)
        end
        pieces[#pieces + 1] = piece
        size = size + #piece
    end
    if size <= max then return table.concat(pieces) end
    local tail = "~" .. Store.tagged.checksum(text)
    local kept, used = {}, 0
    for _, piece in ipairs(pieces) do
        if used + #piece > max - #tail then break end
        kept[#kept + 1] = piece
        used = used + #piece
    end
    return table.concat(kept) .. tail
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

local newGame = false
local confirmed = {}     -- save name -> the id the copy in ids/ is known to hold

local function newId()
    local random = Num.of(Safe.try(ZombRand, 10000), nil)
    if random == nil then random = math.random(0, 9999) end
    return string.format("%d%04d", math.floor(Clock.wallMs() / 1000), math.floor(random))
end

local function modData()
    local data = Safe.read(function() return ModData.getOrCreate("SecondNature") end)
    return type(data) == "table" and data or nil
end

function Owner.adopt(id)
    local data = modData()
    if not data or data.world ~= nil or id == nil or tostring(id) == "" then return false end
    data.world = tostring(id)
    return true
end

local function singlePlayer(name)
    local data = modData()
    if not data then return nil end
    local copy = "ids/" .. safe(name, 60)
    local saved, info
    if data.world == nil or confirmed[name] ~= data.world then
        saved, info = Store.load(copy)
        if info.error or info.readOnly then return nil end
    end
    if data.world == nil then
        data.world = (not newGame and saved and saved.id ~= nil) and tostring(saved.id) or newId()
        newGame = false
    end
    -- The copy says the same before the key is used: a crash before the game's own save finds the id again.
    if confirmed[name] ~= data.world then
        if not (saved and tostring(saved.id) == data.world) and not Store.save(copy, { id = data.world }) then return nil end
        confirmed[name] = data.world
    end
    return "sp-" .. safe(name, 60) .. "-" .. safe(data.world)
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

-- Writes the record; what is not known now keeps its value on record.
local function record(state, age)
    local meta = { generation = state.generation, reset = state.reset, age = age }
    local before = state.meta or {}
    if meta.reset == nil then meta.reset = before.reset end
    if meta.age == nil then meta.age = before.age end
    if Store.save("worlds/" .. state.base, meta) ~= true then return false end
    state.meta = meta
    return true
end

local function settle(state)
    local meta, info = Store.load("worlds/" .. state.base)
    if info.error or info.readOnly or info.corrupt or (meta == nil and info.damaged) then
        logger():warn("owner.unsettled", { reason = info.readOnly and "newer version" or info.error or "damaged record" })
        return
    end
    state.meta = meta
    local before = meta and Num.of(meta.generation, 0) or 0
    local generation, reset = before, resetId()
    local age = state.clockSeen and worldAge() or nil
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
        logger():warn("owner.unsettled", { reason = "could not record the generation" })
        return
    end
    state.key = generation > 0 and state.base .. "-" .. generation or state.base
end

local function server(name)
    local state = servers[name]
    local now, age = Clock.wallMs(), worldAge()
    if not state then
        state = { base = "mp-" .. safe(name, 100), since = now, first = age }
        servers[name] = state
    end
    if state.key then return state.key end
    if age ~= nil then
        if state.first == nil then state.first = age
        elseif age ~= state.first then state.clockSeen = true end
    end
    local waited = now - state.since
    if waited < Owner.SETTLE_MS then return nil end
    if not state.clockSeen and waited < Owner.CLOCK_WAIT_MS then return nil end
    if state.retryAt and now < state.retryAt then return nil end
    state.retryAt = now + Owner.RETRY_MS
    settle(state)
    return state.key
end

function Owner.begin(isNewGame)
    servers, confirmed = {}, {}
    newGame = isNewGame == true
end

function Owner.world()
    local name = worldName()
    if not name then return nil end
    if not onServer() then return singlePlayer(name) end
    return server(name)
end

function Owner.stamp()
    local name = worldName()
    local state = name and servers[name]
    if not (state and state.key and state.clockSeen) then return false end
    return record(state, worldAge())
end

-- A character ----------------------------------------------------------------------------------------------------------

local function user(character)
    local name = Safe.call(character, "getUsername")
    name = name ~= nil and tostring(name) or ""
    if name == "" and onServer() then return nil end
    return name
end

function Owner.player(character)
    if character == nil then return nil end
    local name = user(character)
    if name == nil then return nil end
    return safe(name, 30) .. "-" .. string.format("%d", Num.of(Safe.call(character, "getPlayerNum"), 0))
end

function Owner.character(character)
    if character == nil then return nil end
    local player = Owner.player(character)
    local descriptor = Safe.call(character, "getDescriptor")
    local forename, surname = Safe.call(descriptor, "getForename"), Safe.call(descriptor, "getSurname")
    if player == nil or forename == nil or surname == nil then return nil end
    local name, number = player:match("^(.*)-(%d+)$")
    return name .. "-" .. safe(forename, 30) .. "-" .. safe(surname, 30) .. "-" .. number
end

function Owner.ready(character)
    if Owner.world() == nil then return false end
    return character == nil or Owner.character(character) ~= nil
end

return Owner
