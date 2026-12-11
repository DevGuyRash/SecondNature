-- Ways in (Access) and the zombies the player saw. Expected values are worked out by hand from the request or from the game's own
-- rules, never from the code under test.
--   lua5.1 tests/map/access_sightings.lua
local T = loadTest and loadTest("map/lib.lua") or dofile("tests/map/lib.lua")
local test, eq, near = T.test, T.eq, T.near

local Json = require "SecondNature/Core/Lang/Json"
local World = require "SecondNature/Core/World/Buildings"
local Route = require "SecondNature/Map/Route"
local Trip = require "SecondNature/Map/Trip"
local Work = require "SecondNature/Core/Runtime/Work"
local Log = require "SecondNature/Core/Runtime/Log"
local Body = require "SecondNature/Core/Body/Body"
local Others = require "SecondNature/Map/Others"
T.quietLog()

-- The stand-ins for the game that the core's Store and the modules over it need.
T.installGame()
function isGamePaused() return false end

local town2 = T.town2

local px, py, now, driving = 0, 0, 0, true
Route.env = { position = function() return px, py end, driving = function() return driving end }
Trip.env = { now = function() return now end, arrive = function() return 15 end }

-- The panels load Game, which sets Route.env and Trip.env of its own and asks the game for its ISUI classes.
T.S.load("core/ui/doubles.lua")
T.loadKeepingEnv("SecondNature/Map/Game")

