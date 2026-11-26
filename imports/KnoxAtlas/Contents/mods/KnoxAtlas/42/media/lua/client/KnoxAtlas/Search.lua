-- Search over everything the atlas knows, with the query model in Query.lua. A search is
-- a job: call its step until it is done. No step takes more than a moment, so the caller
-- decides how much of a frame to spend.
local Util = require "KnoxAtlas/Util"
local Items = require "KnoxAtlas/Items"
local World = require "KnoxAtlas/World"
local Names = require "KnoxAtlas/Names"
local Roads = require "KnoxAtlas/Roads"
local Places = require "KnoxAtlas/Places"
local Memory = require "KnoxAtlas/Memory"
local Loot = require "KnoxAtlas/Loot"
local Query = require "KnoxAtlas/Query"
local Search = {}

-- How many of a group have been seen, and how long ago the latest look was (nil if never).
local function seenInfo(group)
    local n, newest = 0, nil
    for _, t in ipairs(group.types) do
        for _, record in pairs(Memory.byItem[t] or {}) do
            n = n + record.items[t]
            if not newest or record.at > newest then newest = record.at end
        end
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

-- Calls fn(index) for every name in a block that contains the word.
local function hits(block, word, fn)
    local at, i = 1, 1
    while true do
        local from = string.find(block.text, word, at, true)
        if not from then return end
        while i < block.count and block.starts[i + 1] <= from do i = i + 1 end
        fn(block.first + i - 1)
        if i >= block.count then return end
        at = block.starts[i + 1]
    end
end

local function lowerAll(list)
    local out = {}
    for i, v in ipairs(list) do out[i] = string.lower(v) end
    return out
end

