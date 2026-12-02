-- Small helpers with no game state. Safe to load outside the game.
local Util = {}

function Util.round(v) return math.floor(v + 0.5) end

function Util.clamp(v, lo, hi)
    if v < lo then return lo end
    if v > hi then return hi end
    return v
end

function Util.dist(x1, y1, x2, y2)
    local dx, dy = x1 - x2, y1 - y2
    return math.sqrt(dx * dx + dy * dy)
end

-- Closest point on segment a-b: returns distance, x, y and the 0..1 position.
function Util.project(px, py, ax, ay, bx, by)
    local dx, dy = bx - ax, by - ay
    local len2 = dx * dx + dy * dy
    local t = 0
    if len2 > 0 then t = Util.clamp(((px - ax) * dx + (py - ay) * dy) / len2, 0, 1) end
    local x, y = ax + t * dx, ay + t * dy
    return Util.dist(px, py, x, y), x, y, t
end

-- A deep copy of plain data (no cycles).
function Util.copy(v)
    if type(v) ~= "table" then return v end
    local out = {}
    for k, inner in pairs(v) do out[k] = Util.copy(inner) end
    return out
end

-- A number that is not NaN, within lo..hi (by default anything short of 1e12 either way).
-- What saved data is checked with: an infinite or absurd value is not a reading.
function Util.num(v, lo, hi)
    return type(v) == "number" and v == v and v >= (lo or -1e12) and v <= (hi or 1e12)
end

-- A whole number within lo..hi.
function Util.whole(v, lo, hi) return Util.num(v, lo, hi) and v == math.floor(v) end

-- The mod's own random numbers: a whole number from 0 to n - 1. ZombRand and math.random draw from
-- streams the game and other mods share, so a draw here would change what they get next. This is the
-- Park-Miller generator (x = 16807 x mod 2^31 - 1; every product stays below 2^53, exact in a double),
-- seeded from the clock on the first draw. Not for anything that has to be unpredictable.
local MODULUS, seed = 2147483647, nil
function Util.random(n)
    if not seed then
        local now = getTimestampMs and getTimestampMs() or os.time() * 1000
        seed = math.floor(now) % (MODULUS - 1) + 1
    end
    seed = (16807 * seed) % MODULUS
    return math.floor((seed - 1) / (MODULUS - 1) * n)
end

-- The clock a step is bounded by: the game's, in whole milliseconds (`getTimestampMs` is System.currentTimeMillis: an
-- OsLib in Kahlua has date, difftime and time only, and the Java globals have no finer clock; checked with javap on 42.22.2).
-- Outside the game there is none, and a step is bounded by its units alone (0 for ever). Tests put a stand-in here.
function Util.clock() return getTimestampMs and getTimestampMs() or 0 end

-- How long a step may run on its own account, in milliseconds (a step ends when it has taken this long as well as when its
-- units are spent: Kahlua costs 5 to 10 times a plain Lua unit, and what a unit costs depends on the row).
Util.SLICE_MS = 1

-- A step's own clock: `over = Util.slice(every)` when the step begins, then `over()` between units. It looks at the clock
-- on every `every`th call only (a call into Java costs about what a few units do) and says true once SLICE_MS has passed
-- since it was made. The first call is never true, so a step does at least one unit however the clock reads, and
-- `every` calls are made between two looks at it. Once it has said true it says true to every call after, so loops
-- inside one another that share it all end. The clock has whole milliseconds: with SLICE_MS of 1 a step ends after
-- the clock's next tick, between nothing and two milliseconds from its start, then the cost of the unit it was in.
function Util.slice(every, ms)
    local began, n, limit, fired = Util.clock(), 0, ms or Util.SLICE_MS, false
    every = every or 1
    return function()
        n = n + 1
        if n == 1 then return false end
        if fired then return true end
        if n % every ~= 0 then return false end
        fired = Util.clock() - began >= limit
        return fired
    end
end

-- Stable bottom-up merge sort, with one scratch array. A unit moves one element;
-- the final copy back is stepped too. Equal keys always take the left input first.
-- The comparison of plain values, passed by name: callers never leave `less` out, since the game's Lua can hand a parameter
-- not passed a stale value (docs/developing.md).
function Util.less(a, b) return a < b end
function Util.sortJob(list, less)
    if type(less) ~= "function" then less = Util.less end
    local n, src, dst = #list, list, {}
    local width, lo, a, b, mid, hi, to = 1, 1
    local copyAt, finished = nil, #list < 2
    return function(units, over)
        local done = 0
        while not finished and done < (units or Util.SORT_STEP) do
            if copyAt then
                list[copyAt] = src[copyAt]
                copyAt = copyAt + 1
                done = done + 1
                if copyAt > n then finished = true end
            elseif lo > n then
                src, dst = dst, src
                width, lo = width * 2, 1
                if width >= n then
                    if src == list then finished = true else copyAt = 1 end
                end
            elseif not a then
                mid, hi = math.min(lo + width, n + 1), math.min(lo + 2 * width, n + 1)
                a, b, to = lo, mid, lo
            else
                if a < mid and (b >= hi or not less(src[b], src[a])) then
                    dst[to], a = src[a], a + 1
                else
                    dst[to], b = src[b], b + 1
                end
                to, done = to + 1, done + 1
                if to >= hi then lo, a = hi, nil end
            end
            if done > 0 and type(over) == "function" and over() then break end
        end
        return finished, done
    end
