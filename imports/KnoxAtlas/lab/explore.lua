-- Exploratory journeys in a running lab game (developer-only, never shipped).
-- Run through the lab's REPL:  python3 lab/explore_run.py --root <lab> --seeds 1-6 --steps 300
-- or by hand:  (echo "EXPLORE_SEED=7 EXPLORE_STEPS=400"; cat lab/explore.lua) | tools/lab.py --root <lab> lua - --timeout 300
--
-- A journey is a list of actions, each with the arguments it was drawn with: the same seed gives the same
-- journey, and a journey written out as a list (EXPLORE_REPLAY) runs exactly that list, whatever the generator
-- does. After every action it checks what must always hold, and that no hook faulted; on the first failure it
-- shortens the journey (it drops actions while the same kind of failure remains) and returns a ready-to-run
-- regression: the seed, the step, the problem and the shortened action list as a Lua literal on the line after
-- "REPLAY:". lab/explore_run.py writes it, with this file, to lab/regressions/ so that
--   tools/lab.py --root <lab> lua - < lab/regressions/<file>.lua
-- runs the same actions again.
--
-- What it covers (the 2.4.0 features included): routes, stops and their rules, roads and areas, previews, undo,
-- sources, reminders, searches; the watch list; the ways in (doors and windows seen and gone through); the
-- edit rules (an area added is applied without a question only when the router, asked again, gives the same
-- route; one that is asked about says lengths and does what the answer says); the words of the fuel, light and
-- gas rows and of the notices and questions the actions made (no untranslated key, no unfilled %1, no "nil").
local seed = EXPLORE_SEED or 1
local steps = EXPLORE_STEPS or 200
local replay = EXPLORE_REPLAY
-- (Globals of the REPL stay; a replay list must not be taken by the next journey.)
EXPLORE_REPLAY = nil
local Route = require "KnoxAtlas/Route"
local Roads = require "KnoxAtlas/Roads"
local Search = require "KnoxAtlas/Search"
local Places = require "KnoxAtlas/Places"
local Packs = require "KnoxAtlas/Packs"
local Journal = require "KnoxAtlas/Journal"
local Log = require "KnoxAtlas/Log"
local Game = require "KnoxAtlas/Game"
local Work = require "KnoxAtlas/Work"
local Watched = require "KnoxAtlas/Watched"
local Access = require "KnoxAtlas/Access"
local Fuel = require "KnoxAtlas/Fuel"
local Dusk = require "KnoxAtlas/Dusk"
local Gas = require "KnoxAtlas/Gas"
local Ask = require "KnoxAtlas/ui/Ask"
local Actions = require "KnoxAtlas/ui/Actions"

-- A small generator of its own, so a journey does not depend on the game's random state.
local state = seed
local function rand(n)
    state = (state * 1103515245 + 12345) % 2147483648
    return math.floor(state / 65536) % n + 1
end

local player = getPlayer()
local px, py = player:getX(), player:getY()
local words = { "axe", "nails", "kitchen", "gas", "lookout", "kind:item", "cat:tool", "kind:listed", "kind:source", "along<200", "-axe", "is:seen", "/^ham/", "ALL_OF(nails, hammer) WITHIN building",
    "pond | shed", "access:open", "access:closed", "access:?", "access:open -kind:listed", "fresh:<24", "state:looted", "detour<300", "region:Muldraugh", "seen:3", "kind:", "foo:bar", "(" }
local items = { "Base.Axe", "Base.Nails", "Base.Hammer", "Base.Saw", "Base.Sledgehammer", "Base.Crowbar", "Base.Screwdriver", "nonsense", "Base.", "base.axe", "Base.Item.Deep", 42 }
local problemCodes = { unfinished = true, field = true, value = true, pattern = true, slow = true }