-- An item group as the query model sees it. `ctx` holds what the search worked out
-- beforehand (`now`, and `rooms[value]` = item types that spawn in such rooms).
local function itemRecord(group, ctx)
    if not group.ids then group.ids = lowerAll(group.types) end
    local seen, newest = seenInfo(group)
    local record = { text = group.lower, ids = group.ids, seen = seen }
    record.field = function(name)
        if name == "kind" then return "item" end
        if name == "name" then return group.lower end
        if name == "cat" then
            if not group.category then return nil end
            return { string.lower(group.category), string.lower(Items.categoryName(group) or group.category) }
        end
        if name == "mod" then
            local mods = {}
            for _, t in ipairs(group.ids) do mods[#mods + 1] = string.match(t, "^[^.]+") end
            return mods
        end
        if name == "id" then return group.ids end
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
                local ok, w = pcall(function() return group.script:getActualWeight() end)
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
        local value = extra and extra[name]
        if value == nil then return false end
        return value
    end
    return record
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
-- why). `memo` turns on typo matching. Returns a step function.
local function itemScan(tree, ctx, memo, batch, fn)
    local anchors = not memo and Query.anchors(tree) or nil
    local b, i, names = 1, 1, nil
    local function try(group)
        local ok, score, why = Query.eval(tree, itemRecord(group, ctx), memo)
        fn(group, ok, score, why)
    end
    return function()
        if not anchors then
            -- Nothing to look for in the joined text: try names one by one.
            for _ = 1, batch do
                local group = Items.groups[i]
                if not group then return true end
                try(group)
                i = i + 1
            end
            return false
        end
        if not names then
            local block = Items.block(b)
            if not block then return true end
            b = b + 1
            local seen = {}
            names, i = {}, 1
            for _, word in ipairs(anchors) do
                hits(block, word, function(index)
                    if not seen[index] then seen[index] = true names[#names + 1] = index end
                end)
            end
            return false
        end
        for _ = 1, batch do
            local index = names[i]
            if not index then names = nil return false end
            try(Items.groups[index])
            i = i + 1
        end
        return false
    end
end

local function count(t, key) t[key] = (t[key] or 0) + 1 end

-- A search as a job. env.known(x, y) and env.knownBuilding(b) say what the player may be
-- shown; env.now is the world's age in hours. step() returns true when these are ready:
--   results  rows { kind, title, score, why, ... }, best first
--            kind = item | place | street | saved | vehicle | route | building | container | fixture
--   total    how many matched; unknown: how many had no value for a field asked about
--   facets   { kind = { [kind] = n }, cat = { [name] = n }, mod = { [module] = n } } over all matches
--   problem, detail  when the query is wrong and was not run
function Search.job(text, x, y, limit, env)
    env = env or {}
    local job = { results = {}, total = 0, unknown = 0, facets = { kind = {}, cat = {}, mod = {} }, labels = {} }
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
    if tree.op == "allof" then return Search.togetherJob(job, tree, x, y, limit, env) end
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
    local batch = string.find(Query.print(tree), "/", 1, true) and 2 or 20

    local function take(kind, ok, score, why, make, facet)
        if ok == nil then job.unknown = job.unknown + 1 return end
        if ok ~= true then return end
        count(job.facets.kind, kind)
        if facet then facet() end
        local rank = score or 0
        offer(rank, function()
            local row = make()
            row.kind, row.score, row.why = kind, score, type(why) == "string" and { why } or why
            return row
        end)
    end

    local function addItem(group, ok, score, why)
        -- Nothing but filters: everything that passes them, in name order.
        if ok == true and not score then score = 5 + #group.lower / 100 end
        take("item", ok, score and score - (seenInfo(group) > 0 and 0.6 or 0), why, function()
            local seen, newest = seenInfo(group)
            return { title = group.name, group = group, seen = seen, newest = newest }
        end, function()
            -- Counted by the game's own category name, which a filter can hold as it is.
            if group.category then
                count(job.facets.cat, group.category)
                job.labels[group.category] = Items.categoryName(group)
            end
            local mods = {}
            for _, t in ipairs(group.types) do
                local m = string.match(t, "^[^.]+")
                if not mods[m] then mods[m] = true count(job.facets.mod, m) end
            end
        end)
    end

    local phases = {}
    if fields["in"] then phases[#phases + 1] = roomsStep(fields, ctx) end
    if looks("item") then phases[#phases + 1] = itemScan(tree, ctx, nil, batch, addItem) end
    if looks("place") then
        local r, room, list, i, known = 1, nil, nil, 1, 0
        phases[#phases + 1] = function()
            if not room then
                room = World.rooms[r]
                if not room then return true end
                r = r + 1
                local ok = Query.eval(tree, otherRecord("place", string.lower(Names.room(room)), { id = room }, { room }, { count = true }, nil))
                -- Only worth counting where the answer could still be yes.
                if ok == false then room = nil return false end
                list, i, known = World.byRoom[room], 1, 0
            end
            for _ = 1, 40 do
                local index = list[i]
                if not index then
                    local id, n = room, known
                    local ok, score, why = Query.eval(tree, otherRecord("place", string.lower(Names.room(id)), { id = id, count = n }, { id }, nil, nil))
                    take("place", ok, (score or 5 + #id / 100) + 0.3, why, function() return { title = Names.room(id), room = id, count = n } end)
                    room = nil
                    return false
                end
                if not env.knownBuilding or env.knownBuilding(World.buildings[index]) then known = known + 1 end
                i = i + 1
            end
            return false
        end
    end
    if looks("street") then
        local s, named = 1, {}
        phases[#phases + 1] = function()
            for _ = 1, batch do
                local street = Roads.streets[s]
                if not street then return true end
                s = s + 1
                if not named[street.name] then
                    local ok, score, why = Query.eval(tree, otherRecord("street", street.lower, nil, nil, nil, nil))
                    if ok == true or ok == nil then
                        -- Any stretch of a street the player has seen will do: the middle,
                        -- or else the first there is.
                        local mx, my = Roads.pointAlong(street.pts, street.cum, street.length / 2)
                        local shown = not env.known or env.known(mx, my)
                        local pieces = shown and 0 or math.min(math.ceil(street.length / SAMPLE), 200)
                        for p = 0, pieces do
                            if shown then break end
                            local px, py = Roads.pointAlong(street.pts, street.cum, street.length * p / pieces)
                            if env.known(px, py) then mx, my, shown = px, py, true end
                        end
                        if shown then
                            named[street.name] = true
                            local d = Util.dist(x, y, mx, my)
                            take("street", ok, (score or 5) + 2.5 + d / 100000, why, function() return { title = street.name, street = street, x = mx, y = my, d = d } end)
                        end
                    end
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
        local Packs = require "KnoxAtlas/Packs"
        local p, i, taken = 1, 1, {}
        phases[#phases + 1] = function()
            if Packs.indexing then job.packsBusy = true return true end
            for _ = 1, batch * 2 do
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
                            record = otherRecord("listed", string.lower(v.name), { cat = v.cat, source = Search.lowerAll(v.sources), floor = v.z }, nil, { cat = not v.cat or nil, floor = v.z == nil or nil }, more)
                        else
                            -- No category given is not known, not "none".
                            local z = c.z[at] ~= false and c.z[at] or nil
                            record = otherRecord("listed", c.lower[at], { cat = c.cat[at] or nil, source = { string.lower(id) }, floor = z }, nil, { cat = not c.cat[at] or nil, floor = z == nil or nil }, nil)
                        end
                        local px, py = v and v.x or c.x[at], v and v.y or c.y[at]
                        if env.along and fields.along then
                            local inner = record.field
                            record.field = function(name) if name == "along" then return env.along(px, py) or false end return inner(name) end
                        end
                        local ok, score, why = Query.eval(tree, record)
                        if ok == true and env.known and not env.known(px, py) then
                            -- Someone else's list does not show what the player has not found.
                            job.hidden = (job.hidden or 0) + 1
                        else
                            local d = Util.dist(x, y, px, py)
                            take("listed", ok, (score or 5) + 0.3 + d / 100000, why, function()
                                v = v or Packs.view(id, at)
                                return { title = v.name, listed = v, x = v.x, y = v.y, z = v.z, d = Util.dist(x, y, v.x, v.y), packs = Packs.version }
                            end)
                        end
                    end
                end
            end
            return false
        end
    end
    local sources, si, sj = nil, 1, 1
    phases[#phases + 1] = function()
        -- Called with all six arguments (the Kahlua trap in docs/developing.md).
        local function near(kind, bonus, text, row, extra, more)
            if row.x and env.along and fields.along then
                extra = extra or {}
                extra.along = env.along(row.x, row.y) or false -- no route: does not apply
            end
            local ok, score, why = Query.eval(tree, otherRecord(kind, string.lower(text), extra, nil, nil, more))
            if row.x then row.d = Util.dist(x, y, row.x, row.y) end
            take(kind, ok, (score or 5) + bonus + (row.d or 0) / 100000, why, function() return row end)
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
            add("vehicle", vehicles, function(v) near("vehicle", 0.2, v.name or v.script, { title = v.name or v.script, vehicle = v, x = v.x, y = v.y }, nil, nil) end)
            add("saved", Places.list, function(place)
                local tags = {}
                for i, tag in ipairs(place.tags or {}) do tags[i] = tag end
                near("saved", -0.8, place.name, { title = place.name, place = place, x = place.x, y = place.y },
                    { tag = place.tags and tags or nil, folder = place.folder and string.lower(place.folder) or nil, floor = place.z },
                    place.note and { { string.lower(place.note), "note" } } or nil)
            end)
            add("route", Places.routes, function(route) near("route", -0.4, route.name, { title = route.name, route = route }, { count = #route.stops, tag = route.tags }, nil) end)
            add("search", Places.searches, function(saved) near("search", -0.5, saved.name, { title = saved.name, search = saved }, nil, nil) end)
            add("setting", env.settings or {}, function(st) near("setting", 0.5, st.name, { title = st.name, setting = st.id }, nil, { { string.lower(st.tip), "explanation" } }) end)
            local Packs = require "KnoxAtlas/Packs"
            add("source", Packs.list, function(id)
                local m = Packs.providers[id] and Packs.providers[id].manifest
                near("source", 0.3, m and m.name or id, { title = m and m.name or id, source = id }, { source = { string.lower(id) } },
                    m and { { string.lower(m.attribution), "explanation" }, { string.lower(id), "explanation" } } or nil)
            end)
            add("collection", Places.collections, function(c) near("collection", -0.5, c.name, { title = c.name, collection = c }, { count = #c.members }, nil) end)
            si, sj = 1, 1
        end
        for _ = 1, batch * 2 do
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
                scan = itemScan(tree, ctx, memo, 10, function(group, ok, score, why) if ok == true then addItem(group, ok, score, why) end end)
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
        local ok, done = pcall(fn)
        if not ok then
            if done ~= Query.SLOW then error(done, 0) end
            -- Better no answer than a partial one that looks complete.
            for i = #rows, 1, -1 do rows[i] = nil end
            job.problem, job.total, job.facets = "slow", 0, { kind = {}, cat = {}, mod = {} }
            return true
        end
        if done then phase = phase + 1 end
        return false
    end
    return job
end

-- ALL_OF(a, b, ...) WITHIN building | container: places where every part can be found,
-- or was seen. A part is every item group it matches ("cat:tool" is any tool); a part
-- that matches too many to look up is reported rather than narrowed down.
local MOST_PER_PART = 40

function Search.togetherJob(job, tree, x, y, limit, env)
    local ctx = { now = env.now or 0, rooms = {} }
    local rooms = roomsStep(Query.fieldsOf(tree), ctx)
    local parts, a, scan, found = {}, 1, nil, nil
    local rows, offer, total = keeper(limit or 60)
    job.results = rows
    local function add(kind, rank, make)
        count(job.facets.kind, kind)
        offer(rank, make)
    end
    local names = {}
    local stage = "rooms"
    local function pick()
        local arg = tree.args[a]
        if not arg then
            stage = tree.scope == "building" and "where" or "seen"
            return
        end
        if not scan then
            found = {}
            scan = itemScan(arg, ctx, nil, 20, function(group, ok) if ok == true then found[#found + 1] = group end end)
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
    local wheres, p, g, where, seenList, sl = {}, 1, 1, nil, nil, 1
    local function merge(map, index, chance)
        map[index] = 1 - (1 - (map[index] or 0)) * (1 - chance)
    end
    local function buildings()
        local part = parts[p]
        if not part then stage = "rank" return end
        local group = part[g]
        if not group then p, g = p + 1, 1 return end
        wheres[p] = wheres[p] or {}
        if not seenList then
            if not where then where = Search.whereJob(group, x, y, nil, 1) end
            if not where.step() then return end
            for index, chance in pairs(where.chances) do merge(wheres[p], index, chance) end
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
            if b then wheres[p][b.index] = 1 end
        end
    end
    local r = nil
    local function rank()
        if not r then
            r = {}
            for index in pairs(wheres[1] or {}) do r[#r + 1] = index end
            return
        end
        for _ = 1, 40 do
            local index = table.remove(r)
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
                    local d = Util.dist(x, y, b.cx, b.cy)
                    add("building", (d + 60) / (chance + 0.01), function()
                        return { kind = "building", title = World.title(b), building = b, chance = chance, d = d, x = b.cx, y = b.cy, parts = names }
                    end)
                else job.hidden = (job.hidden or 0) + 1 end
            end
        end
    end
    -- Remembered containers holding something of every part, a few at a time.
    local function holds(record, part)
        for _, group in ipairs(part) do
            for _, t in ipairs(group.types) do if (record.items[t] or 0) > 0 then return true end end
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
                local d = Util.dist(x, y, record.x, record.y)
                add("container", d / 100000, function() return { kind = "container", title = Names.container(record.type), record = record, d = d, x = record.x, y = record.y, seenHere = true, parts = names } end)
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
                return { kind = "fixture", title = Names.container(f.container) .. ", " .. Names.room(f.room), room = f.room, container = f.container, chance = f.chance, parts = names }
            end)
        end
    end
    local stages = { rooms = function() if rooms() then stage = "pick" end end, pick = pick, where = buildings, rank = rank, seen = seenTogether, lists = lists, fixtures = offerFixtures }
    job.step = function()
        local fn = stages[stage]
        if not fn then
            job.total = total()
            return true
        end
        local ok, problem = pcall(fn)
        if not ok then
            if problem ~= Query.SLOW then error(problem, 0) end
            for i = #rows, 1, -1 do rows[i] = nil end
            job.problem, job.total, job.facets = "slow", 0, { kind = {}, cat = {}, mod = {} }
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

local SPECIAL = 0.25

-- Where an item group is or could be, around a point. job.result is
--   seen   = { { record, count, d }, ... }
--   likely = { { building, d, chance, room, containers }, ... } sorted by usefulness
--   hidden = how many likely buildings the explored filter left out
function Search.whereJob(group, x, y, accept, limit)
    local job = {}
    limit = limit or 40
    local sourceStep, sources = Loot.sourcesJob(group.types)
    -- Per building: the chance so far, and the room that says most about it.
    local touched, chances, infos = {}, {}, {}
    local rooms, r, list, i, room, info = nil, 1, nil, 1, nil, nil
    local n, total, hidden, likely = 1, 0, 0, {}
    local plain = nil

    local function visit(index)
        local building = World.buildings[index]
        local present = building.rooms
        local found, chance = info, nil
        local count = present[room] or 1
        if count > 6 then count = 6 end
        if plain then chance = plain[count]
        else
            local top, containers, special = info.chance, info.containers, false
            if Loot.forced[room] then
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
                    if present[other] and need.chance > top then top, containers, special = need.chance, { [need.container] = need.chance }, false end
                end
            end
            -- Only some fixtures of the kind qualify, and which ones is not known
            -- until the place is loaded: worth a look, worth less than a sure one.
            if info.special * SPECIAL > top then top, containers, special = info.special * SPECIAL, info.fixtures, true end
            if top <= 0 then return end
            chance = 1 - (1 - top) ^ count
            found = { room = room, top = top, containers = containers, special = special }
        end
        local before = chances[index]
        if not before then
            touched[#touched + 1] = index
            chances[index], infos[index] = chance, found
        else
            chances[index] = 1 - (1 - before) * (1 - chance)
            if found.top > infos[index].top then infos[index] = found end
        end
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
    local function ranking()
        for _ = 1, 40 do
            local index = touched[n]
            if not index then return true end
            n = n + 1
            local b = World.buildings[index]
            total = total + 1
            if accept and not accept(b) then hidden = hidden + 1
            else
                local d = Util.dist(x, y, b.cx, b.cy)
                local rank = (d + 60) / (chances[index] + 0.01) + index / 1e9
                local count = #likely
                if count < limit or rank < likely[count].rank then
                    local f = infos[index]
                    local row = { building = b, d = d, rank = rank, chance = chances[index], room = f.room, top = f.top, containers = f.containers, special = f.special }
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

    local stage = 1
    job.step = function()
        if stage == 1 then
            if sourceStep() then stage = 2 end
        elseif stage == 2 then
            if rooming() then stage = 3 end
        elseif stage == 3 then
            if ranking() then stage = 4 end
        else
            local seen, seenTotal = Memory.holding(group.types, x, y)
            job.chances = chances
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
