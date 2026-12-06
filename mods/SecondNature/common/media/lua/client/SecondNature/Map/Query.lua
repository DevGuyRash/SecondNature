-- The query model. A search typed in the field and one put together from filters are
-- the same tree, and turn into each other without loss: Query.parse(text) gives the
-- tree, Query.print(tree) gives the text back.
--
--   words               all must match          "exact words"   a phrase
--   a | b, a OR b       either                  -word, NOT x    must not match
--   ( ... )             grouping                /regex/         a regular expression
--   field:value         field contains value    field:a,b       any of these
--                       (an underscore stands for a space: cat:survival_gear)
--   field<n  <=  >  >=  =                        compares a number
--   field:?             has no known value      has:field       has a known value
--   ALL_OF(a, b) WITHIN building | container | room | area[:tiles] | trip
--                       where every one can be found (see Search.togetherJob for each)
--
-- Values that are not known are neither true nor false. A comparison with one is
-- unknown, NOT of unknown is unknown, and only a definite yes is a match; the search
-- counts how many were left out for not having a value. A field that does not apply
-- (a street has no weight) behaves the same way, but is not counted as missing.
local Num = require "SecondNature/Core/Lang/Num"
local Regex = require "SecondNature/Map/Regex"
local Query = {}

-- Fields, what kind of value they hold, and their unit where there is one.
Query.FIELDS = {
    kind = { text = true },
    name = { text = true }, cat = { text = true }, mod = { text = true }, id = { text = true, wholeId = true }, tag = { text = true }, folder = { text = true },
    source = { text = true },
    -- Worked out for the values asked about, so "has:in" or "in:?" would mean nothing.
    ["in"] = { text = true, relation = true },
    is = { text = true, order = { "seen", "saved" } },
    seen = { number = true }, age = { number = true }, weight = { number = true }, count = { number = true },
    -- Metres from the line of the route still to drive: a distance on the map, not the
    -- extra driving a stop there would take (the place's menu works that out).
    along = { number = true },
    -- The same distance in bands (near: under 100, short: under 300, long: under 1000, far:
    -- more), for a facet. Only where a route exists and the result has a point; with no route
    -- it does not apply.
    detour = { text = true, order = { "near", "short", "long", "far" } },
    -- The floor, where a place has one (0 the ground, below ground negative).
    floor = { number = true },
    -- Where the evidence for a result comes from: seen by the player, in the loot tables
    -- the game is running, listed by a source, saved by the player, drawn on the map.
    -- "definition" is an item the game defines that has neither been seen nor is in any table.
    evidence = { text = true, order = { "seen", "likely", "listed", "saved", "map", "definition" } },
    -- How long ago the player last saw one (day: within 24 hours, week: within 168, older).
    fresh = { text = true, order = { "day", "week", "older" } },
    -- Where a record has a state of its own: a recipe (free, learned, locked), a saved place
    -- (shown, hidden), a setting (default, changed, world, session), a source (ok, off, and every state Packs gives one:
    -- Packs.decide's and Packs.refuse's). Each has its words, UI_SecondNature_map_facet_state_<value>.
    state = { text = true, order = { "free", "learned", "locked", "shown", "hidden", "default", "changed", "world", "session", "ok", "off", "stale", "older", "quarantined", "absent", "error", "incompatible", "unapproved" } },
    -- The map's own named region (the game's "Region" zones), where the game gives one.
    region = { text = true },
    map = { text = true },
    -- The ways into a building as this client has seen them (Access): open, a door or window
    -- seen open, broken or gone; closed, every one seen closed or barricaded (whether locked is
    -- not seen by looking, and ways not seen may be open). Nothing seen is not known (access:?).
    -- For buildings, kinds of room (any of their buildings), and places whose point is in a building.
    access = { text = true, order = { "open", "closed" } },
    -- What a recipe makes and what it needs, by item name or ID.
    makes = { text = true }, needs = { text = true },
}

-- A field that takes only some words lists them once, in `order` (the order they are said in); the set the
-- parser checks against is made from that list, so the two cannot differ.
for _, spec in pairs(Query.FIELDS) do
    if spec.order then
        spec.values = {}
        for _, v in ipairs(spec.order) do spec.values[v] = true end
    end
end

-- Where ALL_OF looks for every part: one container, one room, one building, within a
-- number of tiles (area, 100 unless written area:N), or among the stops of the route.
Query.SCOPES = { building = true, container = true, room = true, area = true, trip = true }
local SCOPES = Query.SCOPES
Query.AREA_DEFAULT, Query.AREA_MAX = 100, 5000

-- Tokens ---------------------------------------------------------------------------

