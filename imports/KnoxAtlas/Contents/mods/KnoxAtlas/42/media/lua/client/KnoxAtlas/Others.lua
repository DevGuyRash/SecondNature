-- Where and when other players were, as far as this client could tell (RSP-05). Plain Lua, tested
-- outside the game; Game reads the players the engine has loaded for this client (getOnlinePlayers
-- on a client: the local players and the remote ones the server is still sending, see
-- docs/developing.md) and gives each one here. Only in multiplayer.
--
-- What is kept is the place, not the player: no name, no id. A place is an area of CELL tiles,
-- and also the building the player stood in, so a big building counts as one place wherever in it
-- they were. Each place holds a few spans of world hours in which someone was seen there, as one
-- flat list { from1, to1, from2, to2, ... }; a sighting within GAP hours of the last one in that
-- place lengthens that span. A place's spans are only what was seen.
--
-- What has to go is not forgotten as if it never was: it is kept, coarsely, as let go. Past SPANS
-- spans a place's oldest goes; past MOST places the one seen longest ago (to within GAP) goes whole.
-- What goes from an area goes to its region (REGION tiles), what goes from a building to that
-- building; past MOST_REGIONS of those, the one let go into longest ago goes to its wide area (WIDE
-- tiles; MOST_WIDE of them cover a whole vanilla map); past those, to a few spans for the whole
-- world. Spans of what was let go may be merged (wider: "not known" more often, never "seen" for
-- time nobody saw).
--
-- What it answers is whether another player was seen in or near a place within an interval:
-- "seen", or "unseen", which is not "no one was there" (a player beyond the area the server sends,
-- or any time this client was not in the world, cannot be ruled out), or "lost" when nothing kept
-- says so but what was seen near there, or in that building, then was let go.
local Others = {}

Others.CELL = 16          -- tiles; two of the game's 8-tile chunks
Others.NEAR = 24          -- tiles around a container that count as near (the cells that reach that far)
Others.REGION = 128       -- tiles; where what was let go of an area is kept
Others.WIDE = 1024        -- tiles; where what was let go of regions and buildings is kept after that
Others.GAP = 0.25         -- world hours: seen again in a place within this is the same span
Others.SPANS = 8          -- spans kept a place, a region, a wide area and for the whole world, at most
Others.MOST = 600         -- places kept at most
Others.MOST_REGIONS = 200 -- regions and buildings of what was let go kept at most
Others.MOST_WIDE = 400    -- wide areas of what was let go kept at most

local floor, min, max = math.floor, math.min, math.max
local format = string.format

-- As whole numbers whatever the number type prints as (Json.lua writes whole numbers the same way).
local function cellKey(cx, cy) return format("c%d,%d", cx, cy) end
local function regionKey(x, y) return format("r%d,%d", floor(x / Others.REGION), floor(y / Others.REGION)) end
local function wideKey(x, y) return format("w%d,%d", floor(x / Others.WIDE), floor(y / Others.WIDE)) end
local function buildingKey(id) return "b" .. tostring(id) end

local function bump() Others.dirty = true Others.version = (Others.version or 0) + 1 end

-- A level of places: { places = { [key] = spans }, count, most, and a queue of keys in the order
-- they were last renewed }. A place's own entry is the one whose time is its `q`; others are stale
-- and skipped. A seen place is queued again whenever a span starts and every GAP while one goes on,
-- so the first live entry is the place seen longest ago, to within GAP. A place of what was let go
-- can gain older spans; one whose latest is later than its entry is put back at the tail.
local function level(most) return { places = {}, count = 0, most = most, qk = {}, qa = {}, qh = 1, qt = 0 } end

local function latestOf(spans)
    local latest = spans[2]
    for i = 4, #spans, 2 do if spans[i] > latest then latest = spans[i] end end
    return latest
end

local function compact(L)
    local qk, qa, n = {}, {}, 0
    for i = L.qh, L.qt do
        local k, a = L.qk[i], L.qa[i]
        local s = k and L.places[k]
        if s and s.q == a then n = n + 1 qk[n], qa[n] = k, a end
    end
    L.qk, L.qa, L.qh, L.qt = qk, qa, 1, n
end

local function enqueue(L, key, at)
    L.qt = L.qt + 1
    L.qk[L.qt], L.qa[L.qt] = key, at
    L.places[key].q = at
    -- Entries made stale by renewals pile up only so far before the queue is rebuilt from what is live.
    if L.qt - L.qh + 1 > 4 * L.most + 64 then compact(L) end
end

