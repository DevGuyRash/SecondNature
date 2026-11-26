-- Everything the query language can say, by clicking: the "+ Filter" menu, and the menu
-- of each condition in use (remove, leave out, either this or the one before, change).
-- Each choice is turned into query text and goes through the same parser as typing
-- (Query.add), so clicking and typing always mean the same and show the same text.
local Query = require "KnoxAtlas/Query"
local Places = require "KnoxAtlas/Places"
local Route = require "KnoxAtlas/Route"
local Ask = require "KnoxAtlas/ui/Ask"
local Theme = require "KnoxAtlas/ui/Theme"
local Log = require "KnoxAtlas/Log"
local Game = require "KnoxAtlas/Game"
local Util = require "KnoxAtlas/Util"
local t = Theme.t

local FilterMenu = {}

FilterMenu.KINDS = { "item", "place", "building", "container", "fixture", "street", "saved", "listed", "vehicle", "route", "collection", "search", "setting", "source" }

-- field:value as the query language writes it: plain where it can be (an underscore for
-- a space), in quotes where the value holds anything else, so it is always one condition.
local function term(field, v)
    v = string.gsub(string.lower(tostring(v)), '"', "")
    v = Util.trim((string.gsub(v, "%c", " ")))
    if v == "" then return nil end
    return Query.term(field, { v })
end
FilterMenu.term = term