local function point() return { name = "p" .. rand(999), x = math.floor(px + rand(400) - 200), y = math.floor(py + rand(400) - 200) } end
local function stops() return Route.plan and Route.plan.stops or {} end
local function pick(n) return rand(math.max(n, 1)) end
local function stopAt(i) return stops()[i] end
local function code() local c = rand(#Access.CODES) return string.sub(Access.CODES, c, c) end

-- The ways in are kept for any building named by its box, so the journeys use boxes of their own, far from the map.
local function box(k) return string.format("%d,%d,%d,%d", 100 * k, 100 * k, 100 * k + 10, 100 * k + 10) end
local function sigOf(legs)
    local parts = {}
    for i, leg in ipairs(legs or {}) do parts[#parts + 1] = i .. ":" .. table.concat(leg.pts or {}, ",") end
    return table.concat(parts, "|")
end

-- What the actions said to the player, kept to be read for wording, and the answers the questions are given.
local told, asked, answer = {}, {}, true
local function say(key, ...) return getText("UI_KnoxAtlas_" .. key, ...) end
local function wordingProblem(text, where)
    if type(text) ~= "string" then return where .. ": not a string" end
    if string.find(text, "UI_KnoxAtlas_", 1, true) then return where .. ": an untranslated key in \"" .. text .. "\"" end
    if string.find(text, "%%%d") then return where .. ": an unfilled %n in \"" .. text .. "\"" end
    if string.find(text, "nil", 1, true) or string.find(text, "table:", 1, true) or string.find(text, "function:", 1, true) then return where .. ": a stray value in \"" .. text .. "\"" end
    if text == "" then return where .. ": empty" end
    return nil
end

local A, names = {}, {}
local stats = {}
local function count(key) stats[key] = (stats[key] or 0) + 1 end
local function action(name, gen, run) A[name] = { gen = gen, run = run } names[#names + 1] = name end

action("search", function() return { words[rand(#words)] } end, function(a)
    local results, problem, total, job = Search.run(a[1], px, py, 40, { known = Game.known, along = Route.along })
    if problem and not problemCodes[problem] then return nil, "search problem code \"" .. tostring(problem) .. "\" has no wording" end
    if not problem and (type(results) ~= "table" or type(total) ~= "number") then return nil, "search gave no table of results" end
    if not problem and #results > 40 then return nil, "more results than asked for" end
    if job and job.problem == "field" and (type(job.detail) ~= "string" or job.detail == "") then return nil, "a field problem names no field" end
end)
action("new route", function() local p, q, r = point(), point(), point() return { p.x, p.y, q.x, q.y, r.x, r.y } end, function(a)
    Route.addMany({ { name = "a", x = a[1], y = a[2] }, { name = "b", x = a[3], y = a[4] }, { name = "c", x = a[5], y = a[6] } }, true)
end)
action("add stop", function() local p = point() return { p.x, p.y, ({ "next", "best", "last" })[rand(3)] } end, function(a)
    if Route.exists() then Route.addStop({ name = "s", x = a[1], y = a[2] }, a[3]) end
end)
action("remove stop", function() return { pick(#stops()) } end, function(a) local s = stopAt(a[1]) if s then Route.removeStop(s) end end)
action("move stop", function() return { pick(#stops()), pick(#stops()) } end, function(a) local s = stopAt(a[1]) if s and a[2] <= #stops() then Route.moveStop(s, a[2]) end end)
action("lock", function() return { pick(#stops()) } end, function(a) local s = stopAt(a[1]) if s and not s.back then Route.setRule(s, "locked", not s.locked) end end)
action("after", function() return { pick(#stops()), pick(#stops()) } end, function(a)
    local x, y = stopAt(a[1]), stopAt(a[2])
    if x and y and x ~= y then Route.setRule(x, "after", y.id) end
end)
action("optional", function() return { pick(#stops()) } end, function(a) local s = stopAt(a[1]) if s then Route.setRule(s, "optional", not s.optional) end end)
action("approach", function() return { pick(#stops()), rand(21) - 11 } end, function(a) local s = stopAt(a[1]) if s then Route.setRule(s, "approach", { x = s.x + a[2], y = s.y }) end end)
action("return", function() return { rand(2) == 1 } end, function(a) if Route.exists() then Route.setReturn(a[1]) end end)
action("optimise", function() return {} end, function() if Route.exists() then Route.optimise() end end)
action("reverse", function() return {} end, function() if Route.exists() then Route.reverse() end end)
action("preview apply", function() return {} end, function()
    if Route.exists() then Route.preview(Route.optimise, function(p) if p then Route.apply(p) end end) end
end)
action("area", function() local p = point() return { p.x, p.y, 25 * rand(4), rand(2) == 1 } end, function(a)
    if Route.exists() then Route.addArea(a[1], a[2], a[3], a[4]) end
end)
action("road", function() local p = point() return { p.x, p.y, ({ "use", "prefer", "soft", "avoid" })[rand(4)] } end, function(a)
    if Route.exists() and Roads.ready then
        local edge = Roads.at(a[1], a[2], 60)
        if edge then Route.chooseRoad(edge, a[3]) end
    end
end)
action("undo", function() return {} end, function() Route.undoLast() end)
action("redo", function() return {} end, function() Route.redoLast() end)
action("done", function() return { pick(#stops()), rand(2) == 1, rand(2) == 1 } end, function(a) local s = stopAt(a[1]) if s then Route.setDone(s, a[2] and not s.done or a[2], a[3]) end end)
action("save route", function() return { rand(3) } end, function(a) if Route.exists() then Places.saveRoute("explore" .. a[1], Route.export()) end end)
action("load route", function() return { rand(3), rand(2) == 1 } end, function(a)
    local r = Places.routes[math.max(1, math.min(#Places.routes, a[1]))]
    if r then Route.load(r, a[2] and { from = r.stops[1] and r.stops[1].id } or nil) end
end)
action("source", function() return { rand(4), rand(2) == 1 } end, function(a)
    local id = Packs.list[math.max(1, math.min(#Packs.list, a[1]))]
    if id then local step = Packs.setOn(id, a[2]) while not step() do end end
end)
action("remind", function() local p = point() return { p.x, p.y, rand(48) } end, function(a) Journal.remind("r" .. a[1], a[1], a[2], getGameTime():getWorldAgeHours() + a[3]) end)

-- The edit rules (NAV-15): an area added through the menu's own path (Actions.edit). Applied without a question only when
-- the router, asked again, gives the legs on screen; asked about otherwise, with lengths, and doing what the answer says.
action("area edit", function()
    local x, y
    -- Half the time on the route (a point of a leg), half anywhere.
    local legs = Route.legs or {}
    local leg = legs[pick(#legs)]
    if leg and leg.pts and #leg.pts >= 2 and rand(2) == 1 then
        local k = pick(math.floor(#leg.pts / 2))
        x, y = math.floor(leg.pts[2 * k - 1]), math.floor(leg.pts[2 * k])
    else
        local p = point() x, y = p.x, p.y
    end
    return { x, y, 25 * rand(4), rand(2) == 1, rand(2) == 1 }
end, function(a)
    if not Route.exists() or #Route.legs == 0 or Route.busy then return end
    local before, areas = sigOf(Route.legs), #(Route.plan.areas or {})
    local legsBefore = #Route.legs
    asked = {}
    answer = a[5]
    Actions.edit("Area", function() return Route.addArea(a[1], a[2], a[3], a[4]) end)
    return function()
        local now = #(Route.plan and Route.plan.areas or {})
        count(#asked == 0 and (now == areas + 1 and "area edit applied without a question" or "area edit refused") or ("area edit asked, answered " .. (a[5] and "yes" or "no")))
        if #asked == 0 then
            -- Applied at once (the router said the same), or refused with a notice: nothing else.
            if now == areas + 1 then
                if sigOf(Route.legs) ~= before then return "an area applied without a question changed the legs on screen" end
                -- The claim is that the router, asked again, gives the same legs.
                local first
                for _, st in ipairs(Route.plan.stops) do if not st.done then first = st break end end
                if first then Route.recalculate(first, true) end
                for _ = 1, 4000 do if not (Route.busy or Work.busy("route")) then break end Work.tick(50, 50) end
                if #Route.legs == legsBefore and sigOf(Route.legs) ~= before then return "applied as \"the route did not change\", but the router gives other legs when asked again" end
            elseif now ~= areas then
                return "an area edit changed the number of areas by " .. (now - areas) .. " without a question"
            end
        else
            local text = asked[1]
            if not string.find(text, "%d") then return "the question names no length: " .. text end
            if a[5] then
                if now ~= areas + 1 then return "answered yes, the area was not added (areas " .. areas .. " -> " .. now .. ")" end
            else
                if now ~= areas then return "answered no, the number of areas changed (" .. areas .. " -> " .. now .. ")" end
                if sigOf(Route.legs) ~= before then return "answered no, the legs on screen changed" end
            end
        end
    end
end)

-- The watch list (UX: watched items). Never past its limit, never a duplicate or an unreadable id, saved rows read back whole.
action("watch add", function() return { items[rand(#items)], rand(2) == 1 and rand(20) or 0 } end, function(a)
    local had, count = Watched.has(a[1]), Watched.count
    local ok, why = Watched.add(a[1], 100 + a[2])
    if ok and (had or not Watched.valid(a[1])) then return nil, "added what was there or not valid: " .. tostring(a[1]) end
    if not ok and why == "have" and not had then return nil, "said have for what was not there" end
    if not ok and Watched.count ~= count then return nil, "a refused add changed the count" end
end)
action("watch fill", function() return { rand(60) } end, function(a)
    for k = 1, a[1] do Watched.add("Base.Fill" .. k, 5) end
end)
action("watch remove", function() return { rand(#items) } end, function(a)
    local id = items[a[1]]
    local had = Watched.has(id)
    if Watched.remove(id) ~= had then return nil, "remove said " .. tostring(not had) .. " for an id that was " .. (had and "there" or "not there") end
    if Watched.has(id) then return nil, "still on the list after remove" end
end)
action("watch hits", function() return { rand(5), rand(5), rand(5) } end, function(a)
    local counts = { ["Base.Axe"] = a[1] - 1, ["Base.Nails"] = a[2] - 1, ["Base.Fill1"] = a[3] - 1 }
    local hits = Watched.hits(counts, nil)
    for _, h in ipairs(hits) do
        if not Watched.has(h.id) then return nil, "a hit for an item not on the list: " .. h.id end
        if h.n ~= counts[h.id] or h.n <= 0 then return nil, "a hit with the wrong count: " .. h.id .. " " .. tostring(h.n) end
    end
    local names, more = Watched.names(hits, function(id) return id end, 3)
    if #names + more ~= #hits or #names > 3 then return nil, "names and the rest do not add up to the hits" end
end)
action("watch roundtrip", function() return {} end, function()
    local rows = Watched.rows()
    local ids = {}
    for i, e in ipairs(Watched.list) do ids[i] = e.id end
    Watched.load(rows)
    if #Watched.list ~= #ids then return nil, "the list kept " .. #Watched.list .. " of " .. #ids .. " after its rows were read back" end
    for i, id in ipairs(ids) do if Watched.list[i].id ~= id then return nil, "the order changed on reading back" end end
end)

-- The ways in: doors and windows seen, and gone through.
action("ways see", function()
    local ways, n = {}, rand(6)
    for k = 1, n do ways[k] = { rand(10) - 1, rand(10) - 1, 0, ({ "N", "W" })[rand(2)], code() } end
    return { rand(4), 100 + rand(50), ways }
end, function(a)
    local id = box(a[1])
    local list = {}
    for _, w in ipairs(a[3]) do if #w[5] == 1 then list[#list + 1] = { x = 100 * a[1] + w[1], y = 100 * a[1] + w[2], z = w[3], edge = w[4], code = w[5] } end end
    Access.see(id, list, a[2])
end)
action("ways pass", function() return { rand(4), 150 + rand(50), rand(9), ({ "N", "W" })[rand(2)], code(), ({ "d", "w" })[rand(2)], ({ "i", "o" })[rand(2)] } end, function(a)
    if #a[5] ~= 1 then return end
    local id = box(a[1])
    local kept = Access.passed(id, { x = 100 * a[1] + a[3], y = 100 * a[1], z = 0, edge = a[4], code = a[5] }, a[6], a[7], a[2])
    if kept and not Access.OPEN[a[5]] then return nil, "a passage through a way that was not open was kept" end
    if not kept and Access.OPEN[a[5]] and Access.byId[id] == nil and #Access.rows() == 0 then return nil, "a passage through an open way was refused with no building kept" end
end)

-- The fuel, light and gas rows: assessed from drawn numbers, the words checked.
action("fuel rows", function()
    return { rand(4000) - 1, rand(60) - 1, rand(2) == 1 and 59 or 0, rand(100) / 1000, rand(3) == 1 and rand(50) / 1000 or 0, rand(6) - 1, rand(2) == 1 }
end, function(a)
    local input = { tiles = a[1], tank = a[2], capacity = a[3], mean = a[4] > 0 and a[4] or nil, sd = a[5] > 0 and a[5] or nil, n = a[6], min = 3, working = false }
    local r = Fuel.assess(input)
    local good = { noRoute = true, noTank = true, working = true, unlearned = true, short = true, unsure = true, fits = true, estimate = true }
    if not good[r.state] then return nil, "fuel state " .. tostring(r.state) end
    if r.state == "fits" and r.need and r.tank < r.need.hi then return nil, "fits with a tank below the high need" end
    if r.state == "short" and r.need and r.need.lo and r.tank >= r.need.lo then return nil, "short with a tank at or above the low need" end
    if r.need and (r.need.est < 0 or (r.need.lo and r.need.lo > r.need.est) or (r.need.hi and r.need.hi < r.need.est)) then return nil, "need out of order" end
    local out = Fuel.lines(r, say, function(d) return tostring(math.floor(d)) .. " m" end)
    for i, line in ipairs(out.lines) do local p = wordingProblem(line, "fuel line " .. i) if p then return nil, p end end
    for i, line in ipairs(out.why) do local p = wordingProblem(line, "fuel why " .. i) if p then return nil, p end end
    if out.title then local p = wordingProblem(out.title, "fuel title") if p then return nil, p end end
    local hud = Fuel.hud(r, say)
    if hud then local p = wordingProblem(hud, "fuel hud") if p then return nil, p end end
    if (r.state == "short" or r.state == "unsure") and not hud then return nil, "no strip warning for " .. r.state end
    if r.state ~= "short" and r.state ~= "unsure" and hud then return nil, "a strip warning for " .. r.state end
end)
action("dusk rows", function()
    return { rand(2400) / 100, rand(300) / 100 + 4, rand(300) / 100 + 17, (rand(30) + 10) / 3600, rand(7200), rand(2) == 1 and rand(3600) or 0, rand(2) == 1 and rand(3600) or 0, rand(12) == 1 and "day" or (rand(12) == 1 and "night" or "") }
end, function(a)
    local day = { tod = a[1], dawn = a[2], dusk = a[3], perSecond = a[4], endless = a[8] ~= "" and a[8] or nil }
    local secs = { est = a[5], lo = a[6] > 0 and math.min(a[6], a[5]) or nil, hi = a[7] > 0 and math.max(a[7], a[5]) or nil }
    local d = Dusk.assess(day, secs)
    local text = Dusk.text(d, say)
    local p = wordingProblem(text, "dusk text " .. tostring(d.state)) if p then return nil, p end
    if d.state == "light" and (d.spare.lo > d.spare.est + 1e-6 or d.spare.est > d.spare.hi + 1e-6) then return nil, "spare light out of order" end
    for i, line in ipairs(Dusk.why(day, d, say)) do local q = wordingProblem(line, "dusk why " .. i) if q then return nil, q end end
end)
action("gas text", function() return { rand(5) - 1, rand(2) == 1, rand(5) - 1, rand(2000), ({ "", "range", "low", "estimate" })[rand(4)], rand(4) - 1 } end, function(a)
    local pumps = {}
    for k = 1, a[1] do pumps[k] = { level = ({ 0, 5, nil })[rand(3)] } end
    local station = { pumps = pumps, loaded = a[2], skipped = a[3], squares = 30, ahead = a[4], past = a[5] ~= "" and a[5] or nil }
    local c = Gas.count(station)
    if c.fuel + c.empty + c.unknown ~= c.pumps then return nil, "pump counts do not add up to the pumps" end
    local p = wordingProblem(Gas.pumpsText(station, say), "gas pumps text") if p then return nil, p end
    p = wordingProblem(Gas.aheadText(station, say, function(d) return tostring(d) .. " m" end), "gas ahead text") if p then return nil, p end
end)

local function faults()
    local n = 0
    for _, f in pairs(Log.faults) do n = n + (f.n or 0) end
    return n
end

local function lit(v)
    if type(v) == "string" then return string.format("%q", v) end
    if type(v) ~= "table" then return tostring(v) end
    local parts = {}
    for _, x in ipairs(v) do parts[#parts + 1] = lit(x) end
    return "{" .. table.concat(parts, ", ") .. "}"
end

-- The state a journey starts from: no route, no routes saved by earlier journeys, the watch list and the ways kept as
-- they are (restored at the end), and the stand-ins that read what the actions said.
local keptWatched, keptAccess = Watched.rows(), Access.rows()
local haloOriginal, askOriginal = HaloTextHelper.addBadText, Ask.confirm
local function install()
    HaloTextHelper.addBadText = function(p, text, ...) told[#told + 1] = text return haloOriginal(p, text, ...) end
    Ask.confirm = function(intent, text, fn) asked[#asked + 1] = text if answer then fn() end end
end
local function uninstall()
    HaloTextHelper.addBadText, Ask.confirm = haloOriginal, askOriginal
    Watched.load(keptWatched)
    Access.reset() Access.load(keptAccess)
end
local function fresh()
    Route.clear()
    Route.resetUndo()
    for k = 1, 3 do Places.removeRoute("explore" .. k) end
    Watched.reset()
    Access.reset()
    told, asked = {}, {}
end

local function invariants(before)
    if Route.plan then
        local bad, need = Route.orderProblem(Route.plan.stops)
        if bad and Route.plan.trip ~= before.flagged then return "order rule broken: " .. bad.name .. " before " .. need.name end
        local backs = 0
        for k, s in ipairs(Route.plan.stops) do
            if s.back then
                backs = backs + 1
                if k ~= #Route.plan.stops then return "the way back is not last" end
            end
        end
        if backs > 1 then return "two ways back" end
        if #Route.plan.stops > 101 then return "more stops than allowed" end
    end
    local n = 0
    for _ in pairs(Watched.byId) do n = n + 1 end
    if n ~= Watched.count or #Watched.list ~= Watched.count then return "watch list: count " .. Watched.count .. ", list " .. #Watched.list .. ", ids " .. n end
    if Watched.count > Watched.MOST then return "watch list past its limit" end
    for _, e in ipairs(Watched.list) do if not Watched.valid(e.id) then return "watch list holds an unreadable id " .. tostring(e.id) end end
    if Access.count > Access.MOST then return "ways kept for more buildings than allowed" end
    for k = 1, 4 do
        local id = box(k)
        local s = Access.summary(id)
        if s then
            if s.n > Access.WAYS then return "more ways kept than allowed for " .. id end
            if s.open + s.shut ~= s.n then return "open and shut ways do not add up for " .. id end
            if s.value ~= nil and s.value ~= "open" and s.value ~= "closed" then return "a way-in value " .. tostring(s.value) end
            if s.value == "closed" and (s.open > 0 or s.more or (s.used and not s.used.barred)) then return "closed claimed for " .. id .. " with an open way, a way not kept, or a passage" end
            if Access.value(id) ~= s.value then return "the facet value differs from the summary for " .. id end
        elseif Access.byId[id] then
            return "ways kept for " .. id .. " but no summary"
        end
    end
    for _, text in ipairs(told) do local p = wordingProblem(text, "a notice") if p then return p end end
    for _, text in ipairs(asked) do local p = wordingProblem(text, "a question") if p then return p end end
    return nil
end

-- Runs a list of { name, args... } from the start; returns the step and the problem of the first failure, or nil.
local function run(list)
    fresh()
    local before = { flagged = nil }
    local base = faults()
    for i, entry in ipairs(list) do
        local a = A[entry[1]]
        local args = {}
        for k = 2, #entry do args[k - 1] = entry[k] end
        local ok, post, why = pcall(a.run, args)
        -- Calculations queued as jobs are finished here, so their results are checked too.
        for _ = 1, 4000 do if not (Route.busy or Work.busy("routePreview") or Work.busy("route")) then break end Work.tick(50, 50) end
        local problem = nil
        if not ok then problem = "error: " .. tostring(post)
        elseif why then problem = why
        elseif type(post) == "function" then problem = post() end
        -- A loaded route whose rule could not be put right is flagged, not broken by us.
        if Route.lastRepairKept == false and entry[1] == "load route" and Route.plan then before.flagged = Route.plan.trip end
        problem = problem or invariants(before)
        if not problem and faults() > base then problem = "a hook faulted (see the log)" end
        if problem then return i, problem end
    end
    return nil
end

install()
local result
local ok, err = pcall(function()
    local list = replay
    if not list then
        -- The journey is drawn as it runs, because what a stop index or a point on the route means is only known then.
        list = {}
        fresh()
        local before, base = { flagged = nil }, faults()
        for i = 1, steps do
            local name = names[rand(#names)]
            if i == 1 then name = "new route" end
            local args = A[name].gen()
            local entry = { name }
            for k, v in ipairs(args) do entry[k + 1] = v end
            list[#list + 1] = entry
            local a = {}
            for k = 1, #args do a[k] = args[k] end
            count(name)
            local pk, post, why = pcall(A[name].run, a)
            for _ = 1, 4000 do if not (Route.busy or Work.busy("routePreview") or Work.busy("route")) then break end Work.tick(50, 50) end
            local problem
            if not pk then problem = "error: " .. tostring(post) elseif why then problem = why elseif type(post) == "function" then problem = post() end
            if Route.lastRepairKept == false and name == "load route" and Route.plan then before.flagged = Route.plan.trip end
            problem = problem or invariants(before)
            if not problem and faults() > base then problem = "a hook faulted (see the log)" end
            if problem then
                -- Shorten it: drop actions, keeping the failure of the same kind (the same first words), until none can go.
                local kind = string.sub(problem, 1, 24)
                local current, step, tries = list, i, 0
                local chunk = math.max(1, math.floor(#current / 2))
                while chunk >= 1 and tries < 60 do
                    local k, shrunk = 1, false
                    while k <= #current and tries < 60 do
                        local candidate = {}
                        for j, e in ipairs(current) do if j < k or j >= k + chunk then candidate[#candidate + 1] = e end end
                        tries = tries + 1
                        local s2, p2 = run(candidate)
                        if s2 and string.sub(p2, 1, 24) == kind then current, step, problem, shrunk = candidate, s2, p2, true
                        else k = k + chunk end
                    end
                    if not shrunk or chunk == 1 then chunk = math.floor(chunk / 2) end
                end
                local lines = {}
                for _, e in ipairs(current) do lines[#lines + 1] = "    " .. lit(e) .. "," end
                result = string.format("FAIL seed=%d step=%d: %s\nactions: %d of %d (shortened in %d tries)\nREPLAY:\nEXPLORE_REPLAY = {\n%s\n}", seed, i, problem, #current, i, tries, table.concat(lines, "\n"))
                return
            end
        end
        local keys, summary = {}, {}
        for k in pairs(stats) do keys[#keys + 1] = k end
        table.sort(keys)
        for _, k in ipairs(keys) do summary[#summary + 1] = k .. "=" .. stats[k] end
        result = string.format("ok seed=%d steps=%d stops=%d faults=%d watched=%d ways=%d\n%s", seed, steps, Route.plan and #Route.plan.stops or 0, faults() - base, Watched.count, Access.count, table.concat(summary, " "))
        return
    end
    local s, p = run(list)
    result = s and string.format("FAIL replay step=%d: %s", s, p) or string.format("ok replay of %d actions (the failure did not happen)", #list)
end)
uninstall()
if not ok then return "FAIL seed=" .. seed .. ": the explorer itself broke: " .. tostring(err) end
return result
