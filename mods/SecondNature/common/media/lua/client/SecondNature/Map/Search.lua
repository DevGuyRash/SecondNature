-- Search over everything the atlas knows, with the query model in Query.lua. A search is
-- a job: call its step until it is done. No step takes more than a moment, so the caller
-- decides how much of a frame to spend.
local Geom = require "SecondNature/Core/Lang/Geom"
local Work = require "SecondNature/Core/Runtime/Work"
local Items = require "SecondNature/Map/Items"
local World = require "SecondNature/Map/World"
local Names = require "SecondNature/Map/Names"
local Roads = require "SecondNature/Map/Roads"
local Places = require "SecondNature/Map/Places"
local Memory = require "SecondNature/Map/Memory"
local Loot = require "SecondNature/Map/Loot"
local Query = require "SecondNature/Map/Query"
local Regex = require "SecondNature/Map/Regex"
local Recipes = require "SecondNature/Map/Recipes"
local Models = require "SecondNature/Map/Models"
local Defs = require "SecondNature/Map/Defs"
local Access = require "SecondNature/Map/Access"
local Search = { env = {} }

-- How many of a group have been seen, and how long ago the latest look was (nil if never).
-- Read from what Memory keeps for each item type (its total and its newest look, kept as records come and go), not from the containers: a
-- common item is in thousands of them, and a result asks twice.
local function seenInfo(group)
    local n, newest = 0, nil
    for _, t in ipairs(group.types) do
        local count, at = Memory.seenOf(t)
        n = n + count
        if at and (not newest or at > newest) then newest = at end
    end
    return n, newest
end

-- The best `limit` rows by rank, kept in order as they are found.
local function keeper(limit)
    local rows, total = {}, 0
    return rows, function(rank, make)
        total = total + 1
        local n = #rows
        if n >= limit and rank >= rows[n].rank then return end
        local row = make()
        row.rank = rank
        local at = n < limit and n + 1 or n
        while at > 1 and rows[at - 1].rank > rank do
            rows[at] = rows[at - 1]
            at = at - 1
        end
        rows[at] = row
    end, function() return total end
end

local function lowerAll(list)
    local out = {}
    for i, v in ipairs(list) do out[i] = string.lower(v) end
    return out
end

-- An item group as the query model sees it. `ctx` holds what the search worked out
-- beforehand (`now`, and `rooms[value]` = item types that spawn in such rooms).
-- How long ago, as the bucket the fresh: field names (age is hours).
local function freshness(hours)
    if hours < 24 then return "day" end
    if hours < 168 then return "week" end
    return "older"
end
Search.freshness = freshness

