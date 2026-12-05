-- Why a result is on the list (PRD QRY-08): for every condition of the query, what it
-- matched; the evidence class of the result; and how long ago it was seen, where that is
-- known. Plain Lua: `say(key, ...)` is the translation (UI_SecondNature_map_<key>) and `ago(hours)`
-- the way a span is written, so tests can stand in for the game's.
--
-- A reason is what Query.eval gives for one condition: "code" or "code=detail", where the
-- detail is the word asked for (name, ID, alias, close spelling, pattern, note), what the
-- record holds (a field: "cat=tool", "age=8"), or the condition left out ("not=claw").
local Access = require "SecondNature/Map/Access"
local Why = {}

function Why.split(reason)
    local code, detail = string.match(reason, "^([^=]+)=(.*)$")
    if code then return code, detail end
    return reason, nil
end

-- Reasons with a sentence of their own; every other code is a field and reads "field: value".
local OWN = { name = true, id = true, alias = true, typo = true, pattern = true, note = true, explanation = true, makes = true, needs = true,
    ["not"] = true, unknown = true, known = true }
-- Fields whose value reads better with a unit.
local UNIT = { age = true, weight = true, seen = true, count = true, along = true, floor = true }

-- The sentences for a list of reasons, each reason once.
function Why.reasons(list, say)
    local out, said, codes, shorts = {}, {}, {}, {}
    for _, reason in ipairs(list or {}) do
        if not said[reason] then
            said[reason] = true
            local code, detail = Why.split(reason)
            if OWN[code] then out[#out + 1] = say("why_" .. code, detail or "")
            elseif UNIT[code] and detail then out[#out + 1] = say((code == "seen" and detail == "1") and "why_f_seenOne" or ("why_f_" .. code), detail)
            else out[#out + 1] = say("why_field", code, detail or "") end
            codes[#codes + 1] = code
            -- A value not known and a value known are states: they have a shorter wording for a row with no room for the sentence.
            if code == "unknown" then shorts[#codes] = say("why_unknownShort", detail or "")
            elseif code == "known" then shorts[#codes] = say("why_knownShort", detail or "") end
        end
    end
    -- The code of each reason as well, so that a row can tell the ones that are a state ("no known age", "has a known age") from the rest,
    -- and the shorter wording of those.
    return out, codes, shorts
end

-- The evidence classes of a result as one phrase, with its age where it has one:
-- result.evidence = { "seen", "likely" } and result.newest the world age (hours) of the
-- last look. Nil for what has no evidence class (a setting, a source).
function Why.evidence(result, say, ago)
    local list = result.evidence
    if type(list) ~= "table" or #list == 0 then return nil end
    local out = {}
    for _, e in ipairs(list) do
        if e == "seen" then out[#out + 1] = result.newest and say("ev_seen", ago(result.newest)) or say("ev_seenNoAge")
        else out[#out + 1] = say("ev_" .. e) end
    end
    return table.concat(out, ", ")
end

-- The same in fewer words, for a row with no room for them (Rows.subText): "Seen 2 h ago", "In loot tables".
-- The evidence one class at a time, in full or short, so that a row can break a line between two of them and never inside one.
function Why.evidenceParts(result, say, ago, short)
    local list = result.evidence
    if type(list) ~= "table" or #list == 0 then return nil end
    local out = {}
    for _, e in ipairs(list) do
        if e == "seen" then
            if short then out[#out + 1] = result.newest and say("ev_seenShort", ago(result.newest)) or say("ev_seenNoAgeShort")
            else out[#out + 1] = result.newest and say("ev_seen", ago(result.newest)) or say("ev_seenNoAge") end
        else out[#out + 1] = say("ev_" .. e .. (short and "Short" or "")) end
    end
    return out
end

-- What the game's loot multiplier is where a chance was worked out, where that is not simply the
-- one the loot tables were read at (Search.lootNote): note = { zone, near, here, elsewhere,
-- tables, rural, whole }, here (under a Region zone with no name), elsewhere (the game's in a
-- named region or none) and tables (what the chances were read at) as percentages of the
-- starting loot, nil where not known; rural is RuralLooted and whole the number the game takes
-- of it. `near`: about the buildings an area counts, said so.
function Why.loot(note, say)
    if not note or not note.zone then return nil end
    local function pct(v) return v and tostring(math.floor(v + 0.5)) or "?" end
    local rural = say("why_ruralAs", note.rural ~= nil and tostring(note.rural) or "?", note.whole ~= nil and tostring(note.whole) or "?")
    local line = say("why_loot_" .. note.zone, pct(note.here), pct(note.elsewhere), pct(note.tables), rural)
    if note.near then line = say("why_lootNear", line) end
    return line
end

-- A few words for a row that has no room for the sentence (Why.loot says the rest).
local TAGS = { nameless = "lootTag_nameless", partly = "lootTag_partly", unknown = "lootTag_unknown", rule = "lootTag_rule", empty = "lootTag_empty", kind = "lootTag_kind" }
function Why.lootTag(note, say)
    local key = note and TAGS[note.zone]
    return key and say(key) or nil
end
-- The sentence for loot being off (Search.lootOff: "off" or "nameless"), nil when it is not.
function Why.lootOff(state, say)
    if state == "off" then return say("lootOff") end
    if state == "nameless" then return say("lootOffNameless") end
    return nil
end
-- The same in a few words, for a row with no room for the sentence.
function Why.lootOffShort(state, say)
    if state == "off" then return say("lootOffShort") end
    if state == "nameless" then return say("lootOffShortNameless") end
    return nil
end
-- A chance's word with that tag after it, where there is one: "Likely (maybe region with no name)".
function Why.tagged(word, note, say)
    local tag = Why.lootTag(note, say)
    if tag then return word .. " (" .. tag .. ")" end
    return word
end

-- The whole explanation of a result, one line for each thing worth saying, for the "Why this
-- result" menu (a row on the list is one line cut to fit, and says the same things shorter):
--   its kind; each condition of the query and what it matched; for a result found by ALL_OF,
--   what was asked of where and how much was seen; where the game's loot there is not the
--   tables', what it is (Why.loot); for a place a source lists, which sources
--   and whether they agree; each class of evidence with its age where it has one; and when
--   it was last seen, or that it never was (for what can be seen at all).
-- `env` = { say(key, ...), ago(world age in hours) = how long ago as text, chance(value) = the
-- word of a chance (Loot.word), source(id) = the name of a source }.
local SEEABLE = { item = true, model = true }
-- What the game defines, found by name with nothing known of where (Defs): a trait, profession or skill is in no place at
-- all; a fluid is held by pumps, taps and containers, which is not looked up here, so it is not said to be nowhere.
local DEFINED = { fluid = "why_definedFluid", trait = "why_definedNoPlace", profession = "why_definedNoPlace", skill = "why_definedNoPlace" }

-- How many whole days before `now` (real seconds) a source's date was: the manifest's `updated`,
-- "2026-11-20" or an ISO date-time ("2026-11-20T08:00:00Z", of which the date is read and the time
-- and zone are not). A date has no time of day, so the days are counted from the midnight (UTC)
-- that starts it, and the age is right to within a day. Where it cannot be had it is nil and why:
-- "none" (no date given), "unread" (given, but not a calendar day in that form), "future" (a day
-- after today) or "clock" (no clock). Nothing is made up for any of them.
local MONTH = { 31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 }
function Why.dateDays(date, now)
    if date == nil or date == false or date == "" then return nil, "none" end
    if type(date) ~= "string" then return nil, "unread" end
    local y, m, d, rest = string.match(date, "^(%d%d%d%d)-(%d%d)-(%d%d)(.*)$")
    if not y or (rest ~= "" and not string.match(rest, "^T%d%d:%d%d")) then return nil, "unread" end
    y, m, d = tonumber(y), tonumber(m), tonumber(d)
    if y < 1970 or m < 1 or m > 12 then return nil, "unread" end
    local leap = (y % 4 == 0 and y % 100 ~= 0) or y % 400 == 0
    if d < 1 or d > (m == 2 and leap and 29 or MONTH[m]) then return nil, "unread" end
    if type(now) ~= "number" then return nil, "clock" end
    -- Days from 1970-01-01 to that day (the civil calendar's own count).
    local yy = m <= 2 and y - 1 or y
    local era = math.floor(yy / 400)
    local yoe = yy - era * 400
    local doy = math.floor((153 * (m + (m > 2 and -3 or 9)) + 2) / 5) + d - 1
    local doe = yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) + doy
    local days = era * 146097 + doe - 719468
    local age = math.floor((now - days * 86400) / 86400)
    if age < 0 then return nil, "future" end
    return age
end

-- The age of a listed place's data: the oldest of the dates its sources in use give (v.dates, by
-- source), in days, or nil when any of them gives none that can be read: then it is not known.
function Why.listedAge(v, now)
    local oldest = nil
    for _, id in ipairs(v.sources or {}) do
        local days = Why.dateDays(v.dates and v.dates[id] or nil, now)
        if not days then return nil end
        if not oldest or days > oldest then oldest = days end
    end
    return oldest
end

-- The short tag of a row: "data 9 d old", or "age not known".
function Why.listedTag(v, now, say)
    local days = Why.listedAge(v, now)
    return days and say("listedAge", say("listedDays", tostring(days))) or say("listedAgeNone")
end

-- The tag in fewer words: "9 d old", "age ?".
function Why.listedTagShort(v, now, say)
    local days = Why.listedAge(v, now)
    return days and say("listedAgeShort", say("listedDays", tostring(days))) or say("listedAgeNoneShort")
end

-- One source's date, as a line of Why this result: what it says, or why its age is not known.
local function dateLine(name, date, now, say)
    local days, why = Why.dateDays(date, now)
    if days then return say("why_listedAge", name, date, say("listedDays", tostring(days))) end
    if why == "unread" then return say("why_listedAgeUnread", name, tostring(date)) end
    if why == "future" then return say("why_listedAgeFuture", name, tostring(date)) end
    if why == "clock" then return say("why_listedAgeClock") end
    return say("why_listedAgeNone", name)
end

function Why.lines(result, env)
    local say, out = env.say, {}
    out[#out + 1] = say("why_kind", say("kind_" .. tostring(result.kind)))
    local reasons = Why.reasons(result.why, say)
    for _, sentence in ipairs(reasons) do out[#out + 1] = say("why_matched", sentence) end
    if result.parts then
        -- Found by ALL_OF: every part, where, and how much of it was seen.
        if result.kind == "stop" then out[#out + 1] = say("stopSupplies", table.concat(result.here or {}, ", "))
        else
            -- With no chance given, only that they were not seen together is known.
            local how = result.seenHere and say("seenTogether") or (result.chance and say("couldTogether", say("chance" .. env.chance(result.chance))) or "")
            out[#out + 1] = (how ~= "" and (how .. ": ") or "") .. table.concat(result.parts, ", ")
        end
        if result.radius then out[#out + 1] = say("withinTiles", tostring(result.radius), tostring(math.floor(result.apart or 0))) end
        if result.seenParts and result.seenParts > 0 and not result.seenHere then out[#out + 1] = say("seenOfParts", tostring(result.seenParts), tostring(#result.parts)) end
    elseif #reasons == 0 then
        out[#out + 1] = say("why_matchedNone")
    end
    if DEFINED[result.kind] then out[#out + 1] = say(DEFINED[result.kind], say("kind_" .. result.kind)) end
    local loot = Why.loot(result.loot, say)
    if loot then out[#out + 1] = loot end
    local v = result.listed
    if v then
        local function name(id) return env.source and env.source(id) or id end
        local sources = v.sources or {}
        if #sources > 0 then
            out[#out + 1] = say("why_listed", #sources > 1 and say("listedMore", name(v.nameFrom or sources[1]), tostring(#sources - 1)) or say("listedFrom", name(sources[1])))
        end
        if (v.independent or 0) > 1 then out[#out + 1] = say("why_listedNote", say("listedAgree", tostring(v.independent))) end
        for _, o in ipairs(v.others or {}) do
            if o.field == "name" then out[#out + 1] = say("why_listedNote", say("listedOther", name(o.from), tostring(o.value))) end
        end
        if v.z == nil then out[#out + 1] = say("why_listedNote", say("listedNoFloor")) end
        -- How old the listing is: what each source in use says of its data, or that it gives none.
        for _, id in ipairs(sources) do out[#out + 1] = dateLine(name(id), v.dates and v.dates[id] or nil, env.now, say) end
    end
    for _, line in ipairs(Why.access(result, say, env.ago)) do out[#out + 1] = line end
    local seen = false
    for _, e in ipairs(type(result.evidence) == "table" and result.evidence or {}) do
        if e == "seen" then seen = true end
        out[#out + 1] = say("why_evidence", e == "seen" and (result.newest and say("ev_seen", env.ago(result.newest)) or say("ev_seenNoAge")) or say("ev_" .. e))
    end
    if result.newest and not seen then out[#out + 1] = say("why_lastSeen", env.ago(result.newest))
    elseif not result.newest and SEEABLE[result.kind] then out[#out + 1] = say("why_neverSeen") end
    return out
end

-- Why there is no percentage for a revisit yet (Revisit.progress): how many revisits were counted,
-- in how many buildings and on how many days, each against what the gate asks (Revisit.GATE), or,
-- once the counts are met, that the forecasts have not yet done better than saying a half. Nil when
-- nothing is missing. The counts are the whole scope's (the rules in force and the mode), not this
-- kind of room's alone: the gate is that wide.
function Why.revisitProgress(p, say)
    if not p or p.done then return nil end
    if not p.counts then
        return say("revisitProgress", tostring(p.outcomes), tostring(p.need.outcomes), tostring(p.buildings), tostring(p.need.buildings),
            tostring(p.windows), tostring(p.need.windows))
    end
    return say("revisitNoBeat")
end

-- The words of each state of a way in (Access.CODES), each "...: %1" with how many.
Why.WAYS = { O = "doorOpen", C = "doorClosed", B = "doorBarricaded", X = "doorRemoved",
    o = "windowOpen", c = "windowClosed", s = "windowBroken", g = "windowCleared", b = "windowBarricaded", x = "windowRemoved" }

-- What was seen of the ways in, for Why this result. A building, or a place in one
-- (result.access = { title, summary }): every state seen with how many, what the facet value
-- rests on and how long ago that was seen, or that none was seen (not known). A kind of room
-- (result.accessCount): how many of its buildings counted were seen open, every way seen
-- closed, or none seen, and the age of the latest look, once any of them was seen. Nothing for
-- a result that has no building.
function Why.access(result, say, ago)
    local out = {}
    local c = result.accessCount
    if c then
        if c.open + c.closed > 0 and c.newest then out[1] = say("why_accessKinds", tostring(c.open), tostring(c.closed), tostring(c.none), ago(c.newest)) end
        return out
    end
    local a = result.access
    if type(a) ~= "table" or not a.title then return out end
    local s = a.summary
    if not s then
        out[1] = say("why_accessNone", a.title)
        return out
    end
    local parts = {}
    for i = 1, #Access.CODES do
        local code = string.sub(Access.CODES, i, i)
        if s.codes[code] then parts[#parts + 1] = say("way_" .. Why.WAYS[code], tostring(s.codes[code])) end
    end
    local what = table.concat(parts, ", ")
    if s.value == "open" and s.open > 0 then out[1] = say("why_accessOpen", a.title, what, ago(s.since))
    -- Open on the player's own passage alone: every way seen since was closed or barricaded.
    elseif s.value == "open" then out[1] = say("why_accessOpenUsed", a.title, what)
    elseif s.value == "closed" then out[1] = say("why_accessClosed", a.title, tostring(s.n), what, ago(s.since))
    else out[1] = say("why_accessPartial", a.title, tostring(s.n), what, ago(s.since)) end
    if s.more then out[#out + 1] = say("why_accessMore", tostring(Access.WAYS)) end
    -- The strongest evidence, the player's own passage through a door or window of it.
    local u = s.used
    if u then
        out[#out + 1] = say("why_accessUsed", a.title, say(u.kind == "d" and "way_usedDoor" or "way_usedWindow"), say(u.dir == "i" and "way_usedIn" or "way_usedOut"), ago(u.t))
        if u.barred then out[#out + 1] = say("why_accessUsedBarred")
        elseif u.shut then out[#out + 1] = say("why_accessUsedShut") end
    end
    return out
end

return Why
