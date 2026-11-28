-- Why a result is on the list (PRD QRY-08): for every condition of the query, what it
-- matched; the evidence class of the result; and how long ago it was seen, where that is
-- known. Plain Lua: `say(key, ...)` is the translation (UI_KnoxAtlas_<key>) and `ago(hours)`
-- the way a span is written, so tests can stand in for the game's.
--
-- A reason is what Query.eval gives for one condition: "code" or "code=detail", where the
-- detail is the word asked for (name, ID, alias, close spelling, pattern, note), what the
-- record holds (a field: "cat=tool", "age=8"), or the condition left out ("not=claw").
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
    local out, said = {}, {}
    for _, reason in ipairs(list or {}) do
        if not said[reason] then
            said[reason] = true
            local code, detail = Why.split(reason)
            if OWN[code] then out[#out + 1] = say("why_" .. code, detail or "")
            elseif UNIT[code] and detail then out[#out + 1] = say("why_f_" .. code, detail)
            else out[#out + 1] = say("why_field", code, detail or "") end
        end
    end
    return out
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

-- The whole explanation of a result, one line for each thing worth saying, for the "Why this
-- result" menu (a row on the list is one line cut to fit, and says the same things shorter):
--   its kind; each condition of the query and what it matched; for a result found by ALL_OF,
--   what was asked of where and how much was seen; for a place a source lists, which sources
--   and whether they agree; each class of evidence with its age where it has one; and when
--   it was last seen, or that it never was (for what can be seen at all).
-- `env` = { say(key, ...), ago(world age in hours) = how long ago as text, chance(value) = the
-- word of a chance (Loot.word), source(id) = the name of a source }.
local SEEABLE = { item = true, model = true }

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
    end
    local seen = false
    for _, e in ipairs(type(result.evidence) == "table" and result.evidence or {}) do
        if e == "seen" then seen = true end
        out[#out + 1] = say("why_evidence", e == "seen" and (result.newest and say("ev_seen", env.ago(result.newest)) or say("ev_seenNoAge")) or say("ev_" .. e))
    end
    if result.newest and not seen then out[#out + 1] = say("why_lastSeen", env.ago(result.newest))
    elseif not result.newest and SEEABLE[result.kind] then out[#out + 1] = say("why_neverSeen") end
    return out
end

return Why