end

function Util.sort(list, less)
    local step = Util.sortJob(list, less)
    while not step(math.huge, false) do end
    return list
end

-- The rows of what a module keeps in tables, made in steps (the file is written by a job, and a table of thousands made into rows and put in order in one
-- call is what a step must not be). Kahlua has no next(), so a table cannot be walked across steps: its keys are taken in one step (a table at a step),
-- the rows a few hundred at a step, and `less`, if there is one, puts them in order by a merge sort that does Util.SORT_STEP moves a step (bottom up, stable,
-- so the order is the one Util.sort(rows, less) gives when `less` is a total order, which a pair of keys makes of it). A key whose value is let go
-- before its turn, or that `make` answers nil for, is left out; what is added meanwhile is not taken (the module marks itself to be written again).
--   parts: { { tbl = table, make = function(key, value) -> row or nil }, ... }, in the order of their rows before the sort
--   returns step, out; the step returns true when it is over and `out.rows` is then the rows
Util.ROWS_STEP = 100
Util.SORT_STEP = 100
function Util.rowsJob(parts, less)
    local out, rows = {}, {}
    local part, keys, i = 1, nil, 1
    local phase = "rows"
    local sort
    local function sorting()
        sort = Util.sortJob(rows, less)
        phase = "sort"
    end
    return function()
        if phase == "rows" then
            local p = parts[part]
            if not p then
                if less and #rows > 1 then sorting() return false end
                out.rows = rows
                return true
            end
            if not keys then
                keys, i = {}, 1
                for k in pairs(p.tbl) do keys[#keys + 1] = k end
                return false
            end
            local over = Util.slice(8)
            local stop = math.min(#keys, i + Util.ROWS_STEP - 1)
            while i <= stop do
                local v = p.tbl[keys[i]]
                if v ~= nil then
                    local row = p.make(keys[i], v)
                    if row ~= nil then rows[#rows + 1] = row end
                end
                i = i + 1
                if over() then break end
            end
            if i > #keys then part, keys = part + 1, nil end
            return false
        end
        if sort(Util.SORT_STEP, Util.slice(8)) then
            out.rows = rows
            return true
        end
        return false
    end, out
end

-- An identifier unlikely to be given twice: the clock and a counter.
local uids = 0
function Util.uid()
    uids = uids + 1
    local now = getTimestampMs and getTimestampMs() or os.time() * 1000
    return tostring(now) .. "-" .. uids .. "-" .. Util.random(1000000)
end

-- Coordinates typed by the player: "10835, 10144", "10835 10144", "x:10835 y:10144",
-- with an optional floor as a third number ("10835,10144,1" or "z:1"). Returns x, y and
-- z (nil when not given), or nil when the text is anything else.
function Util.parseCoords(text)
    if type(text) ~= "string" then return nil end
    local t = string.lower(Util.trim(text))
    if string.find(t, "%-%-") then return nil end
    -- One pair of matching brackets around the whole may be there; none inside.
    local inner = string.match(t, "^%(%s*(.-)%s*%)$") or string.match(t, "^%[%s*(.-)%s*%]$")
    t = inner or t
    if string.find(t, "[%(%)%[%]]") then return nil end
    local x, y, z
    if string.find(t, "[xyz]%s*[:=]") then
        -- Labelled: each of x, y (and z) once, in any order, and nothing else.
        local seen, rest = {}, t
        for label, v in string.gmatch(t, "([xyz])%s*[:=]%s*(%-?%d+)") do
            if seen[label] then return nil end
            seen[label] = tonumber(v)
        end
        rest = string.gsub(rest, "[xyz]%s*[:=]%s*%-?%d+", " ")
        if string.find(rest, "[^%s,;]") then return nil end
        x, y, z = seen.x, seen.y, seen.z
        if not x or not y then return nil end
    else
        t = string.gsub(t, "[,;]", " ")
        -- Nothing but numbers and spaces may be left.
        if string.find(t, "[^%d%s%-]") then return nil end
        local n = {}
        for v in string.gmatch(t, "%S+") do
            if not string.match(v, "^%-?%d+$") then return nil end
            n[#n + 1] = tonumber(v)
        end
        if #n < 2 or #n > 3 then return nil end
        x, y, z = n[1], n[2], n[3]
    end
    if not Util.whole(x, 0, 100000) or not Util.whole(y, 0, 100000) then return nil end
    if z ~= nil and not Util.whole(z, -32, 31) then return nil end
    return x, y, z
end

-- Kahlua has no `next`.
function Util.isEmpty(t)
    for _ in pairs(t) do return false end
    return true
end

function Util.count(t)
    local n = 0
    for _ in pairs(t) do n = n + 1 end
    return n
end

function Util.sortedKeys(t)
    local keys = {}
    for k in pairs(t) do keys[#keys + 1] = k end
    Util.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    return keys
end

function Util.trim(s)
    return (string.gsub(string.gsub(s, "^%s+", ""), "%s+$", ""))
end

-- "west point" as "West point".
function Util.capital(s)
    return string.upper(string.sub(s, 1, 1)) .. string.sub(s, 2)
end

function Util.startsWith(s, prefix) return string.sub(s, 1, #prefix) == prefix end

function Util.split(s, sep)
    local out, from = {}, 1
    while true do
        local a, b = string.find(s, sep, from, true)
        if not a then
            out[#out + 1] = string.sub(s, from)
            return out
        end
        out[#out + 1] = string.sub(s, from, a - 1)
        from = b + 1
    end
end

function Util.indexOf(list, value)
    for i = 1, #list do if list[i] == value then return i end end
    return nil
end

-- Moves list[from] so it ends up at index `to`.
function Util.move(list, from, to)
    if from < 1 or from > #list then return false end
    to = Util.clamp(to, 1, #list)
    if from == to then return false end
    local value = table.remove(list, from)
    table.insert(list, to, value)
    return true
end

-- Cache each key once; the stable merge keeps ties in input order.
function Util.sortBy(list, key)
    local tagged = {}
    for i = 1, #list do tagged[i] = { key(list[i]), list[i] } end
    Util.sort(tagged, function(a, b)
        return a[1] < b[1]
    end)
    for i = 1, #list do list[i] = tagged[i][2] end
    return list
end

-- World axes: +x is east, +y is south.
local COMPASS = { "E", "SE", "S", "SW", "W", "NW", "N", "NE" }
function Util.compass(fromX, fromY, toX, toY)
    local angle = math.atan2(toY - fromY, toX - fromX)
    local slot = math.floor(angle / (math.pi / 4) + 0.5)
    if slot < 0 then slot = slot + 8 end -- Kahlua's % keeps the sign
    return COMPASS[(slot % 8) + 1]
end

-- One tile is one metre.
function Util.distance(tiles, imperial)
    if imperial then
        local feet = tiles * 3.28084
        if feet < 1000 then return tostring(Util.round(feet / 10) * 10) .. " ft" end
        return string.format("%.1f mi", tiles / 1609.34)
    end
    if tiles < 1000 then return tostring(Util.round(tiles / 5) * 5) .. " m" end
    return string.format("%.1f km", tiles / 1000)
end

function Util.duration(seconds)
    local s = Util.round(seconds)
    if s < 60 then return tostring(s) .. " s" end
    local m = Util.round(s / 60)
    if m < 60 then return tostring(m) .. " min" end
    return string.format("%d h %02d min", math.floor(m / 60), m % 60)
end

-- A map of names to whole counts kept as one string, "|bedroom=2|kitchen=1|" (the names in order, a bar either side so that a
-- name is found by the bar and the name and an equals sign), where a table of them costs a table and a field each in the game
-- (docs/developing.md, Memory budget). nil when a name or a count cannot be kept in one (a bar or an equals sign in a name, a
-- count that is not a whole number from 0 to 999,999,999): the caller keeps the table. "" is a map with nothing in it.
function Util.packCounts(map)
    local out = {}
    for name, n in pairs(map) do
        if type(name) ~= "string" or string.find(name, "[=|]") or type(n) ~= "number" or n ~= math.floor(n) or n < 0 or n >= 1e9 then return nil end
        out[#out + 1] = name .. "=" .. tostring(n)
    end
    if #out == 0 then return "" end
    Util.sort(out, Util.less)
    return "|" .. table.concat(out, "|") .. "|"
end

-- The table for the question that needs the whole (made to be thrown away).
function Util.unpackCounts(packed)
    local map = {}
    for name, n in string.gmatch(packed, "|([^|=]+)=(%d+)") do map[name] = tonumber(n) end
    return map
end

-- One count of a packed map (0 if it is not in it), without making a table.
function Util.packedCount(packed, name)
    local _, at = string.find(packed, "|" .. name .. "=", 1, true)
    if not at then return 0 end
    return tonumber(string.match(packed, "^%d+", at + 1)) or 0
end

-- How many names a packed map holds.
function Util.packedSize(packed)
    local n = 0
    for _ in string.gmatch(packed, "|([^|=]+)=") do n = n + 1 end
    return n
end

return Util
