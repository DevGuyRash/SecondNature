-- Search over everything the atlas knows. Query language:
--   words            all must match        "two words"   exact phrase
--   a | b            either                -word         must not match
--   cat:tool         item category         in:kitchen    spawns in a room
--   is:seen          only remembered       is:saved      only saved places
--   /regex/          Lua-style pattern
local Util = require "KnoxAtlas/Util"
local Items = require "KnoxAtlas/Items"
local World = require "KnoxAtlas/World"
local Names = require "KnoxAtlas/Names"
local Roads = require "KnoxAtlas/Roads"
local Places = require "KnoxAtlas/Places"
local Memory = require "KnoxAtlas/Memory"
local Loot = require "KnoxAtlas/Loot"
local Search = {}

local function tokens(text)
    local out, i, n = {}, 1, #text
    while i <= n do
        local c = string.sub(text, i, i)
        if c == " " then i = i + 1
        elseif c == '"' then
            local e = string.find(text, '"', i + 1, true) or n + 1
            out[#out + 1] = { word = string.sub(text, i + 1, e - 1) }
            i = e + 1
        elseif c == "/" and string.find(text, "/", i + 1, true) then
            local e = string.find(text, "/", i + 1, true)
            out[#out + 1] = { pattern = string.sub(text, i + 1, e - 1) }
            i = e + 1
        else
            local e = string.find(text, " ", i, true) or n + 1
            out[#out + 1] = { word = string.sub(text, i, e - 1) }
            i = e + 1
        end
    end
    return out
end

-- Returns { any = { group, ... }, cat, room, is, text } or nil, problem.
function Search.parse(text)
    local query = { any = {}, text = Util.trim(string.lower(text or "")) }
    local group = { all = {}, none = {} }
    local raw = tokens(query.text)
    for _, t in ipairs(raw) do
        local w = t.word
        if t.pattern then
            local ok = pcall(string.find, "", t.pattern)
            if not ok then return nil, "pattern" end
            group.all[#group.all + 1] = { pattern = t.pattern }
        elseif w == "|" then
            if #group.all > 0 or #group.none > 0 then query.any[#query.any + 1] = group end
            group = { all = {}, none = {} }
        elseif Util.startsWith(w, "cat:") then query.cat = string.sub(w, 5)
        elseif Util.startsWith(w, "in:") then query.room = string.sub(w, 4)
        elseif Util.startsWith(w, "is:") then query.is = string.sub(w, 4)
        elseif Util.startsWith(w, "-") and #w > 1 then group.none[#group.none + 1] = string.sub(w, 2)
        elseif w ~= "" then group.all[#group.all + 1] = { word = w } end
    end
    if #group.all > 0 or #group.none > 0 then query.any[#query.any + 1] = group end
    query.empty = #query.any == 0 and not (query.cat or query.room or query.is)
    return query
end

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

-- A typo in one word. Only tried when nothing matched as typed.
local function fuzzy(text, word)
    if #word < 4 then return nil end
    local limit = #word >= 7 and 2 or 1
    local best = nil
    for piece in string.gmatch(text, "[%w]+") do
        local d = edits(word, piece, limit)
        if d and (not best or d < best) then best = d end
    end
    return best and 8 + best or nil
end

function Search.score(query, text, allowFuzzy)
    if #query.any == 0 then return 5 + #text / 100 end
    local best = nil
    for _, group in ipairs(query.any) do
        local total, ok = 0, true
        for _, no in ipairs(group.none) do if string.find(text, no, 1, true) then ok = false break end end
        if ok then
            for _, need in ipairs(group.all) do
                local s
                if need.pattern then s = string.find(text, need.pattern) and 2 or nil
                else s = wordScore(text, need.word) or (allowFuzzy and fuzzy(text, need.word)) end
                if not s then ok = false break end
                total = total + s
            end
        end
        if ok and (not best or total < best) then best = total end
    end
    return best
end

local SPECIAL = 0.25

local function seenCount(group)
    local n = 0
    for _, t in ipairs(group.types) do
        for _, record in pairs(Memory.byItem[t] or {}) do n = n + record.items[t] end
    end
    return n
end

-- Item types that can spawn in rooms whose name matches.
local function typesInRooms(room)
    local out = {}
    for _, list in pairs(Loot.lists) do
        for _, source in ipairs(list.sources) do
            if source.room and source.room ~= "all" and (string.find(source.room, room, 1, true) or string.find(string.lower(Names.room(source.room)), room, 1, true)) then
                for item in pairs(list.items) do out[item] = true end
                break
            end
        end
    end
    return out
end

local function anyOf(types, set)
    for _, item in ipairs(types) do if set[item] then return true end end
    return false
end

-- Results: { kind, title, sub?, score, ... } sorted best first.
--   kind = item | rooms | building | street | saved | vehicle | route
function Search.run(text, x, y, limit)
    local query, problem = Search.parse(text)
    if not query then return {}, problem end
    if query.empty then return {}, nil end
    local out = {}
    local function add(kind, score, row)
        row.kind, row.score = kind, score
        out[#out + 1] = row
    end
    local wantItems = query.is ~= "saved"
    local onlyItems = query.cat or query.room or query.is == "seen"
    local roomTypes = query.room and typesInRooms(query.room)
    if wantItems then
        for pass = 1, 2 do
            -- Typo matching only when nothing matched properly.
            if pass == 1 or #out == 0 then
                for _, group in ipairs(Items.groups) do
                    if not query.cat or (group.category and (string.find(string.lower(group.category), query.cat, 1, true)
                        or string.find(string.lower(Items.categoryName(group)), query.cat, 1, true))) then
                        local s = Search.score(query, group.lower, pass == 2)
                        if s then
                            local seen = seenCount(group)
                            if (query.is ~= "seen" or seen > 0) and (not roomTypes or anyOf(group.types, roomTypes)) then
                                add("item", s - (seen > 0 and 0.6 or 0), { title = group.name, group = group, seen = seen })
                            end
                        end
                    end
                end
            end
        end
    end
    if not onlyItems then
        if query.is ~= "saved" then
            for room, list in pairs(World.byRoom) do
                local name = Names.room(room)
                local s = Search.score(query, string.lower(name)) or Search.score(query, string.lower(room))
                if s then add("rooms", s + 0.3, { title = name, room = room, count = #list }) end
            end
            local seen = {}
            for _, street in ipairs(Roads.streets) do
                if not seen[street.name] then
                    local s = Search.score(query, string.lower(street.name))
                    if s then
                        seen[street.name] = true
                        local mx, my = Roads.pointAlong(street.pts, street.cum, street.length / 2)
                        add("street", s + 2.5, { title = street.name, street = street, x = mx, y = my })
                    end
                end
            end
            for _, v in pairs(Memory.vehicles) do
                local s = v.own and Search.score(query, string.lower(v.name or v.script))
                if s then add("vehicle", s + 0.2, { title = v.name or v.script, vehicle = v, x = v.x, y = v.y }) end
            end
        end
        for _, place in ipairs(Places.list) do
            local s = Search.score(query, string.lower(place.name))
            if s then add("saved", s - 0.8, { title = place.name, place = place, x = place.x, y = place.y }) end
        end
        for _, route in ipairs(Places.routes) do
            local s = Search.score(query, string.lower(route.name))
            if s then add("route", s - 0.4, { title = route.name, route = route }) end
        end
    end
    for _, row in ipairs(out) do if row.x then row.d = Util.dist(x, y, row.x, row.y) end end
    local total = #out
    Util.sortBy(out, function(r) return r.score + (r.d and r.d / 100000 or 0) end)
    for i = #out, (limit or 60) + 1, -1 do out[i] = nil end
    return out, nil, total
end

-- Where an item group is or could be, around a point.
--   seen   = { { record, count, d }, ... }
--   likely = { { building, d, chance, room, containers }, ... } sorted by usefulness
--   hidden = how many likely buildings the explored filter left out
function Search.where(group, x, y, accept, limit)
    local sources = Loot.sources(group.types)
    local best, hidden = {}, 0
    for room, info in pairs(sources.rooms) do
        for _, index in ipairs(World.byRoom[room] or {}) do
            local row = best[index]
            local present = World.buildings[index].rooms
            local top, containers, special = info.chance, info.containers, false
            if Loot.forced[room] then
                top, containers = 0, {}
                for container, chance in pairs(info.containers) do
                    if not Loot.displaced(room, container, present) then
                        containers[container] = chance
                        if chance > top then top = chance end
                    end
                end
            end
            for _, need in ipairs(info.needs) do
                for _, other in ipairs(need.rooms) do
                    if present[other] and need.chance > top then top, containers = need.chance, { [need.container] = need.chance } end
                end
            end
            -- Only some fixtures of the kind qualify, and which ones is not known
            -- until the place is loaded: worth a look, worth less than a sure one.
            if info.special * SPECIAL > top then top, containers, special = info.special * SPECIAL, info.fixtures, true end
            if top > 0 then
                -- More rooms of the kind means more containers to try.
                local chance = 1 - (1 - top) ^ math.min(present[room] or 1, 6)
                if not row then best[index] = { chance = chance, room = room, top = top, containers = containers, special = special }
                else
                    row.chance = 1 - (1 - row.chance) * (1 - chance)
                    if top > row.top then row.room, row.top, row.containers, row.special = room, top, containers, special end
                end
            end
        end
    end
    -- A better chance is worth a longer trip, with diminishing returns. Only the
    -- best few are ever shown, so they are kept in order as they are found.
    limit = limit or 40
    local likely, total = {}, 0
    for index, row in pairs(best) do
        local b = World.buildings[index]
        total = total + 1
        if accept and not accept(b) then hidden = hidden + 1
        else
            row.building, row.d = b, Util.dist(x, y, b.cx, b.cy)
            row.rank = (row.d + 60) / (row.chance + 0.01) + index / 1e9
            local n = #likely
            if n < limit or row.rank < likely[n].rank then
                local i = n < limit and n + 1 or n
                while i > 1 and likely[i - 1].rank > row.rank do
                    likely[i] = likely[i - 1]
                    i = i - 1
                end
                likely[i] = row
            end
        end
    end
    return { seen = Memory.holding(group.types, x, y), likely = likely, hidden = hidden, total = total, sources = sources }
end

return Search