-- Ways in (Access) ---------------------------------------------------------------------
-- Expected values from the request (only what is seen by looking: open, broken, gone, closed,
-- barricaded; unknown is not "closed"; every way seen, with how many) and the stated encoding
-- (times kept in tenths of an hour, rounded down).
local Access = require "SecondNature/Map/Access"
test("access: what each way in was last seen as, and what the building's value rests on", function()
    Access.reset()
    local id = "100,200,110,210"
    -- A door seen closed on the north edge of (103, 200) and a window barricaded on the west of
    -- (100, 205), at hour 5.
    eq((Access.see(id, { { x = 103, y = 200, z = 0, edge = "N", code = "C" }, { x = 100, y = 205, z = 0, edge = "W", code = "b" } }, 5)), 2)
    local s = Access.summary(id)
    eq(s.value, "closed") eq(s.n, 2) eq(s.shut, 2) eq(s.open, 0) eq(s.codes.C, 1) eq(s.codes.b, 1) near(s.since, 5)
    -- The door again at 7.25 (kept as 7.2): the same way, not a third; "closed" still rests on the
    -- window's look at 5, the earliest of them.
    eq((Access.see(id, { { x = 103, y = 200, z = 0, edge = "N", code = "C" } }, 7.25)), 0, "no state changed")
    s = Access.summary(id)
    eq(s.n, 2) near(s.since, 5) near(s.newest, 7.2) near(s.oldest, 5)
    -- The window broken at 9 (its barricade gone): open, resting on that look.
    eq((Access.see(id, { { x = 100, y = 205, z = 0, edge = "W", code = "s" } }, 9)), 1)
    s = Access.summary(id)
    eq(s.value, "open") eq(s.open, 1) eq(s.shut, 1) near(s.since, 9)
    -- A door whose square is across the west wall, outside the box.
    Access.see(id, { { x = 99, y = 201, z = 0, edge = "W", code = "O" } }, 9)
    local ways = Access.ways(id)
    eq(ways[1].x, 103) eq(ways[1].y, 200) eq(ways[1].edge, "N") eq(ways[2].x, 100) eq(ways[2].y, 205) eq(ways[2].code, "s") eq(ways[3].x, 99) eq(ways[3].y, 201)
    -- Nothing seen: not known, never "closed".
    eq(Access.summary("1,2,3,4"), nil) eq(Access.value("1,2,3,4"), nil)
    -- What is not a way in as coded is not taken, lock states included: they are never kept.
    eq((Access.see(id, { { x = 1, y = 1, z = 0, edge = "N", code = "Q" }, { x = 1, y = 1, z = 0, edge = "E", code = "O" }, { x = 1, y = 1, z = 0, edge = "N", code = "OC" },
        { x = 2, y = 1, z = 0, edge = "N", code = "L" }, { x = 3, y = 1, z = 0, edge = "N", code = "K" }, { x = 4, y = 1, z = 0, edge = "W", code = "l" } }, 10)), 0)
    eq(Access.summary(id).n, 3)
    eq((Access.see("2,2,4,4", { { x = 1, y = 1, z = 0, edge = "N", code = "Q" } }, 10)), 0) eq(Access.summary("2,2,4,4"), nil, "and no empty building is kept")
    Access.reset()
end)
test("access: limits, and what is let go", function()
    Access.reset()
    local ways, most = Access.WAYS, Access.MOST
    Access.WAYS = 3
    local id = "0,0,10,10"
    local function way(x, code) return { x = x, y = 0, z = 0, edge = "N", code = code } end
    Access.see(id, { way(1, "C"), way(2, "C"), way(3, "B") }, 1)
    Access.see(id, { way(4, "c") }, 2)
    local s = Access.summary(id)
    eq(s.n, 3, "a fourth shut one is not kept") eq(s.more, true, "and the building says more were seen")
    eq(s.value, nil, "so every way seen cannot be said to have been closed") eq(Access.value(id), nil)
    Access.see(id, { way(5, "o") }, 3)
    s = Access.summary(id)
    eq(s.n, 3) eq(s.value, "open", "an open one is never lost to the limit") eq(s.codes.o, 1)
    local xs = {}
    for _, w in ipairs(Access.ways(id)) do xs[#xs + 1] = w.x end
    eq(table.concat(xs, ","), "5,2,3", "in place of the shut one seen first (x 1, the first of those seen at hour 1)")
    -- Three open ways and a fourth left out; later the three kept seen closed. The one left out
    -- was last seen open, so this is not "closed" (GPT's review).
    Access.reset()
    Access.see(id, { way(1, "O"), way(2, "X"), way(3, "o") }, 1)
    Access.see(id, { way(4, "g") }, 1)
    Access.see(id, { way(1, "C"), way(2, "C"), way(3, "c") }, 2)
    eq(Access.summary(id).shut, 3) eq(Access.value(id), nil)
    Access.WAYS = ways
    Access.reset()
    Access.MOST = 2
    Access.see("0,0,1,1", { way(0, "C") }, 1) Access.see("10,0,11,1", { way(10, "C") }, 2)
    local _, let = Access.see("20,0,21,1", { way(20, "C") }, 3)
    eq(let, "0,0,1,1", "the building seen longest ago") eq(Access.count, 2) eq(Access.value("0,0,1,1"), nil)
    -- Seen again, a building is the newest: the other one goes next.
    Access.see("10,0,11,1", { way(10, "O") }, 4)
    _, let = Access.see("30,0,31,1", { way(30, "C") }, 5)
    eq(let, "20,0,21,1")
    Access.MOST = most
    Access.reset()
end)
test("access: kept with the world whole, and a damaged row is not taken", function()
    Access.reset()
    Access.see("0,0,10,10", { { x = 5, y = 10, z = 0, edge = "N", code = "O" } }, 4)
    Access.see("1000,0,1010,10:b-1", { { x = 1005, y = 10, z = -1, edge = "W", code = "b" } }, 6.5)
    local rows = Access.rows()
    eq(#rows, 2) eq(rows[1].id, "0,0,10,10", "the one seen first, first")
    eq(Access.dirty, true)
    Access.load(rows)
    eq(Access.dirty, false) eq(Access.count, 2) eq(Access.value("0,0,10,10"), "open") eq(Access.value("1000,0,1010,10:b-1"), "closed")
    near(Access.summary("1000,0,1010,10:b-1").since, 6.5)
    eq(Access.ways("1000,0,1010,10:b-1")[1].z, -1)
    for _, bad in ipairs({ { t = "b", id = "house", w = ";1,1,0NO10" }, { t = "b", id = "0,0,10,10", w = ";1,1,0NQ10" }, { t = "b", id = "0,0,10,10", w = "junk" },
        { t = "b", id = "0,0,10,10", w = ";1,1,0NO10", more = "yes" }, { t = "c", id = "0,0,10,10", w = ";1,1,0NO10" }, { t = "b", id = "0,0,10,10", w = "" },
        { t = "b", id = "0,0,10,10", w = ";1,1,0NO10;2,2" }, { t = "b", id = "0,0,10,10", w = ";1,1,0NK10" } }) do
        eq(Access.accept(bad), nil, tostring(bad.id) .. " " .. tostring(bad.w))
    end
    eq(Access.accept({ t = "b", id = "0,0,10,10", w = ";1,1,0NO10;-1,3,1WX0", more = true }) ~= nil, true)
    eq(Access.accept({ t = "b", id = "0,0,10,10", w = ";1,1,0NO10", at = 1.5 }), nil, "a time is whole tenths")
    -- A row without its time has it from its ways.
    Access.load({ { t = "b", id = "5,5,9,9", w = ";1,1,0NO10;2,1,0NC25" } })
    eq(Access.at["5,5,9,9"], 25)
    -- More rows than may be kept (a lower limit): those seen longest ago go.
    local most = Access.MOST
    Access.MOST = 1
    Access.load(rows)
    eq(Access.count, 1) eq(Access.value("0,0,10,10"), nil) eq(Access.value("1000,0,1010,10:b-1"), "closed")
    Access.MOST = most
    Access.reset()
    eq(Access.count, 0) eq(Access.value("1000,0,1010,10:b-1"), nil)
end)
test("access: the building let go is always the one seen longest ago, and finding it does not look at every one kept", function()
    local most = Access.MOST
    local function way(x) return { x = x, y = 0, z = 0, edge = "N", code = "C" } end
    -- Work counted by the Lua machine itself: instructions, in tens.
    local function cost(n)
        Access.reset()
        Access.MOST = n
        for i = 1, n do Access.see(tostring(i * 10) .. ",0," .. tostring(i * 10 + 5) .. ",5", { way(i * 10) }, i) end
        local count = 0
        debug.sethook(function() count = count + 1 end, "", 10)
        local _, let = Access.see("99990,0,99995,5", { way(99990) }, n + 1)
        debug.sethook()
        eq(let, "10,0,15,5", "the first seen goes")
        return count
    end
    -- (The count of instructions is the debugger's: plain Lua only; the rule below runs in both lanes.)
    if T.isPlain then
        local small, large = cost(20), cost(2000)
        -- A hundred times as many kept: a scan of them all would cost about a hundred times as much.
        assert(large < 3 * small, "with 2000 kept " .. large .. "0 instructions, with 20 " .. small .. "0")
    end
    -- Against the rule worked out by hand at every step: seen again, seen anew past the limit, and
    -- loaded, the one let go is the earliest seen (then the smallest id), whatever came before.
    Access.reset()
    Access.MOST = 50
    -- (The game's Lua has no math.random: a small generator, the same in both lanes.)
    local seed = 11
    local function random(low, high)
        seed = (seed * 1103515245 + 12345) % 2147483648
        return low + math.floor(seed / 65536) % (high - low + 1)
    end
    local at, now = {}, 0
    for step = 1, 2000 do
        if step % 7 == 0 then now = now + 1 end
        local k = random(1, 120)
        local id = tostring(k * 10) .. ",0," .. tostring(k * 10 + 5) .. ",5"
        local want = nil
        if not at[id] and Access.count >= Access.MOST then
            for other, t in pairs(at) do
                local w = want and at[want]
                if not want or t < w or (t == w and other < want) then want = other end
            end
        end
        local _, let = Access.see(id, { way(k * 10) }, now)
        eq(let, want, "step " .. step)
        if let then at[let] = nil end
        at[id] = math.max(at[id] or 0, math.floor(now * 10))
    end
    eq(Access.count, 50)
    -- Read back, then past a lower limit: the earliest go first, as before.
    local rows = Access.rows()
    Access.MOST = 10
    Access.load(rows)
    local left = {}
    for id in pairs(Access.byId) do left[#left + 1] = id end
    eq(#left, 10)
    table.sort(rows, function(a, b) if a.at ~= b.at then return a.at > b.at end return a.id > b.id end)
    for i = 1, 10 do eq(Access.byId[rows[i].id] ~= nil, true, "one of the ten seen last: " .. rows[i].id) end
    Access.MOST = most
    Access.reset()
end)
test("buildings near a point are found a bounded number of the map's grid entries a step, the same ones as in one go", function()
    local savedB, savedC = World.buildings, World.cells
    -- 900 small buildings 10 tiles apart in a 300 by 300 square: nine cells of 100 tiles.
    local list, cells = {}, {}
    for i = 0, 29 do
        for j = 0, 29 do
            local b = { index = #list + 1, id = "b" .. i .. "," .. j, x = i * 10, y = j * 10, x2 = i * 10 + 4, y2 = j * 10 + 4 }
            list[#list + 1] = b
            local key = math.floor(b.x / 100) .. "," .. math.floor(b.y / 100)
            cells[key] = cells[key] or {}
            table.insert(cells[key], b.index)
        end
    end
    -- Every read of a building counted.
    local reads = 0
    World.cells = cells
    World.buildings = setmetatable({}, { __index = function(_, k) reads = reads + 1 return list[k] end })
    local got = {}
    local step = World.nearJob(150, 150, 60, 25, function(b, d) got[#got + 1] = b.id .. "=" .. d end)
    local most, steps = 0, 0
    repeat
        reads = 0
        local done = step()
        steps = steps + 1
        if reads > most then most = reads end
    until done
    eq(most <= 25, true, "a step read " .. most) eq(steps > 4, true, "in several steps: " .. steps)
    -- By hand: a box within 60 tiles of (150, 150), as the distance from the point to the box.
    local want = {}
    for _, b in ipairs(list) do
        local dx, dy = math.max(b.x - 150, 0, 150 - b.x2), math.max(b.y - 150, 0, 150 - b.y2)
        local d = math.sqrt(dx * dx + dy * dy)
        if d <= 60 then want[#want + 1] = b.id .. "=" .. d end
    end
    table.sort(got) table.sort(want)
    eq(#got, #want) eq(table.concat(got, ";"), table.concat(want, ";"))
    local near = World.near(150, 150, 60)
    eq(#near, #want) eq(near[1].d, 0, "nearest first") eq(near[#near].d <= 60, true)
    World.buildings, World.cells = savedB, savedC
end)

-- Zombies the player saw (NAV-05) ----------------------------------------------------------------------
local Sightings = require "SecondNature/Map/Sightings"
test("frames of one encounter are one observation; a later encounter replaces it; places never seen are not known", function()
    Sightings.reset()
    -- Three zombies at once in one 32-tile square (cell 3,3 holds x and y from 96 to 127).
    eq(Sightings.see({ 100, 100, 110, 100, 120, 110 }, 10), 1) eq(Sightings.count, 1)
    -- The next quarter second, two of them still in sight: the same encounter, nothing new.
    eq(Sightings.see({ 100, 100, 110, 100 }, 10.05), 0) eq(Sightings.cells[3 * 100000 + 3].n, 3)
    -- Two more come into sight: the most seen at once counts, not the sum of the frames.
    eq(Sightings.see({ 100, 100, 110, 100, 120, 110, 121, 111, 122, 112 }, 10.1), 1) eq(Sightings.cells[3 * 100000 + 3].n, 5)
    -- Another square is another area.
    Sightings.see({ 500, 500 }, 10.1) eq(Sightings.count, 2)
    -- An hour later, one zombie: a new encounter (more than the quarter hour gap), the latest evidence.
    Sightings.see({ 100, 100 }, 11.2)
    eq(Sightings.cells[3 * 100000 + 3].n, 1) eq(Sightings.cells[3 * 100000 + 3].at, 11.2) eq(Sightings.count, 2)
    -- Where nothing was seen there is nothing: nil, not zero.
    eq(Sightings.risk(2000, 2000, 11.2, 48), nil)
    -- A hundred zombies are no more than 99 counted (a corrupt count cannot grow).
    local many = {}
    for i = 1, 200 do many[i] = 700 end
    Sightings.see(many, 12) eq(Sightings.cells[21 * 100000 + 21].n, 99)
    Sightings.reset()
end)
test("what was seen counts less as it ages, as exp(-age / life), and is let go once it counts for almost nothing", function()
    Sightings.reset()
    Sightings.see({ 100, 100, 110, 100, 120, 110 }, 100)
    -- Three at once is half of the six that count as certain; at once, no ageing.
    near(Sightings.risk(100, 100, 100, 48), 0.5, 1e-9)
    -- After one life, 1/e of that: 0.5 * 0.36788.
    near(Sightings.risk(100, 100, 148, 48), 0.5 * math.exp(-1), 1e-9)
    -- Six at once are certain danger, and never more than 1.
    Sightings.see({ 300, 300, 301, 300, 302, 300, 303, 300, 304, 300, 305, 300, 306, 300 }, 100)
    near(Sightings.risk(300, 300, 100, 48), 1, 1e-9)
    -- A longer life, slower ageing.
    near(Sightings.risk(100, 100, 148, 96), 0.5 * math.exp(-0.5), 1e-9)
    -- Counted: both still count after a day; pruned past 48 * ln 20 = 143.8 hours (weight under 0.05).
    local n, newest = Sightings.summary(124, 48) eq(n, 2) near(newest, 24, 1e-9)
    eq(Sightings.prune(200, 48), 0, "a hundred hours on, a sighting still counts for an eighth")
    eq(Sightings.prune(250, 48), 2) eq(Sightings.count, 0)
    n, newest = Sightings.summary(250, 48) eq(n, 0) eq(newest, nil)
    -- A clock that went back: the sighting is as fresh as now, never worth more than it was.
    Sightings.see({ 100, 100 }, 100)
    near(Sightings.risk(100, 100, 50, 48), 1 / 6, 1e-9)
    Sightings.reset()
end)
test("sightings are bounded: past the most kept the one seen longest ago is let go", function()
    Sightings.reset()
    local most = Sightings.MOST
    Sightings.MOST = 3
    for i = 1, 5 do Sightings.see({ i * 100, 0 }, i) end
    eq(Sightings.count, 3)
    local at = {}
    for _, c in pairs(Sightings.cells) do at[#at + 1] = c.at end
    table.sort(at)
    eq(table.concat(at, ","), "3,4,5", "the two seen first were let go")
    -- Loading more than the limit keeps the newest.
    local rows = Sightings.rows()
    rows[#rows + 1] = { t = "cell", cx = 50, cy = 50, n = 2, at = 9, from = 9 }
    Sightings.load(rows)
    eq(Sightings.count, 3) eq(Sightings.cells[50 * 100000 + 50] ~= nil, true) eq(Sightings.cells[9 * 100000], nil, "the oldest of those kept (x 300) went")
    Sightings.MOST = most
    Sightings.reset()
end)
test("sightings survive a save and load, and a damaged row is refused rather than guessed at", function()
    Sightings.reset()
    Sightings.see({ 100, 100, 101, 100 }, 7.5) Sightings.see({ 900, 40 }, 8)
    local rows = Json.decode(Json.encode(Sightings.rows()))
    Sightings.reset()
    Sightings.load(rows)
    eq(Sightings.count, 2) eq(Sightings.cells[3 * 100000 + 3].n, 2) eq(Sightings.cells[3 * 100000 + 3].at, 7.5)
    eq(Sightings.dirty, false, "what was just read is not to be written again")
    local good = { t = "cell", cx = 3, cy = 3, n = 2, at = 7.5, from = 7 }
    eq(Sightings.accept(good), good)
    for _, bad in ipairs({ { n = 0 }, { n = 100 }, { n = 1.5 }, { cx = -1 }, { cx = 1.5 }, { cy = "a" }, { at = 1 / 0 }, { at = 0 / 0 }, { from = 8 }, { t = "other" } }) do
        local row = { t = good.t, cx = good.cx, cy = good.cy, n = good.n, at = good.at, from = good.from }
        for k, v in pairs(bad) do row[k] = v end
        eq(Sightings.accept(row), nil)
    end
    Sightings.reset()
end)
test("the zombies each player sees come from the game's own list of what is in sight: live ones on the road's floor, a list a player; nothing while paused", function()
    local Game = require "SecondNature/Map/Game"
    local Body = require "SecondNature/Core/Body/Body"
    Sightings.reset()
    local savedAge, savedPaused, savedInstance = getGameTime, isGamePaused, instanceof
    local paused = false
    getGameTime = function() return { getWorldAgeHours = function() return 50 end } end
    isGamePaused = function() return paused end
    instanceof = function(o, cls) return type(o) == "table" and o.classes ~= nil and o.classes[cls] == true end
    local function zombie(x, y, z, state)
        state = state or {}
        return { classes = { IsoZombie = true }, getX = function() return x end, getY = function() return y end, getZ = function() return z end,
            isDead = function() return state.dead == true end, isFakeDead = function() return state.fake == true end }
    end
    local function player(num, seen)
        return { getPlayerNum = function() return num end, isLocalPlayer = function() return true end, getX = function() return 100 end, getY = function() return 100 end,
            getSpottedList = function() return { size = function() return #seen end, get = function(_, i) return seen[i + 1] end } end }
    end
    local ok, why = pcall(function()
        -- Player one: two live zombies on the ground in cell 3,3 (x and y 96 to 127), one dead, one playing dead, one on the floor above.
        local one = Body.of(player(0, { zombie(100, 100, 0), zombie(110.5, 100.5, 0.4), zombie(105, 105, 0, { dead = true }), zombie(106, 106, 0, { fake = true }), zombie(107, 107, 1) }))
        -- Player two, split screen, sees one zombie far off.
        local two = Body.of(player(1, { zombie(500, 500, 0) }))
        Game.sight(one)
        eq(Sightings.count, 1) eq(Sightings.cells[3 * 100000 + 3].n, 2, "the live ones on the ground floor only") eq(Sightings.cells[3 * 100000 + 3].at, 50)
        Game.sight(two)
        eq(Sightings.count, 2, "the other player's own list is another area") eq(Sightings.cells[15 * 100000 + 15].n, 1)
        -- Paused: nothing is read.
        Sightings.reset()
        paused = true
        Game.sight(one)
        eq(Sightings.count, 0)
        -- Nothing in sight: nothing noted.
        paused = false
        Game.sight(Body.of(player(2, {})))
        eq(Sightings.count, 0)
    end)
    getGameTime, isGamePaused, instanceof = savedAge, savedPaused, savedInstance
    Sightings.reset()
    if not ok then error(why, 0) end
end)
test("the quiet route goes by the map's danger and by what was seen, as two layers; a sighting moves the route, switching them off moves it back", function()
    town2() px, py, now, driving = 100, 60, 0, true
    Route.clear() Route.resetUndo()
    local env = { risk = Route.env.risk, sightings = Route.env.sightings, priorOn = Route.env.priorOn }
    Sightings.reset()
    local on = true
    Route.env.risk = function() return 0.1 end
    Route.env.priorOn = function() return on end
    Route.env.sightings = function()
        if Sightings.count == 0 then return nil end
        return function(x, y) return Sightings.risk(x, y, 100, 48) end, "s" .. Sightings.version
    end
    local function streets()
        local out = {}
        for _, r in ipairs(Route.legs[1].roads) do out[#out + 1] = r.street.name end
        return table.concat(out, ",")
    end
    Route.goTo({ name = "Goal", x = 300, y = 60 })
    Route.setObjective("quiet")
    -- The map says 0.1 everywhere: the shorter way, Main St (40 + 200 + 40 against 60 + 200 + 60).
    eq(streets(), "A St,Main St,B St")
    -- Six zombies seen at once in the squares that two of the four points along Main St fall in
    -- (x 166.7 is in the square 160-192, x 233.3 in 224-256, both at y 100): half of Main St's
    -- points are certain danger. Its risk goes from 0.1 to 1 - 0.9 * 0.5 = 0.55: 860 for the
    -- stretch, against 320 for Back St. Back St wins whatever the rest costs.
    local six = {}
    for i = 1, 6 do six[#six + 1], six[#six + 2] = 170, 100 end
    for i = 1, 6 do six[#six + 1], six[#six + 2] = 240, 100 end
    Sightings.see(six, 100)
    Route.calculate("sighted")
    eq(streets(), "A St,Back St,B St", "the route is worked out again from the new evidence")
    -- The layers are separate: the map's own danger switched off leaves the sightings alone.
    on = false
    Route.calculate("map off")
    eq(streets(), "A St,Back St,B St", "the sightings alone still send it round")
    -- Sightings not used (the setting off, nothing to go by): the map's danger alone, as before.
    local saved = Route.env.sightings
    Route.env.sightings = function() return nil end
    on = true
    Route.calculate("sightings off")
    eq(streets(), "A St,Main St,B St", "without the evidence the shorter way")
    -- Both off: nothing to go by, so the shortest way (never a made-up danger).
    on = false
    Route.calculate("both off")
    eq(streets(), "A St,Main St,B St")
    -- Evidence aged away counts for nothing: the route is back on Main St.
    on = true
    Route.env.sightings = function()
        return function(x, y) return Sightings.risk(x, y, 100 + 48 * 6, 48) end, "aged"
    end
    Route.calculate("aged")
    eq(streets(), "A St,Main St,B St")
    Route.env.sightings = saved
    Route.env.risk, Route.env.sightings, Route.env.priorOn = env.risk, env.sightings, env.priorOn
    Sightings.reset()
    Route.setObjective("fast")
    Route.clear() Route.resetUndo()
end)


-- The access look as Game starts it: it is a routine of the work scheduler (its end is not logged each time it comes round, as
-- work done once is), and when it comes round again.
do
    local Game = require "SecondNature/Map/Game"
    local Watch = require "SecondNature/Map/Watch"
    local Files = require "SecondNature/Map/Files"
    local saved = { waysJob = Watch.waysJob, ready = World.ready, clock = getTimestampMs, queue = Work.queue, front = Work.front,
        loaded = Game.loaded, save = Game.save, load = Game.load, age = getGameTime }
    local clock = 0
    local function setUp()
        getTimestampMs = function() clock = clock + 0.25 return clock end
        getGameTime = function() return { getWorldAgeHours = function() return 100 end } end
        Work.queue, Work.front, World.ready = {}, {}, true
        Watch.waysJob = function() return function() return true end end
    end
    local function tearDown()
        Watch.waysJob, World.ready, getTimestampMs, Work.queue, Work.front = saved.waysJob, saved.ready, saved.clock, saved.queue, saved.front
        Game.loaded, Game.save, Game.load, getGameTime = saved.loaded, saved.save, saved.load, saved.age
    end
    local character = { getX = function() return 500.5 end, getY = function() return 700.5 end, isDead = function() return false end,
        getPlayerNum = function() return 0 end, isLocalPlayer = function() return true end }
    -- How many lines the scheduler wrote for a job that ended (it logs the end of work done once, not of a routine).
    local function ended(name)
        return #Log.module("work"):recent(1000, " job=" .. name .. " ")
    end
    local function run() for _ = 1, 20 do Work.tick(3, 3) end end
    test("a look at the ways in that comes round every few seconds is a routine, not logged at its end; work done once is", function()
        setUp()
        Game.lookAtWays(Body.of(character), 1000)
        eq(Work.busy("access"), true, "looked at")
        run()
        eq(Work.busy("access"), false, "and done")
        eq(ended("access"), 0)
        -- The periodic save, as the tick asks for it: the files made from what the memory found, then the memory.
        local dirty = Others.dirty
        Game.loaded, Others.dirty = true, true
        eq(Files.ready(), true, "a world to save into")
        Game.saveSoon()
        eq(Work.busy("map.derivedSave"), true, "the round of the files began")
        run()
        eq(Work.busy("map.derivedSave"), false) eq(Work.busy("map.save"), false, "and the memory's save ended too")
        eq(ended("map.derivedSave"), 0) eq(ended("map.save"), 0)
        Others.dirty = dirty
        Work.add("once", function() return true end, nil, nil)
        run()
        eq(ended("once"), 1)
        tearDown()
    end)
    test("starting over looks at the ways in again at once, not when the old look's time is up", function()
        setUp()
        Game.lookAtWays(Body.of(character), 50000)
        run()
        -- A second later, in the same place: not yet (AGAIN_MS, AGAIN_TILES).
        Game.lookAtWays(Body.of(character), 51000)
        eq(Work.busy("access"), false, "the timer holds")
        Game.loaded = true
        Game.save, Game.load = function() end, function() end
        eq(Game.startOver(), true)
        run()
        Game.lookAtWays(Body.of(character), 52000)
        eq(Work.busy("access"), true, "the new history is looked at")
        run()
        tearDown()
    end)
end

test("a saved sighting stamped exactly at the saved-data limit is not accepted", function()
    local Sightings = require "SecondNature/Map/Sightings"
    eq(Sightings.accept({ t = "cell", cx = 1, cy = 1, n = 1, at = 1e12, from = 0 }), nil, "a stamp at 1e12")
    eq(Sightings.accept({ t = "cell", cx = 1, cy = 1, n = 1, at = 999999999999, from = 0 }) ~= nil, true, "one just inside")
end)

T.finish()
