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

return Why
