-- One event per line: when, which job, what happened, why, and the state the
-- decision was made from. Everything goes to Zomboid/Lua/SecondNature/autopilot/log-N.txt;
-- console.txt only gets the few lines that matter without the file.
--
-- Reading a line:  12:04:33.218 w9d08:41 #142 job3 trip.outbound need=water ... | me=...
--   w = world day and clock, # = event number, job = session started by the player
local Snap = require "SecondNature/Autopilot/Snapshot"

local Log = {}
local OFF, DECISIONS, EVERYTHING = 1, 2, 3
Log.levels = {off=OFF, decisions=DECISIONS, everything=EVERYTHING}

local slots, slotLimit = 5, 4*1024*1024
local windowMs, windowLines = 10000, 60
local flushMs, flushLines, flushChars = 15000, 200, 128*1024
local heartbeatMs, valueLimit = 30000, 2000

local level = function() return EVERYTHING end
local buffer, bufferedChars, bufferedAt, failed = {}, 0, nil, false
local sequence = 0
local ring, ringLimit = {}, 200
local slot, written, header = nil, 0, ""
local rates, contexts = {}, {}

function Log.setLevelSource(source) level = source end

function Log.enabled(minimum)
    return (level() or EVERYTHING) >= (minimum or DECISIONS)
end

local function indexFile() return "SecondNature/autopilot/log-index.txt" end
function Log.fileName(number) return "SecondNature/autopilot/log-" .. tostring(number or slot or 1) .. ".txt" end

local function readSlot()
    if not getFileReader then return 0 end
    local ok, value = pcall(function()
        local reader = getFileReader(indexFile(), false)
        if not reader then return 0 end
        local line = reader:readLine()
        reader:close()
        local number = tonumber(line)
        if number and number >= 1 and number <= slots and number == math.floor(number) then return number end
        return 0
    end)
    return ok and value or 0
end

local function write(name, text, append)
    if not getFileWriter then return false end
    local ok, done = pcall(function()
        local writer = getFileWriter(name, true, append)
        if not writer then return false end
        local wrote = pcall(writer.write, writer, text)
        writer:close()
        return wrote
    end)
    return ok and done == true
end

-- Kahlua counts UTF-16 code units. The game writes UTF-8, at most three bytes per unit.
local function byteBudget(text)
    local nonAscii = text:gsub("[%z\1-\127]+", "")
    return #text + 2 * #nonAscii
end

local function bounded(text)
    if #text > flushChars then return text:sub(1, flushChars - 3) .. "..." end
    return text
end

