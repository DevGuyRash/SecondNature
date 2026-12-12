-- Search gaps: cost of a step, detour, explanations, vehicle models. Expected values are worked out by hand from the request or from the game's own
-- rules, never from the code under test.
--   lua5.1 tests/map/search_gaps.lua
local T = loadTest and loadTest("map/lib.lua") or dofile("tests/map/lib.lua")
local test, eq = T.test, T.eq

local Roads = require "SecondNature/Map/Roads"
local Memory = require "SecondNature/Core/World/Memory"
local World = require "SecondNature/Core/World/Buildings"
local Search = require "SecondNature/Map/Search"
local Names = require "SecondNature/Map/Names"
local Places = require "SecondNature/Map/Places"
local Work = require "SecondNature/Core/Runtime/Work"
local Query = require "SecondNature/Map/Query"
T.quietLog()

local list, town2, index = T.list, T.town2, T.index

local function same(a, b)
    if type(a) ~= type(b) then return false end
    if type(a) ~= "table" then return a == b end
    for k, v in pairs(a) do if k ~= "regex" and not same(v, b[k]) then return false end end
    for k in pairs(b) do if k ~= "regex" and a[k] == nil then return false end end
    return true
end

-- The panels load Game, which sets Route.env and Trip.env of its own and asks the game for fonts.
T.installUI()
T.loadKeepingEnv("SecondNature/Map/Game")

