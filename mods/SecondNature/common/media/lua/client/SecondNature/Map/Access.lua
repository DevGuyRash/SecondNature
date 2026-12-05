local Files = require "SecondNature/Map/Files"
local Sort = require "SecondNature/Core/Lang/Sort"
-- Ways into buildings as this client has seen them (QRY-02, the access facet): the doors and
-- windows on a building's outer wall, each with the state it was last seen in and when. Plain
-- Lua, tested outside the game; Watch reads the doors and windows of squares that are loaded
-- and that the player has seen, near the player (never a square that is not loaded, never the
-- whole world), and hands them here.
--
-- Only what a player sees by looking is kept, as the rest of the mod follows the map's fog:
-- a door or window open, a window broken (IsoWindow.isSmashed; climbed through, the glass left
-- in it cuts), a barricade, a door or window seen leaving its square (a destroyed door is taken
-- off it, IsoDoor.destroy, leaving the gap), or one closed. Whether a closed one is locked is
-- not seen by looking, so it is never read: the game holds it for the loaded door, but the
-- player learns it only by trying (docs/developing.md). A building has ways in that were never
-- seen, so "every way in seen was closed" is about the ones seen, and says how many; nothing
-- seen is not known, never "closed" (AGENTS.md: unknown is a state).
--
-- Kept compactly (AGENTS.md: memory is a budget): a building is one string of its ways,
-- ";dx,dy,zEcT" each, where dx, dy are the way's square from the corner of the building's box
-- (its id), z its level, E its edge of that square (N or W, as the game's north flag), c the
-- state below and T when it was seen, in tenths of an hour of the world's age. At most WAYS a
-- building and MOST buildings; the building seen longest ago is let go first. Only the
-- ground floor's ways are ways in (an upper window is reached only with a rope or a ladder).
-- `values` keeps each building's facet value once worked out (a string, or false), nothing more.
--
-- The strongest evidence is the player's own: a door or window of the building they went through,
-- in or out (Watch.passage finds it; Access.steps and Access.passed are the plain-Lua part). Only the
-- latest one is kept for a building, `used[id] = { key, kind, dir, t }` (the way's key as above, kind
-- d door or w window, dir i in or o out, t as above), and is a field `u` of the building's row: the
-- sweeps of Watch.waysJob rewrite the state of every way they find, so it could not live in a way's
-- state, and a version before this one reads the row without it (and writes it back without it).
-- `heap` holds the ids with the one seen longest ago first (a binary heap on `at`, then the id),
-- `slot` each id's place in it: letting one go, or seeing one again, moves a few of them (about
-- log2 of how many are kept), never looks at all of them.
-- `seq` counts the writes made to ways since the game began (in memory, never saved) and `lastWrite[id .. "|" .. key]` is the number of the
-- latest write to a way, for the last RECENT writes (`ring`): a look made in steps says which write it began at, and does not write over a way that
-- was written after that, whatever the clock says (a clock goes back when a world is restored; two writes can be within one tenth of an hour).
local Access = { byId = {}, at = {}, more = {}, count = 0, dirty = false, version = 0, values = {}, heap = {}, slot = {}, used = {},
    seq = 0, lastWrite = {}, ringKey = {}, ringSeq = {}, ringAt = 0 }
Access.RECENT = 256
Access.NOTE_MOST = 4 -- a write of more ways than this is a sweep's (one look at a time) and is not noted: what overtakes a look is a passage or a removal, a way or two

Access.MOST = 2000 -- buildings kept at most
Access.WAYS = 64   -- ways in kept for one building at most

-- The states: upper case a door, lower case a window.
--   O open, C closed (its lock not known), B barricaded, X seen removed
--   o open (or an empty window frame, which has no code of its own so that older versions
--     still read the row), c closed (its lock not known), s broken, g broken with the glass cleared,
--   b barricaded, x seen removed
Access.CODES = "OCBXocsgbx"
-- Ways seen to be a way through: open, broken, or gone.
Access.OPEN = { O = true, X = true, o = true, s = true, g = true, x = true }
-- Ways seen shut: closed (locked or not, which is not seen) or barricaded.
Access.SHUT = { C = true, B = true, c = true, b = true }

local floor = math.floor

local function bump() Access.version = Access.version + 1 Access.dirty = true end

