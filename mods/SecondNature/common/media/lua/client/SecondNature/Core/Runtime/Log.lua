-- The one log service. Every module writes its own bounded, rotating set of
-- files, so a busy module cannot rotate away another module's lines:
--
--   Zomboid/Lua/SecondNature/log/<module>/log-1.txt .. log-5.txt  (4 MiB each)
--   Zomboid/Lua/SecondNature/log/<module>/index.txt                (last slot used)
--
-- Lines are buffered and written in batches (a time or size threshold, at
-- once for a warning or an error, and whenever Log.flush() is called: the
-- runtime calls it on save, on disconnect and every minute). A session starts
-- in the slot after the previous one, so earlier sessions stay readable until
-- five newer ones have pushed them out.
--
-- One line per event, plain text, easy to grep:
--
--   12:04:33.218 w9d08:41 autopilot #142 I trip.outbound trace=i3 need=water item="Water Bottle"
--   time         world    module    seq  level (D detail, I event, W warn, E error)  event  key=value ...
--
-- Nothing here runs at load: no event is subscribed and no file is touched
-- until a logger is used. Logging never throws: a failure inside it is printed
-- once and the action that logged carries on.
local Log = {}

local OFF, NORMAL, DETAILED = 1, 2, 3
Log.levels = { off = OFF, normal = NORMAL, detailed = DETAILED }

-- Read on every use, so a test or a settings page can change them.
Log.config = {
    root = "SecondNature/log/",
    slots = 5, slotBytes = 4 * 1024 * 1024,
    flushMs = 15000, flushLines = 200, flushChars = 128 * 1024,
    lineChars = 16000, valueChars = 2000,
    ringLines = 200,
    rateMs = 10000, rateLines = 60,       -- a runaway event name is counted, not written, past this
    heartbeatMs = 30000,
    repeatEvery = 100,                    -- Log.guard repeats one message every Nth time
    restAfter = 8, restMs = 60000,        -- Log.guard rests a site after this many failures in a row
}

local loggers, sites = {}, {}
local Logger, Trace = {}, {}
Logger.__index, Trace.__index = Logger, Trace
local sessionText = ""

local function now() return getTimestampMs and getTimestampMs() or 0 end

-- Redaction -----------------------------------------------------------------

-- A home folder (/home/<name>, /Users/<name>, X:\Users\<name>, \\server\share\Users\<name>,
-- Documents and Settings\<name>) and a Steam account folder (userdata/<id>) become ~; the rest of
-- the path stays, so a file and line still say where. Applied to every value before it is quoted.
local HOMES = { "([%a]:[\\/]+[Uu][Ss][Ee][Rr][Ss][\\/]+)[^\\/\"]+", "(/home/)[^\\/\"]+", "(/Users/)[^\\/\"]+",
    "([Dd][Oo][Cc][Uu][Mm][Ee][Nn][Tt][Ss] [Aa][Nn][Dd] [Ss][Ee][Tt][Tt][Ii][Nn][Gg][Ss][\\/]+)[^\\/\"]+",
    "([Uu][Ss][Ee][Rr][Dd][Aa][Tt][Aa][\\/]+)%d+",
    "([\\/][Uu][Ss][Ee][Rr][Ss][\\/]+)[^\\/\"]+" }

function Log.redact(text)
    text = tostring(text)
    local low = string.lower(text)
    if not (string.find(low, "sers", 1, true) or string.find(text, "home/", 1, true)
        or string.find(low, "ettings", 1, true) or string.find(low, "serdata", 1, true)) then return text end
    for index = 1, #HOMES do text = string.gsub(text, HOMES[index], "%1~") end
    return text
end

-- Values ----------------------------------------------------------------------

local function safeString(v)
    local ok, text = pcall(tostring, v)
    return ok and text or "?"
end

local function clean(text)
    text = Log.redact(text):gsub("[%c]+", " ")
    local limit = Log.config.valueChars
    if #text > limit then text = text:sub(1, limit) .. "..." end
    return text
end

local value