-- The key of the place seen longest ago, taken off the queue; nil when there is none.
local function oldest(L)
    while L.qh <= L.qt do
        local i = L.qh
        local k, a = L.qk[i], L.qa[i]
        L.qk[i], L.qa[i] = nil, nil
        L.qh = i + 1
        local s = k and L.places[k]
        if s and s.q == a then
            local latest = latestOf(s)
            if latest <= a + Others.GAP then return k end
            enqueue(L, k, latest)
        end
    end
    return nil
end

-- Spans of what was let go: added, and past the most the two closest merged into one covering both.
local function widen(spans, from, to)
    spans[#spans + 1], spans[#spans + 2] = from, to
    while #spans > Others.SPANS * 2 do
        local bi, bj, gap = nil, nil, nil
        for i = 1, #spans - 3, 2 do
            for j = i + 2, #spans - 1, 2 do
                local g = max(spans[i], spans[j]) - min(spans[i + 1], spans[j + 1])
                if not gap or g < gap then bi, bj, gap = i, j, g end
            end
        end
        spans[bi], spans[bi + 1] = min(spans[bi], spans[bj]), max(spans[bi + 1], spans[bj + 1])
        table.remove(spans, bj + 1)
        table.remove(spans, bj)
    end
end

-- What was seen of other players between these hours cannot be relied on (it could not be
-- written): any pair over that time is "lost" (not known), as for places let go.
function Others.loseSince(from, to)
    if not to or to <= (from or 0) then return end
    widen(Others.gaps, from or 0, to)
    Others.dirty = true
end

-- Into a level of what was let go: `key`'s spans gain from..to; `w` is the wide area it is in, kept
-- for when it has to go itself; `drop` makes room.
local function keepLost(L, key, w, from, to, drop)
    local s = L.places[key]
    if not s then
        if L.count >= L.most then drop() end
        s = { w = w }
        L.places[key] = s
        L.count = L.count + 1
        widen(s, from, to)
        enqueue(L, key, latestOf(s))
    else
        widen(s, from, to)
        local latest = latestOf(s)
        if latest > s.q + Others.GAP then enqueue(L, key, latest) end
    end
end

local function dropWide()
    local W = Others.wide
    local k = oldest(W)
    if not k then return end
    local s = W.places[k]
    for i = 1, #s, 2 do widen(Others.gaps, s[i], s[i + 1]) end
    W.places[k] = nil
    W.count = W.count - 1
end

local function dropRegion()
    local R = Others.regions
    local k = oldest(R)
    if not k then return end
    local s = R.places[k]
    for i = 1, #s, 2 do keepLost(Others.wide, s.w, nil, s[i], s[i + 1], dropWide) end
    R.places[k] = nil
    R.count = R.count - 1
end

-- What was seen in a place from `from` to `to`, let go: kept as such where the place says (`l`: its
-- region, or the building itself).
local function letGo(s, from, to) keepLost(Others.regions, s.l, s.w, from, to, dropRegion) end

local function dropPlace()
    local P = Others.fine
    local k = oldest(P)
    if not k then return end
    local s = P.places[k]
    for i = 1, #s, 2 do letGo(s, s[i], s[i + 1]) end
    P.places[k] = nil
    P.count = P.count - 1
end

-- Past the most spans, the one that ended first is let go, not merged: a place's spans say only what was seen.
local function trim(s)
    while #s > Others.SPANS * 2 do
        local first = 1
        for i = 3, #s - 1, 2 do if s[i + 1] < s[first + 1] then first = i end end
        letGo(s, s[first], s[first + 1])
        table.remove(s, first + 1)
        table.remove(s, first)
    end
end

local function mark(key, l, w, now)
    local P = Others.fine
    local spans = P.places[key]
    if not spans then
        if P.count >= P.most then dropPlace() end
        spans = { now, now, l = l, w = w }
        P.places[key] = spans
        P.count = P.count + 1
        enqueue(P, key, now)
        bump()
        return true
    end
    local n = #spans
    local from, to = spans[n - 1], spans[n]
    if now >= from and now - to <= Others.GAP then
        if now > to then
            spans[n] = now
            Others.dirty = true
            -- Still being seen: queued again now and then, and only then said to have changed (what
            -- is on screen is worked out again then, not every second).
            if now - spans.q > Others.GAP then enqueue(P, key, now) bump() end
        end
        return false
    end
    -- A clock that went back (a server restored from a backup) starts a span of its own too.
    spans[n + 1], spans[n + 2] = now, now
    enqueue(P, key, now)
    trim(spans)
    bump()
    return true
end

-- Another player seen at (x, y), in the building with id `building` (nil when outside or not
-- known), at `now` (world hours). Returns how many places started a new span.
function Others.saw(x, y, building, now)
    local w, n = wideKey(x, y), 0
    if mark(cellKey(floor(x / Others.CELL), floor(y / Others.CELL)), regionKey(x, y), w, now) then n = n + 1 end
    if building ~= nil then
        local b = buildingKey(building)
        if mark(b, b, w, now) then n = n + 1 end
    end
    return n
end

local function overlaps(spans, since, at)
    if not spans then return nil end
    local latest = nil
    for i = 1, #spans, 2 do
        if spans[i] <= at and spans[i + 1] >= since and (not latest or spans[i + 1] > latest) then latest = spans[i + 1] end
    end
    return latest
end

-- Any of the places of a level whose square of `size` tiles reaches within `d` of (x, y).
local function around(L, prefix, size, x, y, d, since, at)
    for ax = floor((x - d) / size), floor((x + d) / size) do
        for ay = floor((y - d) / size), floor((y + d) / size) do
            if overlaps(L.places[format("%s%d,%d", prefix, ax, ay)], since, at) then return true end
        end
    end
    return false
end

-- Was another player seen in or near a container at (x, y) in the building `building` (nil when
-- outside) between the world hours `since` and `at`? Near is within NEAR tiles (the cells that reach
-- that far, so up to NEAR + CELL), or anywhere in the same building. Returns "seen" and the latest
-- time seen within the interval, "lost" when nothing kept says so but what was seen near there or in
-- that building then was let go, or "unseen" (not known: see the top of this file).
function Others.near(x, y, building, since, at)
    if type(since) ~= "number" or type(at) ~= "number" then return "unseen", nil end
    if since > at then since, at = at, since end
    local P, latest = Others.fine, nil
    local b = building ~= nil and buildingKey(building) or nil
    if b then latest = overlaps(P.places[b], since, at) end
    local C, d = Others.CELL, Others.NEAR
    for cx = floor((x - d) / C), floor((x + d) / C) do
        for cy = floor((y - d) / C), floor((y + d) / C) do
            local t = overlaps(P.places[cellKey(cx, cy)], since, at)
            if t and (not latest or t > latest) then latest = t end
        end
    end
    if latest then return "seen", latest end
    if b and overlaps(Others.regions.places[b], since, at) then return "lost", nil end
    if around(Others.regions, "r", Others.REGION, x, y, d, since, at) then return "lost", nil end
    if around(Others.wide, "w", Others.WIDE, x, y, d, since, at) then return "lost", nil end
    if overlaps(Others.gaps, since, at) then return "lost", nil end
    return "unseen", nil
end

-- How many places are kept (for the log).
function Others.size() return Others.fine.count end

local function copy(src)
    local s = {}
    for i, v in ipairs(src) do s[i] = v end
    return s
end
local KINDS = { { "place", "fine" }, { "region", "regions" }, { "wide", "wide" } }
local function rowOf(t, k, src) return { t = t, k = k, s = copy(src), l = src.l, w = src.w } end

-- Kept with the world (see Game.KEPT): a row a place, a region or building let go, a wide area, and
-- one for the whole world.
function Others.rows()
    local rows = {}
    for _, kind in ipairs(KINDS) do
        local places = Others[kind[2]].places
        local keys = {}
        for k in pairs(places) do keys[#keys + 1] = k end
        table.sort(keys)
        for _, k in ipairs(keys) do rows[#rows + 1] = rowOf(kind[1], k, places[k]) end
    end
    if #Others.gaps > 0 then rows[#rows + 1] = { t = "gaps", s = copy(Others.gaps) } end
    return rows
end

-- The same rows as a job, for saving during play: step, and a table that then holds `rows`. Each
-- level's keys are taken in one step, after the level before it is copied, then ROWS_STEP rows a
-- step, and the whole world's spans last: whatever is let go while this runs goes to a level not yet
-- taken, so it is still written (or twice: no harm). What is seen for the first time while it runs
-- is written next time (it marks the store to be written again).
Others.ROWS_STEP = 50
function Others.rowsJob()
    local out, kind, keys, i, rows = {}, 1, nil, 1, {}
    return function()
        local this = KINDS[kind]
        if not this then
            if #Others.gaps > 0 then rows[#rows + 1] = { t = "gaps", s = copy(Others.gaps) } end
            out.rows = rows
            return true
        end
        local places = Others[this[2]].places
        if not keys then
            keys, i = {}, 1
            for k in pairs(places) do keys[#keys + 1] = k end
            return false
        end
        local stop = min(#keys, i + Others.ROWS_STEP - 1)
        for j = i, stop do
            local src = places[keys[j]]
            if src then rows[#rows + 1] = rowOf(this[1], keys[j], src) end
        end
        i = stop + 1
        if i > #keys then kind, keys = kind + 1, nil end
        return false
    end, out
end

local function finite(v) return type(v) == "number" and v == v and v > -1e12 and v < 1e12 end

-- Pairs of numbers, each from <= to, no more than the most kept.
local function spansOk(s)
    if type(s) ~= "table" or #s < 2 or #s % 2 ~= 0 or #s > Others.SPANS * 2 then return false end
    for i = 1, #s, 2 do
        if not finite(s[i]) or not finite(s[i + 1]) or s[i] > s[i + 1] then return false end
    end
    return true
end
local function is(k, pattern) return type(k) == "string" and string.match(k, pattern) ~= nil end
local AREA = "%-?%d+,%-?%d+$"
local function cellOrBuilding(k) return is(k, "^c" .. AREA) or is(k, "^b.") end
local function regionOrBuilding(k) return is(k, "^r" .. AREA) or is(k, "^b.") end
local function wide(k) return is(k, "^w" .. AREA) end

-- For Store.load: a row that makes no sense is set aside, not dropped.
function Others.accept(row)
    if not spansOk(row.s) then return nil end
    if row.t == "place" and cellOrBuilding(row.k) and regionOrBuilding(row.l) and wide(row.w)
        and (is(row.k, "^c") == is(row.l, "^r")) and (is(row.k, "^c") or row.l == row.k) then return row end
    if row.t == "region" and regionOrBuilding(row.k) and wide(row.w) then return row end
    if row.t == "wide" and wide(row.k) then return row end
    if row.t == "gaps" then return row end
    return nil
end

function Others.load(rows)
    Others.reset()
    local byKind = { place = {}, region = {}, wide = {} }
    for _, row in ipairs(rows or {}) do
        if Others.accept(row) then
            if row.t == "gaps" then
                for i = 1, #row.s, 2 do widen(Others.gaps, row.s[i], row.s[i + 1]) end
            else
                local list = byKind[row.t]
                list[#list + 1] = row
            end
        end
    end
    -- Each level in the order last seen, so the one let go first is the one seen longest ago; the
    -- widest first, so what a narrower one lets go of while being read has somewhere to go.
    local function sorted(list)
        table.sort(list, function(a, b) return latestOf(a.s) < latestOf(b.s) end)
        return list
    end
    for _, row in ipairs(sorted(byKind.wide)) do
        for i = 1, #row.s, 2 do keepLost(Others.wide, row.k, nil, row.s[i], row.s[i + 1], dropWide) end
    end
    for _, row in ipairs(sorted(byKind.region)) do
        for i = 1, #row.s, 2 do keepLost(Others.regions, row.k, row.w, row.s[i], row.s[i + 1], dropRegion) end
    end
    local P = Others.fine
    for _, row in ipairs(sorted(byKind.place)) do
        local s = P.places[row.k]
        if s then
            -- The same place twice (a file edited by hand): what both say was seen, the oldest past the most let go.
            for i = 1, #row.s, 2 do s[#s + 1], s[#s + 2] = row.s[i], row.s[i + 1] end
            trim(s)
            local latest = latestOf(s)
            if latest > s.q then enqueue(P, row.k, latest) end
        else
            -- Past the most kept (a lower limit), the one seen longest ago is let go, as in play.
            if P.count >= P.most then dropPlace() end
            s = copy(row.s)
            s.l, s.w = row.l, row.w
            P.places[row.k] = s
            P.count = P.count + 1
            enqueue(P, row.k, latestOf(s))
        end
    end
    Others.dirty = false
end

-- Spans marked lost because the sightings file could not be written (Game's three-round rule):
-- kept in a small file of their own ("otherslost"), written before the container memory may be
-- saved over them, and read back after the sightings (Game.KEPT order), so a restart keeps them.
Others.Lost = { spans = {}, dirty = false }
function Others.Lost.accept(row) if row.t == "gaps" and spansOk(row.s) then return row end return nil end
function Others.Lost.load(rows)
    Others.Lost.spans = {}
    for _, row in ipairs(rows or {}) do
        if Others.Lost.accept(row) then
            for i = 1, #row.s, 2 do widen(Others.Lost.spans, row.s[i], row.s[i + 1]) widen(Others.gaps, row.s[i], row.s[i + 1]) end
        end
    end
    Others.Lost.dirty = false
end
function Others.Lost.rows() return #Others.Lost.spans > 0 and { { t = "gaps", s = copy(Others.Lost.spans) } } or {} end
function Others.Lost.reset() Others.Lost.spans, Others.Lost.dirty = {}, false end
function Others.Lost.add(from, to)
    widen(Others.Lost.spans, from, to)
    Others.Lost.dirty = true
end

function Others.reset()
    Others.fine, Others.regions, Others.wide, Others.gaps = level(Others.MOST), level(Others.MOST_REGIONS), level(Others.MOST_WIDE), {}
    Others.dirty = false
    Others.version = (Others.version or 0) + 1
end
Others.reset()

return Others