-- A write to a way (its key in the building): the next number, kept for the latest RECENT writes. A write that has gone out of them is not
-- known to a look that began before it, which then takes its own sight (the look is a few seconds at the most).
local function wrote(id, key)
    Access.seq = Access.seq + 1
    local k = id .. "|" .. key
    Access.lastWrite[k] = Access.seq
    Access.ringAt = Access.ringAt % Access.RECENT + 1
    local at = Access.ringAt
    local old = Access.ringKey[at]
    if old and Access.lastWrite[old] == Access.ringSeq[at] then Access.lastWrite[old] = nil end
    Access.ringKey[at], Access.ringSeq[at] = k, Access.seq
end

-- The corner of the building's box, from its id ("x,y,x2,y2", a basement's with ":b<z>").
local function origin(id)
    local x, y = string.match(id, "^(%-?%d+),(%-?%d+),")
    return tonumber(x), tonumber(y)
end
Access.origin = origin

local WAY = ";(%-?%d+,%-?%d+,%-?%d+[NW])(%a)(%d+)"

-- The ways of a kept string, in order: { key, code, t }.
local function parse(s)
    local out = {}
    for key, code, t in string.gmatch(s or "", WAY) do out[#out + 1] = { key = key, code = code, t = tonumber(t) } end
    return out
end

local function serialize(list)
    local parts = {}
    for i, w in ipairs(list) do parts[i] = ";" .. w.key .. w.code .. tostring(w.t) end
    return table.concat(parts)
end

-- The heap (see Access): seen earlier first, then the id, so the order is the same every time.
local function before(a, b)
    local ta, tb = Access.at[a], Access.at[b]
    if ta ~= tb then return ta < tb end
    return a < b
end

local function swap(heap, i, j)
    heap[i], heap[j] = heap[j], heap[i]
    Access.slot[heap[i]], Access.slot[heap[j]] = i, j
end

local function up(i)
    local heap = Access.heap
    while i > 1 do
        local parent = floor(i / 2)
        if not before(heap[i], heap[parent]) then return end
        swap(heap, i, parent)
        i = parent
    end
end

local function down(i)
    local heap = Access.heap
    local n = #heap
    while true do
        local l, r, least = 2 * i, 2 * i + 1, i
        if l <= n and before(heap[l], heap[least]) then least = l end
        if r <= n and before(heap[r], heap[least]) then least = r end
        if least == i then return end
        swap(heap, i, least)
        i = least
    end
end

-- A building's `at` was set: put it in the heap, or move it to where it now belongs.
local function placed(id)
    local i = Access.slot[id]
    if i then
        up(i)
        down(Access.slot[id])
        return
    end
    local heap = Access.heap
    heap[#heap + 1] = id
    Access.slot[id] = #heap
    up(#heap)
end

-- The building seen longest ago is let go to make room.
local function evict()
    local heap = Access.heap
    local oldest = heap[1]
    if not oldest then return nil end
    local n = #heap
    swap(heap, 1, n)
    heap[n] = nil
    Access.slot[oldest] = nil
    if n > 1 then down(1) end
    Access.byId[oldest], Access.at[oldest], Access.more[oldest], Access.values[oldest], Access.used[oldest] = nil, nil, nil, nil, nil
    Access.count = Access.count - 1
    return oldest
end

-- One sweep's look at a building: `ways` = { { x, y, z, edge = "N" | "W", code }, ... } (map
-- coordinates of the way's square) seen at `now` (world hours). A way already kept takes the
-- new state and time; a new one is added while there is room. With WAYS kept, an open one
-- still goes in, in place of the shut one seen longest ago (so an open way is not lost to the
-- limit while there is a shut one to give way), and any other is left out and the building
-- marked `more`: some ways seen were not kept, so "every way seen was closed" is never claimed
-- of it again (what was left out may have been open).
-- Returns how many ways are new or changed state, and the building let go to make room, if any.
--
-- In three parts, so that a look made in steps can do each in a step of its own (the building's ways are up to WAYS, and a way
-- seen when WAYS are kept looks through them all for the shut one seen longest ago): `Access.seeBegin(id, ways, now)` reads
-- what is kept (one parse, O(WAYS)) and gives the state of the look (nil when there is nothing to do), `Access.seeSome(s,
-- from, to)` takes ways `from` to `to` of the list into it (O(WAYS) each at the most), `Access.seeEnd(s)` writes it (one
-- serialisation, O(WAYS), and the heap, O(log n)). Access.see is the three in a row. A way written after the look began (`began`, the
-- write count then: Access.seq, or what the job took when it started) is not taken over: a look made in steps is older than what
-- overtook it (the player went through a door, a way was seen removed) and must not write its older sight over the newer, by the
-- order of the writes, not the time they say (a clock goes back; two writes can be in one tenth of an hour). Every write that is not
-- overtaken applies, whatever time it says.
-- A look can be overtaken between its parts: the kept string is then no longer the one read, `seeEnd` writes nothing and says so
-- (nil), and the caller begins again from what is kept now (`Access.seeBegin` with the same ways, time and `began`) and goes on in steps.
function Access.seeBegin(id, ways, now, began)
    local ox, oy = origin(id)
    if not ox or #ways == 0 then return nil end
    local list = parse(Access.byId[id])
    local index = {}
    for i, w in ipairs(list) do index[w.key] = i end
    return { id = id, ways = ways, now = now, ox = ox, oy = oy, t = floor(now * 10), was = Access.byId[id], list = list, index = index, changed = 0,
        began = began or Access.seq, touched = {} }
end

function Access.seeSome(s, from, to)
    local list, index, id, t = s.list, s.index, s.id, s.t
    for n = from, math.min(to, #s.ways) do
        local way = s.ways[n]
        local code = way.code
        if type(code) == "string" and #code == 1 and string.find(Access.CODES, code, 1, true) and (way.edge == "N" or way.edge == "W") then
            local key = tostring(way.x - s.ox) .. "," .. tostring(way.y - s.oy) .. "," .. tostring(way.z) .. way.edge
            local i = index[key]
            local newer = Access.lastWrite[id .. "|" .. key]
            if i then
                if not (newer and newer > s.began) then
                    if list[i].code ~= code then s.changed = s.changed + 1 end
                    list[i].code, list[i].t = code, t
                    s.touched[#s.touched + 1] = key
                end
            elseif #list < Access.WAYS then
                s.touched[#s.touched + 1] = key
                list[#list + 1] = { key = key, code = code, t = t }
                index[key] = #list
                s.changed = s.changed + 1
            else
                local replace = nil
                if Access.OPEN[code] then
                    for k, w in ipairs(list) do
                        if Access.SHUT[w.code] and (not replace or w.t < list[replace].t) then replace = k end
                    end
                end
                if replace then
                    s.touched[#s.touched + 1] = key
                    index[list[replace].key] = nil
                    list[replace] = { key = key, code = code, t = t }
                    index[key] = replace
                    s.changed = s.changed + 1
                end
                s.more = true
            end
        end
    end
end

function Access.seeEnd(s)
    local id, list, t = s.id, s.list, s.t
    -- Overtaken: what was read is not what is kept now. Nothing is written.
    if Access.byId[id] ~= s.was then return nil, nil end
    if #list == 0 then return 0, nil end
    -- Left out ways are marked on the building only in the pass that is written (a building let go between the parts took its mark with it).
    if s.more then Access.more[id] = true end
    local let = nil
    if not Access.byId[id] then
        if Access.count >= Access.MOST then let = evict() end
        Access.count = Access.count + 1
    end
    Access.byId[id] = serialize(list)
    if not Access.at[id] or t > Access.at[id] then
        Access.at[id] = t
        placed(id)
    end
    Access.values[id] = nil
    if #s.touched <= Access.NOTE_MOST then for _, key in ipairs(s.touched) do wrote(id, key) end end
    bump()
    return s.changed, let
end

function Access.see(id, ways, now)
    while true do
        local s = Access.seeBegin(id, ways, now)
        if not s then return 0, nil end
        Access.seeSome(s, 1, #ways)
        local changed, let = Access.seeEnd(s)
        if changed ~= nil then return changed, let end
    end
end

-- The ways kept for a building, with map coordinates: { x, y, z, edge, code, at } (at in world
-- hours), for looking again at the ones a sweep did not find.
function Access.ways(id)
    local s = Access.byId[id]
    if not s then return {} end
    local ox, oy = origin(id)
    local out = {}
    for _, w in ipairs(parse(s)) do
        local dx, dy, z, edge = string.match(w.key, "^(%-?%d+),(%-?%d+),(%-?%d+)([NW])$")
        out[#out + 1] = { x = ox + tonumber(dx), y = oy + tonumber(dy), z = tonumber(z), edge = edge, code = w.code, at = w.t / 10 }
    end
    return out
end

-- The squares a player may have crossed between two looks at where they stand, one edge each:
-- a list of { fx, fy, tx, ty, ex, ey, north }, from (fx, fy) to (tx, ty), the edge being the
-- west (north false) or north (north true) side of the square (ex, ey), which is how the game
-- keeps a door or window (the greater coordinate of the two squares, as IsoGridSquare's own
-- getEdgeElementTo takes it). Only a straight run along one axis on one level, of at most JUMP
-- squares (the looks are a quarter of a second apart, so a runner may be a square or two on):
-- anything else (no move, a diagonal, a change of level, a longer jump: a teleport, a fall) is not
-- known to have crossed any edge, and gives nil.
Access.JUMP = 3
function Access.steps(x0, y0, z0, x1, y1, z1)
    if z0 ~= z1 then return nil end
    local dx, dy = x1 - x0, y1 - y0
    if (dx ~= 0) == (dy ~= 0) then return nil end
    local n = math.abs(dx) + math.abs(dy)
    if n > Access.JUMP then return nil end
    local sx = dx > 0 and 1 or (dx < 0 and -1 or 0)
    local sy = dy > 0 and 1 or (dy < 0 and -1 or 0)
    local out = {}
    for i = 0, n - 1 do
        local fx, fy = x0 + sx * i, y0 + sy * i
        local tx, ty = fx + sx, fy + sy
        out[#out + 1] = { fx = fx, fy = fy, tx = tx, ty = ty, ex = math.max(fx, tx), ey = math.max(fy, ty), north = dy ~= 0 }
    end
    return out
end

-- The player went through a way into a building, `dir` "i" (in) or "o" (out), `kind` "d" (a door)
-- or "w" (a window, a frame, or a climb through one), at `now` (world hours). `way` is as Access.see
-- takes it ({ x, y, z, edge, code }), the state it was in as the player went through, which can only
-- be a way through (Access.OPEN: open, broken, or gone; Watch.passage finds only open and broken ones
-- and empty frames, since a door taken off its square leaves nothing on its edge to find): it is kept as
-- seen, and the passage with it. Only the latest passage of a building is kept. Returns whether it was kept.
function Access.passed(id, way, kind, dir, now)
    if (kind ~= "d" and kind ~= "w") or (dir ~= "i" and dir ~= "o") or type(way) ~= "table" or not Access.OPEN[way.code] then return false end
    local ox, oy = origin(id)
    if not ox or type(now) ~= "number" or (way.edge ~= "N" and way.edge ~= "W") then return false end
    Access.see(id, { way }, now)
    if not Access.byId[id] then return false end
    local t = floor(now * 10)
    local old = Access.used[id]
    if old and old.t > t then return true end
    Access.used[id] = { key = tostring(way.x - ox) .. "," .. tostring(way.y - oy) .. "," .. tostring(way.z) .. way.edge, kind = kind, dir = dir, t = t }
    Access.values[id] = nil
    bump()
    return true
end

-- What is known of a building's ways in, or nil when none was seen:
--   value    "open" (a way seen open, broken or gone, or one the player went through), "closed" (every way seen closed or
--            barricaded; whether a closed one is locked is not known), or nil when some ways
--            seen were not kept and none kept is open: then whether every one was closed is not known
--   n        ways kept; open, shut: how many of each; codes[code] = how many
--   newest, oldest  when the latest and the earliest of them were seen (world hours)
--   since    when what the value rests on was seen: the latest open way seen (or, with none
--            open now, the passage) for "open", the earliest of the shut ones for "closed" (all of
--            them must hold)
--   used     the latest passage: { t (world hours), kind, dir, shut, barred }: shut when that way
--            was seen closed since (the usual reason is the player closing it behind them: it
--            is no proof of a lock, so it stays open to them), barred when it was seen barricaded
--            since, which a passage cannot outweigh (a barricade is put up on purpose): then the
--            passage no longer makes the building open
--   more     more ways were seen than are kept, so not all of them were counted
-- Worked out when asked (Why this result); the facet asks Access.value, which keeps its answer.
function Access.summary(id)
    local s = id and Access.byId[id]
    if not s then return nil end
    local out = { n = 0, open = 0, shut = 0, codes = {}, more = Access.more[id] == true }
    local lastOpen, firstForced = nil, nil
    local u = Access.used[id]
    if u then out.used = { t = u.t / 10, kind = u.kind, dir = u.dir } end
    for _, w in ipairs(parse(s)) do
        local t = w.t / 10
        -- Seen in a state of its own at or after the passage's tenth of an hour (the passage left it open,
        -- so a shut state with the same time was seen after it).
        if u and w.key == u.key and w.t >= u.t then
            if w.code == "B" or w.code == "b" then out.used.barred = true
            elseif Access.SHUT[w.code] then out.used.shut = true end
        end
        out.n = out.n + 1
        out.codes[w.code] = (out.codes[w.code] or 0) + 1
        if not out.newest or t > out.newest then out.newest = t end
        if not out.oldest or t < out.oldest then out.oldest = t end
        if Access.OPEN[w.code] then
            out.open = out.open + 1
            if not lastOpen or t > lastOpen then lastOpen = t end
        else
            out.shut = out.shut + 1
            if not firstForced or t < firstForced then firstForced = t end
        end
    end
    if out.n == 0 then return nil end
    local usable = out.used and not out.used.barred
    if out.open > 0 then out.value, out.since = "open", lastOpen
    elseif usable then out.value, out.since = "open", out.used.t
    elseif not out.more then out.value, out.since = "closed", firstForced
    else out.since = firstForced end
    return out
end

-- The facet value of a building: "open", "closed", or nil when no way in was seen (or, past
-- the limit, when it cannot be said). Worked out once for each change of the building.
function Access.value(id)
    if not id or not Access.byId[id] then return nil end
    local v = Access.values[id]
    if v == nil then
        local s = Access.summary(id)
        v = s and s.value or false
        Access.values[id] = v
    end
    return v or nil
end

-- Kept with the world, a row to a building (see Game.KEPT).
local function rowOf(id, s)
    local u = Access.used[id]
    return { t = "b", id = id, w = s, at = Access.at[id], more = Access.more[id] or nil, u = u and (u.key .. u.kind .. u.dir .. tostring(u.t)) or nil }
end
local function rowBefore(a, b)
    local ta, tb = a.at or 0, b.at or 0
    if ta ~= tb then return ta < tb end
    return a.id < b.id
end
function Access.rows()
    local rows = {}
    for id, s in pairs(Access.byId) do rows[#rows + 1] = rowOf(id, s) end
    Sort.sort(rows, rowBefore, nil)
    return rows
end
-- The same rows, in the same order, as a job for the periodic save (Files.rowsJob): step, and a table that then holds `rows`.
function Access.rowsJob()
    return require("SecondNature/Map/Files").rowsJob({ { tbl = Access.byId, make = rowOf } }, rowBefore)
end

-- The passage of a row's `u`: "<way key><d or w><i or o><t>", or nil when it is not one.
local function parseUsed(s)
    if type(s) ~= "string" then return nil end
    local key, kind, dir, t = string.match(s, "^(%-?%d+,%-?%d+,%-?%d+[NW])([dw])([io])(%d+)$")
    if not key then return nil end
    return { key = key, kind = kind, dir = dir, t = tonumber(t) }
end

-- A row is taken only whole: an id with a box, and every character of its ways a way.
function Access.accept(row)
    if type(row) ~= "table" or row.t ~= "b" or type(row.id) ~= "string" or type(row.w) ~= "string" then return nil end
    if not origin(row.id) or #row.w == 0 or #row.w > Access.WAYS * 40 then return nil end
    if string.gsub(row.w, WAY, "") ~= "" then return nil end
    for _, w in ipairs(parse(row.w)) do if not string.find(Access.CODES, w.code, 1, true) then return nil end end
    if row.more ~= nil and row.more ~= true then return nil end
    if row.u ~= nil and not parseUsed(row.u) then return nil end
    if row.at ~= nil and (type(row.at) ~= "number" or row.at ~= floor(row.at) or row.at < 0) then return nil end
    return row
end

-- The rows as Files.loadJob gives them, each already taken by Access.accept (a line a step):
-- nothing is parsed again here, so a whole world's worth goes in at once. A row without its
-- time (`at`) has it worked out from its ways.
function Access.load(rows)
    Access.byId, Access.at, Access.more, Access.count, Access.values, Access.heap, Access.slot, Access.used = {}, {}, {}, 0, {}, {}, {}, {}
    for _, row in ipairs(rows or {}) do
        if type(row) == "table" and type(row.id) == "string" and type(row.w) == "string" and #row.w > 0 then
            local newest = row.at
            if type(newest) ~= "number" then
                newest = 0
                for _, w in ipairs(parse(row.w)) do if w.t > newest then newest = w.t end end
            end
            -- Past the most kept (a lower limit, a file edited by hand), the one seen longest ago goes.
            if not Access.byId[row.id] then
                if Access.count >= Access.MOST then evict() end
                Access.count = Access.count + 1
            end
            Access.byId[row.id], Access.at[row.id], Access.more[row.id] = row.w, newest, row.more == true or nil
            Access.used[row.id] = parseUsed(row.u)
            placed(row.id)
        end
    end
    Access.dirty = false
    Access.version = Access.version + 1
end

function Access.reset()
    Access.byId, Access.at, Access.more, Access.count, Access.values, Access.dirty, Access.used = {}, {}, {}, 0, {}, false, {}
    Access.heap, Access.slot = {}, {}
    Access.lastWrite, Access.ringKey, Access.ringSeq, Access.ringAt = {}, {}, {}, 0
    Access.version = Access.version + 1
end

return Access