-- Search gaps: the cost of a step, how far off the route (detour), explanations, vehicle models ----
-- Expected values are worked out by hand from the requirement; the old street phase made
-- 20 streets x 101 probes (2,020 calls into the game) in a single step of "a".
do
    local function longStreet(n, y)
        return { name = "Avenue " .. n, lower = "avenue " .. n, width = 6, pts = { 0, y, 3000, y }, cum = { 0, 3000 }, length = 3000 }
    end
    local function streetsOf(list) Roads.streets = list end
    local function names(text, env)
        local out = {}
        for _, r in ipairs((Search.run(text, 0, 0, 20, env or { now = 10 }))) do out[#out + 1] = r.title end
        table.sort(out)
        return table.concat(out, ",")
    end
    test("a one-letter search: a step asks the game about a bounded number of street points, however many streets there are", function()
        index()
        local list = {}
        for i = 1, 60 do list[i] = longStreet(i, i * 10) end
        streetsOf(list)
        local calls = 0
        local env = { known = function() calls = calls + 1 return false end, knownBuilding = function() return false end }
        local job = Search.job("kind:street a", 0, 0, 100, env)
        local most, steps = 0, 0
        repeat
            local before = calls
            local done = job.step()
            steps = steps + 1
            if calls - before > most then most = calls - before end
        until done
        -- Every probe costs at least one unit and a step stops once STEP_UNITS are spent.
        assert(most <= Search.STEP_UNITS, "a step made " .. most .. " calls")
        assert(most >= 1, "something was asked")
        eq(#job.results, 0, "nothing discovered, nothing shown") eq(job.total, 0)
        -- 60 streets x (middle + 101 points): done in steps, not in one.
        assert(steps > 100, "took " .. steps .. " steps")
        town2()
    end)
    test("a one-letter search: regions are looked up a bounded number at a step and every street is still found", function()
        index()
        local list = {}
        for i = 1, 60 do list[i] = longStreet(i, i * 10) end
        streetsOf(list)
        local lookups = 0
        World.zonesAt = function() lookups = lookups + 1 return nil end
        local env = { known = function() return true end, knownBuilding = function() return true end }
        local job = Search.job("kind:street avenue", 0, 0, 100, env)
        local most = 0
        repeat
            local before = lookups
            local done = job.step()
            if lookups - before > most then most = lookups - before end
        until done
        -- A lookup costs COST.region (6) units: at most ceil(40 / 6) = 7 before a step is spent.
        assert(most <= 7, "a step made " .. most .. " lookups")
        eq(job.total, 60) eq(#job.results, 60) eq(job.facets.kind.street, 60)
        eq(lookups, 60, "one lookup for each street, however often it is asked")
        eq(job.none.region, 60, "the game gave no region: not known, counted apart")
        World.zonesAt = nil
        town2()
    end)
    test("a pattern is charged for its work: a step with a slow one costs about what a step without one does", function()
        if not T.isPlain then T.skip("plain Lua only: counts instructions with debug.sethook") end
        local Regex = require "SecondNature/Core/Lang/Regex"
        index()
        local list = {}
        for i = 1, 60 do
            local n = "north something long avenue road " .. i
            list[i] = { name = n, lower = n, width = 6, pts = { 0, i * 10, 3000, i * 10 }, cum = { 0, 3000 }, length = 3000 }
        end
        streetsOf(list)
        -- Work counted by the Lua machine itself: instructions, in hundreds.
        local count = 0
        local function counting(on) if on then debug.sethook(function() count = count + 1 end, "", 100) else debug.sethook() end end
        local env = { known = function() return true end, knownBuilding = function() return true end }
        local function worst(text)
            local job = Search.job("kind:street " .. text, 0, 0, 100, env)
            local most, steps = 0, 0
            repeat
                count = 0
                counting(true)
                local done = job.step()
                counting(false)
                steps = steps + 1
                if count > most then most = count end
            until done
            return most, steps, job
        end
        -- The same streets and nothing matching: a word, and a pattern with word edges that
        -- reads each name for a long time (several hundred of Regex.BUDGET) and finds nothing.
        local plain = worst("zzzq")
        local pattern = "\\b\\w+\\s\\w+q"
        local slow, steps, job = worst("/" .. pattern .. "/")
        eq(job.problem, nil, "not too slow to answer") eq(job.total, 0) eq(#job.results, 0)
        -- One test of it on one name, outside the search.
        local r = Regex.compile(pattern)
        count = 0
        counting(true)
        local hit, work = r:matches(list[1].lower)
        counting(false)
        local one = count
        eq(hit, false) eq(work > 100, true, "a slow test: " .. tostring(work))
        -- A step does at least one thing: at most a step's worth of other work and one test past
        -- it. Charged as one record, a step judged 20 names, twenty tests.
        assert(slow <= plain + 2 * one, "worst step " .. slow .. "00 instructions; one without a pattern " .. plain .. "00, one test " .. one .. "00")
        assert(steps >= 60, "a name or so a step: " .. steps .. " steps")
        town2()
    end)
    test("a pattern's work is what its tests took, added up in Regex.work", function()
        local Regex = require "SecondNature/Core/Lang/Regex"
        local before = Regex.work
        local r = Regex.compile("zz")
        local _, a = r:matches("abc")
        local _, b = r:matches(string.rep("q", 40))
        -- Every character read costs one unit at least: three, then forty.
        eq(a >= 3, true, tostring(a)) eq(b >= 40, true, tostring(b))
        eq(Regex.work - before, a + b)
        -- Given up: past BUDGET, and counted.
        local _, c = Regex.compile("[a-z]+x"):matches(string.rep("q", 2 * Regex.BUDGET))
        eq(c > Regex.BUDGET, true, tostring(c)) eq(Regex.work - before, a + b + c)
    end)
    test("how far off the route is a facet in four bands, composing like the others", function()
        index()
        -- The distance from the route is |y| here: a route along y = 0.
        local function along(_, y) return math.abs(y) end
        Places.list = { { name = "A", x = 5, y = 50, id = 1 }, { name = "B", x = 5, y = 200, id = 2 }, { name = "C", x = 5, y = 500, id = 3 },
            { name = "D", x = 5, y = 2000, id = 4 }, { name = "E", x = 5, y = 100, id = 5 }, { name = "F", x = 5, y = 99, id = 6 }, { name = "G", x = 5, y = 300, id = 7 } }
        local function names(text, env)
            local out = {}
            for _, r in ipairs((Search.run(text, 0, 0, 20, env or { along = along }))) do out[#out + 1] = r.title end
            table.sort(out)
            return table.concat(out, ",")
        end
        -- Under 100 is near, under 300 short, under 1000 long, the rest far.
        eq(names("kind:saved detour:near"), "A,F") eq(names("kind:saved detour:short"), "B,E") eq(names("kind:saved detour:long"), "C,G") eq(names("kind:saved detour:far"), "D")
        eq(names("kind:saved detour:near,far"), "A,D,F", "two values of one facet: either")
        eq(names("kind:saved detour:near name:a"), "A", "composes with other conditions")
        eq(names("kind:saved -detour:near"), "B,C,D,E,G")
        local _, _, _, job = Search.run("kind:saved", 0, 0, 20, { along = along })
        eq(job.facets.detour.near, 2) eq(job.facets.detour.short, 2) eq(job.facets.detour.long, 2) eq(job.facets.detour.far, 1) eq(job.none.detour, nil)
        -- Narrowed by the facet, the counts are those of what is left.
        _, _, _, job = Search.run("kind:saved detour:far", 0, 0, 20, { along = along })
        eq(job.facets.detour.far, 1) eq(job.facets.detour.near, nil)
        -- No route: it does not apply (neither a band nor unknown), and nothing is left out as unknown.
        eq(names("kind:saved detour:near", {}), "") eq(names("kind:saved detour:near", { along = function() return nil end }), "")
        _, _, _, job = Search.run("kind:saved detour:near", 0, 0, 20, { along = function() return nil end })
        eq(job.unknown, 0) eq(job.facets.detour.near, nil)
        _, _, _, job = Search.run("kind:saved", 0, 0, 20, { along = function() return nil end })
        eq(job.none.detour, nil, "no route is not 'no distance known'")
        eq(job.facets.detour.near, nil) eq(job.facets.detour.far, nil)
        -- The same text through the parser and printer, and ticked from the facet list.
        for _, text in ipairs({ "detour:near", "detour:near,far", "kind:saved detour:long" }) do
            local tree = assert(Query.parse(text), text)
            eq(Query.print(tree), text) assert(same(Query.parse(Query.print(tree)), tree), text)
        end
        eq(Query.print(Query.toggle(Query.parse("kind:saved"), "detour", "near")), "kind:saved detour:near")
        eq(Query.print(Query.toggle(Query.parse("detour:near"), "detour", "far")), "detour:near,far", "clicked as typed")
        eq(select(2, Query.parse("detour:nearby")), "value") eq(select(2, Query.parse("detour:sh")), "unfinished")
        Places.list = {}
    end)
    -- Vehicle models: scripts as the game's VehicleScript gives them (getName, getFullName, the
    -- module's name, getCarModelName). Names are what ISVehicleMenu.getVehicleDisplayName gives.
    local Models = require "SecondNature/Map/Models"
    local function script(module, name, carName, broken)
        return { getName = function() if broken then error("unreadable") end return name end, getFullName = function() return module .. "." .. name end,
            getModule = function() return { getName = function() return module end } end, getCarModelName = function() return carName end }
    end
    local translations = { IGUI_VehicleNameCarNormal = "Chevalier Nyala", IGUI_VehicleNameStepVan = "Chevalier Step Van", IGUI_VehicleNameCarNormalSmashed = "Wrecked Chevalier Nyala" }
    local function withText(fn)
        local oldOrNull, oldText = getTextOrNull, getText
        getTextOrNull = function(k) return translations[k] end
        getText = function(k, a) if k == "IGUI_VehicleNameBurntCar" then return "Burnt " .. a end return translations[k] or k end
        local ok, why = pcall(fn)
        getTextOrNull, getText = oldOrNull, oldText
        if not ok then error(why, 0) end
    end
    local function modelWorld()
        Models.load(list({ script("Base", "CarNormal", "CarNormal"), script("Base", "CarNormalBurnt", "CarNormalBurnt"), script("Base", "StepVan_Citr8", "StepVan"),
            script("MyMod", "Hauler", nil), script("Base", "Broken", nil, true) }))
    end
    test("vehicle models are read from the game's scripts a few at a time, named as the game names a vehicle", function()
        withText(function()
            local scripts, reads = {}, 0
            for i = 1, 45 do
                local sc = script("Base", "Car" .. i, nil)
                local get = sc.getName
                sc.getName = function() reads = reads + 1 return get() end
                scripts[i] = sc
            end
            local step, most = Models.builder(list(scripts)), 0
            repeat
                local before = reads
                local done = step()
                if reads - before > most then most = reads - before end
            until done
            eq(most, Models.PER_STEP, "a step reads PER_STEP scripts") eq(#Models.list, 45) eq(Models.ready, true) eq(Models.failed, 0)
            modelWorld()
            eq(#Models.list, 4) eq(Models.failed, 1, "the one that could not be read is counted, not skipped silently") eq(Models.ready, true)
            local by = Models.byFull
            eq(by["base.carnormal"].name, "Chevalier Nyala", "the translation of the car model name")
            eq(by["base.carnormalburnt"].name, "Burnt Chevalier Nyala", "a wreck is burnt plus the car it was")
            eq(by["base.stepvan_citr8"].name, "Chevalier Step Van", "the car model name, not the script's, is translated")
            eq(by["mymod.hauler"].name, "Hauler", "no translation: the script's own name, nothing made up")
            eq(by["mymod.hauler"].moduleName, "MyMod")
        end)
    end)
    test("vehicle models are searched as kind:model, apart from kind:vehicle, with the player's own counted", function()
        index()
        withText(modelWorld)
        Memory.vehicles = { k1 = { key = "k1", script = "Base.CarNormal", name = "Dad's car", x = 3, y = 40, own = true, at = 4 },
            k2 = { key = "k2", script = "Base.CarNormal", name = "Spare", x = 9, y = 9, own = true, at = 8 },
            k3 = { key = "k3", script = "MyMod.Hauler", name = "Not mine", x = 9, y = 9, at = 8 } }
        eq(names("kind:model"), "Burnt Chevalier Nyala,Chevalier Nyala,Chevalier Step Van,Hauler")
        eq(names("kind:model nyala"), "Burnt Chevalier Nyala,Chevalier Nyala") eq(names("kind:model burnt"), "Burnt Chevalier Nyala")
        eq(names("kind:model van"), "Chevalier Step Van") eq(names("kind:model stepvan_citr8"), "Chevalier Step Van", "found by script name too")
        eq(names("kind:model id:base.carnormal"), "Chevalier Nyala", "a whole ID is one model") eq(names("kind:model mod:mymod"), "Hauler")
        eq(names("kind:vehicle"), "Dad's car,Spare", "only the player's own vehicles; a model is not a vehicle")
        local rows, _, _, job = Search.run("kind:model nyala", 0, 0, 10, { now = 10 })
        eq(rows[1].title, "Chevalier Nyala", "the name as typed first") eq(rows[1].count, 2) eq(rows[1].newest, 8) eq(rows[1].evidence[1], "seen")
        eq(rows[2].count, 0) eq(rows[2].evidence[1], "definition", "defined, none of yours")
        eq(job.facets.kind.model, 2) eq(job.facets.mod.Base, 2, "counted by the model's module") eq(job.modelsMissing, true, "one script could not be read")
        eq(names("kind:model count>0"), "Chevalier Nyala") eq(names("kind:model count=0"), "Burnt Chevalier Nyala,Chevalier Step Van,Hauler")
        eq(names("kind:model evidence:seen"), "Chevalier Nyala") eq(names("kind:model evidence:definition"), "Burnt Chevalier Nyala,Chevalier Step Van,Hauler")
        eq(names("kind:model fresh:day"), "Chevalier Nyala", "last seen 2 hours before now") eq(names("kind:model fresh:?"), "Burnt Chevalier Nyala,Chevalier Step Van,Hauler", "never seen is not known")
        eq(names("kind:model age<5"), "Chevalier Nyala") eq(select(4, Search.run("kind:model age<5", 0, 0, 10, { now = 10 })).unknown, 3)
        -- Everything, not only the best few, when asked to pick all.
        eq(#Search.run("kind:model", 0, 0, 2, { now = 10 }), 2)
        Models.load(list({})) eq(select(4, Search.run("kind:model", 0, 0, 10, { now = 10 })).modelsMissing, nil, "all read: nothing missing")
        Models.reset() eq(select(4, Search.run("kind:model", 0, 0, 10, { now = 10 })).modelsMissing, true, "not read yet is said")
        Memory.vehicles = {}
    end)
    test("a model's menu finds the player's own vehicles of it, through the parser", function()
        index()
        UIFont = UIFont or { Small = 1, Medium = 2, Large = 3 }
        getTextManager = getTextManager or function() return { getFontHeight = function() return 12 end, MeasureStringX = function(_, _, x) return #x * 7 end } end
        getText = getText or function(k) return k end
        local Actions = require "SecondNature/Map/UI/Actions"
        withText(modelWorld)
        Memory.vehicles = { k1 = { key = "k1", script = "Base.CarNormal", name = "Dad's car", x = 3, y = 40, own = true, at = 4 },
            k2 = { key = "k2", script = "MyMod.Hauler", name = "Hauler of mine", x = 9, y = 9, own = true, at = 8 } }
        local rows = Search.run("kind:model nyala", 0, 0, 10, { now = 10 })
        local asked
        local menu = Actions.modelMenu(rows[1], function(text) asked = text end)
        local find
        for _, r in ipairs(menu) do if r.id == "find" then find = r end end
        eq(find ~= nil, true, "a model of which one is remembered offers to find it") find.run()
        eq(asked, "kind:vehicle id:base.carnormal")
        eq(names(asked), "Dad's car", "the text the menu wrote finds that vehicle and not the other")
        asked = nil
        local none = Actions.modelMenu(rows[2], function(text) asked = text end)
        for _, r in ipairs(none) do eq(r.id ~= "find", true, "none of yours: nothing to find") end
        -- A script ID with an underscore is written in quotes, and still means the same.
        Memory.vehicles = { k3 = { key = "k3", script = "Base.StepVan_Citr8", name = "Delivery", x = 1, y = 1, own = true, at = 2 } }
        local text = "kind:vehicle " .. Query.term("id", { "base.stepvan_citr8" })
        eq(text, 'kind:vehicle id:"base.stepvan_citr8"') eq(names(text), "Delivery") eq(Query.print(Query.parse(text)), text)
        Memory.vehicles = {}
    end)
    -- "Why this result" (QRY-08): every reason, the evidence and the age, a line each. `say`
    -- writes the key and its arguments, so each line is checked as the words that were meant.
    local Why = require "SecondNature/Map/Why"
    local function say(key, ...) if select("#", ...) == 0 then return key end return key .. ":" .. table.concat({ ... }, "|") end
    local function lines(result, extra)
        local env = { say = say, ago = function(newest) return "ago" .. tostring(newest) end, chance = function(c) return c >= 0.3 and "Common" or "Rare" end,
            source = function(id) return string.upper(id) end }
        for k, v in pairs(extra or {}) do env[k] = v end
        return table.concat(Why.lines(result, env), ";")
    end
    test("why this result: each reason, the evidence and the age as lines of their own", function()
        eq(lines({ kind = "item", why = { "name=hammer", "cat=tool" }, evidence = { "seen", "likely" }, newest = 8 }),
            "why_kind:kind_item;why_matched:why_name:hammer;why_matched:why_field:cat|tool;why_evidence:ev_seen:ago8;why_evidence:ev_likely",
            "seen with its age, then the loot tables; nothing more about the age, it was said")
        eq(lines({ kind = "item", why = { "name=nails" }, evidence = { "definition" } }),
            "why_kind:kind_item;why_matched:why_name:nails;why_evidence:ev_definition;why_neverSeen", "an item never seen says so")
        eq(lines({ kind = "saved", evidence = { "saved" } }), "why_kind:kind_saved;why_matchedNone;why_evidence:ev_saved", "only filters: said, and no age to ask for")
        eq(lines({ kind = "vehicle", why = { "name=van" }, evidence = { "seen" } }), "why_kind:kind_vehicle;why_matched:why_name:van;why_evidence:ev_seenNoAge")
        eq(lines({ kind = "x", why = { "name=a" }, evidence = { "listed" }, newest = 5 }), "why_kind:kind_x;why_matched:why_name:a;why_evidence:ev_listed;why_lastSeen:ago5",
            "a last look that no evidence line says is its own line")
        eq(lines({ kind = "x", why = { "name=a" } }), "why_kind:kind_x;why_matched:why_name:a", "no evidence class, nothing to say of it")
        eq(lines({ kind = "model", why = { "unknown=age" }, evidence = { "definition" } }), "why_kind:kind_model;why_matched:why_unknown:age;why_evidence:ev_definition;why_neverSeen")
    end)
    test("why this result: parts, chance, size of the area, sources", function()
        local got = lines({ kind = "building", parts = { "Nails", "Hammer" }, chance = 0.5, evidence = { "likely" }, seenParts = 1, radius = 100, apart = 12.7 })
        eq(got, "why_kind:kind_building;couldTogether:chanceCommon: Nails, Hammer;withinTiles:100|12;seenOfParts:1|2;why_evidence:ev_likely", "a part of 12.7 tiles is told as 12 whole tiles")
        eq(lines({ kind = "container", parts = { "A", "B" }, seenHere = true, evidence = { "seen" }, newest = 2 }), "why_kind:kind_container;seenTogether: A, B;why_evidence:ev_seen:ago2")
        eq(lines({ kind = "stop", parts = { "A", "B" }, here = { "A" }, evidence = { "likely" } }), "why_kind:kind_stop;stopSupplies:A;why_evidence:ev_likely")
        eq(lines({ kind = "fixture", parts = { "A" }, evidence = { "likely" } }), "why_kind:kind_fixture;A;why_evidence:ev_likely", "no chance given: not made up")
        local listed = { sources = { "a", "b" }, nameFrom = "a", independent = 2, others = { { field = "name", from = "b", value = "Hall" }, { field = "cat", from = "b", value = "x" } } }
        eq(lines({ kind = "listed", why = { "name=hall" }, listed = listed, evidence = { "listed" } }),
            "why_kind:kind_listed;why_matched:why_name:hall;why_listed:listedMore:A|1;why_listedNote:listedAgree:2;why_listedNote:listedOther:B|Hall;why_listedNote:listedNoFloor;why_listedAgeNone:A;why_listedAgeNone:B;why_evidence:ev_listed",
            "two sources, they agree, one calls it another name, no floor; the other field is not a name")
        listed = { sources = { "a" }, independent = 1, others = {}, z = 0 }
        eq(lines({ kind = "listed", why = { "name=hall" }, listed = listed, evidence = { "listed" } }), "why_kind:kind_listed;why_matched:why_name:hall;why_listed:listedFrom:A;why_listedAgeNone:A;why_evidence:ev_listed", "no date from the source: its age is said not to be known, for each source")
    end)
    test("why this result is an entry of every result's menu, with a row for each line", function()
        index()
        UIFont = UIFont or { Small = 1, Medium = 2, Large = 3 }
        getTextManager = getTextManager or function() return { getFontHeight = function() return 12 end, MeasureStringX = function(_, _, x) return #x * 7 end } end
        getText = getText or function(k) return k end
        getTimestamp = getTimestamp or function() return 1700000000 end
        local Actions = require "SecondNature/Map/UI/Actions"
        local result = { kind = "item", why = { "name=hammer", "cat=tool" }, evidence = { "seen" }, newest = 90 }
        local before = #Actions.place
        local menu = Actions.withWhy(Actions.place, result)
        eq(#Actions.place, before, "the shared list is left as it is") eq(#menu, before + 1) eq(menu[#menu].id, "why")
        local old = getGameTime
        getGameTime = function() return { getWorldAgeHours = function() return 100 end } end
        local rows = menu[#menu].children()
        getGameTime = old
        -- kind, two reasons, one evidence: four lines, each an info row that does nothing.
        eq(#rows, 4)
        for i, r in ipairs(rows) do eq(r.info, true) eq(r.run, nil) eq(r.id, "why" .. i) assert(r.label ~= "", "a line to read") end
        eq(#Actions.withWhy(nil, result), 1, "a result with no menu of its own still has this one")
    end)
    test("how far off the route covers listed places, vehicles and streets at the point they are shown", function()
        index()
        local function along(_, y) return math.abs(y) end
        Memory.vehicles = { k1 = { key = "k1", script = "Base.Van", name = "Van", x = 3, y = 40, own = true, at = 1 }, k2 = { key = "k2", script = "Base.Van", name = "Van 2", x = 3, y = 4000, own = true, at = 1 } }
        local rows = Search.run("kind:vehicle detour:near", 0, 0, 20, { along = along })
        eq(#rows, 1) eq(rows[1].title, "Van")
        Memory.vehicles = {}
        -- A street is judged where it is shown: its middle (x 1500) is not discovered, but its
        -- west end is, 2000 off the line: far, not near.
        streetsOf({ { name = "Far Street", lower = "far street", width = 6, pts = { 0, 2000, 3000, 2000 }, cum = { 0, 3000 }, length = 3000 },
            { name = "Near Street", lower = "near street", width = 6, pts = { 0, 50, 3000, 50 }, cum = { 0, 3000 }, length = 3000 } })
        local env = { along = along, known = function(x) return x < 100 end }
        local got = {}
        for _, r in ipairs((Search.run("kind:street detour:far", 0, 0, 20, env))) do got[#got + 1] = r.title .. "@" .. r.x .. "," .. r.y end
        eq(table.concat(got, ";"), "Far Street@0,2000")
        eq(#Search.run("kind:street along<100", 0, 0, 20, env), 1, "along works for streets too")
        local _, _, _, job = Search.run("kind:street", 0, 0, 20, env)
        eq(job.facets.detour.far, 1) eq(job.facets.detour.near, 1)
        -- A condition on a name only never asks where a street is until the name fits.
        local asked = 0
        Search.run("kind:street zzz", 0, 0, 20, { along = along, known = function() asked = asked + 1 return true end })
        eq(asked, 0)
        town2()
    end)
end

test("lab find: a burnt model is always said burnt, as the game names it", function()
    local Models = require "SecondNature/Map/Models"
    local sOr, sT = getTextOrNull, getText
    -- As read in the lab: the burnt pickup has a name of its own, the car's; no "Pickup" key.
    local texts = { IGUI_VehicleNamePickupBurnt = "Chevalier D6", IGUI_VehicleNameBurntCar = "Burnt %1" }
    getTextOrNull = function(k) return texts[k] end
    getText = function(k, a) local t = texts[k] or k return (string.gsub(t, "%%1", a or "")) end
    eq(Models.displayName("PickupBurnt", nil), "Burnt Chevalier D6", "not the same name as the car that is not burnt")
    texts.IGUI_VehicleNamePickup = "Chevalier D5"
    eq(Models.displayName("PickupBurnt", nil), "Burnt Chevalier D5", "the unburnt car's name where there is one")
    getTextOrNull, getText = sOr, sT
end)

T.finish()