local function itemRecord(group, ctx)
    -- The lower case IDs are made as the group is looked at and let go, not kept on it (a table for each of 5,000 groups).
    local ids = lowerAll(group.types)
    -- Read once for each group looked at; the ranking takes the count from the record (record.seen) instead of asking again
    -- (the row that is kept asks once more, for the newest look as well, and only if it is kept).
    local seen, newest = seenInfo(group)
    local record = { text = group.lower, ids = ids, seen = seen, alias = group.tags }
    record.field = function(name)
        if name == "kind" then return "item" end
        if name == "name" then return group.lower end
        if name == "evidence" then
            -- Seen by the player, in a loot table the game is running, or only defined. Not
            -- known while the loot index is being built.
            if not Loot.ready then return nil end
            local list = {}
            if seen > 0 then list[1] = "seen" end
            for _, t in ipairs(group.types) do
                if Loot.byItem[t] then list[#list + 1] = "likely" break end
            end
            if #list == 0 then list[1] = "definition" end
            return list
        end
        if name == "fresh" then return newest and freshness(math.max(ctx.now - newest, 0)) or nil end
        if name == "tag" then
            -- The game's item tags; none readable is not none.
            if not group.tags then return not Items.tagError and {} or nil end
            local out = {}
            for w in string.gmatch(group.tags, "[^|]+") do out[#out + 1] = w end
            return out
        end
        if name == "cat" then
            if not group.category then return nil end
            return { string.lower(group.category), string.lower(Items.categoryName(group) or group.category) }
        end
        if name == "mod" then
            local mods = {}
            for _, t in ipairs(ids) do mods[#mods + 1] = string.match(t, "^[^.]+") end
            return mods
        end
        if name == "id" then return ids end
        if name == "in" then
            local found = {}
            for value, types in pairs(ctx.rooms) do
                for _, t in ipairs(group.types) do if types[t] then found[#found + 1] = value break end end
            end
            return found
        end
        if name == "is" then return seen > 0 and { "seen" } or {} end
        if name == "seen" then return seen end
        if name == "age" then return newest and math.max(ctx.now - newest, 0) or nil end
        if name == "weight" then
            if group.weight == nil then
                local ok, w = pcall(function() return Search.env.itemWeight(group.script) end)
                group.weight = ok and type(w) == "number" and w or false
            end
            return group.weight or nil
        end
        return false
    end
    return record
end

-- What the player saved themselves.
local SAVED = { saved = true, route = true, search = true, collection = true }

-- A field with no value to give: not known, which is not "does not apply" (see otherRecord).
local function unknownValue() return nil end

-- The evidence class of what a record stands for, shared (never changed).
local EVIDENCE = { map = { "map" }, saved = { "saved" }, seen = { "seen" }, listed = { "listed" }, definition = { "definition" } }

-- Anything else: a few fields; the rest do not apply. Fields in `pending` are not known
-- yet (worked out only if the rest could match).
-- Values are compared in lower case: a provider id may have capitals.
function Search.lowerAll(list)
    local out = {}
    for i, v in ipairs(list or {}) do out[i] = string.lower(v) end
    return out
end

-- Every call passes all six arguments: Kahlua can leave a stale value in a parameter
-- that is left out (see the engine traps in docs/developing.md).
local function otherRecord(kind, text, extra, ids, pending, more)
    local record = { text = text, ids = ids, more = more }
    record.field = function(name)
        if name == "kind" then return kind end
        if name == "name" then return text end
        if name == "is" then return SAVED[kind] and { "saved" } or {} end
        if pending and pending[name] then return nil end
        -- A record with a point (record.px, record.py) has the region of that point.
        if name == "map" and record.px and not (extra and extra.map ~= nil) then return World.mapAt(record.px, record.py) end
        if name == "region" and record.px and not (extra and extra.region ~= nil) then return World.regionAt(record.px, record.py) end
        local value = extra and extra[name]
        -- A field worked out only when a condition or a facet asks for it (a region): nil
        -- from it is not known, where a field the record does not have does not apply.
        if type(value) == "function" then return value() end
        if value == nil then return false end
        return value
    end
    return record
end

-- Whose ways in a building has: its own, or, for a basement under a building, the building's
-- (a basement is a building of its own to the game, with no outer wall of its own).
function Search.accessId(b) return b.over or b.id end

-- The ways in of the building a point is in (Access), for the access field of a place with a
-- point: a function, so it is worked out only when asked. A point in no building: does not
-- apply (false); in one none of whose ways in was seen, or one the player has not discovered
-- (`known(b)` false): not known (nil).
function Search.accessAt(px, py, known)
    return function()
        local b = World.containing(px, py)
        if not b then return false end
        if known and not known(b) then return nil end
        return Access.value(Search.accessId(b))
    end
end

-- What Why this result says of the ways in of a building: its name and what was seen (nil
-- summary when nothing was). Nothing for a building the player has not discovered.
function Search.accessOf(b, known)
    if not b or (known and not known(b)) then return nil end
    return { title = World.title(b), summary = Access.summary(Search.accessId(b)) }
end

-- How far off the route a place is, in the bands the detour facet counts: the distance
-- from the route still to go (the `along` field), under 100 m near, under 300 short, under
-- 1000 long, farther far. Distances are on the map, not the extra driving a stop would take.
Search.BANDS = { { 100, "near" }, { 300, "short" }, { 1000, "long" } }
function Search.detour(metres)
    for _, band in ipairs(Search.BANDS) do
        if metres < band[1] then return band[2] end
    end
    return "far"
end

-- What a step of the search may spend on work whose cost differs from one match to the
-- next, in units, so a step costs the same for any index (a one-letter search matches most of
-- it). A unit is about a Lua call: one record judged, one point of a street asked about
-- (a call into the game), one region (the game's zones at a point), and a distance from the
-- route: `along` and a unit for every `alongWork` of the work env.along says it took (pieces of
-- the route's line looked at), so a long route costs what it costs. A pattern (/regex/) is
-- charged for the work Regex.work says its tests took, a unit for every `regexWork` of it: a
-- pattern can take up to Regex.BUDGET on one name. A step does at least one thing, then stops
-- once it is spent.
-- regexWork was measured (reference Lua 5.1, 3,000 streets): a record judged is about 2 us; a
-- unit of Regex work 0.07 to 0.28 us, the dearest with word edges (\b), 7.2 to 11 a unit. The
-- dearest is used, so cheaper patterns are charged more than they cost, never less.
Search.STEP_UNITS = 40
Search.COST = { record = 1, probe = 2, region = 6, along = 1, alongWork = 16, regexWork = 7 }
local STEP_UNITS, COST = Search.STEP_UNITS, Search.COST

-- What one step has spent: the units charged, and the pattern work done since the step began
-- (begin). full() says the step is spent: its units are, or the time it has had is (Work.slice, looked at every
-- 2nd call: the units are a count of calls and what a call costs in the game depends on the record, which a search for
-- one letter made 4 to 8 ms a step in lab batch 4, and 4 ms still in batch 8 with the look at every 4th call and a block
-- of 200 names one unit; a step does one thing before it first looks at the clock, and at most two).
local function meter()
    local m = { units = 0, at = Regex.work }
    local over = nil
    function m.begin() m.units, m.at, over = 0, Regex.work, Work.slice(2) end
    function m.charge(n) m.units = m.units + n end
    function m.full()
        local w = Regex.work
        if w ~= m.at then m.units, m.at = m.units + (w - m.at) / COST.regexWork, w end
        return m.units >= STEP_UNITS or (over ~= nil and over())
    end
    return m
end

-- A record's distance from the route (along) and the band of it (detour), where the record
-- has a point (`at()` gives it; nil until it is known). With no route there is nothing to
-- measure: it does not apply (false), as against nil, which is not known. Worked out once,
-- when first asked, and paid for in `charge`.
local function withRoute(record, env, charge, at)
    if not env.along then return record end
    local inner, asked, value = record.field, false, nil
    local function along()
        if not asked then
            local px, py = at()
            if not px then return nil end
            asked = true
            local d, work = env.along(px, py)
            charge(COST.along + math.floor((work or 0) / COST.alongWork))
            value = d or false
        end
        return value
    end
    record.field = function(name)
        if name == "along" then return along() end
        if name == "detour" then
            local a = along()
            if not a then return a end
            return Search.detour(a)
        end
        return inner(name)
    end
    return record
end

-- What a recipe offers the query model: its name and ID, category, mod, and what it makes
-- and needs (item names and IDs). The words of both lists are also searchable text, as
-- "makes" and "needs". The lists are made as the recipe is looked at and let go: they were kept on each recipe, six tables a recipe (game test
-- batch 3 counted 10,506 tables under Recipes for 1,405 recipes, 7.5 a recipe, once the recipes had been searched), which is memory for what
-- a recipe search makes in microseconds.
local function recipeRecord(entry, env)
    local idList = { string.lower(entry.key) }
    local extra = { id = idList, cat = { string.lower(entry.cat or ""), Recipes.categoryLabel(entry) }, mod = { string.lower(entry.mod or "") },
        makes = { entry.outNames, string.lower(entry.outs) }, needs = { entry.insNames, string.lower(entry.ins) }, evidence = EVIDENCE.definition,
        -- Free to anyone, learned from a book or magazine, or not yet: the player's own state.
        state = function() return env.recipeState and env.recipeState(entry.script) or nil end }
    return otherRecord("recipe", entry.lower, extra, idList, nil, { { entry.outNames, "makes" }, { entry.insNames, "needs" } })
end

-- What a definition of the game that is none of the above (a fluid, trait, profession or skill: Defs) offers the query
-- model: its name and its ID, as the game gives it ("base:athletic" is also found as "athletic"). It has no place, and
-- its evidence is the game's definition. The ID list is made once and kept on the entry.
local function defRecord(entry)
    if not entry.idList then
        local short = string.match(entry.lid, ":(.+)$")
        entry.idList = short and { entry.lid, short } or { entry.lid }
    end
    return otherRecord(entry.kind, entry.lower, { id = entry.idList, evidence = EVIDENCE.definition }, entry.idList, nil, nil)
end

-- Item types that can spawn in rooms like each in: value, as a step function that fills
-- ctx.rooms[value].
local function roomsStep(fields, ctx)
    local values = {}
    for v in pairs(fields["in"] or {}) do values[#values + 1] = v ctx.rooms[v] = {} end
    local v, room, list, i, at = 1, 1, nil, 1, 1
    return function()
        local value = values[v]
        if not value then return true end
        if not list then
            local id = Loot.rooms[room]
            if not id then v, room = v + 1, 1 return false end
            room = room + 1
            if id ~= "all" and (string.find(id, value, 1, true) or string.find(string.lower(Names.room(id)), value, 1, true)) then list, i, at = Loot.byRoom[id], 1, 1 end
            return false
        end
        if not list[i] then list = nil return false end
        local set = ctx.rooms[value]
        at = Loot.some(list[i], at, 60, function(item) set[item] = true end)
        if not at then i, at = i + 1, 1 end
        return false
    end
end

-- How far apart a street is tried for a stretch that has been discovered.
local SAMPLE = 30

-- Goes through every item group whose name could match, calling fn(group, ok, score,
-- why). `memo` turns on typo matching. A step tries up to `batch`, fewer once full() (the
-- step's meter, nil for none) says the step is spent. Returns a step function.
local function itemScan(tree, ctx, memo, batch, fn, full)
    local anchors = not memo and Query.anchors(tree) or nil
    local b, i, names = 1, 1, nil
    -- The block being read for the names that hold an anchor: the block, the names found, and where the look for the anchor
    -- (w) has got to: the position in the text and the entry it is in. A block is made in steps (Items.blockStep), then read in
    -- steps: one find in its text and one name taken is a unit, with a look at the step's clock after it (an anchor of one
    -- letter is in nearly every one of a block's 200 names, which was a step of up to 4 ms in the game, lab batch 8).
    local block, found, seen, w, at, entry = nil, nil, nil, 1, 1, 1
    local function try(group)
        local record = itemRecord(group, ctx)
        local ok, score, why = Query.eval(tree, record, memo)
        fn(group, ok, score, why, record)
    end
    return function()
        if not anchors then
            -- Nothing to look for in the joined text: try names one by one.
            for _ = 1, batch do
                local group = Items.groups[i]
                if not group then return true end
                try(group)
                i = i + 1
                if full and full() then break end
            end
            return false
        end
        if not names then
            if not block then
                local made, past = Items.blockStep(b, full)
                if past then return true end
                if not made then return false end
                block, found, seen, w, at, entry = made, {}, {}, 1, 1, 1
                return false
            end
            while anchors[w] do
                local from = string.find(block.text, anchors[w], at, true)
                if not from then
                    w, at, entry = w + 1, 1, 1
                else
                    while entry < block.count and block.starts[entry + 1] <= from do entry = entry + 1 end
                    local index = block.first + entry - 1
                    if not seen[index] then seen[index] = true found[#found + 1] = index end
                    if entry >= block.count then w, at, entry = w + 1, 1, 1 else at = block.starts[entry + 1] end
                end
                if full and full() then return false end
            end
            names, i = found, 1
            block, found, seen = nil, nil, nil
            b = b + 1
            return false
        end
        for _ = 1, batch do
            local index = names[i]
            if not index then names = nil return false end
            try(Items.groups[index])
            i = i + 1
            if full and full() then break end
        end
        return false
    end
end

local function count(t, key) t[key] = (t[key] or 0) + 1 end

-- The facets besides kind, category and module: each counted over the matches. A match
-- can have several values of one (an item both seen and in a loot table) and is counted
-- under each. A match with no value for a facet (a place never seen has no freshness) is
-- counted apart in job.none[facet]; one the facet does not apply to is in neither.
Search.FACETS = { "evidence", "fresh", "state", "floor", "region", "map", "source", "detour", "access" }
local function newFacets()
    local f = { kind = {}, cat = {}, mod = {} }
    for _, name in ipairs(Search.FACETS) do f[name] = {} end
    return f
end

-- Counts a match under each facet value it has (see Search.FACETS).
function Search.countFacets(job, record)
    for _, name in ipairs(Search.FACETS) do
        local value = record.field(name)
        if value == nil then count(job.none, name)
        elseif type(value) == "table" then
            for _, v in ipairs(value) do count(job.facets[name], v) end
        elseif value ~= false then count(job.facets[name], value) end
    end
end

-- A search as a job. env.known(x, y) and env.knownBuilding(b) say what the player may be
-- shown; env.now is the world's age in hours. step() returns true when these are ready:
--   results  rows { kind, title, score, why, ... }, best first
--            kind = item | place | street | saved | vehicle | route | building | container | fixture
--   total    how many matched; unknown: how many had no value for a field asked about
--   facets   { kind = { [kind] = n }, cat = { [name] = n }, mod = { [module] = n } } over all matches
--   problem, detail  when the query is wrong and was not run
function Search.job(text, x, y, limit, env)
    env = env or {}
    local job = { results = {}, total = 0, unknown = 0, facets = newFacets(), none = {}, labels = {} }
    local tree, problem, detail = Query.parse(text)
    job.tree = tree
    local function finished() return true end
    if not tree then
        job.problem, job.detail, job.step = problem, detail, finished
        return job
    end
    if Query.empty(tree) then
        job.step = finished
        return job
    end
    -- Whether the query asks about what the loot tables say (a together-search, items, likely
    -- evidence), so that loot being off is worth saying with its results.
    if tree.op == "allof" then
        job.lootAsked = true
        return Search.togetherJob(job, tree, x, y, limit, env)
    end
    local rows, offer, total = keeper(limit or 60)
    -- Everything, in no order: for picking all that match, where order does not matter.
    if env.collect then
        local n = 0
        rows, offer, total = {}, function(_, make) n = n + 1 rows[#rows + 1] = make() end, function() return n end
    end
    job.results = rows
    local fields = Query.fieldsOf(tree)
    local ctx = { now = env.now or 0, rooms = {} }
    -- Only kinds every kind condition that must hold allows need looking at (at the top or
    -- in a group); inside an OR or a NOT a kind filter limits nothing.
    local kinds = Query.kinds(tree)
    local function looks(kind)
        if not kinds then return true end
        for _, values in ipairs(kinds) do
            local any = false
            for _, v in ipairs(values) do if string.find(kind, v, 1, true) then any = true break end end
            if not any then return false end
        end
        return true
    end
    -- Asked about loot: a kind condition that allows items, or an evidence condition (likely is the
    -- tables'). A query with neither asks about loot only if it finds items (SearchBox looks at
    -- the kind facet for that).
    job.lootAsked = (kinds ~= nil and looks("item")) or fields.evidence ~= nil
    -- Whether a place a source lists could be among the answers (no kind condition rules them
    -- out), so that sources not in use are worth naming: what they would list is not known.
    -- An evidence condition that must hold and does not allow `listed`, or a source condition that
    -- names only sources in use, leaves them out too.
    job.listedAsked = looks("listed") and Query.couldBe(tree, "evidence", { "listed" })
    if job.listedAsked then
        local Packs = require "SecondNature/Map/Packs"
        local off = {}
        for _, id in ipairs(Packs.list) do if not Packs.usable(id) then off[#off + 1] = string.lower(id) end end
        job.listedAsked = Query.couldBe(tree, "source", off)
    end
    -- A pattern's work is charged as it is done (COST.regexWork), so it needs no smaller batch.
    local batch = 20

    local function take(kind, ok, score, why, make, facet, record)
        if ok == nil then job.unknown = job.unknown + 1 return end
        if ok ~= true then return end
        count(job.facets.kind, kind)
        if facet then facet() end
        if record then Search.countFacets(job, record) end
        local rank = score or 0
        offer(rank, function()
            local row = make()
            row.kind, row.score, row.why = kind, score, type(why) == "string" and { why } or why
            -- Its evidence class (QRY-08), where it has one.
            if record then
                local evidence = record.field("evidence")
                if type(evidence) == "table" then row.evidence = evidence end
            end
            return row
        end)
    end

    local function addItem(group, ok, score, why, record)
        -- Nothing but filters: everything that passes them, in name order.
        if ok == true and not score then score = 5 + #group.lower / 100 end
        take("item", ok, score and score - (record.seen > 0 and 0.6 or 0), why, function()
            local seen, newest = seenInfo(group)
            return { title = group.name, group = group, seen = seen, newest = newest }
        end, function()
            -- Counted by the game's own category name, which a filter can hold as it is.
            if group.category then
                count(job.facets.cat, group.category)
                -- Its label is translated once for a category, not for every item of it.
                if job.labels[group.category] == nil then job.labels[group.category] = Items.categoryName(group) end
            end
            local mods = {}
            for _, t in ipairs(group.types) do
                local m = string.match(t, "^[^.]+")
                if not mods[m] then mods[m] = true count(job.facets.mod, m) end
            end
        end, record)
    end

    -- Work spent in this step (see Search.COST); the phases stop once full() says it is
    -- STEP_UNITS, patterns' work included.
    local spent = meter()
    local charge, full = spent.charge, spent.full
    local phases = {}
    if fields["in"] then phases[#phases + 1] = roomsStep(fields, ctx) end
    if looks("item") then phases[#phases + 1] = itemScan(tree, ctx, nil, batch, addItem, full) end
    if looks("place") then
        local r, room, list, i, known = 1, nil, nil, 1, 0
        -- The regions of the discovered buildings of a kind, worked out only when a region
        -- condition asks (a facet counts a kind with none found as not known).
        local wantRegion, regions, inRegion, noRegion, maybeRegion = fields.region ~= nil, {}, {}, false, false
        -- The ways in of its buildings (Access): what was seen of each, counted for the facet and
        -- Why this result; judged building by building when an access condition asks.
        local wantAccess = fields.access ~= nil
        local wantMap, maps, inMap = fields.map ~= nil, {}, {}
        local wantPer = wantRegion or wantAccess or wantMap
        local accessSeen, perWhy = {}, nil
        -- What a building of the kind is judged on: the region and access conditions alone (the
        -- rest, such as count>1, is about the kind as a whole, and is all the kind is judged on
        -- once its buildings were).
        local PER = { region = true, access = true, map = true }
        local regionTree = wantPer and Query.onlyFields(tree, PER) or nil
        local restTree = wantPer and Query.withoutFields(tree, PER) or tree
        -- One building of the kind on its own region and ways in: the query's answer (true, false,
        -- or nil when not known), its region and ways in, and why it was taken. Picking the kind
        -- shows the buildings this takes, so either/not mean there what they meant here.
        local function judge(b, name)
            local access = Access.value(Search.accessId(b))
            local region = wantRegion and World.regionOf(b) or nil
            local map = World.mapOf(b)
            local one = otherRecord("place", name, { id = name, evidence = EVIDENCE.map, region = region and { region } or nil, access = access, map = map or unknownValue },
                { name }, { region = region == nil or nil, access = access == nil or nil }, nil)
            if Query.empty(regionTree) then return true, region, access, nil, map end
            local take1, _, why1 = Query.eval(regionTree, one)
            return take1, region, access, why1, map
        end
        phases[#phases + 1] = function()
            if not room then
                room = World.rooms[r]
                if not room then return true end
                r = r + 1
                local first = otherRecord("place", string.lower(Names.room(room)), { id = room, evidence = EVIDENCE.map }, { room }, { count = true, region = wantRegion or nil, access = wantAccess or nil, map = wantMap or nil }, nil)
                -- Its region and ways in are worked out below, building by building: "maybe" until then.
                first.deferred = wantPer and { region = wantRegion or nil, access = wantAccess or nil, map = wantMap or nil } or nil
                local ok = Query.eval(tree, first)
                -- Only worth counting where the answer could still be yes.
                if ok == false then room = nil return false end
                list, i, known, regions, inRegion, noRegion, maybeRegion = World.byRoom[room], 1, 0, {}, {}, false, false
                maps, inMap = {}, {}
                accessSeen, perWhy = { open = 0, closed = 0, none = 0, newest = nil }, nil
            end
            for _ = 1, 40 do
                local index = list[i]
                if not index then
                    local id, n = room, known
                    -- The ways in seen among the buildings taken: each value any of them has.
                    local values = {}
                    if accessSeen.open > 0 then values[#values + 1] = "open" end
                    if accessSeen.closed > 0 then values[#values + 1] = "closed" end
                    local record = otherRecord("place", string.lower(Names.room(id)), { id = id, count = n, evidence = EVIDENCE.map, region = #regions > 0 and regions or nil, access = #values > 0 and values or nil, map = #maps > 0 and maps or unknownValue }, { id },
                        { region = #regions == 0 or nil, access = #values == 0 or nil }, nil)
                    -- With a region or access asked for, those were judged of each building; the
                    -- kind is judged on the rest, with what its buildings matched as the reasons.
                    local ok, score, why = Query.eval(restTree, record)
                    if wantPer and ok == true and perWhy then
                        local all = {}
                        for _, w in ipairs(type(why) == "table" and why or { why }) do all[#all + 1] = w end
                        for _, w in ipairs(type(perWhy) == "table" and perWhy or { perWhy }) do all[#all + 1] = w end
                        why = all
                    end
                    -- A region or access asked for and none of this kind has it: not a result, not
                    -- "unknown". Unless some were not known: then it may be, not "no" (unknown is a state).
                    if wantPer and n == 0 then if maybeRegion then ok = nil else ok = false end end
                    -- What picking it shows: the regions taken, and "" for those with none known.
                    local inRegions = nil
                    if wantRegion then
                        inRegions = {}
                        for k, r2 in ipairs(regions) do inRegions[k] = r2 end
                        if noRegion then inRegions[#inRegions + 1] = "" end
                    end
                    local tally = { open = accessSeen.open, closed = accessSeen.closed, none = accessSeen.none, newest = accessSeen.newest }
                    local name = string.lower(Names.room(id))
                    local keep = wantPer and function(b) return judge(b, name) == true end or nil
                    take("place", ok, (score or 5 + #id / 100) + 0.3, why, function() return { title = Names.room(id), room = id, count = n, regions = inRegions, keep = keep, accessCount = tally } end, nil, record)
                    room = nil
                    return false
                end
                local b = World.buildings[index]
                if not env.knownBuilding or env.knownBuilding(b) then
                    local take1, region, access, why1, map = true, nil, nil, nil, nil
                    if wantPer then
                        -- With a region or access asked for, only the buildings the query takes
                        -- on their own region and ways in are counted (and shown when picked).
                        take1, region, access, why1, map = judge(b, string.lower(Names.room(room)))
                        if take1 == nil then maybeRegion = true end
                    else
                        access = Access.value(Search.accessId(b))
                        map = World.mapOf(b)
                    end
                    if take1 == true then
                        known = known + 1
                        if map and not inMap[map] then inMap[map] = true maps[#maps + 1] = map end
                        if region and not inRegion[region] then inRegion[region] = true regions[#regions + 1] = region end
                        -- One with no region known, taken (region:?): its building is shown too.
                        if wantRegion and not region then noRegion = true end
                        accessSeen[access or "none"] = accessSeen[access or "none"] + 1
                        local at = access and Access.at[Search.accessId(b)]
                        if at and (not accessSeen.newest or at / 10 > accessSeen.newest) then accessSeen.newest = at / 10 end
                        if why1 and not perWhy then perWhy = why1 end
                    end
                end
                i = i + 1
                -- A building asks the game whether it is discovered (env.knownBuilding) and, with a region or ways in asked for,
                -- is judged on both: up to 40 of them were a step with no look at the clock.
                if full() then break end
            end
            return false
        end
    end
    if looks("street") then
        local s, named, cur = 1, {}, nil
        -- A street is judged on the point it is shown at, so a question about the route needs
        -- that point first; any other question is asked of the name before looking for it.
        local pointFirst = env.along ~= nil and (fields.along ~= nil or fields.detour ~= nil)
        -- One street, a little at a time (STEP_UNITS of work a step): the name is tried, then
        -- the street's middle and, where that is not discovered, points along it, each a call
        -- into the game. A street of hundreds of pieces must not be a step of its own.
        -- cur.stage is "eval", "point" or "take".
        local function begin(street)
            local c = { street = street }
            local regionAsked, regionValue = false, nil
            local extra = { evidence = EVIDENCE.map, map = function() return Roads.mapOf(street) end, region = function()
                -- Looked up once however often it is asked: a call into the game's zones.
                if not regionAsked then
                    regionAsked = true
                    charge(COST.region)
                    local rx, ry = Roads.pointAlong(street.pts, street.cum, street.length / 2)
                    regionValue = World.regionAt(rx, ry)
                end
                return regionValue
            end }
            c.record = withRoute(otherRecord("street", street.lower, extra, nil, nil, nil), env, charge, function() return c.mx, c.my end)
            c.stage = pointFirst and "point" or "eval"
            return c
        end
        -- One look for a discovered point of the current street: its middle first, then
        -- points along it. Returns the point, or nil (cur.gone when there are no more).
        local function probe()
            local street = cur.street
            charge(COST.probe)
            if not cur.pieces then
                local mx, my = Roads.pointAlong(street.pts, street.cum, street.length / 2)
                if not env.known or env.known(mx, my) then return mx, my end
                cur.pieces, cur.p = math.max(math.min(math.ceil(street.length / SAMPLE), 200), 1), 0
                return nil
            end
            if cur.p > cur.pieces then cur.gone = true return nil end
            local px, py = Roads.pointAlong(street.pts, street.cum, street.length * cur.p / cur.pieces)
            cur.p = cur.p + 1
            if env.known(px, py) then return px, py end
            return nil
        end
        phases[#phases + 1] = function()
            while not full() do
                if not cur then
                    local street = Roads.streets[s]
                    if not street then return true end
                    s = s + 1
                    charge(COST.record)
                    local identity = street.name .. "|" .. tostring(street.map)
                    if not named[identity] then cur = begin(street) end
                elseif cur.stage == "eval" then
                    charge(COST.record)
                    cur.ok, cur.score, cur.why = Query.eval(tree, cur.record)
                    cur.judged = true
                    if cur.ok ~= true and cur.ok ~= nil then cur = nil
                    else cur.stage = cur.mx and "take" or "point" end
                elseif cur.stage == "point" then
                    -- Any stretch of a street the player has seen will do.
                    local mx, my = probe()
                    if mx then
                        cur.mx, cur.my = mx, my
                        cur.stage = cur.judged and "take" or "eval"
                    elseif cur.gone then cur = nil end
                else
                    local street, c = cur.street, cur
                    named[street.name .. "|" .. tostring(street.map)] = true
                    local d = Geom.dist(x, y, c.mx, c.my)
                    cur = nil
                    take("street", c.ok, (c.score or 5) + 2.5 + d / 100000, c.why, function() return { title = street.name, street = street, x = c.mx, y = c.my, d = d } end, nil, c.record)
                end
            end
            return false
        end
    end
    if looks("listed") then
        -- Places from snapshot packs, a provider at a time and a few places a step. A place
        -- several providers list is judged once, on what they say together: every name,
        -- the category and providers it is shown with. Not searched while the providers'
        -- shared keys are being rebuilt; the search says so.
        local Packs = require "SecondNature/Map/Packs"
        local p, i, taken = 1, 1, {}
        phases[#phases + 1] = function()
            if Packs.indexing then job.packsBusy = true return true end
            for _ = 1, batch * 2 do
                if full() then break end
                charge(COST.record)
                local id = Packs.list[p]
                if not id then return true end
                local c = Packs.usable(id) and Packs.providers[id].cols
                if not c or i > c.n then
                    p, i = p + 1, 1
                else
                    local at = i
                    i = i + 1
                    local key = c.key[at]
                    if not (key and taken[key]) then
                        local record, v
                        if key and type(Packs.byKey[key]) == "table" then
                            taken[key] = true
                            v = Packs.view(id, at)
                            local more = {}
                            for _, name in ipairs(v.names) do if name ~= string.lower(v.name) then more[#more + 1] = { name, "explanation" } end end
                            -- No category or floor given is not known, not "none".
                            record = otherRecord("listed", string.lower(v.name), { cat = v.cat, source = Search.lowerAll(v.sources), floor = v.z, map = function() return World.mapAt(v.x, v.y) end, evidence = EVIDENCE.listed, access = Search.accessAt(v.x, v.y, env.knownBuilding) }, nil, { cat = not v.cat or nil, floor = v.z == nil or nil }, more)
                        else
                            -- No category given is not known, not "none".
                            local z = c.z[at] ~= false and c.z[at] or nil
                            record = otherRecord("listed", c.lower[at], { cat = c.cat[at] or nil, source = { string.lower(id) }, floor = z, map = function() return World.mapAt(c.x[at], c.y[at]) end, evidence = EVIDENCE.listed, access = Search.accessAt(c.x[at], c.y[at], env.knownBuilding) }, nil, { cat = not c.cat[at] or nil, floor = z == nil or nil }, nil)
                        end
                        local px, py = v and v.x or c.x[at], v and v.y or c.y[at]
                        record.px, record.py = px, py
                        withRoute(record, env, charge, function() return px, py end)
                        local ok, score, why = Query.eval(tree, record)
                        if ok == true and env.known and not env.known(px, py) then
                            -- Someone else's list does not show what the player has not found.
                            job.hidden = (job.hidden or 0) + 1
                        else
                            local d = Geom.dist(x, y, px, py)
                            take("listed", ok, (score or 5) + 0.3 + d / 100000, why, function()
                                v = v or Packs.view(id, at)
                                return { title = v.name, listed = v, x = v.x, y = v.y, z = v.z, d = Geom.dist(x, y, v.x, v.y), packs = Packs.version, access = Search.accessOf(World.containing(v.x, v.y), env.knownBuilding) }
                            end, nil, record)
                        end
                    end
                end
            end
            return false
        end
    end
    if looks("recipe") then
        -- Recipes that could not all be read (the log says why) are not "no recipes".
        if not Recipes.ready then job.recipesMissing = true end
        -- Crafting and building recipes, a few at a time. A recipe is a definition: it is
        -- found whether or not anything is known of where its items are.
        local r = 1
        phases[#phases + 1] = function()
            for _ = 1, batch do
                local entry = Recipes.list[r]
                if not entry then return true end
                r = r + 1
                local record = recipeRecord(entry, env)
                local ok, score, why = Query.eval(tree, record)
                take("recipe", ok, (score or 5 + #entry.lower / 100) + 0.6, why, function() return { title = entry.name, recipe = entry } end, function()
                    if entry.cat and entry.cat ~= "" then
                        count(job.facets.cat, entry.cat)
                        job.labels[entry.cat] = Recipes.categoryLabel(entry)
                    end
                end, record)
                if full() then break end
            end
            return false
        end
    end
    if looks("model") then
        -- Vehicle models not all read (still being read, or a script that would not read) are
        -- not "no models".
        if not Models.ready or Models.failed > 0 then job.modelsMissing = true end
        -- A definition like a recipe: found whether or not any is known of where. Each says how
        -- many of the player's remembered vehicles are of it (their script ID is the model's),
        -- and when the latest was seen; none remembered is a count of 0, and not seen.
        local m, yours = 1, nil
        phases[#phases + 1] = function()
            if not yours then
                yours = {}
                for _, v in pairs(Memory.vehicles) do
                    if v.own and v.script then
                        local key = string.lower(v.script)
                        local k = yours[key]
                        if not k then k = { n = 0 } yours[key] = k end
                        k.n = k.n + 1
                        if v.at and (not k.newest or v.at > k.newest) then k.newest = v.at end
                    end
                end
                return false
            end
            for _ = 1, batch do
                local entry = Models.list[m]
                if not entry then return true end
                m = m + 1
                local mine = yours[entry.idList[1]]
                local newest = mine and mine.newest
                local record = otherRecord("model", entry.lower, { id = entry.idList, mod = entry.modList, count = mine and mine.n or 0,
                    evidence = mine and EVIDENCE.seen or EVIDENCE.definition,
                    age = newest and math.max(ctx.now - newest, 0) or unknownValue, fresh = newest and freshness(math.max(ctx.now - newest, 0)) or unknownValue }, entry.idList, nil, nil)
                local ok, score, why = Query.eval(tree, record)
                take("model", ok, (score or 5 + #entry.lower / 100) + 0.5, why, function() return { title = entry.name, model = entry, count = mine and mine.n or 0, newest = newest } end, function()
                    count(job.facets.mod, entry.moduleName)
                end, record)
                if full() then break end
            end
            return false
        end
    end
    -- Fluids, traits, professions and skills (Defs): definitions of the game like a recipe, found whether or not any
    -- is known of where, since none is in a place. The kinds are those the query allows (kind:trait looks at traits only).
    local defKinds = {}
    for _, kind in ipairs(Defs.KINDS) do
        if looks(kind) then
            defKinds[#defKinds + 1] = kind
            -- Not read yet, a registry that gave no list, or an entry that would not read is not "none": said, with the kinds.
            if Defs.missing(kind) then
                job.defsMissing = true
                job.defsMissingKinds = job.defsMissingKinds or {}
                job.defsMissingKinds[#job.defsMissingKinds + 1] = kind
            end
        end
    end
    if #defKinds > 0 then
        -- d the kind, n the next of its tables, then (oc, op) the next of what is kept as text.
        local d, n, oc, op = 1, 1, 1, 1
        phases[#phases + 1] = function()
            for _ = 1, batch do
                local kind = defKinds[d]
                if not kind then return true end
                local entry = Defs.list[kind][n]
                if entry then
                    n = n + 1
                else
                    entry, oc, op = Defs.overNext(kind, oc, op)
                    if not entry then d, n, oc, op = d + 1, 1, 1, 1 end
                end
                if entry then
                    local record = defRecord(entry)
                    local ok, score, why = Query.eval(tree, record)
                    take(kind, ok, (score or 5 + #entry.lower / 100) + 0.7, why, function() return { title = entry.name, def = entry } end, nil, record)
                    if full() then break end
                end
            end
            return false
        end
    end
    local sources, si, sj = nil, 1, 1
    phases[#phases + 1] = function()
        -- Called with all six arguments (the Kahlua trap in docs/developing.md).
        local function near(kind, bonus, text, row, extra, more)
            extra = extra or {}
            local record = otherRecord(kind, string.lower(text), extra, nil, nil, more)
            if row.x then
                record.px, record.py = row.x, row.y
                withRoute(record, env, charge, function() return row.x, row.y end)
            end
            local ok, score, why = Query.eval(tree, record)
            if row.x then row.d = Geom.dist(x, y, row.x, row.y) end
            take(kind, ok, (score or 5) + bonus + (row.d or 0) / 100000, why, function() return row end, nil, record)
        end
        -- The rest, a few at a time: each source is a list and what to do with one of it.
        if not sources then
            sources = {}
            -- Each list as it is now: one changed during the search does not skip or repeat.
            local function add(kind, list, fn)
                if not looks(kind) then return end
                local copy = {}
                for i, v in ipairs(list) do copy[i] = v end
                sources[#sources + 1] = { list = copy, fn = fn }
            end
            local vehicles = {}
            if looks("vehicle") then for _, v in pairs(Memory.vehicles) do if v.own then vehicles[#vehicles + 1] = v end end end
            add("vehicle", vehicles, function(v) near("vehicle", 0.2, v.name or v.script, { title = v.name or v.script, vehicle = v, x = v.x, y = v.y, newest = v.at },
                { evidence = EVIDENCE.seen, id = v.script and { string.lower(v.script) } or unknownValue }, nil) end)
            add("saved", Places.list, function(place)
                local tags = {}
                for i, tag in ipairs(place.tags or {}) do tags[i] = tag end
                near("saved", -0.8, place.name, { title = place.name, place = place, x = place.x, y = place.y, access = Search.accessOf(World.containing(place.x, place.y), env.knownBuilding) },
                    { tag = place.tags and tags or nil, folder = place.folder and string.lower(place.folder) or nil, floor = place.z == nil and unknownValue or place.z, evidence = EVIDENCE.saved, state = Places.shown(place) and "shown" or "hidden",
                        access = Search.accessAt(place.x, place.y, env.knownBuilding) },
                    place.note and { { string.lower(place.note), "note" } } or nil)
            end)
            add("route", Places.routes, function(route) near("route", -0.4, route.name, { title = route.name, route = route }, { count = #route.stops, tag = route.tags, evidence = EVIDENCE.saved }, nil) end)
            add("search", Places.searches, function(saved) near("search", -0.5, saved.name, { title = saved.name, search = saved }, { evidence = EVIDENCE.saved }, nil) end)
            add("profile", env.profiles or {}, function(pr) near("profile", -0.5, pr.name, { title = pr.name, profile = pr }, { evidence = EVIDENCE.saved }, nil) end)
            add("setting", env.settings or {}, function(st) near("setting", 0.5, st.name, { title = st.name, setting = st.id }, { state = st.state }, { { string.lower(st.tip), "explanation" } }) end)
            local Packs = require "SecondNature/Map/Packs"
            add("source", Packs.list, function(id)
                local m = Packs.providers[id] and Packs.providers[id].manifest
                local p = Packs.providers[id]
                near("source", 0.3, m and m.name or id, { title = m and m.name or id, source = id }, { source = { string.lower(id) }, state = p and (Packs.settings.off[id] and p.cols and "off" or p.state) or nil },
                    m and { { string.lower(m.attribution), "explanation" }, { string.lower(id), "explanation" } } or nil)
            end)
            add("collection", Places.collections, function(c) near("collection", -0.5, c.name, { title = c.name, collection = c }, { count = #c.members, evidence = EVIDENCE.saved }, nil) end)
            si, sj = 1, 1
        end
        for _ = 1, batch * 2 do
            if full() then break end
            charge(COST.record)
            local src = sources[si]
            if not src then return true end
            local item = src.list[sj]
            if item == nil then si, sj = si + 1, 1
            else
                sj = sj + 1
                src.fn(item)
            end
        end
        return false
    end
    if looks("item") and env.typos ~= false then
        -- Typo matching only when nothing at all matched as typed.
        local memo, scan = {}, nil
        phases[#phases + 1] = function()
            if not scan then
                -- Only words can be misspelt; and what had no value was counted already.
                if total() > 0 or not Query.anchors(tree) then return true end
                scan = itemScan(tree, ctx, memo, 10, function(group, ok, score, why, record) if ok == true then addItem(group, ok, score, why, record) end end, full)
            end
            return scan()
        end
    end
    local phase = 1
    job.step = function()
        local fn = phases[phase]
        if not fn then
            job.total = total()
            return true
        end
        spent.begin()
        local ok, done = pcall(fn)
        if not ok then
            if done ~= Query.SLOW then error(done, 0) end
            -- Better no answer than a partial one that looks complete.
            for i = #rows, 1, -1 do rows[i] = nil end
            job.problem, job.total, job.facets, job.none = "slow", 0, newFacets(), {}
            return true
        end
        if done then phase = phase + 1 end
        return false
    end
    return job
end

-- A fixture that only some of its kind qualify for is worth a quarter of a sure one.
local SPECIAL = 0.25

-- The loot tables are read at the game's multiplier for a square in a named region or none
-- (Loot.multiplier). Where the game uses another one, a building's chances are scaled to it:
-- returns the factor and, where that is worth saying, what the game does there:
--   "nameless", "partly" (World.lootZoneOf); "unknown" where the zones are not read; "rule" where
--   the building is under a Region zone with no name and the game's loot there cannot be read;
--   "empty" where it is, and the tables were read at no loot at all, so hold nothing to scale.
-- Loot.rule is { pct, nameless, rural }: the game's diminished-loot percentage, the one under a
-- Region zone with no name (Loot.namelessPercent, nil if not known) and RuralLooted
-- (Game.readLootRule). Where the two percentages are the same, nothing differs anywhere, and
-- nothing is looked up.
function Search.lootAt(b)
    local rule = Loot.rule
    if not rule or (rule.pct ~= nil and rule.nameless == rule.pct) then return 1, nil end
    local zone = World.lootZoneOf(b)
    if zone == "regional" then return 1, nil end
    if zone == "nameless" then
        if rule.nameless == nil then return 1, "rule" end
        -- No tables read yet (or they failed): what they would say is not known either.
        if not Loot.multiplier then return 1, "unknown" end
        if Loot.multiplier <= 0 then return 1, rule.nameless < 100 and "empty" or nil end
        return (1 - rule.nameless / 100) / Loot.multiplier, "nameless"
    end
    return 1, zone or "unknown"
end

-- What a result says about it (Why.loot): the state; the game's loot there (under a Region zone
-- with no name) and elsewhere, and the tables', as percentages of the starting loot; RuralLooted
-- and the whole number the game takes of it. Taken now, so it explains the figure shown.
-- `near` marks one about the buildings an area counts, not the building itself.
function Search.lootNote(zone, near)
    local rule = Loot.rule
    if not zone or not rule then return nil end
    return { zone = zone, near = near, here = rule.nameless and 100 - rule.nameless or nil, elsewhere = rule.pct and 100 - rule.pct or nil,
        tables = Loot.multiplier and Loot.multiplier * 100 or nil, rural = rule.rural, whole = Loot.whole(rule.rural) }
end
local lootAt, lootNote = Search.lootAt, Search.lootNote
-- Of the states of several buildings, the one that says least is known.
local LOOT_ORDER = { nameless = 1, empty = 2, partly = 3, rule = 4, unknown = 5 }
local function lootWorse(a, b)
    if not a then return b end
    if not b then return a end
    return LOOT_ORDER[b] > LOOT_ORDER[a] and b or a
end
-- For what is not one building (a kind of fixture): its chance is at the tables' multiplier;
-- said when somewhere on the map, or somewhere not known, the game uses another.
local function lootKind()
    local rule = Loot.rule
    if not rule or (rule.pct ~= nil and rule.nameless == rule.pct) then return nil end
    -- Only a whole read of the zones can say there is no Region zone with no name.
    if World.regions and #World.regions.nameless == 0 and not World.regions.partial then return nil end
    return "kind"
end
-- The same for any figure that is a kind of room's or container's across the map, not one
-- building's (the compare view): Search.lootNote(Search.lootKind()).
Search.lootKind = lootKind

-- Whether the game's loot is off: the tables were read at a multiplier of 0 (diminishing loot at
-- 100%; ItemPickerJava.getActualSpawnChance multiplies every roll's chance by it), so they hold
-- nothing, and that is why, not that nothing was found. "off": nowhere; "nameless": except maybe
-- under a Region zone with no name, where RuralLooted can leave loot the tables cannot list
-- (Search.lootAt says "empty" of such a building). Nil when loot is not off, or no tables were read.
function Search.lootOff()
    if not Loot.ready or Loot.multiplier == nil or Loot.multiplier > 0 then return nil end
    return lootKind() and "nameless" or "off"
end

-- ALL_OF(a, b, ...) WITHIN scope: places where every part can be found, or was seen. A part
-- is every item group it matches ("cat:tool" is any tool); a part that matches too many to
-- look up is reported rather than narrowed down. The scopes ask different questions:
--   container  one remembered container holding something of every part, or one kind of
--              container whose loot tables hold every part
--   room       one room (a kind of room in a building) where every part could be rolled,
--              by that kind of room's own tables, or where containers seen in it hold
--              every part together
--   building   a building whose rooms between them could hold every part, or whose seen
--              containers do
--   area       a building from which, within `radius` tiles of its middle, every part could
--              be found (in that building or in others)
--   trip       the current route's stops (not reached yet, not the way back): every part
--              is covered when some stop could supply it; a stop supplies what the building
--              it was made from, stands in or is within 6 tiles of could hold. A stop with no
--              building there is not known to supply anything, and is said so.
local MOST_PER_PART = 40
local STOP_REACH = 6

function Search.togetherJob(job, tree, x, y, limit, env)
    local ctx = { now = env.now or 0, rooms = {} }
    -- Patterns' work a step (the parts are looked up as items are; see meter).
    local spent = meter()
    local rooms = roomsStep(Query.fieldsOf(tree), ctx)
    local parts, a, scan, found = {}, 1, nil, nil
    local rows, offer, total = keeper(limit or 60)
    job.results = rows
    -- Where the claim comes from: what was seen, what the loot tables say, or both.
    local function evidenceOf(row)
        if row.kind == "container" then return { "seen" } end
        if row.kind == "fixture" then return { "likely" } end
        if row.kind == "room" then return { row.seenHere and "seen" or "likely" } end
        local seen = row.seenParts or 0
        -- A stop answers only for the parts it supplies (row.here), not the whole trip.
        local asked = row.here and #row.here or #parts
        local out = {}
        if seen > 0 then out[#out + 1] = "seen" end
        if seen < asked then out[#out + 1] = "likely" end
        return out
    end
    local function add(kind, rank, make)
        count(job.facets.kind, kind)
        offer(rank, function()
            local row = make()
            row.evidence = row.evidence or evidenceOf(row)
            return row
        end)
    end
    local names = {}
    local stage = "rooms"
    local function pick()
        local arg = tree.args[a]
        if not arg then
            stage = ({ container = "seen", room = "roomseen" })[tree.scope] or "where"
            return
        end
        if not scan then
            found = {}
            scan = itemScan(arg, ctx, nil, 20, function(group, ok) if ok == true then found[#found + 1] = group end end, spent.full)
        end
        if scan() then
            scan = nil
            if #found == 0 then job.problem, job.detail, stage = "nothing", Query.print(arg), "done" return end
            if #found > MOST_PER_PART then job.problem, job.detail, stage = "broad", Query.print(arg), "done" return end
            parts[#parts + 1] = found
            names[#names + 1] = #found == 1 and found[1].name or Query.print(arg)
            a = a + 1
        end
    end
    -- Per part, the chance per building that any of its groups is there.
    -- seenAt[part][building index] = when something of the part was last seen there.
    local wheres, seenAt, p, g, where, seenList, sl = {}, {}, 1, 1, nil, nil, 1
    -- A basement linked to the building above it is part of that building: what could be
    -- or was found in it counts for the house, not as a building of its own.
    local function house(index)
        local b = World.buildings[index]
        local over = b and b.over and World.byId[b.over]
        return over and over.index or index
    end
    -- The buildings of each part in the order they first got a chance, kept as they come (so
    -- no later step has to list a whole table at once: thousands of buildings for a common item).
    local orderOf = {}
    local function note(map, index)
        if map[index] == nil then
            local list = orderOf[map]
            if not list then list = {} orderOf[map] = list end
            list[#list + 1] = index
        end
    end
    -- What the game's loot is in each house, where it differs from the tables' (Search.lootAt).
    local houseLoot = {}
    local function merge(map, index, chance, zone)
        index = house(index)
        note(map, index)
        map[index] = 1 - (1 - (map[index] or 0)) * (1 - chance)
        if zone then houseLoot[index] = lootWorse(houseLoot[index], zone) end
    end
    local mergeKeys, mi = nil, 1
    local function buildings()
        local part = parts[p]
        if not part then stage = ({ area = "areagrid", trip = "trip" })[tree.scope] or "rank" return end
        local group = part[g]
        if not group then p, g = p + 1, 1 return end
        wheres[p] = wheres[p] or {}
        seenAt[p] = seenAt[p] or {}
        if not seenList then
            if not where then where, mergeKeys = Search.whereJob(group, x, y, nil, 1), nil end
            if not mergeKeys then
                if not where.step() then return end
                -- The chances are merged a few hundred a step, walking the job's own list of
                -- the buildings it gave one (a common item is likely in thousands of them, and
                -- listing a table's keys would be one long step).
                mergeKeys, mi = where.touched or {}, 1
                return
            end
            for _ = 1, 300 do
                local index = mergeKeys[mi]
                if not index then break end
                mi = mi + 1
                merge(wheres[p], index, where.chances[index], where.lootZones and where.lootZones[index] or nil)
            end
            if mergeKeys[mi] then return end
            mergeKeys = nil
            seenList, sl = {}, 1
            for _, t in ipairs(group.types) do for _, record in pairs(Memory.byItem[t] or {}) do seenList[#seenList + 1] = record end end
            return
        end
        for _ = 1, 100 do
            local record = seenList[sl]
            if not record then
                g, where, seenList = g + 1, nil, nil
                return
            end
            sl = sl + 1
            local b = record.building and World.byId[record.building]
            if b then
                local at = house(b.index)
                note(wheres[p], at)
                wheres[p][at] = 1
                if not seenAt[p][at] or record.at > seenAt[p][at] then seenAt[p][at] = record.at end
            end
        end
    end
    -- How many parts were seen in a building, and the latest look at any of them.
    local function seenIn(index)
        local n, newest = 0, nil
        for k = 1, #parts do
            local at = seenAt[k] and seenAt[k][index]
            if at then
                n = n + 1
                if not newest or at > newest then newest = at end
            end
        end
        return n, newest
    end
    local r = nil
    local ri = 0
    local function rank()
        if not r then
            -- The first part's list, walked from its end (nothing is copied).
            r = orderOf[wheres[1] or {}] or {}
            ri = #r
            return
        end
        for _ = 1, 40 do
            local index = ri > 0 and r[ri] or nil
            ri = ri - 1
            if not index then stage = "done" return end
            local chance = 1
            for k = 1, #wheres do
                local c = wheres[k][index]
                if not c then chance = nil break end
                chance = chance * c
            end
            if chance then
                local b = World.buildings[index]
                if not env.knownBuilding or env.knownBuilding(b) then
                    local d = Geom.dist(x, y, b.cx, b.cy)
                    add("building", (d + 60) / (chance + 0.01), function()
                        local seen, newest = seenIn(b.index)
                        return { kind = "building", title = World.title(b), building = b, chance = chance, d = d, x = b.cx, y = b.cy, parts = names, seenParts = seen, newest = newest, access = Search.accessOf(b, nil), loot = lootNote(houseLoot[index]) }
                    end)
                else job.hidden = (job.hidden or 0) + 1 end
            end
        end
    end
    -- Remembered containers holding something of every part, a few at a time.
    local counters = {}
    local function holds(record, part)
        for _, group in ipairs(part) do
            for _, t in ipairs(group.types) do
                local countOf = counters[t]
                if not countOf then countOf = Memory.counter(t) counters[t] = countOf end
                if countOf(record) > 0 then return true end
            end
        end
        return false
    end
    local function seenTogether()
        if not seenList then
            seenList, sl = {}, 1
            local mark = {}
            for _, group in ipairs(parts[1]) do
                for _, t in ipairs(group.types) do
                    for key, record in pairs(Memory.byItem[t] or {}) do
                        if not mark[key] then mark[key] = true seenList[#seenList + 1] = record end
                    end
                end
            end
            return
        end
        for _ = 1, 50 do
            local record = seenList[sl]
            if not record then stage, seenList = "lists", nil return end
            sl = sl + 1
            local all = true
            for k = 2, #parts do if not holds(record, parts[k]) then all = false break end end
            if all then
                local d = Geom.dist(x, y, record.x, record.y)
                add("container", d / 100000, function() return { kind = "container", title = Names.container(record.type), record = record, d = d, x = record.x, y = record.y, seenHere = true, parts = names, newest = record.at } end)
            end
        end
    end
    -- Kinds of container whose loot holds something of every part. A container drawing on
    -- several lists is one row, with the chances combined.
    local l, fixtures, keys = 1, {}, nil
    local function lists()
        for _ = 1, 20 do
            local list = Loot.order[l]
            if not list then stage = "fixtures" return end
            l = l + 1
            local chance = 1
            for _, part in ipairs(parts) do
                local best = nil
                for _, group in ipairs(part) do
                    for _, t in ipairs(group.types) do
                        local c = Loot.chance(list, t)
                        if c and (not best or c > best) then best = c end
                    end
                end
                if not best then chance = nil break end
                chance = chance * best
            end
            if chance then
                for _, use in ipairs(Loot.uses(list)) do
                    local place = use.place
                    if place.room and place.room ~= "all" and not use.special and not use.needs then
                        local key = place.room .. "/" .. place.container
                        local f = fixtures[key]
                        if not f then f = { room = place.room, container = place.container, chance = 0 } fixtures[key] = f end
                        f.chance = 1 - (1 - f.chance) * (1 - chance * use.share)
                    end
                end
            end
        end
    end
    local function offerFixtures()
        if not keys then
            keys = {}
            for key in pairs(fixtures) do keys[#keys + 1] = key end
            return
        end
        for _ = 1, 40 do
            local key = table.remove(keys)
            if not key then stage = "done" return end
            local f = fixtures[key]
            add("fixture", 10 - f.chance, function()
                return { kind = "fixture", title = Names.container(f.container) .. ", " .. Names.room(f.room), room = f.room, container = f.container, chance = f.chance, parts = names, loot = lootNote(lootKind()) }
            end)
        end
    end
    -- Room: remembered containers first. Each marks the parts it holds for its room (a
    -- building and a kind of room); one with no room or building recorded cannot be put in
    -- a room, and is counted as not known.
    local seenRooms, seenKeys, rseen, ri = {}, {}, nil, 1
    local function fullMask(entry)
        for k = 1, #parts do if not entry.mask[k] then return false end end
        return true
    end
    local function roomseen()
        if not rseen then
            rseen = {}
            local mark = {}
            for _, part in ipairs(parts) do
                for _, group in ipairs(part) do
                    for _, t in ipairs(group.types) do
                        for key, record in pairs(Memory.byItem[t] or {}) do
                            if not mark[key] then mark[key] = true rseen[#rseen + 1] = record end
                        end
                    end
                end
            end
            return
        end
        for _ = 1, 50 do
            local record = rseen[ri]
            if not record then stage = "roomsrc" return end
            ri = ri + 1
            local b = record.building and World.byId[record.building]
            -- Which room it is (rid: its box and level), not only what kind: two bedrooms of
            -- one house are two rooms. One remembered before rooms were told apart is not
            -- known to share a room with anything.
            if not (b and record.room and record.rid) then job.unknown = job.unknown + 1
            else
                local key = tostring(b.index) .. "/" .. record.rid
                local entry = seenRooms[key]
                if not entry then
                    entry = { b = b, room = record.room, mask = {}, newest = record.at }
                    seenRooms[key] = entry
                    seenKeys[#seenKeys + 1] = key
                end
                if record.at > entry.newest then entry.newest = record.at end
                for k, part in ipairs(parts) do if holds(record, part) then entry.mask[k] = true end end
            end
        end
    end
    -- Where each group of each part is rolled, by kind of room (the loot tables' own rooms).
    local roomInfos, rp, rg, rsrc = {}, 1, 1, nil
    local function roomsrc()
        local part = parts[rp]
        if not part then stage = "roomcand" return end
        local group = part[rg]
        if not group then rp, rg = rp + 1, 1 return end
        if not rsrc then
            local step, out = Loot.sourcesJob(group.types)
            rsrc = { step = step, out = out }
        end
        if rsrc.step() then
            roomInfos[rp] = roomInfos[rp] or {}
            roomInfos[rp][#roomInfos[rp] + 1] = rsrc.out.rooms
            rsrc, rg = nil, rg + 1
        end
    end
    -- Kinds of room that every part is rolled in.
    local cands, cands1, ci = {}, nil, 1
    local function roomcand()
        if not cands1 then
            cands1 = {}
            local mark = {}
            for _, rooms in ipairs(roomInfos[1] or {}) do
                for room in pairs(rooms) do if not mark[room] then mark[room] = true cands1[#cands1 + 1] = room end end
            end
            return
        end
        for _ = 1, 30 do
            local room = cands1[ci]
            if not room then stage = "roomrank" return end
            ci = ci + 1
            local all = World.byRoom[room] ~= nil
            for k = 2, #parts do
                if not all then break end
                local any = false
                for _, rooms in ipairs(roomInfos[k] or {}) do if rooms[room] then any = true break end end
                all = any
            end
            if all then cands[#cands + 1] = room end
        end
    end
    -- The best chance a room of this kind in a building gives one group: the best container
    -- of the room's own table (less those a neighbouring room displaces), a container that
    -- needs a room the building has, or a quarter of the best fixture only some qualify for.
    local function roomTop(info, room, b)
        local top = info.chance
        if Loot.forced[room] then
            local present = World.roomsOf(b)
            top = 0
            for container, c in pairs(info.containers) do
                if c > top and not Loot.displaced(room, container, present) then top = c end
            end
        end
        for _, need in ipairs(info.needs) do
            for _, other in ipairs(need.rooms) do
                if World.roomCount(b, other) > 0 and need.chance > top then top = need.chance end
            end
        end
        if info.special * SPECIAL > top then top = info.special * SPECIAL end
        return top
    end
    local function offerRoom(b, room, chance, entry, zone)
        if env.knownBuilding and not env.knownBuilding(b) then job.hidden = (job.hidden or 0) + 1 return end
        local d = Geom.dist(x, y, b.cx, b.cy)
        add("room", (d + 60) / (chance + 0.01), function()
            return { kind = "room", title = Names.room(room) .. ", " .. World.title(b), building = b, room = room, chance = chance, d = d, x = b.cx, y = b.cy, parts = names,
                seenHere = entry ~= nil, newest = entry and entry.newest or nil, access = Search.accessOf(b, nil), loot = lootNote(zone) }
        end)
    end
    local rr, rb, rdone, sk = 1, 1, {}, 1
    local function roomrank()
        local room = cands[rr]
        if not room then stage = "roomfinish" return end
        local list = World.byRoom[room]
        for _ = 1, 40 do
            local index = list[rb]
            if not index then rr, rb = rr + 1, 1 return end
            rb = rb + 1
            local b = World.buildings[index]
            local key = tostring(index) .. "/" .. room
            local entry = seenRooms[key]
            local chance, zone = 1, nil
            if entry and fullMask(entry) then rdone[key] = true
            else
                entry = nil
                -- Each part's chance at the game's multiplier in this building (Search.lootAt).
                local factor
                factor, zone = lootAt(b)
                for k = 1, #parts do
                    local miss = 1
                    for _, rooms in ipairs(roomInfos[k] or {}) do
                        local info = rooms[room]
                        if info then miss = miss * (1 - Loot.rescale(roomTop(info, room, b), factor)) end
                    end
                    if miss >= 1 then chance = nil break end
                    chance = chance * (1 - miss)
                end
            end
            if chance then offerRoom(b, room, chance, entry, zone) end
        end
    end
    -- Rooms where what was seen holds every part, though no table says so.
    local function roomfinish()
        for _ = 1, 40 do
            local key = seenKeys[sk]
            if not key then stage = "done" return end
            sk = sk + 1
            local entry = seenRooms[key]
            if not rdone[key] and fullMask(entry) then offerRoom(entry.b, entry.room, 1, entry) end
        end
    end

    -- Area: for each building that could hold one part, the best chance of each part
    -- within `radius` tiles of its middle (in a grid of radius-sized cells, so only nine
    -- cells are looked in). Buildings not discovered are left out of what could supply
    -- a part, and counted.
    local radius = tree.radius or Query.AREA_DEFAULT
    local grids, keysOf, gp, gkeys, gi, hiddenSet = {}, {}, 1, nil, 1, {}
    local function cellKey(cx, cy) return tostring(cx) .. "," .. tostring(cy) end
    local function areagrid()
        local map = wheres[gp]
        if not map then stage = "arearank" return end
        if not gkeys then
            gkeys, gi, grids[gp] = {}, 1, {}
            gkeys = orderOf[map] or {}
            keysOf[gp] = gkeys
            return
        end
        for _ = 1, 40 do
            local index = gkeys[gi]
            if not index then gp, gkeys = gp + 1, nil return end
            gi = gi + 1
            local b = World.buildings[index]
            if env.knownBuilding and not env.knownBuilding(b) then
                if not hiddenSet[index] then
                    hiddenSet[index] = true
                    job.hidden = (job.hidden or 0) + 1
                end
            else
                local key = cellKey(math.floor(b.cx / radius), math.floor(b.cy / radius))
                local cell = grids[gp][key]
                if not cell then cell = {} grids[gp][key] = cell end
                cell[#cell + 1] = index
            end
        end
    end
    local ap, ai = nil, 1
    -- Where the ranking is within one building, so a step can stop after a fixed number of
    -- buildings looked at (one comparison each) and go on from there: in a dense town one
    -- building can have hundreds near it.
    local at = nil -- { index, a, cx, cy, k, cell (1..9), pos, best, bestD, chance, apart }
    local AREA_LOOKS = 300
    local function arearank()
        if not ap then
            ap = 1
            for k = 2, #parts do if #keysOf[k] < #keysOf[ap] then ap = k end end
            return
        end
        local budget = AREA_LOOKS
        while budget > 0 do
            if not at then
                local index = keysOf[ap][ai]
                if not index then stage = "done" return end
                ai = ai + 1
                if not hiddenSet[index] then
                    local a = World.buildings[index]
                    at = { index = index, a = a, cx = math.floor(a.cx / radius), cy = math.floor(a.cy / radius),
                        k = 1, cell = 1, pos = 1, best = 0, bestD = 0, chance = 1, apart = 0, bestAt = nil, loot = nil }
                end
                budget = budget - 1
            else
                local a = at.a
                -- The nine cells around it: dx, dy from -1 to 1.
                local list = grids[at.k][cellKey(at.cx + (at.cell - 1) % 3 - 1, at.cy + math.floor((at.cell - 1) / 3) - 1)]
                local other = list and list[at.pos]
                if other then
                    at.pos = at.pos + 1
                    budget = budget - 1
                    local b = World.buildings[other]
                    local d = Geom.dist(a.cx, a.cy, b.cx, b.cy)
                    if d <= radius then
                        local c = wheres[at.k][other]
                        if c > at.best or (c == at.best and d < at.bestD) then at.best, at.bestD, at.bestAt = c, d, other end
                    end
                elseif at.cell < 9 then
                    at.cell, at.pos = at.cell + 1, 1
                else
                    -- This part is done for this building.
                    if at.best <= 0 then
                        at = nil -- a part not near: not a result
                    else
                        at.chance = at.chance * at.best
                        if at.bestD > at.apart then at.apart = at.bestD end
                        -- The building that supplies this part: what the game's loot is there.
                        at.loot = lootWorse(at.loot, houseLoot[at.bestAt])
                        if at.k < #parts then
                            at.k, at.cell, at.pos, at.best, at.bestD = at.k + 1, 1, 1, 0, 0
                        else
                            local index, chance, apart, zone = at.index, at.chance, at.apart, at.loot
                            local d = Geom.dist(x, y, a.cx, a.cy)
                            add("building", (d + 60 + apart) / (chance + 0.01), function()
                                local seen, newest = seenIn(index)
                                return { kind = "building", title = World.title(a), building = a, chance = chance, d = d, x = a.cx, y = a.cy, parts = names, radius = radius, apart = apart, seenParts = seen, newest = newest, access = Search.accessOf(a, nil), loot = lootNote(zone, true) }
                            end)
                            at = nil
                        end
                    end
                end
            end
        end
    end

    -- Trip: the stops of the route (env.stops()), each against the buildings it stands in
    -- or beside. Every part must be supplied by some stop; a stop with no building there
    -- is not known to supply anything and is counted apart.
    local tstops, ti, covered, tunknown, supplies = nil, 1, {}, 0, {}
    local function trip()
        if not tstops then
            tstops = env.stops and env.stops() or {}
            if #tstops == 0 then job.problem, stage = "notrip", "done" end
            return
        end
        local stop = tstops[ti]
        if not stop then
            local missing = {}
            for k = 1, #parts do if not covered[k] then missing[#missing + 1] = names[k] end end
            if #missing > 0 then
                job.problem, job.detail, job.unknownStops = "uncovered", table.concat(missing, ", "), tunknown
            else
                job.unknownStops = tunknown
                for i, row in ipairs(supplies) do add("stop", i, function() return row end) end
            end
            stage = "done"
            return
        end
        ti = ti + 1
        -- A stop made from a building says which; any other takes the nearest building whose box
        -- lies within reach of it (a grid lookup: small buildings beside it are not missed). A
        -- linked basement counts as the house above, where its supplies are kept.
        local b = stop.building and World.byId[stop.building]
        if not b then
            local near = World.near and World.near(stop.x, stop.y, STOP_REACH)
            b = near and near[1] and near[1].b or nil
        end
        if not b then tunknown = tunknown + 1 return end
        local index = house(b.index)
        b = World.buildings[index] or b
        local here = {}
        for k = 1, #parts do
            if wheres[k][index] then
                here[#here + 1] = names[k]
                covered[k] = true
            end
        end
        if #here > 0 then
            local seen, newest = seenIn(index)
            supplies[#supplies + 1] = { kind = "stop", title = stop.name, stop = stop, building = b, x = stop.x, y = stop.y, parts = names, here = here, seenParts = seen, newest = newest,
                d = Geom.dist(x, y, stop.x, stop.y), access = Search.accessOf(b, nil) }
        end
    end
    local stages = { rooms = function() if rooms() then stage = "pick" end end, pick = pick, where = buildings, rank = rank, seen = seenTogether, lists = lists, fixtures = offerFixtures,
        roomseen = roomseen, roomsrc = roomsrc, roomcand = roomcand, roomrank = roomrank, roomfinish = roomfinish, areagrid = areagrid, arearank = arearank, trip = trip }
    job.step = function()
        local fn = stages[stage]
        if not fn then
            job.total = total()
            return true
        end
        spent.begin()
        local ok, problem = pcall(fn)
        if not ok then
            if problem ~= Query.SLOW then error(problem, 0) end
            for i = #rows, 1, -1 do rows[i] = nil end
            job.problem, job.total, job.facets, job.none = "slow", 0, newFacets(), {}
            return true
        end
        return false
    end
    return job
end

-- All at once. Returns rows, problem, total.
function Search.run(text, x, y, limit, env)
    local job = Search.job(text, x, y, limit, env)
    while not job.step() do end
    return job.results, job.problem, job.total, job
end

-- Where an item group is or could be, around a point. job.result is
--   seen   = { { record, count, d }, ... }
--   likely = { { building, d, chance, room, containers }, ... } sorted by usefulness
--   hidden = how many likely buildings the explored filter left out
function Search.whereJob(group, x, y, accept, limit)
    local job = {}
    limit = limit or 40
    local sourceStep, sources = Loot.sourcesJob(group.types)
    -- Per building: the chance so far, and the room that says most about it.
    local touched, chances, infos, tops, lootZones = {}, {}, {}, {}, {}
    local rooms, r, list, i, room, info = nil, 1, nil, 1, nil, nil
    local n, total, hidden, likely = 1, 0, 0, {}
    local plain = nil

    local function visit(index)
        local building = World.buildings[index]
        -- Where the game's multiplier differs from the tables', scaled to it (Search.lootAt).
        local factor, zone = lootAt(building)
        local found, chance, top = info, nil, nil
        local count = World.roomCount(building, room)
        if count == 0 then count = 1 end
        if count > 6 then count = 6 end
        if plain then
            chance, top = plain[count], info.top
            if factor ~= 1 then
                chance, top = Loot.rescale(chance, factor), Loot.rescale(top, factor)
                if chance <= 0 then return end
            end
        else
            local containers, special
            top, containers, special = info.chance, info.containers, false
            if Loot.forced[room] then
                local present = World.roomsOf(building)
                top, containers = 0, {}
                for container, c in pairs(info.containers) do
                    if not Loot.displaced(room, container, present) then
                        containers[container] = c
                        if c > top then top = c end
                    end
                end
            end
            for _, need in ipairs(info.needs) do
                for _, other in ipairs(need.rooms) do
                    if World.roomCount(building, other) > 0 and need.chance > top then top, containers, special = need.chance, { [need.container] = need.chance }, false end
                end
            end
            -- Only some fixtures of the kind qualify, and which ones is not known
            -- until the place is loaded: worth a look, worth less than a sure one.
            if info.special * SPECIAL > top then top, containers, special = info.special * SPECIAL, info.fixtures, true end
            if top <= 0 then return end
            top = Loot.rescale(top, factor)
            if top <= 0 then return end
            chance = 1 - (1 - top) ^ count
            found = { room = room, top = top, containers = containers, special = special }
        end
        -- The room that says most, with its chance at the game's multiplier here (a number, so a
        -- building scaled costs no table of its own).
        local before = chances[index]
        if not before then
            touched[#touched + 1] = index
            chances[index], infos[index], tops[index] = chance, found, top
        else
            chances[index] = 1 - (1 - before) * (1 - chance)
            if top > tops[index] then infos[index], tops[index] = found, top end
        end
        if zone then lootZones[index] = zone end
    end

    local function rooming()
        if not rooms then
            rooms = {}
            for id in pairs(sources.rooms) do rooms[#rooms + 1] = id end
        end
        if not list then
            room = rooms[r]
            if not room then return true end
            r = r + 1
            info = sources.rooms[room]
            list, i, plain = World.byRoom[room], 1, nil
            if not list then return false end
            -- Most rooms need nothing worked out per building.
            if not Loot.forced[room] and #info.needs == 0 and info.special * SPECIAL <= info.chance then
                if info.chance <= 0 then list = nil return false end
                plain = {}
                for c = 1, 6 do plain[c] = 1 - (1 - info.chance) ^ c end
                info.room, info.top, info.special = room, info.chance, false
            end
        end
        for _ = 1, 40 do
            local index = list[i]
            if not index then list = nil return false end
            visit(index)
            i = i + 1
        end
        return false
    end

    -- A better chance is worth a longer trip, with diminishing returns. Only the
    -- best few are ever shown, so they are kept in order as they are found.
    -- A step keeps about as much work as at 40 rows: a longer list costs more to insert into.
    local perStep = math.max(1, math.floor(40 * 40 / math.max(limit, 40)))
    local function ranking()
        for _ = 1, perStep do
            local index = touched[n]
            if not index then return true end
            n = n + 1
            local b = World.buildings[index]
            total = total + 1
            if accept and not accept(b) then hidden = hidden + 1
            else
                local d = Geom.dist(x, y, b.cx, b.cy)
                local rank = (d + 60) / (chances[index] + 0.01) + index / 1e9
                local count = #likely
                if count < limit or rank < likely[count].rank then
                    local f = infos[index]
                    local row = { building = b, d = d, rank = rank, chance = chances[index], room = f.room, top = tops[index], containers = f.containers, special = f.special, loot = lootNote(lootZones[index], nil) }
                    local at = count < limit and count + 1 or count
                    while at > 1 and likely[at - 1].rank > rank do
                        likely[at] = likely[at - 1]
                        at = at - 1
                    end
                    likely[at] = row
                end
            end
        end
        return false
    end

    local stage, holdingJob = 1, nil
    job.step = function()
        if stage == 1 then
            if sourceStep() then stage = 2 end
        elseif stage == 2 then
            if rooming() then stage = 3 end
        elseif stage == 3 then
            if ranking() then stage = 4 end
        else
            -- The nearest remembered containers holding it, in steps (Memory.holdingJob).
            holdingJob = holdingJob or Memory.holdingJob(group.types, x, y)
            if not holdingJob.step() then return false end
            local seen, seenTotal = holdingJob.rows, holdingJob.total
            job.chances, job.touched, job.lootZones = chances, touched, lootZones
            job.result = { seen = seen, seenTotal = seenTotal, likely = likely, hidden = hidden, total = total, sources = sources }
            return true
        end
        return false
    end
    return job
end

function Search.where(group, x, y, accept, limit)
    local job = Search.whereJob(group, x, y, accept, limit)
    while not job.step() do end
    return job.result
end

return Search