-- "1 to 5", "1-5", "2-5d", "5, 1" as a range of `field`: the text of the two conditions,
-- smaller end first (compared in the field's unit), or nil when it is not two numbers.
-- Ages and weights are never below zero, so a dash between numbers is only a separator;
-- a unit written once (2-5d) is the unit of both ends.
-- Fields whose values can be below zero (floor -1 is a basement): there a minus sign right
-- before a number, at the start or after a space or comma, is a sign, not a separator.
local SIGNED = { floor = true }
local function rangeText(field, v)
    local low = string.lower(tostring(v))
    low = string.gsub(low, "%.%.", " to ")
    local n, signed = {}, SIGNED[field]
    local number = "%d+%.?%d*%a*"
    local i = 1
    while i <= #low do
        local s, e = string.find(low, number, i)
        if not s then break end
        local sign = ""
        if string.sub(low, s - 1, s - 1) == "-" then
            local before = string.sub(low, 1, s - 2)
            if string.match(before, "^%s*$") or string.match(before, "[%s,%-]$") then
                -- A minus sign, not a separator: a value below zero, which only some fields have.
                if not signed then return nil end
                sign = "-"
            end
        end
        n[#n + 1] = sign .. string.sub(low, s, e)
        i = e + 1
    end
    local rest = string.gsub(low, signed and "%-?" .. number or number, "#")
    rest = string.gsub(string.gsub(rest, "to", " "), "and", " ")
    local _, dashes = string.gsub(rest, "%-", "")
    if #n ~= 2 or dashes > 1 or not string.match(rest, "^%s*#[%s,%-]*#%s*$") then return nil end
    local u1, u2 = string.match(n[1], "%a*$"), string.match(n[2], "%a*$")
    if u1 == "" and u2 ~= "" then n[1] = n[1] .. u2 elseif u2 == "" and u1 ~= "" then n[2] = n[2] .. u1 end
    local lo, hi = Query.parse(field .. "=" .. n[1]), Query.parse(field .. "=" .. n[2])
    if not (lo and hi and lo.op == "cmp" and hi.op == "cmp") then return nil end
    if lo.value > hi.value then n[1], n[2] = n[2], n[1] end
    return field .. ">=" .. n[1] .. " " .. field .. "<=" .. n[2]
end
FilterMenu.rangeText = rangeText

-- A number as typed: digits, a sign, a point and a unit (2d, 1.5kg); nil otherwise.
local function numberWord(v)
    v = string.gsub(string.lower(tostring(v)), "%s", "")
    if string.match(v, "^%-?%d+%.?%d*%a*$") or string.match(v, "^%-?%d+%.?%d*e[%-+]?%d+$") then return v end
    return nil
end

-- A pattern typed by the player, with only its unescaped slashes escaped: a slash after an
-- even number of backslashes (none, two, ...) is a delimiter and gets one more.
local function pattern(v)
    local out, slashes = {}, 0
    for i = 1, #v do
        local c = string.sub(v, i, i)
        if c == "/" and slashes % 2 == 0 then out[#out + 1] = "\\/"
        else out[#out + 1] = c end
        if c == "\\" then slashes = slashes + 1 else slashes = 0 end
    end
    return table.concat(out)
end
FilterMenu.pattern = pattern

-- `apply(tree)` puts a changed query in the field. `job` is the search on show (facets
-- and labels give the values to offer). Returns the rows of the "+ Filter" menu.
function FilterMenu.add(tree, job, apply)
    local function adding(text)
        local out, why = Query.add(tree, text)
        if not out then
            Log.warn("filter", { what = "not added", text = text, why = why })
            return false, why
        end
        apply(out)
        return text
    end
    local function row(id, label, text) return { id = id, label = label, run = function() return adding(text) end } end
    -- A field a result has one value of (one kind, one category): a second value widens
    -- it (kind:item,place) rather than asking for both, which nothing could be.
    local SINGLE = { kind = true, cat = true, mod = true, folder = true, source = true }
    local function choose(id, label, field, v)
        if not SINGLE[field] then return row(id, label, term(field, v)) end
        return { id = id, label = label, checked = function() return Query.hasFilter(tree, field, string.lower(v)) end, run = function()
            apply(Query.toggle(tree, field, string.lower(v)))
            return field .. ":" .. v
        end }
    end
    -- A value typed by the player, for a field and how it compares.
    local function typed(id, label, ask, make)
        return { id = id, label = label, run = function()
            Ask.text("filter." .. id, ask, "", function(v)
                local text = make(v)
                local ok = text and adding(text)
                if not ok then
                    if not text then Log.warn("filter", { what = "not added", typed = v, why = "nothing usable typed" }) end
                    Game.tell("filterBad")
                end
            end)
            return "asked"
        end }
    end
    local function listed(field, values, label)
        local rows = {}
        for _, v in ipairs(values) do rows[#rows + 1] = choose(field .. v, label(v), field, v) end
        return rows
    end
    local facets = job and job.facets or {}
    local function sortedKeys(t2)
        local out = {}
        for k in pairs(t2 or {}) do out[#out + 1] = k end
        table.sort(out)
        return out
    end
    local rows = {}
    rows[#rows + 1] = { id = "kind", label = t("flt_kind"), children = function()
        return listed("kind", FilterMenu.KINDS, function(k) return t("kind_" .. k) end)
    end }
    rows[#rows + 1] = { id = "cat", label = t("flt_cat"), children = function()
        local r = listed("cat", sortedKeys(facets.cat), function(c) return (job.labels and job.labels[c]) or c end)
        r[#r + 1] = typed("catTyped", t("flt_typed"), t("flt_catAsk"), function(v) return term("cat", v) end)
        return r
    end }
    rows[#rows + 1] = { id = "mod", label = t("flt_mod"), children = function()
        local r = listed("mod", sortedKeys(facets.mod), function(m) return m end)
        r[#r + 1] = typed("modTyped", t("flt_typed"), t("flt_modAsk"), function(v) return term("mod", v) end)
        return r
    end }
    rows[#rows + 1] = typed("in", t("flt_in"), t("flt_inAsk"), function(v) return term("in", v) end)
    rows[#rows + 1] = row("seen", t("flt_isSeen"), "is:seen")
    rows[#rows + 1] = row("saved", t("flt_isSaved"), "is:saved")
    local function numbers(field, presets, ask, unit)
        return function()
            local r = {}
            for _, p in ipairs(presets) do r[#r + 1] = row(field .. p[1] .. p[2], p[3], field .. p[1] .. p[2]) end
            r[#r + 1] = { id = field .. "Between", label = t("flt_between"), run = function()
                Ask.text("filter." .. field, ask .. " " .. t("flt_betweenAsk"), "", function(v)
                    local text = rangeText(field, v)
                    -- Kept together, so it is one chip and stays a range.
                    local out = text and Query.addGroup(tree, text)
                    if out then apply(out) else
                        Log.warn("filter", { what = "range not read", field = field, typed = v })
                        Game.tell("filterBad")
                    end
                end)
                return "asked"
            end }
            for _, cmp in ipairs({ "<", ">" }) do
                r[#r + 1] = typed(field .. "typed" .. cmp, cmp == "<" and t("flt_under") or t("flt_over"), ask, function(v) return field .. cmp .. (numberWord(v) or "?") .. unit end)
            end
            return r
        end
    end
    rows[#rows + 1] = { id = "age", label = t("flt_age"), children = numbers("age", {
        { "<", "24", t("flt_ageDay") }, { "<", "48", t("flt_age2Days") }, { "<", "168", t("flt_ageWeek") }, { ">", "168", t("flt_ageOld") } }, t("flt_ageAsk"), "") }
    rows[#rows + 1] = { id = "weight", label = t("flt_weight"), children = numbers("weight", {
        { "<", "1", t("flt_kgUnder", "1") }, { "<", "5", t("flt_kgUnder", "5") }, { "<", "10", t("flt_kgUnder", "10") }, { ">", "10", t("flt_kgOver", "10") } }, t("flt_weightAsk"), "") }
    rows[#rows + 1] = { id = "count", label = t("flt_count"), children = numbers("seen", {
        { ">=", "1", t("flt_seenAtLeast", "1") }, { ">=", "2", t("flt_seenAtLeast", "2") }, { ">=", "5", t("flt_seenAtLeast", "5") } }, t("flt_countAsk"), "") }
    rows[#rows + 1] = { id = "along", label = t("flt_along"), when = function() return Route.exists(), "no route" end, children = numbers("along", {
        { "<", "100", t("flt_within", "100") }, { "<", "200", t("flt_within", "200") }, { "<", "500", t("flt_within", "500") } }, t("flt_alongAsk"), "") }
    rows[#rows + 1] = { id = "tag", label = t("flt_tag"), when = function() return #Places.list > 0, "no saved places" end, children = function()
        local tags, seen = {}, {}
        for _, p in ipairs(Places.list) do for _, tag in ipairs(p.tags or {}) do if not seen[tag] then seen[tag] = true tags[#tags + 1] = tag end end end
        table.sort(tags)
        return listed("tag", tags, function(x) return x end)
    end }
    rows[#rows + 1] = { id = "folder", label = t("flt_folder"), when = function() return #Places.folders() > 0, "no folders" end, children = function()
        return listed("folder", Places.folders(), function(x) return x end)
    end }
    rows[#rows + 1] = { id = "source", label = t("flt_source"), when = function() return #require("KnoxAtlas/Packs").list > 0, "no sources" end, children = function()
        return listed("source", require("KnoxAtlas/Packs").list, function(x) return x end)
    end }
    rows[#rows + 1] = { id = "unknown", label = t("flt_unknown"), children = function()
        local r = {}
        for _, f in ipairs({ "cat", "mod", "weight", "age" }) do
            r[#r + 1] = row("unknown" .. f, t("flt_unknown_" .. f), f .. ":?")
            r[#r + 1] = row("known" .. f, t("flt_known_" .. f), "has:" .. f)
        end
        return r
    end }
    rows[#rows + 1] = { id = "words", label = t("flt_words"), children = function()
        return {
            typed("word", t("flt_word"), t("flt_wordAsk"), function(v)
                -- Each word on its own, so close spellings count for each; a word that cannot
                -- be written plainly is put in quotes (and then has to be exact).
                local out = {}
                for w in string.gmatch(string.lower(string.gsub(tostring(v), '"', "")), "%S+") do
                    if string.match(w, "^[%w']+$") and w ~= "and" and w ~= "or" and w ~= "not" then out[#out + 1] = w
                    else out[#out + 1] = '"' .. w .. '"' end
                end
                return #out > 0 and table.concat(out, " ") or nil
            end),
            typed("exact", t("flt_exact"), t("flt_exactAsk"), function(v)
                local w = Util.trim((string.gsub(tostring(v), '"', "")))
                return w ~= "" and ('"' .. w .. '"') or nil
            end),
            typed("leaveOut", t("flt_leaveOut"), t("flt_leaveOutAsk"), function(v)
                local w = Util.trim((string.gsub(tostring(v), '"', "")))
                return w ~= "" and ('NOT "' .. w .. '"') or nil
            end),
            typed("pattern", t("flt_pattern"), t("flt_patternAsk"), function(v) return "/" .. pattern(v) .. "/" end),
        }
    end }
    -- Every field of the search language, generated from its own list, with every way of
    -- comparing it: nothing that can be typed is out of reach of a click.
    rows[#rows + 1] = { id = "any", label = t("flt_any"), children = function()
        local names = {}
        for name in pairs(Query.FIELDS) do names[#names + 1] = name end
        table.sort(names)
        local r = {}
        for _, name in ipairs(names) do
            local spec = Query.FIELDS[name]
            r[#r + 1] = { id = "any" .. name, label = name, children = function()
                local inner = {}
                if spec.number then
                    for _, cmp in ipairs({ "=", "<", "<=", ">", ">=" }) do
                        inner[#inner + 1] = typed("any" .. name .. cmp, t("flt_cmp", cmp), t("flt_valueAsk", name), function(v) return name .. cmp .. (numberWord(v) or "?") end)
                    end
                elseif spec.values then
                    local vals = {}
                    for v in pairs(spec.values) do vals[#vals + 1] = v end
                    table.sort(vals)
                    for _, v in ipairs(vals) do inner[#inner + 1] = row("any" .. name .. v, v, name .. ":" .. v) end
                else
                    inner[#inner + 1] = typed("any" .. name .. "is", t("flt_is"), t("flt_valueAsk", name), function(v) return term(name, v) end)
                end
                if not spec.relation then
                    inner[#inner + 1] = row("any" .. name .. "known", t("flt_hasValue"), "has:" .. name)
                    inner[#inner + 1] = row("any" .. name .. "unknown", t("flt_noValue"), name .. ":?")
                end
                return inner
            end }
        end
        return r
    end }
    -- Every condition so far, found together.
    local parts = #Query.parts(tree)
    for _, scope in ipairs({ "building", "container" }) do
        rows[#rows + 1] = { id = "allof" .. scope, label = t("flt_allOf_" .. scope), when = function() return parts >= 2, "fewer than two conditions" end,
            run = function()
                local out = Query.allOf(tree, scope)
                if out then apply(out) end
                return out ~= nil and scope
            end }
    end
    return rows
end

-- The menu of one condition in use (`part` from Query.parts).
function FilterMenu.part(tree, part, apply)
    local node = part.node
    local rows = {
        { id = "remove", label = t("flt_remove"), run = function() apply(Query.without(tree, part.index)) return "removed" end },
        { id = "negate", label = node.op == "not" and t("flt_want") or t("flt_not"), run = function() apply(Query.negate(tree, part.index)) return "negated" end },
        { id = "or", label = t("flt_or"), when = function() return part.index > 1, "first condition" end,
            run = function() apply(Query.orPrevious(tree, part.index)) return "or" end },
        { id = "group", label = t("flt_group"), when = function() return part.index > 1, "first condition" end,
            run = function() apply(Query.groupPrevious(tree, part.index)) return "group" end },
        { id = "split", label = t("flt_split"), when = function() return node.op == "or", "not an either" end,
            run = function() apply(Query.splitOr(tree, part.index)) return "split" end },
        { id = "ungroup", label = t("flt_ungroup"), when = function() return node.op == "and" and #node.list > 1, "not kept together" end,
            run = function() apply(Query.splitOr(tree, part.index)) return "ungrouped" end },
    }
    -- A range (one field, at least and at most) is changed as a range.
    local a, b = node.op == "and" and node.list[1], node.op == "and" and node.list[2]
    if a and b and #node.list == 2 and a.op == "cmp" and b.op == "cmp" and a.field == b.field and a.cmp == ">=" and b.cmp == "<=" then
        rows[#rows + 1] = { id = "changeRange", label = t("flt_changeRange"), run = function()
            Ask.text("filter.change", t("flt_changeAsk", a.field) .. " " .. t("flt_betweenAsk"), tostring(a.value) .. " to " .. tostring(b.value), function(v)
                local text = rangeText(a.field, v)
                local out = text and Query.replace(tree, part.index, "(" .. text .. ")")
                if out then apply(out) else
                    Log.warn("filter", { what = "range not read", field = a.field, typed = v })
                    Game.tell("filterBad")
                end
            end)
            return "asked"
        end }
    end
    if node.op == "cmp" then
        rows[#rows + 1] = { id = "change", label = t("flt_change"), run = function()
            Ask.text("filter.change", t("flt_changeAsk", node.field), tostring(node.value), function(v)
                local out = Query.replace(tree, part.index, node.field .. node.cmp .. (numberWord(v) or "?"))
                if out then apply(out) else Game.tell("filterBad") end
            end)
            return "asked"
        end }
    end
    return rows
end

-- The one chip of an ALL_OF query: back to plain conditions, or the other scope.
function FilterMenu.allOf(tree, apply)
    local other = tree.scope == "building" and "container" or "building"
    local rows = {
        { id = "plain", label = t("flt_allOfUndo"), run = function() apply(Query.unAllOf(tree)) return "plain" end },
        { id = "scope", label = t("flt_allOf_" .. other), run = function() apply(Query.allOf(Query.unAllOf(tree), other)) return other end },
    }
    -- One part taken out, while at least two remain.
    if #tree.args > 2 then
        for i, arg in ipairs(tree.args) do
            rows[#rows + 1] = { id = "drop" .. i, label = t("flt_allOfDrop", Query.print(arg)), run = function()
                apply(Query.allOf(Query.without(Query.unAllOf(tree), i), tree.scope))
                return "dropped"
            end }
        end
    end
    return rows
end

return FilterMenu