local function tokens(text)
    local out, i, n = {}, 1, #text
    local function add(t) out[#out + 1] = t end
    while i <= n do
        local c = string.sub(text, i, i)
        if c == " " or c == "\t" then i = i + 1
        elseif c == "(" or c == ")" or c == "," then add({ t = c }) i = i + 1
        elseif c == '"' then
            local e = string.find(text, '"', i + 1, true)
            if not e then return nil, "unfinished" end
            add({ t = "quoted", v = string.sub(text, i + 1, e - 1) })
            i = e + 1
        elseif c == "/" and i < n then
            -- The closing slash is one that is not escaped.
            local e = i + 1
            while e <= n and string.sub(text, e, e) ~= "/" do e = e + (string.sub(text, e, e) == "\\" and 2 or 1) end
            if e > n then return nil, "unfinished" end
            add({ t = "regex", v = string.sub(text, i + 1, e - 1) })
            i = e + 1
        else
            -- A word runs to a space or bracket. A comma ends it too, unless it is a list
            -- of values (cat:tool,weapon): there no space follows the comma.
            local e = i
            while e <= n do
                local d = string.sub(text, e, e)
                -- field:"any value at all" is one word, brackets and spaces included, and
                -- so is a list with such values in it: mod:"brita_2",authenticz.
                local prev = e > i and string.sub(text, e - 1, e - 1) or ""
                if d == '"' and (prev == ":" or (prev == "," and string.find(string.sub(text, i, e - 1), ":", 1, true))) then
                    local close = string.find(text, '"', e + 1, true)
                    if not close then return nil, "unfinished" end
                    e = close + 1
                    local after = string.sub(text, e + 1, e + 1)
                    if not (string.sub(text, e, e) == "," and after ~= "" and after ~= " " and after ~= "\t") then break end
                elseif d == " " or d == "\t" or d == "(" or d == ")" then break
                elseif d == "," and (string.find(string.sub(text, i, e), "[:<>=]") == nil or string.sub(text, e + 1, e + 1) == " " or e == n) then break
                else e = e + 1 end
            end
            add({ t = "word", v = string.sub(text, i, e - 1) })
            i = e
        end
    end
    return out
end

-- Parsing --------------------------------------------------------------------------

-- Turns "2d", "36h" or "1.5" into a number in the field's unit.
local function number(field, text)
    if type(text) ~= "string" then return nil end
    -- Written with an exponent (1e-11), as the printer does for numbers too small or big.
    local exp = string.match(text, "^%-?%d+%.?%d*[eE][%-+]?%d+$")
    if exp then
        -- 1e999 is not a number anyone can compare with (it prints as inf).
        local v = tonumber(exp)
        if not Num.finite(v, -math.huge, math.huge) then return nil end
        return v
    end
    local value, unit = string.match(text, "^(%-?%d+%.?%d*)(%a*)$")
    value = tonumber(value)
    if not Num.finite(value, -math.huge, math.huge) then return nil end
    unit = string.lower(unit)
    if unit == "" then return value end
    if field == "age" then
        if unit == "h" then return value end
        if unit == "d" then return value * 24 end
    elseif field == "weight" and unit == "kg" then return value end
    return nil
end

-- The values of field:a,b. A value in quotes stands for itself exactly (commas, brackets
-- and underscores included); a plain one has "_" for a space. nil when a quote is not
-- closed or something follows a closing quote other than a comma and another value.
local function valueList(rest)
    local out, i, n = {}, 1, #rest
    while i <= n do
        if string.sub(rest, i, i) == '"' then
            local close = string.find(rest, '"', i + 1, true)
            if not close or close == i + 1 then return nil end
            out[#out + 1] = string.sub(rest, i + 1, close - 1)
            i = close + 1
            if i <= n then
                if string.sub(rest, i, i) ~= "," or i == n then return nil end
                i = i + 1
            end
        else
            local c = string.find(rest, ",", i, true) or (n + 1)
            local v = string.sub(rest, i, c - 1)
            if v ~= "" then out[#out + 1] = (string.gsub(v, "_", " ")) end
            i = c + 1
        end
    end
    return out
end

-- For the word a "value" problem names (detail: "field:value" or the word as typed): the field, when it takes
-- only a set of words, and those words (in the field's `order`). Nil for
-- a field that takes numbers or any text, which is no help to name.
function Query.valuesOf(detail)
    local f = string.match(string.lower(tostring(detail)), "^(%a+)[:<>=]")
    local spec = f and Query.FIELDS[f]
    if not (spec and spec.values) then return nil end
    local out = {}
    for _, v in ipairs(spec.order) do out[#out + 1] = v end
    return f, out
end

local function fieldTerm(word)
    local lower = string.lower(word)
    if string.sub(lower, 1, 4) == "has:" then
        local f = string.sub(lower, 5)
        if f == "" then return nil, "unfinished" end
        if not Query.FIELDS[f] then return nil, "field", f end
        if Query.FIELDS[f].relation then return nil, "value", word end
        return { op = "known", field = f }
    end
    local f, cmp, rest = string.match(lower, "^([%a]+)([:<>=]+)(.*)$")
    if not f then return false end
    local spec = Query.FIELDS[f]
    if not spec then return nil, "field", f end
    if cmp == ":" and rest == "?" then
        if spec.relation then return nil, "value", word end
        return { op = "unknown", field = f }
    end
    if cmp == ":" then
        if rest == "" then return nil, "unfinished" end
        local values = valueList(rest)
        if not values or #values == 0 then return nil, "unfinished" end
        if spec.values then
            for _, v in ipairs(values) do
                if not spec.values[v] then
                    for known in pairs(spec.values) do if string.sub(known, 1, #v) == v then return nil, "unfinished" end end
                    return nil, "value", f .. ":" .. v
                end
            end
        end
        if spec.number then
            -- seen:3 means seen = 3.
            local n = number(f, values[1])
            if not n or #values > 1 then return nil, "value", word end
            return { op = "cmp", field = f, cmp = "=", value = n }
        end
        return { op = "has", field = f, values = values }
    end
    if not ({ ["<"] = true, ["<="] = true, [">"] = true, [">="] = true, ["="] = true })[cmp] then return nil, "value", word end
    if not spec.number then return nil, "value", word end
    if rest == "" then return nil, "unfinished" end
    local n = number(f, rest)
    if not n then return nil, "value", word end
    return { op = "cmp", field = f, cmp = cmp, value = n }
end

-- Returns the tree, or nil, what is wrong ("unfinished", "pattern", "field", "value",
-- "syntax") and a detail. A query with anything wrong is never run in part.
function Query.parse(text)
    local list, why = tokens(text or "")
    if not list then return nil, why end
    local at = 1
    local function peek() return list[at] end
    local function take() at = at + 1 return list[at - 1] end
    local problem, detail = nil, nil
    local function fail(what, more)
        if not problem then problem, detail = what, more end
        return nil
    end

    local expr
    local function primary()
        local t = peek()
        if not t then return fail("unfinished") end
        if t.t == "(" then
            take()
            local inner = expr()
            if not inner then return nil end
            if not peek() then return fail("unfinished") end
            if peek().t ~= ")" then return fail("syntax", "(") end
            take()
            -- Conditions the player kept together in brackets stay one group.
            if inner.op == "and" then inner.grouped = true end
            return inner
        end
        if t.t == "word" and t.v == "ALL_OF" and list[at + 1] and list[at + 1].t == "(" then
            take() take()
            local args = {}
            while true do
                local a = expr()
                if not a then return nil end
                args[#args + 1] = a
                local d = take()
                if not d then return fail("unfinished") end
                if d.t == ")" then break end
                if d.t ~= "," then return fail("syntax", "ALL_OF") end
            end
            local w = take()
            if not w then return fail("unfinished") end
            if w.t ~= "word" or w.v ~= "WITHIN" then
                -- Still being typed.
                if w.t == "word" and at > #list and string.sub("WITHIN", 1, #w.v) == w.v then return fail("unfinished") end
                return fail("syntax", "WITHIN")
            end
            local s = take()
            if not s then return fail("unfinished") end
            local scope, radius = nil, nil
            if s.t == "word" then
                local lower = string.lower(s.v)
                if SCOPES[lower] then
                    scope = lower
                    if lower == "area" then radius = Query.AREA_DEFAULT end
                else
                    local n = string.match(lower, "^area:(%d+%.?%d*)$")
                    n = n and tonumber(n)
                    if n then
                        if n < 1 or n > Query.AREA_MAX then return fail("value", "WITHIN " .. s.v) end
                        scope, radius = "area", n
                    end
                end
                if not scope and at > #list then
                    -- Still being typed.
                    if string.sub("area:", 1, #lower) == lower then return fail("unfinished") end
                    for known in pairs(SCOPES) do if string.sub(known, 1, #lower) == lower then return fail("unfinished") end end
                end
            end
            if not scope then return fail("value", "WITHIN " .. tostring(s.v)) end
            if #args < 2 then return fail("syntax", "ALL_OF") end
            return { op = "allof", args = args, scope = scope, radius = radius }
        end
        take()
        if t.t == "quoted" then
            if t.v == "" then return fail("syntax", '""') end
            return { op = "text", word = string.lower(t.v), quoted = true }
        end
        if t.t == "regex" then
            local regex, problem2 = Regex.compile(t.v)
            if not regex then return fail("pattern", problem2) end
            return { op = "regex", source = t.v, regex = regex }
        end
        if t.t ~= "word" then return fail("syntax", t.t) end
        local term, why2, more = fieldTerm(t.v)
        if term == nil then return fail(why2, more) end
        if term then return term end
        return { op = "text", word = string.lower(t.v) }
    end

    local function unary()
        local t = peek()
        if t and t.t == "word" and t.v == "NOT" then
            take()
            local inner = unary()
            return inner and { op = "not", node = inner }
        end
        if t and t.t == "word" and t.v == "-" and list[at + 1] and list[at + 1].t == "(" then
            take()
            local inner = unary()
            return inner and { op = "not", node = inner }
        end
        if t and t.t == "word" and string.sub(t.v, 1, 1) == "-" and #t.v > 1 then
            t.v = string.sub(t.v, 2)
            local inner = unary()
            return inner and { op = "not", node = inner }
        end
        return primary()
    end

    local function conj()
        local items = {}
        while true do
            local t = peek()
            if not t or t.t == ")" or t.t == "," or (t.t == "word" and (t.v == "|" or t.v == "OR")) then break end
            if t.t == "word" and t.v == "AND" then take()
            else
                local node = unary()
                if not node then return nil end
                items[#items + 1] = node
            end
        end
        if #items == 0 then return fail("unfinished") end
        if #items == 1 then return items[1] end
        return { op = "and", list = items }
    end

    expr = function()
        local items = { conj() }
        if not items[1] then return nil end
        while peek() and peek().t == "word" and (peek().v == "|" or peek().v == "OR") do
            take()
            local node = conj()
            if not node then return nil end
            items[#items + 1] = node
        end
        if #items == 1 then return items[1] end
        return { op = "or", list = items }
    end

    if #list == 0 then return { op = "and", list = {} } end
    local tree = expr()
    if not tree then return nil, problem, detail end
    if at <= #list then return nil, "syntax", list[at].t == ")" and ")" or tostring(list[at].v) end
    -- ALL_OF stands on its own: it asks a different question.
    local function nested(node, top)
        if node.op == "allof" and not top then return true end
        for _, child in ipairs(node.list or node.args or {}) do if nested(child, false) then return true end end
        return node.node ~= nil and nested(node.node, false)
    end
    if nested(tree, true) then return nil, "syntax", "ALL_OF" end
    -- A whole query in brackets, such as a range on its own, is still one group (one chip),
    -- as it is when other conditions stand beside it.
    if tree.grouped then tree = { op = "and", list = { tree } } end
    return tree
end

-- Printing ---------------------------------------------------------------------------

local function word(w)
    -- A quote inside a word is only special at its start, so such a word is written as
    -- it is (quoting it would split it).
    if string.find(w, '"', 1, true) and not string.find(w, '^"') and not string.find(w, "[%s(),|]") then return w end
    if w == "" or string.find(w, "[%s()\",|]") or string.find(w, "^[-/]") or w == "AND" or w == "OR" or w == "NOT" or string.find(w, "[:<>=]") then
        return '"' .. w .. '"'
    end
    return w
end

-- Enough digits that a number reads back exactly as it was.
-- The shortest text this engine reads back as the same number: Kahlua's "%.17g" does not
-- always read back exactly (probed in 42.22.2: 1e-11 printed as 9.9999999999999982e-12
-- reads back as another number), so each precision is tried and checked with tonumber.
local function numberText(n)
    if n == math.floor(n) and math.abs(n) < 1e15 then return string.format("%d", n) end
    local short = (string.gsub(string.gsub(string.format("%.10f", n), "0+$", ""), "%.$", ""))
    if tonumber(short) == n then return short end
    for digits = 1, 17 do
        local text = string.format("%." .. digits .. "g", n)
        if tonumber(text) == n then return text end
    end
    -- Kahlua's "%.17g" can print the last digits of a big number wrongly (1.2345678901234568E20 as ...564e+20, which reads back as
    -- another number); its tostring is Java's shortest text that reads back as the same number.
    local own = tostring(n)
    if tonumber(own) == n and string.find(own, "^%-?%d+%.?%d*[eE]?[%-+]?%d*$") then return own end
    return string.format("%.17g", n)
end

-- A value of field:value that cannot be written plainly (a space other than as "_",
-- brackets, commas, bars, an underscore of its own) is written in quotes.
local function plainValue(v)
    if v == "?" or v == "" or string.sub(v, 1, 1) == '"' then return false end
    -- A quote inside a plain value is only a character (it opens a quote only at the start).
    return not string.find(v, '[_%(%),|:<>=%c]') and not string.find(v, "[\t\r\n]")
end

-- field:value(s) as the language writes them, reading back to the same values. A value
-- that needs quotes and holds a quote itself cannot be written; its quotes are dropped.
function Query.term(field, values)
    local out = {}
    for i, v in ipairs(values) do
        if plainValue(v) then out[i] = (string.gsub(v, " ", "_"))
        else out[i] = '"' .. string.gsub(v, '"', "") .. '"' end
    end
    return field .. ":" .. table.concat(out, ",")
end

local function show(node, parent)
    local op = node.op
    if op == "text" then return node.quoted and ('"' .. node.word .. '"') or word(node.word) end
    if op == "regex" then return "/" .. node.source .. "/" end
    if op == "has" then return Query.term(node.field, node.values) end
    if op == "cmp" then return node.field .. node.cmp .. numberText(node.value) end
    if op == "unknown" then return node.field .. ":?" end
    if op == "known" then return "has:" .. node.field end
    if op == "not" then
        local inner = show(node.node, "not")
        -- "-" only in front of a plain word or a field; it would change what anything
        -- else means (-/x/ is a word, -"a b" is broken).
        local plain = (node.node.op == "text" and not node.node.quoted and string.sub(inner, 1, 1) ~= '"') or node.node.op == "has" or node.node.op == "cmp" or node.node.op == "unknown" or node.node.op == "known"
        if plain then return "-" .. inner end
        return "NOT " .. inner
    end
    if op == "allof" then
        local args = {}
        for i, a in ipairs(node.args) do args[i] = show(a, "allof") end
        return "ALL_OF(" .. table.concat(args, ", ") .. ") WITHIN " .. node.scope .. (node.scope == "area" and (":" .. numberText(node.radius or Query.AREA_DEFAULT)) or "")
    end
    local parts = {}
    for i, child in ipairs(node.list) do parts[i] = show(child, op) end
    local text = table.concat(parts, op == "or" and " | " or " ")
    -- Brackets the player wrote inside an AND are kept, though they change nothing.
    if (op == "or" and (parent == "and" or parent == "not")) or (op == "and" and (parent == "not" or parent == "and")) then return "(" .. text .. ")" end
    return text
end

function Query.print(tree) return show(tree, nil) end

-- Editing, for filters picked from a list ---------------------------------------------

-- The conditions joined by AND at the top, which is where filters live.
local function top(tree)
    if tree.op == "and" then return tree.list end
    return { tree }
end

local function wrap(list)
    if #list == 0 then return { op = "and", list = {} } end
    -- A group alone stays a group (one chip), not its parts.
    if #list == 1 and list[1].op == "and" then return { op = "and", list = { list[1] } } end
    if #list == 1 then return list[1] end
    return { op = "and", list = list }
end

-- The `has` conditions on a field that must all hold: at the top, or inside a group kept
-- together in brackets (all of a group must hold too); not inside an OR or a NOT.
local function mustHave(tree, field, out)
    out = out or {}
    for _, node in ipairs(tree.op == "and" and tree.list or { tree }) do
        if node.op == "has" and node.field == field then out[#out + 1] = node
        elseif node.op == "and" then mustHave(node, field, out) end
    end
    return out
end

-- Whether every result must meet a condition on the field: one at the top or in a group,
-- or in every branch of an either.
local function required(node, field)
    if node.op == "has" then return node.field == field end
    if node.op == "and" then
        for _, child in ipairs(node.list) do if required(child, field) then return true end end
        return false
    end
    if node.op == "or" then
        for _, child in ipairs(node.list) do if not required(child, field) then return false end end
        return #node.list > 0
    end
    return false
end

-- Is field:value asked for by the conditions on the field that must hold (in an either,
-- by every branch)?
local function asks(node, field, value)
    if node.op == "has" and node.field == field then
        for _, v in ipairs(node.values) do if v == value then return true end end
        return false
    end
    if node.op == "and" then
        for _, child in ipairs(node.list) do if asks(child, field, value) then return true end end
        return false
    end
    if node.op == "or" and required(node, field) then
        for _, child in ipairs(node.list) do if not asks(child, field, value) then return false end end
        return true
    end
    return false
end
function Query.hasFilter(tree, field, value) return asks(tree, field, value) end

-- Adds field:value, or takes it away where it is asked for (at the top or in a group).
-- Another value for a field already filtered on widens that filter: cat:tool,weapon.
function Query.toggle(tree, field, value)
    local found, into = false, {}
    local function walk(node)
        if node.op == "has" and node.field == field then
            local values = {}
            for _, v in ipairs(node.values) do if v == value then found = true else values[#values + 1] = v end end
            if #values == 0 then return nil end
            local kept = { op = "has", field = field, values = values }
            into[#into + 1] = kept
            return kept
        end
        -- Into groups, and into an either whose every branch asks for the field (so a
        -- value added there is added to each branch, not as a condition beside it).
        if node.op == "and" or (node.op == "or" and required(node, field)) then
            local list = {}
            for _, child in ipairs(node.list) do
                local n = walk(child)
                if n then list[#list + 1] = n end
            end
            -- A group left with nothing in it is gone.
            if #list == 0 then return nil end
            local copy = {}
            for k, v in pairs(node) do copy[k] = v end
            copy.list = list
            return copy
        end
        return node
    end
    local out = {}
    for _, node in ipairs(top(tree)) do
        local n = walk(node)
        if n then out[#out + 1] = n end
    end
    if not found then
        -- Every condition on the field that must hold is widened, or one still rules the
        -- new value out: kind:item (kind:item axe) plus buildings widens both.
        if #into > 0 then
            for _, node in ipairs(into) do node.values[#node.values + 1] = value end
        else out[#out + 1] = { op = "has", field = field, values = { value } } end
    end
    return wrap(out)
end

-- Facets on a number (a floor): one value is field=n, several are either of them, written
-- (field=0 | field=1). The values asked for by an either whose every branch is field=n, or
-- by a single field=n, at the top or in a group.
local function numberValues(node, field)
    if node.op == "cmp" and node.field == field and node.cmp == "=" then return { node.value } end
    if node.op == "or" then
        local out = {}
        for _, child in ipairs(node.list) do
            if not (child.op == "cmp" and child.field == field and child.cmp == "=") then return nil end
            out[#out + 1] = child.value
        end
        return #out > 0 and out or nil
    end
    return nil
end

function Query.hasNumber(tree, field, value)
    for _, node in ipairs(top(tree)) do
        local values = numberValues(node, field)
        for _, v in ipairs(values or {}) do if v == value then return true end end
    end
    return false
end

-- Adds field=value, or takes it away where it is asked for; another value widens the
-- condition already there (floor=0 becomes floor=0 | floor=1), as cat:a,b does for text.
function Query.toggleNumber(tree, field, value)
    local out, found, widened = {}, false, false
    for _, node in ipairs(top(tree)) do
        local values = numberValues(node, field)
        if values then
            local kept = {}
            for _, v in ipairs(values) do if v == value then found = true else kept[#kept + 1] = v end end
            if not found then kept[#kept + 1] = value widened = true end
            if #kept == 1 then out[#out + 1] = { op = "cmp", field = field, cmp = "=", value = kept[1] }
            elseif #kept > 1 then
                local list = {}
                for i, v in ipairs(kept) do list[i] = { op = "cmp", field = field, cmp = "=", value = v } end
                out[#out + 1] = { op = "or", list = list }
            end
        else out[#out + 1] = node end
    end
    if not found and not widened then out[#out + 1] = { op = "cmp", field = field, cmp = "=", value = value } end
    return wrap(out)
end

-- The filter conditions at the top, for showing as chips: { node, text }.
function Query.filters(tree)
    local out = {}
    for i, node in ipairs(top(tree)) do
        if node.op == "has" or node.op == "cmp" or node.op == "unknown" or node.op == "known" then out[#out + 1] = { index = i, text = show(node, "and") } end
    end
    return out
end

-- Every condition joined by AND at the top, words included, for showing as chips:
-- { index, text, node }.
function Query.parts(tree)
    local out = {}
    if tree.op == "allof" then return out end
    for i, node in ipairs(top(tree)) do
        if not (node.op == "and" and #node.list == 0) then out[#out + 1] = { index = i, text = show(node, "and"), node = node } end
    end
    return out
end

local function listOf(tree)
    local out = {}
    for i, node in ipairs(top(tree)) do out[i] = node end
    return out
end

-- The condition at `index` turned round: left out if it was wanted, wanted if it was left out.
function Query.negate(tree, index)
    local list = listOf(tree)
    local node = list[index]
    if not node then return tree end
    list[index] = node.op == "not" and node.node or { op = "not", node = node }
    return wrap(list)
end

-- The condition at `index` joined to the one before it by OR: either will do.
function Query.orPrevious(tree, index)
    local list = listOf(tree)
    local a, b = list[index - 1], list[index]
    if not a or not b then return tree end
    local items = {}
    for _, n in ipairs(a.op == "or" and a.list or { a }) do items[#items + 1] = n end
    for _, n in ipairs(b.op == "or" and b.list or { b }) do items[#items + 1] = n end
    list[index - 1] = { op = "or", list = items }
    table.remove(list, index)
    return wrap(list)
end

-- An OR at `index` taken apart into conditions that must all hold again, or a group
-- (kept together) taken apart into its conditions, which means the same.
function Query.splitOr(tree, index)
    local list = listOf(tree)
    local node = list[index]
    if not node or (node.op ~= "or" and node.op ~= "and") then return tree end
    table.remove(list, index)
    for k, n in ipairs(node.list) do table.insert(list, index + k - 1, n) end
    return wrap(list)
end

-- `text` (in the query language) added as one more condition; nil and why when it does
-- not read as one. Everything a menu adds goes through the parser, so a menu can never
-- build what typing could not.
function Query.add(tree, text)
    local node, why, detail = Query.parse(text)
    if not node then return nil, why, detail end
    if node.op == "allof" then return nil, "syntax" end
    local list = listOf(tree)
    for _, n in ipairs(node.op == "and" and node.list or { node }) do list[#list + 1] = n end
    return wrap(list)
end

-- A query that is one group in brackets, as the group itself.
local function oneGroup(node)
    if node.op == "and" and #node.list == 1 and node.list[1].op == "and" then return node.list[1] end
    return node
end

-- `text` added as one condition, kept together (a range, a group): "(weight>=1 weight<=5)".
function Query.addGroup(tree, text)
    local node, why, detail = Query.parse(text)
    if not node then return nil, why, detail end
    node = oneGroup(node)
    if node.op == "allof" then return nil, "syntax" end
    local list = listOf(tree)
    list[#list + 1] = node
    return wrap(list)
end

-- The condition at `index` replaced by `text`, in the same place.
function Query.replace(tree, index, text)
    local node, why, detail = Query.parse(text)
    if not node then return nil, why, detail end
    node = oneGroup(node)
    if node.op == "allof" then return nil, "syntax" end
    local list = listOf(tree)
    if not list[index] then return nil, "syntax" end
    list[index] = node
    return wrap(list)
end

-- The condition at `index` and the one before it, kept together as one: both must hold.
-- Joined to another by OR, the group stays whole: (axe hammer) | saw.
function Query.groupPrevious(tree, index)
    local list = listOf(tree)
    local a, b = list[index - 1], list[index]
    if not a or not b then return tree end
    local items = {}
    for _, n in ipairs(a.op == "and" and a.list or { a }) do items[#items + 1] = n end
    for _, n in ipairs(b.op == "and" and b.list or { b }) do items[#items + 1] = n end
    list[index - 1] = { op = "and", list = items }
    table.remove(list, index)
    return wrap(list)
end

-- The top conditions, each to be found in one container, room, building, within `radius`
-- tiles (area) or along the route (trip): ALL_OF.
function Query.allOf(tree, scope, radius)
    local list = listOf(tree)
    if #list < 2 or not SCOPES[scope] then return nil end
    return { op = "allof", args = list, scope = scope, radius = scope == "area" and (radius or Query.AREA_DEFAULT) or nil }
end

-- ALL_OF back to plain conditions.
function Query.unAllOf(tree)
    if tree.op ~= "allof" then return tree end
    local list = {}
    for i, n in ipairs(tree.args) do list[i] = n end
    return wrap(list)
end

-- The query with every condition on `field` taken out, wherever it must hold (at the top, in a
-- group, or an either all of whose branches are on it): what a facet's values are judged
-- against, so a value ticked does not hide the others of the same facet.
function Query.withoutField(tree, field)
    local function walk(node)
        if (node.op == "has" or node.op == "cmp" or node.op == "unknown" or node.op == "known") and node.field == field then return nil end
        if node.op == "or" then
            local all = true
            for _, child in ipairs(node.list) do if walk(child) ~= nil then all = false break end end
            if all then return nil end
            return node
        end
        if node.op == "and" then
            local list = {}
            for _, child in ipairs(node.list) do
                local n = walk(child)
                if n then list[#list + 1] = n end
            end
            if #list == 0 then return nil end
            local copy = {}
            for k, v in pairs(node) do copy[k] = v end
            copy.list = list
            return copy
        end
        return node
    end
    local out = {}
    for _, node in ipairs(top(tree)) do
        local n = walk(node)
        if n then out[#out + 1] = n end
    end
    return wrap(out)
end

-- Only the conditions on `field` that must hold (as Query.withoutField takes them out), as a
-- query of their own; an empty query when there are none.
function Query.onlyField(tree, field) return Query.onlyFields(tree, { [field] = true }) end

-- The same for several fields at once (fields[name] = true): the conditions on any of them that
-- must hold, an either kept only when every branch of it is on one of them.
function Query.onlyFields(tree, fields)
    -- Everything under a node is on these fields.
    local function only(node)
        if node.op == "has" or node.op == "cmp" or node.op == "unknown" or node.op == "known" then return fields[node.field] == true end
        if node.op == "not" then return only(node.node) end
        if node.op == "and" or node.op == "or" then
            for _, child in ipairs(node.list) do if not only(child) then return false end end
            return true
        end
        return false
    end
    local function walk(node)
        if (node.op == "has" or node.op == "cmp" or node.op == "unknown" or node.op == "known") and fields[node.field] then return node end
        -- Leaving something out is kept only whole: NOT (a and b) is not NOT a.
        if node.op == "not" then return only(node.node) and node or nil end
        -- An either is kept when each branch has some of it, as those parts only (a branch's
        -- other conditions, such as count>1, are not about one building).
        if node.op == "or" then
            local list = {}
            for _, child in ipairs(node.list) do
                local n = walk(child)
                if n == nil then return nil end
                list[#list + 1] = n
            end
            return { op = "or", list = list }
        end
        if node.op == "and" then
            local list = {}
            for _, child in ipairs(node.list) do
                local n = walk(child)
                if n then list[#list + 1] = n end
            end
            if #list == 0 then return nil end
            return { op = "and", list = list }
        end
        return nil
    end
    local out = {}
    for _, node in ipairs(top(tree)) do
        local n = walk(node)
        if n then out[#out + 1] = n end
    end
    return wrap(out)
end

-- The query less what Query.onlyFields takes (the conditions on these fields that must hold,
-- and a NOT wholly on them): what is left to judge of a whole once each of its parts was
-- judged on those fields by itself.
function Query.withoutFields(tree, fields)
    local function only(node)
        if node.op == "has" or node.op == "cmp" or node.op == "unknown" or node.op == "known" then return fields[node.field] == true end
        if node.op == "not" then return only(node.node) end
        if node.op == "and" or node.op == "or" then
            for _, child in ipairs(node.list) do if not only(child) then return false end end
            return true
        end
        return false
    end
    local function walk(node)
        if (node.op == "has" or node.op == "cmp" or node.op == "unknown" or node.op == "known") and fields[node.field] then return nil end
        if node.op == "not" then if only(node.node) then return nil end return node end
        if node.op == "or" then
            if only(node) then return nil end
            return node
        end
        if node.op == "and" then
            local list = {}
            for _, child in ipairs(node.list) do
                local n = walk(child)
                if n then list[#list + 1] = n end
            end
            if #list == 0 then return nil end
            local copy = {}
            for k, v in pairs(node) do copy[k] = v end
            copy.list = list
            return copy
        end
        return node
    end
    local out = {}
    for _, node in ipairs(top(tree)) do
        local n = walk(node)
        if n then out[#out + 1] = n end
    end
    return wrap(out)
end

function Query.without(tree, index)
    local list, out = top(tree), {}
    for i, node in ipairs(list) do if i ~= index then out[#out + 1] = node end end
    return wrap(out)
end

-- Evaluating -------------------------------------------------------------------------

-- The fields a tree uses.
function Query.fieldsOf(tree, out)
    out = out or {}
    if tree.field then
        out[tree.field] = out[tree.field] or {}
        for _, v in ipairs(tree.values or {}) do out[tree.field][v] = true end
    end
    for _, child in ipairs(tree.list or tree.args or {}) do Query.fieldsOf(child, out) end
    if tree.node then Query.fieldsOf(tree.node, out) end
    return out
end

-- Words that every match must contain one of, if the tree says so; nil when any text
-- might match. Lets the search skip names that cannot.
function Query.anchors(tree)
    local op = tree.op
    if op == "text" then return { tree.word } end
    if op == "and" then
        local best = nil
        for _, child in ipairs(tree.list) do
            local a = Query.anchors(child)
            if a and (not best or #a < #best or (#a == 1 and #best == 1 and #a[1] > #best[1])) then best = a end
        end
        return best
    end
    if op == "or" then
        local all = {}
        for _, child in ipairs(tree.list) do
            local a = Query.anchors(child)
            if not a then return nil end
            for _, w in ipairs(a) do all[#all + 1] = w end
        end
        return all
    end
    return nil
end

-- Lower is better; nil is no match.
local function wordScore(text, w)
    if text == w then return 0 end
    local at = string.find(text, w, 1, true)
    if not at then return nil end
    if at == 1 then return 1 + #text / 100 end
    local before = string.sub(text, at - 1, at - 1)
    if before == " " or before == "-" or before == "(" or before == "." then return 2 + #text / 100 end
    return 4 + #text / 100
end

-- Edits (insert, delete, replace, swap neighbours) to turn a into b, or nil once it
-- would take more than `limit`.
local function edits(a, b, limit)
    local n, m = #a, #b
    if math.abs(n - m) > limit then return nil end
    local before, last, row = nil, {}, nil
    for j = 0, m do last[j] = j end
    for i = 1, n do
        row = { [0] = i }
        local least = i
        for j = 1, m do
            local same = string.byte(a, i) == string.byte(b, j)
            local v = math.min(last[j] + 1, row[j - 1] + 1, last[j - 1] + (same and 0 or 1))
            if before and j > 1 and string.byte(a, i) == string.byte(b, j - 1) and string.byte(a, i - 1) == string.byte(b, j) then v = math.min(v, before[j - 2] + 1) end
            row[j] = v
            if v < least then least = v end
        end
        if least > limit then return nil end
        before, last = last, row
    end
    return last[m] <= limit and last[m] or nil
end

-- A typo in one word. `memo` remembers words already compared.
local function fuzzy(text, w, memo)
    if #w < 4 then return nil end
    local limit = #w >= 7 and 2 or 1
    local known = memo[w]
    if not known then known = {} memo[w] = known end
    local best = nil
    for piece in string.gmatch(text, "[%w]+") do
        local d = known[piece]
        if d == nil then
            d = edits(w, piece, limit) or false
            known[piece] = d
        end
        if d and (not best or d < best) then best = d end
    end
    return best and 8 + best or nil
end

-- A number as a person reads it in a reason: whole, or to two places.
local function shownNumber(n)
    if n == math.floor(n) then return string.format("%d", n) end
    return (string.gsub(string.gsub(string.format("%.2f", n), "0+$", ""), "%.$", ""))
end
Query.shownNumber = shownNumber

-- Thrown when a pattern is too slow to try on everything.
Query.SLOW = "query:slow"

-- What eval gives for a field that does not apply: not a match, not missing either.
local NA = "na"
Query.NA = NA

-- The kinds a tree can match at all, when it says so at its top (kind:item hammer); nil
-- when anything might.
-- The kind conditions that must hold (at the top or in a group), each as its list of
-- values: a kind can be found only if every list has a value it contains (values match
-- as parts of the name, as Query.eval does: kind:it is items). nil: any kind.
function Query.kinds(tree)
    local out = nil
    for _, node in ipairs(mustHave(tree, "kind")) do
        out = out or {}
        local values = {}
        for _, v in ipairs(node.values) do values[#values + 1] = v end
        out[#out + 1] = values
    end
    return out
end

-- A record offers record.text (lower case name), record.ids (other lower case names it
-- answers to, such as item IDs) and record.field(name) returning a value (a string, a
-- list of strings, or a number), nil when it is not known, or false when the field does
-- not apply to that kind of thing at all (a street has no weight). Returns
--   true / false / nil (unknown) / Query.NA (does not apply), score (lower is better),
--   reasons (a word or a list of words)
-- The score is nil when no words were asked for, only filters. `memo` turns on typo
-- matching.
function Query.eval(tree, record, memo)
    local op = tree.op
    if op == "text" then
        local s = wordScore(record.text, tree.word)
        if s then return true, s, "name=" .. tree.word end
        for _, id in ipairs(record.ids or {}) do
            s = wordScore(id, tree.word)
            if s then return true, s + 3, "id=" .. id end
        end
        -- Another name the game gives it (an item tag): "|a|b|" or any one of them.
        if record.alias then
            for a in string.gmatch(record.alias, "[^|]+") do
                s = wordScore(a, tree.word)
                if s then return true, s + 3.5, "alias=" .. a end
            end
        end
        -- Other text that belongs to it (a note), with the word for why.
        for _, more in ipairs(record.more or {}) do
            s = wordScore(more[1], tree.word)
            if s then return true, s + 4, more[2] .. "=" .. tree.word end
        end
        if memo and not tree.quoted then
            s = fuzzy(record.text, tree.word, memo)
            if s then return true, s, "typo=" .. tree.word end
        end
        return false
    end
    if op == "regex" then
        local hit = tree.regex:matches(record.text)
        if hit == nil then error(Query.SLOW, 0) end
        if hit then return true, 2, "pattern=" .. tree.source end
        return false
    end
    if op == "has" or op == "cmp" or op == "unknown" or op == "known" then
        local value = record.field(tree.field)
        if value == false then return NA end
        -- A field the record works out later (record.deferred: a region, looked up only if
        -- the rest could match) is neither known nor not known yet: has:field and field:?
        -- cannot be answered from it, only "maybe". A field a source did not give is another
        -- thing: not known, for good, and field:? is true of it.
        if value == nil and record.deferred and record.deferred[tree.field] and (op == "unknown" or op == "known") then return nil end
        if op == "unknown" then return value == nil, nil, value == nil and ("unknown=" .. tree.field) or nil end
        if op == "known" then return value ~= nil, nil, value ~= nil and ("known=" .. tree.field) or nil end
        if value == nil then return nil end
        if op == "cmp" then
            if type(value) ~= "number" then return nil end
            local c, v = tree.cmp, tree.value
            local ok = (c == "<" and value < v) or (c == "<=" and value <= v) or (c == ">" and value > v) or (c == ">=" and value >= v) or (c == "=" and value == v)
            return ok, nil, ok and (tree.field .. "=" .. shownNumber(value)) or nil
        end
        local list = type(value) == "table" and value or { value }
        -- A whole item ID (module.name, as base.saw) names one item and matches only it;
        -- part of one (saw) matches every ID it is part of.
        local whole = Query.FIELDS[tree.field] and Query.FIELDS[tree.field].wholeId
        for _, want in ipairs(tree.values) do
            local exact = whole and string.find(want, ".", 1, true) ~= nil
            for _, have in ipairs(list) do
                if type(have) == "string" and ((exact and have == want) or (not exact and string.find(have, want, 1, true))) then
                    -- What the record holds, unless that is too long to say.
                    return true, nil, tree.field .. "=" .. (#have <= 40 and have or want)
                end
            end
        end
        return false
    end
    if op == "not" then
        local v = Query.eval(tree.node, record, memo)
        if v == nil or v == NA then return v end
        -- Held because the thing left out is not there.
        return not v, nil, (not v) and ("not=" .. show(tree.node, "not")) or nil
    end
    if op == "and" then
        local total, reasons, unknown, na = nil, nil, false, false
        for _, child in ipairs(tree.list) do
            local v, s, why = Query.eval(child, record, memo)
            if v == false then return false end
            if v == NA then na = true
            elseif v == nil then unknown = true
            else
                if s then total = (total or 0) + s end
                if why then
                    reasons = reasons or {}
                    if type(why) == "table" then for _, w in ipairs(why) do reasons[#reasons + 1] = w end else reasons[#reasons + 1] = why end
                end
            end
        end
        if unknown then return nil end
        if na then return NA end
        return true, total, reasons
    end
    if op == "or" then
        local best, bestWhy, unknown, na = nil, nil, false, false
        for _, child in ipairs(tree.list) do
            local v, s, why = Query.eval(child, record, memo)
            if v == true and (not best or (s or math.huge) < best) then best, bestWhy = s or math.huge, why end
            if v == nil then unknown = true elseif v == NA then na = true end
        end
        if best then return true, best ~= math.huge and best or nil, bestWhy end
        if unknown then return nil end
        if na then return NA end
        return false
    end
    return false
end

-- Whether a thing whose `field` is one of the values in `have` (and whatever its other fields are)
-- could meet the whole query: a condition on the field, at the top, in a group, in either or under
-- NOT, is taken as it would be of each value (values match as parts, as Query.eval does).
function Query.couldBe(tree, field, have)
    local function match(node, h)
        for _, want in ipairs(node.values) do if string.find(h, want, 1, true) then return true end end
        return false
    end
    -- Could `node` be true of such a thing, and could it be false of one.
    local function can(node)
        local op = node.op
        if op == "has" and node.field == field then
            local yes, no = false, false
            for _, h in ipairs(have) do
                if match(node, h) then yes = true else no = true end
            end
            return yes, no
        elseif op == "not" then
            local yes, no = can(node.node)
            return no, yes
        elseif op == "and" then
            local yes, no = true, false
            for _, child in ipairs(node.list) do
                local y, n = can(child)
                yes = yes and y
                no = no or n
            end
            return yes, no
        elseif op == "or" then
            local yes, no = false, true
            for _, child in ipairs(node.list) do
                local y, n = can(child)
                yes = yes or y
                no = no and n
            end
            return yes, no
        end
        return true, true
    end
    return (can(tree))
end

-- Is there anything to search for?
function Query.empty(tree) return tree.op == "and" and #tree.list == 0 end

return Query
