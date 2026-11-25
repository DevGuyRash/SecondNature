-- Search over everything the atlas knows. Query language:
--   words            all must match        "two words"   exact phrase
--   a | b            either                -word         must not match
--   cat:tool         item category         in:kitchen    spawns in a room
--   is:seen          only remembered       is:saved      only saved places
--   /regex/          regular expression (see Regex.lua)
-- A search is a job: call its step until it is done. Nothing here takes more than a
-- moment per step, so the caller decides how much of a frame to spend.
local Util = require "KnoxAtlas/Util"
local Items = require "KnoxAtlas/Items"
local World = require "KnoxAtlas/World"
local Names = require "KnoxAtlas/Names"
local Roads = require "KnoxAtlas/Roads"
local Places = require "KnoxAtlas/Places"
local Memory = require "KnoxAtlas/Memory"
local Loot = require "KnoxAtlas/Loot"
local Regex = require "KnoxAtlas/Regex"
local Search = {}

local function tokens(text)
    local out, i, n = {}, 1, #text
    while i <= n do
        local c = string.sub(text, i, i)
        if c == " " then i = i + 1
        elseif c == '"' then
            local e = string.find(text, '"', i + 1, true) or n + 1
            out[#out + 1] = { word = string.lower(string.sub(text, i + 1, e - 1)), quoted = true }
            i = e + 1
        else
            local e = nil
            if c == "/" and i < n then
                -- The closing slash is one that is not escaped.
                e = i + 1
                while e <= n and string.sub(text, e, e) ~= "/" do e = e + (string.sub(text, e, e) == "\\" and 2 or 1) end
                if e > n then return out, true end
            end
            if e then
                out[#out + 1] = { pattern = string.sub(text, i + 1, e - 1) }
                i = e + 1
            else
                e = string.find(text, " ", i, true) or n + 1
                out[#out + 1] = { word = string.lower(string.sub(text, i, e - 1)) }
                i = e + 1
            end
        end
    end
    return out
end

local IS = { seen = true, saved = true }

-- Returns { any = { group, ... }, cat, room, is, text }, or nil and what is wrong
-- ("pattern" with a detail, or "is"). A wrong query is never run in part.
function Search.parse(text)
    local query = { any = {}, text = Util.trim(text or "") }
    local group = { all = {}, none = {} }
    local list, open = tokens(query.text)
    if open then return nil, "unfinished" end
    for _, t in ipairs(list) do
        local w = t.word
        if t.pattern then
            local regex, why = Regex.compile(t.pattern)
            if not regex then return nil, "pattern", why end
            group.all[#group.all + 1] = { pattern = regex }
        elseif t.quoted then
            if w ~= "" then group.all[#group.all + 1] = { word = w } end
        elseif w == "|" then
            if #group.all > 0 or #group.none > 0 then query.any[#query.any + 1] = group end
            group = { all = {}, none = {} }
        elseif Util.startsWith(w, "cat:") then query.cat = string.sub(w, 5)
        elseif Util.startsWith(w, "in:") then query.room = string.sub(w, 4)
        elseif Util.startsWith(w, "is:") then
            query.is = string.sub(w, 4)
            -- Half of a word still being typed is not a mistake yet.
            if not IS[query.is] then
                local starts = false
                for known in pairs(IS) do if Util.startsWith(known, query.is) then starts = true end end
                if not starts then return nil, "is", query.is end
                return nil, "unfinished"
            end
        elseif Util.startsWith(w, "-") and #w > 1 then group.none[#group.none + 1] = string.sub(w, 2)
        elseif w ~= "" then group.all[#group.all + 1] = { word = w } end
    end
    if #group.all > 0 or #group.none > 0 then query.any[#query.any + 1] = group end
    query.empty = #query.any == 0 and not (query.cat or query.room or query.is)
    return query
end

-- Thrown when a pattern is too slow to try on everything.
local SLOW = "search:slow"

-- Lower is better; nil is no match.
local function wordScore(text, word)
    if text == word then return 0 end
    local at = string.find(text, word, 1, true)
    if not at then return nil end
    if at == 1 then return 1 + #text / 100 end
    local before = string.sub(text, at - 1, at - 1)
    if before == " " or before == "-" or before == "(" or before == "." then return 2 + #text / 100 end
    return 4 + #text / 100
end

-- Edits (insert, delete, replace, swap neighbours) to turn a into b, or nil once
-- it would take more than `limit`.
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

-- A typo in one word. Only tried when nothing matched as typed. `memo` remembers
-- words already compared, since names share most of theirs.
local function fuzzy(text, word, memo)
    if #word < 4 then return nil end
    local limit = #word >= 7 and 2 or 1
    local known = memo[word]
    if not known then known = {} memo[word] = known end
    local best = nil
    for piece in string.gmatch(text, "[%w]+") do
        local d = known[piece]
        if d == nil then
            d = edits(word, piece, limit) or false
            known[piece] = d
        end
        if d and (not best or d < best) then best = d end
    end
    return best and 8 + best or nil
end

function Search.score(query, text, memo)
    if #query.any == 0 then return 5 + #text / 100 end
    local best = nil
    for _, group in ipairs(query.any) do
        local total, ok = 0, true
        for _, no in ipairs(group.none) do if string.find(text, no, 1, true) then ok = false break end end
        if ok then
            for _, need in ipairs(group.all) do
                local s
                if need.pattern then
                    local hit = need.pattern:matches(text)
                    if hit == nil then error(SLOW, 0) end
                    s = hit and 2 or nil
                else s = wordScore(text, need.word) or (memo and fuzzy(text, need.word, memo)) end
                if not s then ok = false break end
                total = total + s
            end
        end
        if ok and (not best or total < best) then best = total end
    end
    return best
end

local function seenCount(group)
    local n = 0
    for _, t in ipairs(group.types) do
        for _, record in pairs(Memory.byItem[t] or {}) do n = n + record.items[t] end
    end
    return n
end

local function anyOf(types, set)
    for _, item in ipairs(types) do if set[item] then return true end end
    return false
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

-- The longest plain word every match of a group must contain, if there is one.
local function anchorOf(group)
    local best = nil
    for _, need in ipairs(group.all) do
        if need.word and (not best or #need.word > #best) then best = need.word end
    end
    return best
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

-- How far apart a street is tried for a stretch that has been discovered.
local SAMPLE = 30

-- A search as a job. env.known(x, y) and env.knownBuilding(b) say what the player may
-- be shown. step() returns true when results, total and problem are ready. Rows are
--   { kind, title, sub?, score, ... }, best first.
--   kind = item | rooms | building | street | saved | vehicle | route
function Search.job(text, x, y, limit, env)
    local job = { results = {}, total = 0 }
    env = env or {}
    local query, problem, detail = Search.parse(text)
    if not query then
        job.problem, job.detail = problem, detail
        job.step = function() return true end
        return job
    end
    if query.empty then
        job.step = function() return true end
        return job
    end
    local rows, offer, total = keeper(limit or 60)
    job.results = rows
    local function add(kind, score, row)
        local rank = score + (row.x and Util.dist(x, y, row.x, row.y) / 100000 or 0)
        offer(rank, function()
            row.kind, row.score = kind, score
            if row.x then row.d = Util.dist(x, y, row.x, row.y) end
            return row
        end)
    end
    local onlyItems = query.cat or query.room or query.is == "seen"
    local roomTypes = query.room and {} or nil
    local anchors, scan = {}, #query.any == 0
    -- A pattern costs far more per name than words do.
    local batch = 20
    for _, group in ipairs(query.any) do
        for _, need in ipairs(group.all) do if need.pattern then batch = 2 end end
    end
    for i, group in ipairs(query.any) do
        anchors[i] = anchorOf(group)
        if not anchors[i] then scan = true end
    end

    local function tryItem(group, memo)
        if query.cat and not (group.category and (string.find(string.lower(group.category), query.cat, 1, true)
            or string.find(string.lower(Items.categoryName(group)), query.cat, 1, true))) then return end
        local s = Search.score(query, group.lower, memo)
        if not s then return end
        local seen = seenCount(group)
        if query.is == "seen" and seen == 0 then return end
        if roomTypes and not anyOf(group.types, roomTypes) then return end
        local score = s - (seen > 0 and 0.6 or 0)
        offer(score, function() return { kind = "item", score = score, title = group.name, group = group, seen = seen } end)
    end

    -- Each phase is a function that returns true when it has nothing left to do.
    local phases = {}
    if roomTypes then
        local room, list, i, at = 1, nil, 1, 1
        phases[#phases + 1] = function()
            if not list then
                local id = Loot.rooms[room]
                if not id then return true end
                room = room + 1
                if id ~= "all" and (string.find(id, query.room, 1, true) or string.find(string.lower(Names.room(id)), query.room, 1, true)) then list, i = Loot.byRoom[id], 1 end
                return false
            end
            if not list[i] then list = nil return false end
            at = Loot.some(list[i], at, 60, function(item) roomTypes[item] = true end)
            if not at then i, at = i + 1, 1 end
            return false
        end
    end
    if query.is ~= "saved" then
        local b, i, block, names = 1, 1, nil, nil
        phases[#phases + 1] = function()
            if scan then
                -- Nothing to look for in the joined text: try names one by one.
                for _ = 1, batch do
                    local group = Items.groups[i]
                    if not group then return true end
                    tryItem(group)
                    i = i + 1
                end
                return false
            end
            if not names then
                block = Items.block(b)
                if not block then return true end
                b = b + 1
                local seen = {}
                names = {}
                i = 1
                for a = 1, #query.any do
                    hits(block, anchors[a], function(index)
                        if not seen[index] then seen[index] = true names[#names + 1] = index end
                    end)
                end
                return false
            end
            for _ = 1, batch do
                local index = names[i]
                if not index then names = nil return false end
                tryItem(Items.groups[index])
                i = i + 1
            end
            return false
        end
    end
    if not onlyItems and query.is ~= "saved" then
        local r, room, list, i, known, score = 1, nil, nil, 1, 0, nil
        phases[#phases + 1] = function()
            if not room then
                room = World.rooms[r]
                if not room then return true end
                r = r + 1
                score = Search.score(query, string.lower(Names.room(room))) or Search.score(query, string.lower(room))
                if not score then room = nil return false end
                list, i, known = World.byRoom[room], 1, 0
            end
            for _ = 1, 40 do
                local index = list[i]
                if not index then
                    local id, n, count = room, score + 0.3, known
                    offer(n, function() return { kind = "rooms", score = n, title = Names.room(id), room = id, count = count } end)
                    room = nil
                    return false
                end
                if not env.knownBuilding or env.knownBuilding(World.buildings[index]) then known = known + 1 end
                i = i + 1
            end
            return false
        end
        local s, named = 1, {}
        phases[#phases + 1] = function()
            for _ = 1, batch do
                local street = Roads.streets[s]
                if not street then return true end
                s = s + 1
                if not named[street.name] then
                    local rank = Search.score(query, street.lower)
                    if rank then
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
                            add("street", rank + 2.5, { title = street.name, street = street, x = mx, y = my })
                        end
                    end
                end
            end
            return false
        end
        phases[#phases + 1] = function()
            for _, v in pairs(Memory.vehicles) do
                local rank = v.own and Search.score(query, string.lower(v.name or v.script))
                if rank then add("vehicle", rank + 0.2, { title = v.name or v.script, vehicle = v, x = v.x, y = v.y }) end
            end
            return true
        end
    end
    if not onlyItems then
        phases[#phases + 1] = function()
            for _, place in ipairs(Places.list) do
                local rank = Search.score(query, string.lower(place.name))
                if rank then add("saved", rank - 0.8, { title = place.name, place = place, x = place.x, y = place.y }) end
            end
            for _, route in ipairs(Places.routes) do
                local rank = Search.score(query, string.lower(route.name))
                if rank then add("route", rank - 0.4, { title = route.name, route = route }) end
            end
            return true
        end
    end
    if query.is ~= "saved" then
        -- Typo matching only when nothing at all matched as typed.
        local i, memo = 1, {}
        phases[#phases + 1] = function()
            if i == 1 and total() > 0 then return true end
            for _ = 1, 10 do
                local group = Items.groups[i]
                if not group then return true end
                tryItem(group, memo)
                i = i + 1
            end
            return false
        end
    end
    local phase = 1
    job.step = function()
        local fn = phases[phase]
        if not fn then
            job.total = total()
            return true
        end
        local ok, finished = pcall(fn)
        if not ok then
            if finished ~= SLOW then error(finished, 0) end
            -- Better no answer than a partial one that looks complete.
            for i = #rows, 1, -1 do rows[i] = nil end
            job.problem, job.total = "slow", 0
            return true
        end
        if finished then phase = phase + 1 end
        return false
    end
    return job
end

-- All at once. Returns rows, problem, total.
function Search.run(text, x, y, limit, env)
    local job = Search.job(text, x, y, limit, env)
    while not job.step() do end
    return job.results, job.problem, job.total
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
