-- SYS-04: how the hot paths grow. Each is run at n and at 4n and its Lua VM instructions are
-- counted (debug.sethook with a count of 1, so the figure does not depend on the machine or on
-- the clock). The growth has to match the complexity stated for it here and in
-- docs/developing.md (Declared complexity):
--
--   search, one step          O(1)        a step ends at Search.STEP_UNITS of work whatever the index holds
--   search, a whole query     O(n)        n items; every record is looked at once (typos included)
--   regex search              O(n)        fixed pattern and bounded names; a step is O(1)
--   best order                O(n^2)      stops; distance comparisons spread over steps
--   route search (Dijkstra    O(E log V)  junctions V, stretches E, a few junctions a step;
--     with a straight-line                  one step is O(1)
--     bound), one leg
--   access look               O(k + log n) k ways seen, n buildings kept: the one seen longest ago is
--                                         found in a heap, never by looking at all of them
--   memory tidy, whole job    O(n)        n containers remembered, a map cell a step: a step is O(1)
--                                         where cells hold about as many as before
--   journal prune             O(n)        n entries; one over the most in play, so one removed
--
-- An instruction count sees Lua only: a call into a C or Java function (string.find over a block
-- of names, table.remove's shifting) costs one instruction however long it runs, so what is
-- measured is the work the mod itself does around them, and the way the classes are told apart
-- is checked below by planting a quadratic loop and a linear one.
--   lua5.1 tests/spec/scale.lua
package.path = "Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;" .. package.path
local failed, passed = 0, 0
local function test(name, fn)
    local ok, why = xpcall(fn, debug.traceback)
    if ok then passed = passed + 1 else failed = failed + 1 io.write("FAIL " .. name .. "\n     " .. tostring(why) .. "\n") end
end
local function eq(got, want, what)
    if got ~= want then error((what or "value") .. ": got " .. tostring(got) .. ", want " .. tostring(want), 2) end
end

local Util = require "KnoxAtlas/Util"
local Log = require "KnoxAtlas/Log"
Log.sink = function() end
local Items = require "KnoxAtlas/Items"
local World = require "KnoxAtlas/World"
local Loot = require "KnoxAtlas/Loot"
local Search = require "KnoxAtlas/Search"
local Memory = require "KnoxAtlas/Memory"
local Roads = require "KnoxAtlas/Roads"
local Access = require "KnoxAtlas/Access"
local Journal = require "KnoxAtlas/Journal"
local Places = require "KnoxAtlas/Places"
local Regex = require "KnoxAtlas/Regex"
local Route = require "KnoxAtlas/Route"

-- Lua VM instructions run by fn() (including what it calls).
local function instructions(fn, ...)
    local n = 0
    debug.sethook(function() n = n + 1 end, "", 1)
    local ok, a, b = pcall(fn, ...)
    debug.sethook()
    if not ok then error(a, 0) end
    return n, a, b
end

-- The growth of a cost when the size is multiplied by `factor`, against the class declared.
local CLASSES = {
    constant = function(factor) return 0.75, 1.35 end,
    -- A log factor and a little slack: the heap is a little deeper at 4n.
    log = function(factor) return 0.75, 1.7 end,
    linear = function(factor) return factor * 0.7, factor * 1.2 end,
    -- n log n: the straight-line bound keeps most of a big grid from being looked at, so the
    -- lower bound is only that it is not flat.
    nlogn = function(factor) return factor * 0.6, factor * 1.6 end,
}
local function growth(class, small, big, factor, what)
    local lo, hi = CLASSES[class](factor)
    local ratio = big / small
    if ratio < lo or ratio > hi then
        error(string.format("%s: %s grew %.2f times for %d times the size (%d to %d instructions); %s allows %.2f to %.2f", what, class, ratio, factor, small, big, class, lo, hi), 2)
    end
    return ratio
end

local report = {}
local function note(line) report[#report + 1] = line end

-- The classifier itself ---------------------------------------------------------------
test("the check tells the classes apart: a planted quadratic fails linear, a linear one passes, a flat one is flat", function()
    local function quadratic(n) local s = 0 for i = 1, n do for j = 1, n do s = s + 1 end end return s end
    local function linear(n) local s = 0 for i = 1, n do s = s + i end return s end
    local function flat(n) local s = 0 for i = 1, 50 do s = s + i end return s + n end
    local q1, q4 = instructions(quadratic, 100), instructions(quadratic, 400)
    local l1, l4 = instructions(linear, 1000), instructions(linear, 4000)
    local f1, f4 = instructions(flat, 1000), instructions(flat, 4000)
    eq(pcall(growth, "linear", q1, q4, 4, "planted"), false, "a quadratic must not pass as linear")
    eq(pcall(growth, "linear", l1, l4, 4, "planted"), true)
    eq(pcall(growth, "constant", l1, l4, 4, "planted"), false, "a linear one must not pass as flat")
    eq(pcall(growth, "constant", f1, f4, 4, "planted"), true)
    eq(pcall(growth, "log", l1, l4, 4, "planted"), false, "a linear one must not pass as logarithmic")
end)

-- Search -------------------------------------------------------------------------------
local function list(rows) return { size = function() return #rows end, get = function(_, i) return rows[i + 1] end } end
local function item(name, full) return { getDisplayName = function() return name end, getFullName = function() return full end, getDisplayCategory = function() return "Tool" end,
    getObsolete = function() return false end, isHidden = function() return false end } end
-- n items with names that share no long prefixes: "Thing a3xk".
local function searchIndex(n)
    math.randomseed(5)
    local rows = {}
    for i = 1, n do
        local word = {}
        for k = 1, 4 do word[k] = string.char(96 + math.random(26)) end
        rows[i] = item("Thing " .. table.concat(word) .. i, "Base.Thing" .. i)
    end
    local step = Items.builder(list(rows))
    while not step() do end
    step = World.builder(list({}))
    while not step() do end
    local build = Loot.builder({ suburbs = {}, modifier = function() return 1 end })
    while not build() do end
    Memory.reset() Places.list, Places.routes = {}, {}
end
local function runSearch(text)
    local job = Search.job(text, 0, 0, 60, { now = 10 })
    local total, most, steps = 0, 0, 0
    while true do
        local cost, done = instructions(job.step)
        total, steps = total + cost, steps + 1
        if cost > most then most = cost end
        if done then break end
        if steps > 100000 then error("a search that does not end") end
    end
    return total, most, steps, job
end
test("search: a step costs the same however many items there are, and a whole query grows with them", function()
    for _, text in ipairs({ "qzqzqz", "thing", "thing a", "kind:item cat:tool zq" }) do
        local total, most, steps = {}, {}, {}
        for _, n in ipairs({ 1000, 4000, 16000 }) do
            searchIndex(n)
            total[n], most[n], steps[n] = runSearch(text)
        end
        -- What each item adds, between 1000 and 4000 and between 4000 and 16000, so that the fixed
        -- part of a query (places, streets, the kinds of room: none of it grows with the items)
        -- does not hide the slope: the same cost an item is linear, a growing one is not.
        local r = growth("constant", (total[4000] - total[1000]) / 3000, (total[16000] - total[4000]) / 12000, 4, "search '" .. text .. "' cost of an item")
        growth("constant", most[1000], most[4000], 4, "search '" .. text .. "' busiest step")
        growth("constant", most[4000], most[16000], 4, "search '" .. text .. "' busiest step again")
        note(string.format("search '%s': 1000 items %d steps %d instructions (busiest step %d); 4000: %d steps %d (%d); 16000: %d steps %d (%d); an item costs x%.2f as much between 4000 and 16000 as between 1000 and 4000", text, steps[1000], total[1000], most[1000], steps[4000], total[4000], most[4000], steps[16000], total[16000], most[16000], r))
    end
end)

test("regex search: total work is linear in items, including nested quantifiers, and steps stay bounded", function()
    for _, text in ipairs({ "kind:item /^thing [a-z]+[0-9]+$/", "kind:item /^(thing.*)*q$/" }) do
        local total, most, steps = {}, {}, {}
        for _, n in ipairs({ 1000, 4000, 16000 }) do
            searchIndex(n)
            local job
            total[n], most[n], steps[n], job = runSearch(text)
            eq(job.problem, nil, "the query completed, not an early budget refusal")
            eq(job.total, string.find(text, "[0-9]", 1, true) and n or 0, "every generated name matches the first pattern and none ends in q")
        end
        -- Fixed patterns and names bounded by 'Thing ' + four letters + five digits:
        -- quadrupling records should quadruple total work. The existing linear band is
        -- 4 * [0.7, 1.2] = [2.8, 4.8]; it excludes quadratic growth (4^2 = 16).
        local a = growth("linear", total[1000], total[4000], 4, text)
        local b = growth("linear", total[4000], total[16000], 4, text)
        growth("constant", most[1000], most[4000], 4, text .. " busiest step")
        growth("constant", most[4000], most[16000], 4, text .. " busiest step again")
        note(string.format("regex '%s': 1000 items %d steps %d instructions (busiest %d); 4000: %d steps %d (%d); 16000: %d steps %d (%d); x%.2f then x%.2f",
            text, steps[1000], total[1000], most[1000], steps[4000], total[4000], most[4000], steps[16000], total[16000], most[16000], a, b))
    end
end)

test("pathological regex: the per-text guard bounds work even as the text grows", function()
    -- Both execution paths: remembered sets, and word edges (which cannot use them).
    -- Nested stars on a failing suffix are exponential in a backtracking engine.
    for _, pattern in ipairs({ "(a*)*b", "\\b(a*)*b" }) do
        local cost, work, worst, steps = {}, {}, {}, {}
        for _, factor in ipairs({ 2, 8, 32 }) do
            local name = string.rep("a", factor * Regex.BUDGET)
            local r = assert(Regex.compile(pattern)) -- cold for each length
            local hit
            cost[factor], hit, work[factor] = instructions(r.matches, r, name)
            eq(hit, nil, "budget refusal, not a false no-match")
            -- BUDGET is checked between characters/sets, not at each instruction.
            -- With P program instructions and no character classes, the initial closure
            -- pops at most 2P+1 entries. The at most P follow calls for a character
            -- charge 2P units, pop P starts and at most 2P edges (shared marks).
            -- With the initial follow's 2 units and the character's 1, that is 7P+4.
            -- Remembered sets instead charge a closure and 30 for a new state.
            -- B + 8P + 64 conservatively covers either path's overshoot.
            local bound = Regex.BUDGET + 8 * #r.program + 64
            eq(work[factor] > Regex.BUDGET, true, "the guard was reached")
            assert(work[factor] <= bound, "regex work " .. work[factor] .. " exceeds guard plus closure " .. bound)
            -- Exercise the same refusal through the search's actual step and error path.
            searchIndex(0)
            local build = Items.builder(list({ item(name, "Base.Long") }))
            while not build() do end
            local job
            local total
            total, worst[factor], steps[factor], job = runSearch("kind:item /" .. pattern .. "/")
            eq(total, worst[factor], "guard refusal finishes in one step")
            eq(job.problem, "slow") eq(job.total, 0) eq(#job.results, 0)
        end
        for _, pair in ipairs({ { 2, 8 }, { 8, 32 } }) do
            local a, b = pair[1], pair[2]
            growth("constant", cost[a], cost[b], 4, pattern .. " guarded match")
            growth("constant", worst[a], worst[b], 4, pattern .. " guarded search step")
        end
        note(string.format("regex guard '%s', text lengths %d/%d/%d: match instructions %d/%d/%d, work %d/%d/%d (budget %d, bound %d); search busiest %d/%d/%d, steps %d/%d/%d",
            pattern, 2 * Regex.BUDGET, 8 * Regex.BUDGET, 32 * Regex.BUDGET, cost[2], cost[8], cost[32], work[2], work[8], work[32], Regex.BUDGET,
            Regex.BUDGET + 8 * #assert(Regex.compile(pattern)).program + 64, worst[2], worst[8], worst[32], steps[2], steps[8], steps[32]))
    end
end)

-- Multi-stop best order ---------------------------------------------------------------
local function measureOrder(stops, here)
    -- Count construction as well: it walks the input and computes the old length.
    local setup, step, out = instructions(Route.orderJob, stops, here)
    local total, most, steps = setup, setup, 0
    while true do
        local cost, done = instructions(step)
        total, most, steps = total + cost, math.max(most, cost), steps + 1
        if done then break end
        assert(steps < #stops * #stops, "best order did not finish")
    end
    return out, total, most, steps, setup
end
local function orderCost(n)
    local stops = {}
    for i = 1, n do stops[i] = { id = n + 1 - i, x = n + 1 - i, y = 0 } end
    local out, total, most, steps, setup = measureOrder(stops, { x = 0, y = 0 })
    -- On the positive x axis nearest first is 1..n, distance n; the reverse starts
    -- with distance n then travels n-1 back. No 2-opt reversal can shorten 1..n.
    eq(out.why, nil) eq(#out.order, n)
    eq(out.before, 2 * n - 1) eq(out.after, n)
    for i, s in ipairs(out.order) do eq(s.id, i, "nearest-first stop") end
    for i, s in ipairs(stops) do eq(s.id, n + 1 - i, "input left intact") end
    return total, most, steps, setup
end
test("best order: total work grows at most quadratically and the busiest step stays bounded", function()
    local total, most, steps, setup = {}, {}, {}, {}
    for _, n in ipairs({ 25, 100, 400 }) do total[n], most[n], steps[n], setup[n] = orderCost(n) end
    -- Nearest-first examines n(n+1)/2 candidates; the one non-improving 2-opt pass
    -- examines n(n-1)/2 pairs: together n^2. Four times the stops means 16 times
    -- the comparisons. Use the existing 20% upper slack: 16 * 1.2 = 19.2, below
    -- cubic's 4^3 = 64. This is an upper bound, allowing subquadratic improvements.
    -- At least 25 stops makes both scans exceed ORDER_PAIRS=200, filling a step.
    local ratios = {}
    for _, pair in ipairs({ { 25, 100 }, { 100, 400 } }) do
        local a, b = pair[1], pair[2]
        ratios[#ratios + 1] = total[b] / total[a]
        assert(total[b] <= total[a] * 16 * 1.2, string.format("best order %d to %d stops: %d to %d instructions, x%.2f exceeds 19.2", a, b, total[a], total[b], total[b] / total[a]))
        growth("constant", most[a], most[b], 4, "best order busiest call (including setup and final step)")
    end
    note(string.format("best order: 25 stops %d steps %d instructions (busiest %d, setup %d); 100: %d steps %d (%d, setup %d); 400: %d steps %d (%d, setup %d); x%.2f then x%.2f (upper 19.2)",
        steps[25], total[25], most[25], setup[25], steps[100], total[100], most[100], setup[100], steps[400], total[400], most[400], setup[400], ratios[1], ratios[2]))
end)

test("best order: a growing reversal shortens the route and keeps the after rule", function()
    local total, most, steps = {}, {}, {}
    for _, n in ipairs({ 24, 96, 384 }) do
        local stops = {}
        local function add(x, y, after, locked)
            stops[#stops + 1] = { id = #stops + 1, x = x, y = y, after = after, locked = locked }
        end
        local width = (n - 4) / 2
        for x = 0, width do add(x, 0) end
        add(width, 1)
        for x = width, 1, -1 do add(x, 2) end
        add(0, 2, 1)
        add(0, -1, nil, true)

        -- From (0, 3/4) the nearest choice is (0, 0). Unit joins then take the
        -- route around the U to (0, 2), three tiles from the locked finish.
        -- Reversing the entire U would improve those end joins by 1.5 tiles,
        -- but (0, 2) must follow (0, 0). Keep the first stop and reverse the
        -- remaining U: the modified joins cost 2 + sqrt(2) instead of 1 + 3.
        -- Joins inside the reversed stretch are unit length. After that turn the finish
        -- is as close as any stop other than the first can get it. The only
        -- movable stop less than two tiles from the first is now last, so reversing
        -- back to that join would also restore the three-tile leg to finish.
        -- Changing the first stop costs at least 1/2 tile at the start, more
        -- than it could save on either the two-tile join (to reverse it would
        -- break the rule) or the last leg (at most sqrt(2) - 1 tiles).
        local out
        out, total[n], most[n], steps[n] = measureOrder(stops, { x = 0, y = 0.75 })
        eq(out.why, nil) eq(#out.order, n)
        eq(out.before, 0.75 + (n - 2) + 3)
        assert(math.abs(out.after - (0.75 + 2 + (n - 3) + math.sqrt(2))) < 1e-9, "best order must save 2 - sqrt(2) tiles")
        eq(out.order[1].id, 1, "after prerequisite stays first")
        for i = 2, n - 1 do eq(out.order[i].id, n + 1 - i, "reversed stop") end
        eq(out.order[n].id, n, "locked finish stays last")
        for i, s in ipairs(stops) do eq(s.id, i, "input left intact") end
    end
    -- Nearest-first and two pair scans are quadratic. Two long trial turns
    -- and their rule checks add linear work. At 4x stops allow 4^2 * 1.2
    -- for the job and 4 * 1.2 for the busiest call, including a full-list check.
    for _, pair in ipairs({ { 24, 96 }, { 96, 384 } }) do
        local a, b = pair[1], pair[2]
        assert(total[b] <= total[a] * 16 * 1.2, string.format("constrained best order %d to %d stops: x%.2f exceeds 19.2", a, b, total[b] / total[a]))
        assert(most[b] <= most[a] * 4 * 1.2, string.format("constrained best order busiest call %d to %d stops: x%.2f exceeds 4.8", a, b, most[b] / most[a]))
    end
    note(string.format("constrained best order: 24 stops %d steps %d instructions (busiest %d); 96: %d steps %d (%d); 384: %d steps %d (%d)",
        steps[24], total[24], most[24], steps[96], total[96], most[96], steps[384], total[384], most[384]))
end)

-- Route search -------------------------------------------------------------------------
local function grid(k)
    local raw = {}
    for i = 0, k - 1 do
        raw[#raw + 1] = { name = "H" .. i, width = 6, pts = { 0, i * 100, (k - 1) * 100, i * 100 } }
        raw[#raw + 1] = { name = "V" .. i, width = 6, pts = { i * 100, 0, i * 100, (k - 1) * 100 } }
    end
    Roads.build(raw)
end
local function routeCost(k, objective)
    grid(k)
    local step, out = Roads.routeJob(0, 0, (k - 1) * 100, (k - 1) * 100, { objective = objective })
    local total, most, steps, last = 0, 0, 0, 0
    while true do
        local cost, done = instructions(step)
        total, steps, last = total + cost, steps + 1, cost
        if done then break end
        if cost > most then most = cost end
    end
    assert(out.route, "a route across a " .. k .. " by " .. k .. " grid")
    local length = 0
    for _ in pairs(out.route.edges) do length = length + 1 end
    return total, most, steps, #Roads.nodes, last, length
end
test("route: one leg across a grid grows as E log V, a step stays the same size, and the last one assembles the route", function()
    for _, objective in ipairs({ "short", "fast" }) do
        -- Junctions: 36, 144 (4x), 576 (16x).
        local t1, m1, s1, v1, l1, p1 = routeCost(6, objective)
        local t4, m4, s4, v4, l4, p4 = routeCost(12, objective)
        local t16, m16, s16, v16, l16, p16 = routeCost(24, objective)
        eq(v4, v1 * 4) eq(v16, v1 * 16)
        local a = growth("nlogn", t1, t4, 4, "route " .. objective .. " 4x junctions")
        local b = growth("nlogn", t4, t16, 4, "route " .. objective .. " 4x junctions again")
        -- Searching: a few junctions a step, so a step is the same size but for the heap's depth.
        growth("log", m1, m4, 4, "route " .. objective .. " busiest searching step")
        growth("log", m4, m16, 4, "route " .. objective .. " busiest searching step again")
        -- The last step walks back over the stretches driven and writes the route: as many as it has.
        growth("linear", l4 / l1, p4 / p1, 1, "route " .. objective .. " last step against the stretches driven")
        growth("linear", l16 / l4, p16 / p4, 1, "route " .. objective .. " last step against the stretches driven, again")
        note(string.format("route %s: %d junctions %d steps %d instructions (busiest searching step %d, last step %d for %d stretches); %d: %d steps %d (%d, %d for %d); %d: %d steps %d (%d, %d for %d); x%.2f then x%.2f",
            objective, v1, s1, t1, m1, l1, p1, v4, s4, t4, m4, l4, p4, v16, s16, t16, m16, l16, p16, a, b))
    end
end)

-- Access look --------------------------------------------------------------------------
local function accessFilled(n)
    Access.reset()
    local ways = {}
    for i = 1, n do
        local id = (i * 11) .. "," .. (i * 7) .. "," .. (i * 11 + 10) .. "," .. (i * 7 + 10)
        Access.see(id, { { x = i * 11, y = i * 7, z = 0, edge = "N", code = "C" }, { x = i * 11 + 3, y = i * 7, z = 0, edge = "W", code = "o" } }, i / 10)
    end
end
local function fresh(k, i, at)
    local id = "-" .. (i * 13) .. ",-" .. (i * 5) .. ",-" .. (i * 13 - 10) .. ",-" .. (i * 5 - 10)
    local ways = {}
    for w = 1, k do ways[w] = { x = -i * 13 + w, y = -i * 5, z = 0, edge = w % 2 == 0 and "N" or "W", code = w % 3 == 0 and "O" or "C" } end
    return id, ways, at
end
test("access look: seeing a building costs the same however many are kept, even when one must be let go", function()
    local looks = 200
    local costs = {}
    local most = Access.MOST
    for _, n in ipairs({ 500, 2000 }) do
        -- Full (2000 is the real Access.MOST): every new building makes room by letting the oldest go.
        Access.MOST = n
        accessFilled(n)
        eq(Access.count, n)
        local total = 0
        for i = 1, looks do
            local id, ways, at = fresh(4, i, 5000 + i)
            total = total + instructions(Access.see, id, ways, at)
        end
        eq(Access.count, n, "kept never grows past what it was (or MOST)")
        costs[n] = total / looks
    end
    Access.MOST = most
    local r = growth("log", costs[500], costs[2000], 4, "access look, 4x buildings kept")
    note(string.format("access look (4 ways): 500 kept %.0f instructions, 2000 (the most) %.0f; x%.2f", costs[500], costs[2000], r))
end)
test("access look: a look grows with the ways it sees, up to the most kept for a building", function()
    local at = {}
    for _, k in ipairs({ 8, 32 }) do
        accessFilled(100)
        local total, looks = 0, 50
        for i = 1, looks do
            local id, ways, t = fresh(k, i, 9000 + i)
            total = total + instructions(Access.see, id, ways, t)
        end
        at[k] = total / looks
    end
    local r = growth("linear", at[8], at[32], 4, "access look, 4x ways")
    note(string.format("access look, 100 kept: 8 ways %.0f instructions, 32 ways %.0f; x%.2f", at[8], at[32], r))
end)

-- Memory tidy --------------------------------------------------------------------------
-- n containers, 25 to a map cell of 300 tiles, so the cells grow with n and not their size.
local function remembered(n)
    Memory.reset()
    for i = 0, n - 1 do
        local c, k = math.floor(i / 25), i % 25
        Memory.observe({ key = "k" .. i, x = (c % 40) * 300 + k * 10, y = math.floor(c / 40) * 300 + 5, z = 0, type = "crate", items = { ["Base.Nails"] = 2, ["Base.Hammer"] = 1 }, count = 3, at = i / 3 }, true)
    end
end
local function tidyCost(n)
    remembered(n)
    local limit = Memory.LIMIT
    Memory.LIMIT = math.floor(n * 3 / 4)
    local job = Memory.tidyJob()
    local total, most, steps = 0, 0, 0
    while true do
        local cost, done = instructions(job)
        total, steps = total + cost, steps + 1
        if cost > most then most = cost end
        if done then break end
    end
    eq(Memory.total <= Memory.LIMIT + 25, true, "tidied down to about the limit: " .. Memory.total .. " of " .. Memory.LIMIT)
    Memory.LIMIT = limit
    return total, most, steps
end
test("memory tidy: the whole job grows with the containers remembered, and a step with the cell it takes", function()
    local t1, m1, s1 = tidyCost(1200)
    local t4, m4, s4 = tidyCost(4800)
    local r = growth("linear", t1, t4, 4, "memory tidy, 4x containers")
    growth("constant", m1, m4, 4, "memory tidy busiest step")
    note(string.format("memory tidy: 1200 containers %d steps %d instructions (busiest step %d); 4800: %d steps %d (busiest %d); x%.2f", s1, t1, m1, s4, t4, m4, r))
end)

-- Journal prune ------------------------------------------------------------------------
local function journalOf(n)
    Journal.reset()
    for i = 1, n do Journal.entries[i] = { kind = "change", at = i, key = "k" .. i, x = i, y = i, z = 0, name = "crate", added = {}, removed = {} } end
end
test("journal prune: one pass over the entries, whether it is the most kept or an age that lets some go", function()
    local old = Journal.MOST
    local cost = {}
    for _, n in ipairs({ 500, 2000 }) do
        Journal.MOST = n - 1
        journalOf(n)
        local c = instructions(Journal.prune, n + 1, nil)
        eq(#Journal.entries, n - 1, "one over the most: one let go")
        cost[n] = c
    end
    local r = growth("linear", cost[500], cost[2000], 4, "journal prune over the most, 4x entries")
    local aged = {}
    for _, n in ipairs({ 500, 2000 }) do
        Journal.MOST = 100000
        journalOf(n)
        -- A week: the older half of the entries go (at is hours, n / 2 hours is the cut-off: days = n / 48).
        aged[n] = instructions(Journal.prune, n, n / 2 / 24)
        eq(#Journal.entries, math.floor(n / 2) + 1, "the older half let go")
    end
    local r2 = growth("linear", aged[500], aged[2000], 4, "journal prune by age, 4x entries")
    Journal.MOST = old
    note(string.format("journal prune: 500 entries %d instructions, 2000 %d (x%.2f); by age %d and %d (x%.2f)", cost[500], cost[2000], r, aged[500], aged[2000], r2))
end)

for _, line in ipairs(report) do io.write("scale: ", line, "\n") end
io.write(string.format("%d passed, %d failed\n", passed, failed))
os.exit(failed == 0 and 0 or 1)