-- A table is shown one level deep: arrays as [a,b], maps as {k=v,k=v} in key order.
local function shallow(t, depth)
    local keys, array = {}, true
    for k in pairs(t) do
        keys[#keys + 1] = k
        if type(k) ~= "number" then array = false end
    end
    if #keys == 0 then return "[]" end
    local out = {}
    if array then
        for index = 1, #t do
            out[#out + 1] = depth > 0 and type(t[index]) == "table" and shallow(t[index], depth - 1) or value(t[index], true)
            if #out >= 30 then out[#out + 1] = "..."; break end
        end
        return "[" .. table.concat(out, ",") .. "]"
    end
    local names = {}
    for _, k in ipairs(keys) do names[#names + 1] = { safeString(k), k } end
    for i = 2, #names do
        local item, j = names[i], i - 1
        while j >= 1 and names[j][1] > item[1] do names[j + 1] = names[j]; j = j - 1 end
        names[j + 1] = item
    end
    for _, pair in ipairs(names) do
        local v = t[pair[2]]
        out[#out + 1] = pair[1] .. "=" .. (depth > 0 and type(v) == "table" and shallow(v, depth - 1) or value(v, true))
        if #out >= 30 then out[#out + 1] = "..."; break end
    end
    return "{" .. table.concat(out, ",") .. "}"
end

-- inner: a value inside a table, quoted when it holds a delimiter but never brace-passed.
function value(v, inner)
    local kind = type(v)
    if kind == "number" then
        if v ~= v then return "nan" end
        if v == math.floor(v) and math.abs(v) < 1e12 then return string.format("%d", v) end
        return (string.format("%.4f", v):gsub("0+$", ""):gsub("%.$", ""))
    elseif kind == "boolean" then
        return v and "true" or "false"
    elseif kind == "table" then
        return shallow(v, 1)
    end
    local text = clean(kind == "string" and v or safeString(v))
    -- Describers return a braced group ({Base.Axe#12 in=bag}); it is kept as one value.
    if not inner and text:sub(1, 1) == "{" and text:sub(-1) == "}" then return text end
    if text == "" or text:find("[%s=|\"]") or (inner and text:find("[,{}%[%]]")) then
        return '"' .. text:gsub('"', "'") .. '"'
    end
    return text
end
Log.value = value

-- fields is a map (keys in sorted order) or an ordered list {"key", value, "key", value}.
-- A nil value is skipped, so callers can pass optional evidence without branching.
local function encode(out, fields)
    if type(fields) ~= "table" then return end
    local top = 0
    for k in pairs(fields) do
        if type(k) == "number" and k > top then top = k end
    end
    if top > 0 then
        for index = 1, top, 2 do
            if fields[index] ~= nil and fields[index + 1] ~= nil then
                out[#out + 1] = clean(fields[index]) .. "=" .. value(fields[index + 1])
            end
        end
        return
    end
    local names = {}
    for k, v in pairs(fields) do names[#names + 1] = { safeString(k), v } end
    for i = 2, #names do
        local item, j = names[i], i - 1
        while j >= 1 and names[j][1] > item[1] do names[j + 1] = names[j]; j = j - 1 end
        names[j + 1] = item
    end
    for _, pair in ipairs(names) do out[#out + 1] = clean(pair[1]) .. "=" .. value(pair[2]) end
end

-- Kahlua counts UTF-16 code units. The game writes UTF-8, at most three bytes per unit.
local function byteBudget(text)
    local nonAscii = text:gsub("[%z\1-\127]+", "")
    return #text + 2 * #nonAscii
end

-- Time ----------------------------------------------------------------------------

local function clock()
    local stamp = now()
    local ok, text = pcall(function() return os.date("%H:%M:%S") end)
    return string.format("%s.%03d", ok and text or "--:--:--", stamp % 1000)
end

local function world()
    local ok, text = pcall(function()
        local time = getGameTime()
        local hours = time:getTimeOfDay()
        return string.format("w%dd%02d:%02d", time:getNightsSurvived(), math.floor(hours), math.floor(hours * 60) % 60)
    end)
    return ok and text or "w?"
end

-- Files -----------------------------------------------------------------------------
-- Everything is relative to Zomboid/Lua and ends in .txt (the game refuses other extensions).

local function write(name, text, append)
    if not getFileWriter then return false end
    local ok, done = pcall(function()
        local writer = getFileWriter(name, true, append)
        if not writer then return false end
        local wrote = pcall(writer.write, writer, text)
        pcall(writer.close, writer)
        return wrote
    end)
    return ok and done == true
end

local function readFirstLine(name)
    if not getFileReader then return nil end
    local ok, line = pcall(function()
        local reader = getFileReader(name, false)
        if not reader then return nil end
        local text = reader:readLine()
        reader:close()
        return text
    end)
    return ok and line or nil
end

local function note(text)
    if print then print("[SecondNature] " .. text) end
end

-- The game's writer keeps quiet about a failed write (a full disk, a read-only folder), so the
-- first flush of a logger writes a token to a file of its own and reads it back.
local function verified(self)
    local token = "ok " .. tostring(now()) .. " " .. self.id
    local name = self.dir .. "check.txt"
    local back = write(name, token .. "\n", false) and readFirstLine(name)
    if tostring(back) == token then return true end
    note("log folder " .. Log.redact("Zomboid/Lua/" .. self.dir) .. " is not writable; " .. self.id .. " lines stay in memory")
    self.warned = true
    return false
end

local function header(self)
    local game, mode = "?", "singleplayer"
    pcall(function() game = tostring(getCore():getVersionNumber()) end)
    pcall(function() if isClient() then mode = "multiplayer client" end end)
    return clean("Second Nature log " .. self.id .. " | game " .. game .. " | " .. mode
        .. (sessionText ~= "" and (" | " .. sessionText) or ""))
end

local function chooseSlot(self)
    local config = Log.config
    local number = tonumber(readFirstLine(self.dir .. "index.txt"))
    if not (number and number >= 1 and number <= config.slots and number == math.floor(number)) then number = 0 end
    self.slot, self.written = number % config.slots + 1, 0
    if not self.checked then
        self.checked = true
        verified(self)
    end
end

local function rotate(self)
    self.slot, self.written = self.slot % Log.config.slots + 1, 0
end

-- Writes the buffer, slot by slot, and keeps whatever could not be written.
local function flushNow(self)
    local config = Log.config
    local lines = self.buffer
    if #lines == 0 then return true end
    if self.dropped > 0 then
        self.seq = self.seq + 1
        table.insert(lines, 1, string.format("%s %s %s #%d W log.dropped lines=%d", clock(), world(), self.id, self.seq, self.dropped))
        self.dropped = 0
    end
    if not self.slot then chooseSlot(self) end
    local index, count = 1, #lines
    while index <= count do
        local fresh = self.written == 0
        local used = 0
        local head = fresh and header(self) or nil
        if head then used = byteBudget(head) + 1 end
        local last = index - 1
        while last < count do
            local bytes = byteBudget(lines[last + 1]) + 1
            -- A fresh file takes its first line even if the line alone is over the limit.
            if used + bytes + self.written > config.slotBytes and not (fresh and last < index) then break end
            used, last = used + bytes, last + 1
        end
        if last < index then
            rotate(self)
        else
            local text = table.concat(lines, "\n", index, last) .. "\n"
            if head then text = head .. "\n" .. text end
            if not (write(self.dir .. "log-" .. self.slot .. ".txt", text, not fresh)
                and (not fresh or write(self.dir .. "index.txt", self.slot .. "\n", false))) then
                -- An append can fail after writing part of the batch: start the rest in a fresh slot.
                if not fresh then rotate(self) end
                local rest = {}
                for position = index, count do rest[#rest + 1] = lines[position] end
                self.buffer = rest
                local chars = 0
                for _, line in ipairs(rest) do chars = chars + #line + 1 end
                self.chars = chars
                return false
            end
            self.written = self.written + used
            index = last + 1
            if index <= count then rotate(self) end
        end
    end
    self.buffer, self.chars, self.at = {}, 0, nil
    return true
end

function Logger:flush()
    if #self.buffer == 0 then return true end
    local ok, done = pcall(flushNow, self)
    if ok and done then
        self.failed, self.warned = false, false
        self.at = nil
        return true
    end
    -- Retry on the next time threshold, not on every line.
    self.at = now()
    if not self.failed then
        self.failed = true
        if not self.warned then note("log write failed for " .. self.id .. (ok and "" or (": " .. clean(done))) .. "; lines are kept in memory") end
    end
    return false
end

local function flushDue(self, t)
    local config = Log.config
    if self.at and (t < self.at or t - self.at >= config.flushMs
        or (not self.failed and (#self.buffer >= config.flushLines or self.chars >= config.flushChars))) then
        self:flush()
    end
end

-- Loggers ----------------------------------------------------------------------------------

local function newLogger(id)
    return setmetatable({ id = id, dir = Log.config.root .. id .. "/", level = NORMAL,
        buffer = {}, chars = 0, at = nil, failed = false, dropped = 0,
        seq = 0, traceCount = 0, current = nil, ring = {}, ringNext = 0, ringCount = 0,
        slot = nil, written = 0, checked = false, rates = {}, last = {}, beats = {} }, Logger)
end

-- The logger of one module, or of "core". Its files are created at its first flush.
function Log.module(id)
    local name = tostring(id == nil and "core" or id):gsub("[^%w_%-]", "_")
    if name == "" then name = "core" end
    local logger = loggers[name]
    if not logger then
        logger = newLogger(name)
        loggers[name] = logger
    end
    return logger
end

local function levelOf(self)
    local source = self.level
    if type(source) == "function" then
        local ok, result = pcall(source)
        source = ok and result or NORMAL
    end
    if type(source) == "string" then source = Log.levels[string.lower(source)] end
    if type(source) ~= "number" then return NORMAL end
    return source < OFF and OFF or source > DETAILED and DETAILED or math.floor(source)
end

-- level: "off", "normal" or "detailed" (or 1..3), or a function returning one, read at every line.
-- Warnings and errors are written at every level.
function Logger:setLevel(level) self.level = level end

function Logger:levelName()
    local number = levelOf(self)
    return number == OFF and "off" or number == DETAILED and "detailed" or "normal"
end

-- Whether a line at this level would be written, so a caller can skip building what only it holds.
function Logger:enabled(minimum)
    local wanted = minimum
    if type(wanted) == "string" then wanted = Log.levels[string.lower(wanted)] end
    return levelOf(self) >= (wanted or NORMAL)
end

-- A runaway loop must be visible without becoming the log. Past the budget, lines are counted
-- and the count is reported when the window closes.
local function admitted(self, name, t)
    local config = Log.config
    local rate = self.rates[name]
    if not rate or t < rate.at or t - rate.at >= config.rateMs then
        if rate and rate.dropped > 0 then
            self.seq = self.seq + 1
            self:enqueue(string.format("%s %s %s #%d W log.suppressed event=%s lines=%d windowMs=%d",
                clock(), world(), self.id, self.seq, name, rate.dropped, config.rateMs), t)
        end
        rate = { at = t, lines = 0, dropped = 0 }
        self.rates[name] = rate
    end
    rate.lines = rate.lines + 1
    if rate.lines <= config.rateLines then return true end
    rate.dropped = rate.dropped + 1
    return false
end

function Logger:enqueue(line, t)
    local config = Log.config
    if #line > config.lineChars then line = line:sub(1, config.lineChars - 3) .. "..." end
    if #self.buffer == 0 then self.at = t end
    self.buffer[#self.buffer + 1] = line
    self.chars = self.chars + #line + 1
    self.ringNext = self.ringNext % config.ringLines + 1
    self.ring[self.ringNext] = line
    if self.ringCount < config.ringLines then self.ringCount = self.ringCount + 1 end
    -- On a persistent write failure keep the most recent evidence.
    while #self.buffer > config.flushLines * 2 or self.chars > config.flushChars * 3 do
        self.chars = self.chars - #self.buffer[1] - 1
        table.remove(self.buffer, 1)
        self.dropped = self.dropped + 1
    end
    return line
end

local function emit(self, kind, name, fields, traceId, pre)
    if kind == "D" then
        if levelOf(self) < DETAILED then return end
    elseif kind == "I" then
        if levelOf(self) < NORMAL then return end
    end
    local t = now()
    name = clean(name)
    if not admitted(self, name, t) then return end
    self.seq = self.seq + 1
    local parts = {}
    traceId = traceId or (self.current and self.current.id)
    if traceId then parts[1] = "trace=" .. traceId end
    encode(parts, pre)
    encode(parts, fields)
    local body = #parts > 0 and (name .. " " .. table.concat(parts, " ")) or name
    local line = self:enqueue(string.format("%s %s %s #%d %s %s", clock(), world(), self.id, self.seq, kind, body), t)
    if kind == "W" or kind == "E" then
        if print then print("[SecondNature] " .. self.id .. (kind == "E" and " ERROR " or " WARN ") .. body) end
        -- A crash or a quit without saving would take the pending batch with it.
        if not self.failed then self:flush() end
    else
        flushDue(self, t)
    end
end

local complained = false
local function safeEmit(self, kind, name, fields, traceId, pre)
    local ok, err = pcall(emit, self, kind, name, fields, traceId, pre)
    if not ok and not complained then
        complained = true
        note("log line failed for " .. safeString(name) .. ": " .. safeString(err))
    end
end

function Logger:event(name, fields) safeEmit(self, "I", name, fields) end
function Logger:detail(name, fields) safeEmit(self, "D", name, fields) end
function Logger:warn(name, fields) safeEmit(self, "W", name, fields) end
function Logger:error(name, fields) safeEmit(self, "E", name, fields) end

-- Repeating the same decision is not news. Only a changed signature is logged; the previous one
-- reports how long it held and how often it was evaluated.
function Logger:change(name, signature, fields)
    if not self:enabled(NORMAL) then return false end
    local t, previous = now(), self.last[name]
    if previous and previous.signature == signature then
        previous.count = previous.count + 1
        return false
    end
    self.last[name] = { signature = signature, at = t, count = 1 }
    local pre = previous and { "heldMs", t - previous.at, "evaluations", previous.count } or nil
    safeEmit(self, "I", name, fields, nil, pre)
    return true
end

-- A detailed line at most every heartbeatMs per name. Callers ask first, so a heartbeat they
-- would build for nothing is not built.
function Logger:heartbeatDue(name)
    if not self:enabled(DETAILED) then return false end
    local beat, t = self.beats[name], now()
    return not (beat and t >= beat and t - beat < Log.config.heartbeatMs)
end

function Logger:heartbeat(name, fields)
    if not self:heartbeatDue(name) then return end
    self.beats[name] = now()
    safeEmit(self, "D", name, fields)
end

-- The last count lines of this session, oldest first. With needle, only lines containing it
-- (plain text), so one view can show one player's or one trace's lines.
function Logger:recent(count, needle)
    local result, size = {}, Log.config.ringLines
    for offset = self.ringCount - 1, 0, -1 do
        -- (Kahlua's % keeps the sign of a negative left side, so wrap by hand.)
        local at = self.ringNext - offset
        if at < 1 then at = at + size end
        local line = self.ring[at]
        if line and (not needle or line:find(needle, 1, true)) then result[#result + 1] = line end
    end
    count = count or 80
    while #result > count do table.remove(result, 1) end
    return result
end

-- Traces ---------------------------------------------------------------------------------------
-- begin(intent) .. step(name) .. finish(outcome): every line between carries trace=<id>, and a
-- trace begun inside another names it as parent=<id>. While a trace is open, lines the logger
-- writes without a trace of their own belong to it.

function Logger:begin(intent, fields)
    self.traceCount = self.traceCount + 1
    local trace = setmetatable({ id = "i" .. self.traceCount, intent = tostring(intent), logger = self,
        began = now(), parent = self.current }, Trace)
    safeEmit(self, "I", "trace.begin", fields, trace.id,
        { "intent", trace.intent, "parent", trace.parent and trace.parent.id or nil })
    self.current = trace
    return trace
end

function Trace:step(name, fields)
    if self.done then return end
    safeEmit(self.logger, "I", "trace.step", fields, self.id, { "step", name })
end

function Trace:finish(outcome, fields)
    if self.done then return end
    self.done = true
    local logger = self.logger
    safeEmit(logger, "I", "trace.finish", fields, self.id,
        { "intent", self.intent, "outcome", outcome, "ms", now() - self.began })
    if logger.current == self then
        -- A parent may have finished first; never go back to a finished one.
        local parent = self.parent
        while parent and parent.done do parent = parent.parent end
        logger.current = parent
    end
end

-- Service-wide -------------------------------------------------------------------------------------

function Log.flush()
    local all = true
    for _, logger in pairs(loggers) do
        if not logger:flush() then all = false end
    end
    return all
end

-- Flushes the loggers whose time or size threshold has passed.
function Log.flushDue()
    local t = now()
    for _, logger in pairs(loggers) do flushDue(logger, t) end
end

-- A new world or a new connection: everything pending is written, and each module's next
-- write starts a fresh file in the next slot. text goes in each file's first line.
function Log.session(text)
    Log.flush()
    sessionText = text and clean(text) or sessionText
    for _, logger in pairs(loggers) do
        logger.slot, logger.written, logger.seq, logger.traceCount = nil, 0, 0, 0
        logger.current, logger.rates, logger.last, logger.beats = nil, {}, {}, {}
        logger.ring, logger.ringNext, logger.ringCount = {}, 0, 0
    end
end

function Log.path(id, slot)
    return "SecondNature/log/" .. tostring(id) .. "/log-" .. tostring(slot) .. ".txt"
end

-- Guards -----------------------------------------------------------------------------------------------

local function ownerOf(site)
    local prefix = tostring(site):match("^([^%.:/]+)")
    return prefix and loggers[prefix] or Log.module("core")
end

local function failure(state, site, err, depth)
    local config = Log.config
    local logger = state.logger
    state.fails = state.fails + 1
    local message = clean(safeString(err))
    local key = message
    if not state.seen[key] then
        state.distinct = state.distinct + 1
        if state.distinct > 20 then key = "(other)" end
    end
    local count = (state.seen[key] or 0) + 1
    state.seen[key] = count
    if count == 1 then
        logger:error("guard.fault", { site = site, message = message, consecutive = state.fails })
    elseif count % config.repeatEvery == 0 then
        logger:warn("guard.fault.repeat", { site = site, message = message, count = count })
    end
    -- Whatever trace the failed call left open ends here.
    while logger.current and logger.current ~= depth do
        local open = logger.current
        open:finish("fault", { message = message })
        if logger.current == open then logger.current = open.parent end
    end
    if state.fails >= config.restAfter then
        state.off = now() + config.restMs
        logger:warn("guard.rest", { site = site, failures = state.fails, restMs = config.restMs })
        if not state.told then
            state.told = true
            if Log.onRest then pcall(Log.onRest, site) end
        end
    end
end

local function finish(state, site, depth, ok, ...)
    if ok then
        if state.fails > 0 then state.fails = 0 end
        return ...
    end
    failure(state, site, (...), depth)
end

-- Calls fn(...) and returns everything it returns. A failure is logged once per site and message
-- (then every repeatEvery-th time) and ends any trace the call left open. A site that fails
-- restAfter times in a row rests for restMs (calls return nothing), then is tried once again; one
-- success clears the count. Log.onRest(site) is told once per site, for the UI to say so.
function Log.guard(site, fn, ...)
    local state = sites[site]
    if not state then
        state = { logger = ownerOf(site), fails = 0, seen = {}, distinct = 0 }
        sites[site] = state
    end
    if state.off then
        if now() < state.off then return end
        state.off = nil
    end
    local depth = state.logger.current
    return finish(state, site, depth, pcall(fn, ...))
end

-- fn wrapped so it can be handed to an event or stored as a method.
function Log.guarded(site, fn)
    return function(...) return Log.guard(site, fn, ...) end
end

function Log.resting(site)
    local state = sites[site]
    return state ~= nil and state.off ~= nil and now() < state.off
end

-- Describers -----------------------------------------------------------------------------------------------
-- Text for live game objects. Every getter is optional: a missing method or a refused call becomes
-- an absent field, never an error in what is being logged. The braced result is one log value.

local function get(object, method, ...)
    if object == nil then return nil end
    local fn = object[method]
    if type(fn) ~= "function" then return nil end
    local ok, result = pcall(fn, object, ...)
    if ok then return result end
end

local function isType(object, name)
    if not instanceof or object == nil then return false end
    local ok, result = pcall(instanceof, object, name)
    return ok and result == true
end

local function number(v, digits)
    if type(v) ~= "number" or v ~= v then return nil end
    if v == math.huge then return "inf" end
    return (string.format("%." .. (digits or 2) .. "f", v):gsub("(%..-)0+$", "%1"):gsub("%.$", ""))
end

local function add(out, name, v)
    if v ~= nil and v ~= "" then out[#out + 1] = name .. "=" .. tostring(v) end
end

local function flag(out, name, v) if v == true then out[#out + 1] = name end end

local function braces(out) return "{" .. table.concat(out, " ") .. "}" end

local function size(list)
    local n = get(list, "size")
    return type(n) == "number" and n or nil
end

local function xyz(object)
    local x, y, z = get(object, "getX"), get(object, "getY"), get(object, "getZ")
    if type(x) ~= "number" or type(y) ~= "number" then return nil end
    return math.floor(x) .. "," .. math.floor(y) .. "," .. math.floor(z or 0)
end

local describers = {}

-- A square, or a table with x, y, z: "x,y,z".
function describers.point(square)
    if square == nil then return "-" end
    if type(square) == "table" and square.x ~= nil and not square.getX then
        return tostring(square.x) .. "," .. tostring(square.y) .. "," .. tostring(square.z or 0)
    end
    return xyz(square) or "-"
end

function describers.square(square)
    if square == nil then return "{none}" end
    local out = { xyz(square) or "?" }
    local room = get(square, "getRoom")
    add(out, "room", room and get(room, "getName") or get(square, "isOutside") == true and "outside" or nil)
    if get(square, "canStand") == false then out[#out + 1] = "cannot-stand" end
    return braces(out)
end

-- Where a container is: a bag, a vehicle part, the main inventory, or a fixture or corpse on a square.
function describers.where(container)
    if container == nil then return "nowhere" end
    local bag = get(container, "getContainingItem")
    if bag then return "bag:" .. tostring(get(bag, "getFullType")) .. "#" .. tostring(get(bag, "getID")) end
    local part = get(container, "getVehiclePart")
    if part then
        return "vehicle:" .. tostring(get(get(part, "getVehicle"), "getScriptName")) .. "/" .. tostring(get(part, "getId"))
    end
    local parent = get(container, "getParent")
    if isType(parent, "IsoPlayer") then return "main-inventory" end
    local kind = isType(parent, "IsoDeadBody") and "corpse" or tostring(get(container, "getType"))
    local square = get(parent, "getSquare") or get(container, "getSourceGrid")
    local at = square and xyz(square)
    return kind .. (at and ("@" .. at) or "")
end

local function fluidText(fluid)
    if not fluid then return nil end
    if get(fluid, "isEmpty") == true then return "empty/" .. tostring(number(get(fluid, "getCapacity")) or "?") .. "L" end
    local primary = get(fluid, "getPrimaryFluid")
    local name = primary and (get(primary, "getFluidTypeString") or get(primary, "getTranslatedName")) or "unknown"
    return tostring(name) .. ":" .. tostring(number(get(fluid, "getAmount"), 3) or "?") .. "/"
        .. tostring(number(get(fluid, "getCapacity")) or "?") .. "L" .. (get(fluid, "isTainted") == true and ":TAINTED" or "")
end

function describers.item(item, player)
    if item == nil then return "{none}" end
    if isType(item, "IsoWorldInventoryObject") then item = get(item, "getItem") end
    local out = { tostring(get(item, "getFullType") or "?") .. "#" .. tostring(get(item, "getID") or "?") }
    add(out, "name", get(item, "getName") and ('"' .. tostring(get(item, "getName")):gsub('"', "'") .. '"') or nil)
    local holder = get(item, "getContainer")
    if holder then out[#out + 1] = "in=" .. describers.where(holder) end
    add(out, "w", number(get(item, "getUnequippedWeight")))
    local flags = {}
    flag(flags, "favorite", get(item, "isFavorite"))
    if player and get(player, "isEquipped", item) == true then flags[#flags + 1] = "equipped"
    elseif get(item, "isEquipped") == true then flags[#flags + 1] = "worn" end
    flag(flags, "broken", get(item, "isBroken"))
    flag(flags, "sealed", get(item, "isSealed"))
    if isType(item, "Food") then
        flag(flags, "rotten", get(item, "isRotten"))
        flag(flags, "frozen", get(item, "isFrozen"))
        flag(flags, "burnt", get(item, "isBurnt"))
    end
    if #flags > 0 then out[#out + 1] = "[" .. table.concat(flags, ",") .. "]" end
    local world = get(item, "getWorldItem")
    add(out, "fluid", fluidText((world and get(world, "getFluidContainer")) or get(item, "getFluidContainer")))
    if isType(item, "InventoryContainer") then
        local contents = get(item, "getInventory") or get(item, "getItemContainer")
        add(out, "holds", tostring(size(get(contents, "getItems")) or "?") .. "("
            .. tostring(number(get(contents, "getCapacityWeight"), 1) or "?") .. "/" .. tostring(number(get(contents, "getCapacity"), 0) or "?") .. ")")
    end
    if world then add(out, "ground", xyz(get(world, "getSquare"))) end
    return braces(out)
end

-- Where it is, how full, and what is in it (distinct types with counts, at most limit, default 12).
function describers.container(container, player, limit)
    if container == nil then return "{none}" end
    local out = { describers.where(container) }
    local parent = get(container, "getParent")
    local custom = parent and get(container, "getCustomName")
    if custom and custom ~= "" then out[#out + 1] = 'named="' .. tostring(custom):gsub('"', "'") .. '"' end
    if parent and not isType(parent, "IsoPlayer") and not get(container, "getContainingItem") then
        add(out, "sprite", get(parent, "getSpriteName") or get(get(parent, "getSprite"), "getName"))
    end
    if get(container, "isExplored") == false then out[#out + 1] = "unexplored" end
    local used = get(container, "getContentsWeight") or get(container, "getCapacityWeight")
    local capacity = player and get(container, "getEffectiveCapacity", player) or get(container, "getCapacity")
    if used or capacity then out[#out + 1] = "load=" .. tostring(number(used or 0, 1)) .. "/" .. tostring(number(capacity or 0, 0)) end
    if player and get(container, "isLockedToCharacter", player) == true then out[#out + 1] = "LOCKED" end
    local items = get(container, "getItems")
    local total = size(items) or 0
    out[#out + 1] = "items=" .. total
    local counts, order, more = {}, {}, 0
    for index = 0, math.min(total, 300) - 1 do
        local item = get(items, "get", index)
        local fluid = fluidText(get(get(item, "getWorldItem"), "getFluidContainer") or get(item, "getFluidContainer"))
        local name = tostring(get(item, "getFullType") or "?") .. (fluid and ("(" .. fluid .. ")") or "")
        if counts[name] then counts[name] = counts[name] + 1
        elseif #order < (limit or 12) then counts[name] = 1; order[#order + 1] = name
        else more = more + 1 end
    end
    for index, name in ipairs(order) do order[index] = counts[name] > 1 and (name .. "x" .. counts[name]) or name end
    if more > 0 or total > 300 then order[#order + 1] = "+more" end
    if #order > 0 then out[#out + 1] = "[" .. table.concat(order, ", ") .. "]" end
    return braces(out)
end

function describers.object(object)
    if object == nil then return "{none}" end
    local out = { tostring(get(object, "getObjectName") or "object") }
    add(out, "at", xyz(get(object, "getSquare")))
    add(out, "sprite", get(object, "getSpriteName"))
    add(out, "containers", get(object, "getContainerCount"))
    flag(out, "open", get(object, "IsOpen"))
    flag(out, "locked", get(object, "isLocked"))
    return braces(out)
end

function describers.vehicle(vehicle)
    if vehicle == nil then return "{none}" end
    return "{" .. tostring(get(vehicle, "getScriptName")) .. " key=" .. tostring(get(vehicle, "getKeyId"))
        .. " at=" .. tostring(xyz(vehicle) or "-") .. "}"
end

-- One queued action: its type and what it holds, how far it got.
function describers.action(action)
    if action == nil then return "{none}" end
    local out = { tostring(action.Type or "?") }
    add(out, "item", action.item and get(action.item, "getFullType"))
    add(out, "max", number(action.maxTime, 0))
    local native = action.action
    add(out, "progress", native and number(get(native, "getJobDelta")))
    flag(out, "started", get(native, "isStarted"))
    if action.result ~= nil then add(out, "result", action.result) end
    return braces(out)
end

-- The player's timed-action queue, first five, then the game's own count.
function describers.queue(player)
    if not ISTimedActionQueue or not ISTimedActionQueue.getTimedActionQueue then return "?" end
    local ok, timed = pcall(ISTimedActionQueue.getTimedActionQueue, player)
    if not ok or not timed then return "?" end
    local out, list = {}, timed.queue or {}
    for index, action in ipairs(list) do
        if index > 5 then out[#out + 1] = "+" .. (#list - 5); break end
        out[#out + 1] = describers.action(action)
    end
    local native = get(get(player, "getCharacterActions"), "size")
    return "[" .. table.concat(out, " > ") .. "]" .. (native and native > 0 and ("native:" .. native) or "")
end

function describers.posture(player)
    if get(player, "isDead") == true then return "dead" end
    if get(player, "isAsleep") == true then return "asleep" end
    if get(player, "getVehicle") then return "vehicle" end
    if get(player, "isSitOnGround") == true then return "floor" end
    if get(player, "isPlayerMoving") == true then return "moving" end
    return "standing"
end

local stats = { { "hunger", "HUNGER" }, { "thirst", "THIRST" }, { "endurance", "ENDURANCE" }, { "fatigue", "FATIGUE" },
    { "boredom", "BOREDOM" }, { "stress", "STRESS" }, { "pain", "PAIN" }, { "panic", "PANIC" }, { "unhappy", "UNHAPPINESS" },
    { "sick", "SICKNESS" } }

-- The survivor's needs as name:value pairs.
function describers.needs(player)
    local source, out = get(player, "getStats"), {}
    for _, row in ipairs(stats) do
        local key = CharacterStat and CharacterStat[row[2]]
        local v = key and source and get(source, "get", key)
        if type(v) == "number" then out[#out + 1] = row[1] .. ":" .. number(v) end
    end
    return table.concat(out, " ")
end

function describers.player(player)
    if player == nil then return "{none}" end
    local out = {}
    add(out, "at", xyz(player))
    add(out, "pose", describers.posture(player))
    local room = get(get(get(player, "getCurrentSquare"), "getRoom"), "getName")
    add(out, "room", room)
    local health = get(get(player, "getBodyDamage"), "getOverallBodyHealth")
    add(out, "hp", number(health, 1))
    local primary, secondary = get(player, "getPrimaryHandItem"), get(player, "getSecondaryHandItem")
    if primary or secondary then
        add(out, "hands", tostring(primary and get(primary, "getType") or "-") .. "+" .. tostring(secondary and get(secondary, "getType") or "-"))
    end
    local weight = number(get(player, "getInventoryWeight"), 1)
    if weight then add(out, "carry", weight .. "/" .. tostring(number(get(player, "getMaxWeight"), 0) or "?")) end
    local source = get(player, "getStats")
    local seen, chasing = get(source, "getNumVisibleZombies") or 0, get(source, "getNumChasingZombies") or 0
    if seen > 0 or chasing > 0 then add(out, "zombies", seen .. " seen/" .. chasing .. " chasing") end
    add(out, "queue", describers.queue(player))
    return braces(out)
end

-- Log.describe.item(item) and the rest: never throw, "{unreadable}" when a describer itself fails.
Log.describe = {}
for name, describe in pairs(describers) do
    Log.describe[name] = function(...)
        local ok, text = pcall(describe, ...)
        if ok then return text end
        return "{unreadable}"
    end
end

return Log