local function enqueue(text, now)
    text = bounded(text)
    if #buffer == 0 then bufferedAt = now end
    buffer[#buffer + 1] = text
    bufferedChars = bufferedChars + #text + 1
    -- On a persistent write failure keep the most recent evidence.
    while #buffer > flushLines * 2 or bufferedChars > flushChars * 3 do
        bufferedChars = bufferedChars - #buffer[1] - 1
        table.remove(buffer, 1)
    end
    return text
end

local function clock()
    local now = getTimestampMs()
    local ok, text = pcall(function() return os.date("%H:%M:%S") end)
    return string.format("%s.%03d", ok and text or "--:--:--", now % 1000)
end

local function world()
    local time = getGameTime and getGameTime()
    if not time or not time.getWorldAgeHours then return "w?" end
    local ok, text = pcall(function()
        local hours = time:getTimeOfDay()
        return string.format("w%dd%02d:%02d", time:getNightsSurvived(), math.floor(hours), math.floor(hours * 60) % 60)
    end)
    return ok and text or "w?"
end

local function value(v)
    local kind = type(v)
    if kind == "number" then
        if v == math.floor(v) and math.abs(v) < 1e12 then return string.format("%d", v) end
        return (string.format("%.4f", v):gsub("0+$", ""):gsub("%.$", ""))
    end
    local text = tostring(v)
    if #text > valueLimit then text = text:sub(1, valueLimit) .. "..." end
    text = text:gsub("[%c]+", " ")
    if text == "" or text:find("[%s=|\"]") then return '"' .. text:gsub('"', "'") .. '"' end
    return text
end

-- fields is an ordered list {"key", value, ...}; a nil value is skipped, so
-- callers can pass optional evidence without building the list conditionally.
local function encode(fields, count)
    local out = {}
    for index = 1, count, 2 do
        if fields[index + 1] ~= nil then out[#out + 1] = tostring(fields[index]) .. "=" .. value(fields[index + 1]) end
    end
    return table.concat(out, " ")
end

local function context(player)
    local key = player and player.getPlayerNum and player:getPlayerNum() or -1
    local entry = contexts[key]
    if not entry then entry = {jobs=0, slot=key}; contexts[key] = entry end
    return entry
end

function Log.beginJob(player)
    local entry = context(player)
    entry.jobs = entry.jobs + 1
    entry.job = entry.jobs
    return entry.job
end

function Log.endJob(player) context(player).job = nil end

function Log.flush()
    if #buffer == 0 then return end
    local text = table.concat(buffer, "\n") .. "\n"
    local bytes = byteBudget(text)
    if not slot then slot = readSlot() % slots + 1 end
    if written + bytes > slotLimit then
        slot, written = slot % slots + 1, 0
    end
    local append = written > 0
    if not append then
        text = header .. "\n" .. text
        bytes = bytes + byteBudget(header) + 1
    end
    if write(Log.fileName(), text, append) and (append or write(indexFile(), tostring(slot) .. "\n", false)) then
        written = written + bytes
        buffer, bufferedChars, bufferedAt, failed = {}, 0, nil, false
    else
        -- An append can fail after writing part of the batch. Retry in a fresh slot.
        if append then slot, written = slot % slots + 1, 0 end
        bufferedAt, failed = getTimestampMs(), true
    end
end

local function flushDue(now)
    if bufferedAt and (now < bufferedAt or now - bufferedAt >= flushMs
        or (not failed and (#buffer >= flushLines or bufferedChars >= flushChars))) then Log.flush() end
end

function Log.flushDue() flushDue(getTimestampMs()) end

-- A runaway loop must be visible without becoming the log. Past the budget,
-- lines are counted and the count is reported when the window closes.
local function admitted(name, now)
    local rate = rates[name]
    if not rate or now < rate.at or now - rate.at >= windowMs then
        if rate and rate.dropped > 0 then
            sequence = sequence + 1
            enqueue(string.format("%s %s #%d log.suppressed event=%s lines=%d windowMs=%d",
                clock(), world(), sequence, name, rate.dropped, windowMs), now)
        end
        rate = {at=now, lines=0, dropped=0}
        rates[name] = rate
    end
    rate.lines = rate.lines + 1
    if rate.lines <= windowLines then return true end
    rate.dropped = rate.dropped + 1
    return false
end

local function emit(player, name, options, fields, count)
    local minimum = options.minimum or DECISIONS
    if not Log.enabled(minimum) then return end
    local now = getTimestampMs()
    if not admitted(name, now) then return end
    sequence = sequence + 1
    local entry = context(player)
    local body = name
    local encoded = encode(fields, count)
    if encoded ~= "" then body = body .. " " .. encoded end
    if options.me and player then
        -- Several events can describe one instant. Say so instead of repeating it.
        local me = Snap.player(player)
        if entry.me == me and entry.meAt == now then body = body .. " | me=#" .. entry.meSequence
        else
            body = body .. " | me=" .. me
            entry.me, entry.meAt, entry.meSequence = me, now, sequence
        end
    end
    local line = string.format("%s %s #%d %sjob%s %s", clock(), world(), sequence, entry.slot > 0 and ("p" .. entry.slot .. " ") or "",
        tostring(entry.job or "-"), body)
    line = enqueue(line, now)
    ring[#ring + 1] = {slot=entry.slot, line=line}
    if #ring > ringLimit then table.remove(ring, 1) end
    if options.console then print("[SecondNature] " .. name .. (encoded ~= "" and (" " .. encoded) or "")) end
    flushDue(now)
end

-- The four severities callers use. `me` means "attach the full survivor
-- state": the question a reader asks is always what the survivor was like.
function Log.event(player, name, ...) emit(player, name, {me=true}, {...}, select("#", ...)) end
function Log.detail(player, name, ...) emit(player, name, {minimum=EVERYTHING}, {...}, select("#", ...)) end
function Log.state(player, name, ...) emit(player, name, {minimum=EVERYTHING, me=true}, {...}, select("#", ...)) end
function Log.headline(player, name, ...) emit(player, name, {me=true, console=true}, {...}, select("#", ...)) end

-- Repeating the same decision is not news. Only a changed signature is
-- logged; the previous one reports how long it held and how often it recurred.
function Log.change(player, name, signature, ...)
    if not Log.enabled(DECISIONS) then return false end
    local entry = context(player)
    entry.last = entry.last or {}
    local now, previous = getTimestampMs(), entry.last[name]
    if previous and previous.signature == signature then
        previous.count = previous.count + 1
        return false
    end
    entry.last[name] = {signature=signature, at=now, count=1}
    local fields, count = {...}, select("#", ...)
    if previous then
        fields[count + 1], fields[count + 2] = "heldMs", now - previous.at
        fields[count + 3], fields[count + 4] = "evaluations", previous.count
        count = count + 4
    end
    emit(player, name, {me=true}, fields, count)
    return true
end

-- Whether a heartbeat would be written now: callers check before building one.
function Log.heartbeatDue(player)
    if not Log.enabled(EVERYTHING) then return false end
    local beat, now = context(player).beat, getTimestampMs()
    return not (beat and now >= beat and now - beat < heartbeatMs)
end

function Log.heartbeat(player, ...)
    if not Log.enabled(EVERYTHING) then return end
    local entry, now = context(player), getTimestampMs()
    if entry.beat and now >= entry.beat and now - entry.beat < heartbeatMs then return end
    entry.beat = now
    emit(player, "heartbeat", {minimum=EVERYTHING, me=true}, {...}, select("#", ...))
end

function Log.error(player, where, message, trace)
    print("[SecondNature] ERROR in " .. tostring(where) .. ": " .. tostring(message))
    emit(player, "error", {me=true}, {"where", where, "message", message, "trace", trace}, 6)
    -- An error, like a job's end or a death, is written at once: a crash or a quit without
    -- saving would otherwise take it with the pending batch.
    Log.flush()
end

-- This survivor's lines from this session, oldest first.
function Log.recent(player, count)
    local slotNumber, result = context(player).slot, {}
    for _, entry in ipairs(ring) do
        if entry.slot == slotNumber then result[#result + 1] = entry.line end
    end
    while #result > (count or 80) do table.remove(result, 1) end
    return result
end

function Log.start(version, lifestyle)
    Log.flush()
    header = string.format("Second Nature %s | Lifestyle %s | game %s | %s", tostring(version or "?"), tostring(lifestyle or "none"),
        getCore and getCore().getVersionNumber and tostring(getCore():getVersionNumber()) or "?",
        isClient and isClient() and "multiplayer client" or "singleplayer")
    header = bounded(header)
    contexts, rates, ring = {}, {}, {}
    -- A batch the flush above could not write is kept for the new session's first write.
    if #buffer == 0 then buffer, bufferedChars, bufferedAt, failed = {}, 0, nil, false end
    slot, written = readSlot() % slots + 1, 0
end

return Log
