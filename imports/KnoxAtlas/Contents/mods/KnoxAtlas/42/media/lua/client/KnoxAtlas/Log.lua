-- Structured log for improving the mod.
--
-- Every line in Logs/<date>_KnoxAtlas.txt is one JSON object:
--   n   sequence number            t   milliseconds since the mod loaded
--   g   in-game date and time      lv  D, I, W or E
--   ev  what kind of line          tr  trace id shared by one interaction
-- An interaction is written as ev="intent" (what the player asked for and the
-- state at that moment), any number of ev="step" lines (what the mod did and
-- why), and one ev="outcome" (what actually changed). tools/logview.py reads it.
--
-- Nothing in it names the person playing: no account or character name, Steam ID,
-- server address or chat is read for it, and the folder names in any path (an error's
-- file, a mod's folder) that would be theirs are cut out by Log.redact before a line
-- is written anywhere.
local Json = require "KnoxAtlas/Json"

local Log = { seq = 0, trace = 0, current = nil, sink = nil, detailed = true, enabled = true, perf = {}, faults = {}, recent = {} }

local start = getTimestampMs and getTimestampMs() or 0

local function clock()
    return getTimestampMs and (getTimestampMs() - start) or 0
end

local function gameTime()
    if not getGameTime then return nil end
    local gt = getGameTime()
    if not gt or not getPlayer or not getPlayer() then return nil end
    return string.format("%04d-%02d-%02d %02d:%02d", gt:getYear(), gt:getMonth() + 1, gt:getDay() + 1, gt:getHour(), gt:getMinutes())
end

-- A home folder (/home/<name>, /Users/<name>, X:\Users\<name>, \\server\share\Users\<name>, Documents and Settings\<name>)
-- and a Steam account's folder (userdata/<id>) become ~; the rest of the path is kept,
-- so a file and line still say where. Works on JSON text, where \ is written \\.
local HOMES = { "([%a]:[\\/]+[Uu][Ss][Ee][Rr][Ss][\\/]+)[^\\/\"]+", "(/home/)[^\\/\"]+", "(/Users/)[^\\/\"]+",
    "([Dd][Oo][Cc][Uu][Mm][Ee][Nn][Tt][Ss] [Aa][Nn][Dd] [Ss][Ee][Tt][Tt][Ii][Nn][Gg][Ss][\\/]+)[^\\/\"]+", "([Uu][Ss][Ee][Rr][Dd][Aa][Tt][Aa][\\/]+)%d+",
    -- A Users folder with no drive letter before it (a network share, \\server\share\Users\<name>).
    "([\\/][Uu][Ss][Ee][Rr][Ss][\\/]+)[^\\/\"]+" }
function Log.redact(text)
    -- Windows paths may come in any case: the quick test is on the lower-cased text.
    local low = string.lower(text)
    if not (string.find(low, "sers", 1, true) or string.find(text, "home/", 1, true) or string.find(low, "ettings", 1, true) or string.find(low, "serdata", 1, true)) then return text end
    for i = 1, #HOMES do text = string.gsub(text, HOMES[i], "%1~") end
    return text
end

function Log.write(level, ev, fields, trace)
    if not Log.enabled and level ~= "E" then return end
    if level == "D" and not Log.detailed then return end
    Log.seq = Log.seq + 1
    local line = { n = Log.seq, t = clock(), g = gameTime(), lv = level, ev = ev, tr = trace or (Log.current and Log.current.id) }
    if fields then for k, v in pairs(fields) do if line[k] == nil then line[k] = v end end end
    local text = Log.redact(Json.encode(line))
    Log.recent[#Log.recent + 1] = text
    if #Log.recent > 60 then table.remove(Log.recent, 1) end
    if Log.sink then Log.sink(text)
    elseif writeLog then writeLog("KnoxAtlas", text) end
    if (level == "E" or level == "W") and print then print("[KnoxAtlas] " .. text) end
end

function Log.debug(ev, fields) Log.write("D", ev, fields) end
function Log.info(ev, fields) Log.write("I", ev, fields) end
function Log.warn(ev, fields) Log.write("W", ev, fields) end
function Log.error(ev, fields) Log.write("E", ev, fields) end

-- A trace follows one interaction from intent to outcome.
local Trace = {}
Trace.__index = Trace

function Trace:step(what, fields)
    fields = fields or {}
    fields.what = what
    Log.write("I", "step", fields, self.id)
end

function Trace:finish(ok, result, fields)
    if self.done then return end
    self.done = true
    fields = fields or {}
    fields.intent, fields.ok, fields.result, fields.ms = self.intent, ok, result, clock() - self.began
    Log.write(ok and "I" or "W", "outcome", fields, self.id)
    if Log.current == self then
        -- A parent may have finished first; never go back to a finished one.
        local parent = self.parent
        while parent and parent.done do parent = parent.parent end
        Log.current = parent
    end
end

function Log.begin(intent, fields)
    Log.trace = Log.trace + 1
    local trace = setmetatable({ id = "i" .. tostring(Log.trace), intent = intent, began = clock(), parent = Log.current }, Trace)
    fields = fields or {}
    fields.intent = intent
    Log.write("I", "intent", fields, trace.id)
    Log.current = trace
    return trace
end

function Log.step(what, fields)
    if Log.current then Log.current:step(what, fields)
    else
        fields = fields or {}
        fields.what = what
        Log.write("I", "step", fields)
    end
end

-- Runs fn and returns ok, result. A failing hook is reported with the state the
-- mod was in. One that keeps failing without ever working in between rests for a
-- minute and is then tried again, so one bad assumption can neither break the game UI
-- nor flood the log, and a passing problem does not switch anything off for good.
local LIMIT, REST_MS, REPORTS = 8, 60000, 12
function Log.guard(name, fn, ...)
    local fault = Log.faults[name]
    if fault and fault.off then
        if clock() < fault.off then return false end
        fault.off = nil
    end
    local before = clock()
    local depth = Log.current
    local ok, a, b = pcall(fn, ...)
    local spent = clock() - before
    local p = Log.perf[name]
    if not p then p = { n = 0, ms = 0, max = 0 } Log.perf[name] = p end
    p.n, p.ms = p.n + 1, p.ms + spent
    if spent > p.max then p.max = spent end
    if ok then
        if fault then fault.n = 0 end
        return true, a, b
    end
    fault = fault or { n = 0, reports = 0 }
    Log.faults[name] = fault
    fault.n = fault.n + 1
    local resting = fault.n >= LIMIT
    if resting then fault.off = clock() + REST_MS end
    if fault.reports < REPORTS and (fault.n <= 3 or resting) then
        fault.reports = fault.reports + 1
        local snap = Log.snapshot and Log.snapshot() or nil
        Log.error("fault", { hook = name, message = tostring(a), count = fault.n, resting = resting,
            intent = Log.current and Log.current.intent, state = snap })
    end
    while Log.current and Log.current ~= depth do
        local open = Log.current
        open:finish(false, "fault: " .. tostring(a))
        if Log.current == open then Log.current = open.parent end
    end
    if resting and not fault.told then
        fault.told = true
        if Log.onRest then pcall(Log.onRest, name) end
    end
    return false
end

-- Wraps fn so it can be handed to an event or stored as a method.
function Log.guarded(name, fn)
    return function(...)
        local ok, a, b = Log.guard(name, fn, ...)
        if ok then return a, b end
        return nil
    end
end

-- Written once a minute so slow hooks can be found without a profiler.
function Log.flushPerf()
    local rows = {}
    for name, p in pairs(Log.perf) do
        if p.ms > 0 then rows[name] = { n = p.n, ms = p.ms, max = p.max } end
    end
    Log.perf = {}
    Log.debug("perf", { hooks = rows })
end

return Log
