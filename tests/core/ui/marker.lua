-- UI/Marker against doubles of the game's world markers (zombie.iso.WorldMarkers: addPlayerHomingPoint,
-- removePlayerHomingPoint, addGridSquareMarker, removeGridSquareMarker, a marker's own remove) and of a world object's
-- outline highlight (IsoObject.setOutlineHighlight / setOutlineHighlightCol, per player number). Expected values are the
-- arguments those game calls take, and the one-at-a-time, arrival and expiry rules of the former Logistics' former "show me" (20 s, 5 s of
-- outline after arriving) and ZedWatch's ground markers.
local S = (loadTest and loadTest("core/support.lua")) or assert(loadfile("tests/core/support.lua"))()
local eq, check = S.eq, S.check
S.game()
local clock = S.clock(100000)
local events = S.events({ "OnPlayerDeath", "OnGameStart", "OnTick" })
S.fresh "SecondNature/Core/Runtime/Log"
S.fresh "SecondNature/Core/Runtime/Hooks"
S.fresh "SecondNature/Core/UI/Theme"
S.fresh "SecondNature/Core/Body/Body"

-- The game's markers.
local world
local function newWorld()
    world = { homing = {}, squares = {}, fail = nil }
    local api = {}
    function api:addPlayerHomingPoint(player, x, y, r, g, b, a)
        if world.fail then error("no markers in this build") end
        local point = { player = player, x = x, y = y, r = r, g = g, b = b, a = a, live = true }
        function point:remove() self.live = false end
        world.homing[#world.homing + 1] = point
        return point
    end
    function api:removePlayerHomingPoint(player, point)
        if not point.live or point.player ~= player then return false end
        point.live = false
        return true
    end
    function api:addGridSquareMarker(square, r, g, b, fill, radius)
        if world.fail then error("no markers in this build") end
        local marker = { square = square, r = r, g = g, b = b, fill = fill, radius = radius, live = true }
        function marker:remove() self.live = false end
        world.squares[#world.squares + 1] = marker
        return marker
    end
    function api:removeGridSquareMarker(marker)
        if not marker.live then return false end
        marker.live = false
        return true
    end
    function getWorldMarkers() return api end
end
newWorld()

local at = {}
local function survivor(num)
    local square = { getX = function() return at[num].x end, getY = function() return at[num].y end, getZ = function() return at[num].z end }
    local s = { num = num }
    function s:getPlayerNum() return self.num end
    function s:isLocalPlayer() return true end
    function s:getCurrentSquare() return square end
    return s
end
local players
local function reset()
    newWorld()
    at = { [0] = { x = 0, y = 0, z = 0 }, [1] = { x = 50, y = 50, z = 0 } }
    players = { [0] = survivor(0), [1] = survivor(1) }
    clock.ms = clock.ms + 100000
    package.loaded["SecondNature/Core/UI/Marker"] = nil
end
function getSpecificPlayer(num) return players[num] end

local function object()
    local o = { outline = {} }
    function o:setOutlineHighlight(num, on) self.outline[num] = on end
    function o:setOutlineHighlightCol(num, r, g, b, a) self.color = { num = num, r = r, g = g, b = b, a = a } end
    return o
end

local Marker
local passed = 0
local function test(name, run)
    reset()
    Marker = require "SecondNature/Core/UI/Marker"
    run()
    passed = passed + 1
    S.pass(name)
end

test("nothing happens at load: no event is subscribed and no marker made", function()
    eq(events.count("OnTick"), 0, "no tick handler")
    eq(events.count("OnPlayerDeath"), 0, "no death handler")
    eq(#world.homing + #world.squares, 0, "no marker")
end)

test("a homing arrow is the game's player homing point, in the colour given, and goes when removed", function()
    local marker = Marker.homing(players[0], 12, 30, { color = { r = 0.2, g = 0.4, b = 0.6 } })
    check(marker, "made")
    local point = world.homing[1]
    check(point.player == players[0] and point.x == 12 and point.y == 30, "for that player, at the place")
    check(point.r == 0.2 and point.g == 0.4 and point.b == 0.6 and point.a == 1, "in that colour, opaque")
    eq(marker.kind, "homing", "kind")
    eq(marker.raw, point, "the game's own marker is kept")
    check(Marker.remove(marker), "removed")
    check(not point.live, "the game's point is gone")
    check(not Marker.remove(marker), "removing it again says it was not there")
    eq(#Marker.list(players[0]), 0, "and the record is empty")
end)

test("without a colour a marker takes the palette's accent", function()
    local accent = require("SecondNature/Core/UI/Theme").colors.accent
    Marker.homing(players[0], 1, 2)
    local point = world.homing[1]
    check(point.r == accent.r and point.g == accent.g and point.b == accent.b, "the accent")
end)

test("a square marker is the game's grid-square marker: filled, 0.6 tiles unless told, and removed by the game's call", function()
    local square = { name = "square" }
    local marker = Marker.square(players[0], square, { color = { r = 0.9, g = 0.75, b = 0.2 } })
    local ring = world.squares[1]
    check(ring.square == square and ring.r == 0.9 and ring.g == 0.75 and ring.b == 0.2, "on the square, in the colour")
    check(ring.fill == true and ring.radius == 0.6, "filled, 0.6 tiles")
    Marker.square(players[0], square, { radius = 1.5 })
    eq(world.squares[2].radius, 1.5, "a radius of its own")
    check(Marker.remove(marker), "removed")
    check(not ring.live, "the game's marker is gone")
end)

test("an outline is the game's per-player highlight of a world object, set back off on removal", function()
    local crate = object()
    local marker = Marker.outline(players[1], crate, { color = { r = 1, g = 0, b = 0 } })
    check(marker, "made")
    eq(crate.outline[1], true, "on for player 1")
    eq(crate.outline[0], nil, "and for nobody else")
    check(crate.color.num == 1 and crate.color.r == 1 and crate.color.g == 0 and crate.color.a == 1, "in its colour")
    check(Marker.remove(marker), "removed")
    eq(crate.outline[1], false, "off again")
    eq(Marker.outline(players[0], {}, {}), nil, "an object that cannot be outlined is no marker")
    local other = object()
    function instanceof(o, class) return class == "IsoPlayer" and o == other end
    eq(Marker.outline(players[0], other, {}), nil, "a player is never outlined")
    instanceof = nil
end)

test("each character's markers are its own: clearing one leaves the other's", function()
    local a1 = Marker.homing(players[0], 1, 1, { tag = "loot" })
    local a2 = Marker.square(players[0], {}, { tag = "drops" })
    local b1 = Marker.homing(players[1], 60, 60, { tag = "loot" })
    eq(#Marker.list(players[0]), 2, "two for player 0")
    eq(#Marker.list(players[1]), 1, "one for player 1")
    eq(#Marker.list(players[0], "loot"), 1, "by tag")
    eq(Marker.clear(players[0], "loot"), 1, "one removed by tag")
    check(not a1.raw.live and a2.raw.live and b1.raw.live, "only that one went")
    eq(Marker.clear(players[0]), 1, "the rest of player 0's")
    check(not a2.raw.live and b1.raw.live, "player 1's marker stays")
    eq(#Marker.list(players[1]), 1, "still listed")
end)

test("a marker with a life ends when it is up, and a clock that went back ends it too", function()
    local a = Marker.homing(players[0], 1, 1, { ms = 3000 })
    local b = Marker.homing(players[0], 2, 2)
    clock.ms = clock.ms + 2999
    Marker.tick()
    check(a.raw.live, "still there just before its time")
    clock.ms = clock.ms + 1
    Marker.tick()
    check(not a.raw.live and b.raw.live, "gone at its time; one with no life stays")
    local c = Marker.square(players[0], {}, { ms = 5000 })
    clock.ms = clock.ms - 10
    Marker.tick()
    check(not c.raw.live, "the clock went back: not kept")
end)

test("a character who is no longer in its slot loses its markers", function()
    local marker = Marker.homing(players[1], 5, 5)
    players[1] = survivor(1)
    Marker.tick()
    check(not marker.raw.live, "the slot has another survivor")
end)

test("show me marks the way, outlines the thing, and stops on arrival, after a while, one at a time", function()
    local crate = object()
    check(Marker.show(players[0], { point = { x = 12, y = 0, z = 1 }, object = crate }), "shown")
    local arrow = world.homing[1]
    check(arrow.x == 12 and arrow.y == 0 and crate.outline[0] == true, "an arrow and an outline")
    Marker.tick()
    check(arrow.live, "not there yet (another floor)")
    at[0] = { x = 11, y = 0, z = 0 }
    Marker.tick()
    check(arrow.live, "within a tile but on the floor below: not arrived")
    at[0].z = 1
    Marker.tick()
    check(not arrow.live and crate.outline[0] == true, "arrived: the arrow goes, the outline stays a moment")
    clock.ms = clock.ms + 4999
    Marker.tick()
    eq(crate.outline[0], true, "just before five seconds")
    clock.ms = clock.ms + 1
    Marker.tick()
    eq(crate.outline[0], false, "after five seconds the outline goes")
    -- One at a time: a new one takes the place of the last.
    at[0] = { x = 0, y = 0, z = 0 }
    Marker.show(players[0], { point = { x = 12, y = 0, z = 0 } })
    Marker.show(players[0], { point = { x = 20, y = 0, z = 0 } })
    check(not world.homing[2].live and world.homing[3].live, "the first one went when the second came")
    clock.ms = clock.ms + 20000
    Marker.tick()
    check(not world.homing[3].live, "after twenty seconds it goes")
    -- Another character's show is its own.
    Marker.show(players[0], { point = { x = 3, y = 3, z = 0 } })
    Marker.show(players[1], { point = { x = 4, y = 4, z = 0 } })
    check(world.homing[4].live and world.homing[5].live, "two characters, two shows")
    check(not Marker.show(players[0], { point = { x = "far" } }), "a place that is not a place shows nothing")
    check(not world.homing[4].live, "and the character's earlier show was still replaced")
end)

test("a game that has no such marker leaves no marker and raises nothing", function()
    world.fail = true
    eq(Marker.homing(players[0], 1, 1), nil, "no homing point")
    eq(Marker.square(players[0], {}), nil, "no square marker")
    check(not Marker.show(players[0], { point = { x = 1, y = 1, z = 0 } }), "no show")
    eq(Marker.homing(nil, 1, 1), nil, "no character")
    eq(Marker.clear(nil), 0, "nothing to clear for no character")
end)

test("a character keeps at most 64 markers: past that the oldest goes", function()
    local first = Marker.homing(players[0], 0, 0)
    for i = 1, 64 do Marker.homing(players[0], i, i) end
    eq(#Marker.list(players[0]), 64, "64 kept")
    check(not first.raw.live, "the oldest was taken out of the game too")
end)

test("install ticks about four times a second, clears a character who died, and forgets markers at a new world", function()
    check(Marker.install(), "installed")
    check(Marker.install(), "and again, harmlessly")
    eq(events.count("OnTick"), 1, "one tick handler")
    local timed = Marker.homing(players[0], 1, 1, { ms = 1000 })
    events.fire("OnTick")
    check(timed.raw.live, "not yet due")
    clock.ms = clock.ms + 1000
    events.fire("OnTick")
    check(not timed.raw.live, "the tick ended it")
    local mine = Marker.square(players[0], {})
    local theirs = Marker.square(players[1], {})
    events.fire("OnPlayerDeath", players[0])
    check(not mine.raw.live and theirs.raw.live, "the dead survivor's markers go, the other's stay")
    events.fire("OnGameStart")
    eq(#Marker.list(players[1]), 0, "a new world: the record is dropped")
end)

test("a character the record cannot hold a marker for gets no game marker at all", function()
    local nobody = { getPlayerNum = function() return nil end, isLocalPlayer = function() return true end }
    eq(Marker.square(nobody, {}, {}), nil, "no square marker")
    eq(Marker.homing(nobody, 1, 1), nil, "no homing point")
    eq(#world.squares + #world.homing, 0, "and nothing was made in the game to be left behind")
    local crate = object()
    eq(Marker.outline(nobody, crate, {}), nil, "no outline")
    eq(crate.outline[0], nil, "nothing switched on")
end)

test("an outline whose colour cannot be set is not left switched on", function()
    local crate = object()
    function crate:setOutlineHighlightCol() error("no colour") end
    eq(Marker.outline(players[0], crate, {}), nil, "no marker")
    check(crate.outline[0] ~= true, "and the highlight is not on")
end)

test("an outline shared by two records stays on until the last one is removed", function()
    local crate = object()
    local first = Marker.outline(players[0], crate, { tag = "a" })
    local second = Marker.outline(players[0], crate, { tag = "b" })
    Marker.remove(first)
    eq(crate.outline[0], true, "one record left: still highlighted")
    Marker.remove(second)
    eq(crate.outline[0], false, "the last one gone: off")
    -- Another player's highlight of the same object is its own.
    local mine, theirs = Marker.outline(players[0], crate, {}), Marker.outline(players[1], crate, {})
    Marker.remove(mine)
    check(crate.outline[0] == false and crate.outline[1] == true, "player 1's stays on")
    Marker.remove(theirs)
end)

test("the tick keeps running after failures, so a marker still ends at its time", function()
    Marker.install()
    local timed = Marker.homing(players[0], 1, 1, { ms = 1000 })
    local real = getSpecificPlayer
    function getSpecificPlayer() error("the game is not ready") end
    for _ = 1, 12 do
        clock.ms = clock.ms + 300
        events.fire("OnTick")
    end
    getSpecificPlayer = real
    clock.ms = clock.ms + 300
    events.fire("OnTick")
    check(not timed.raw.live, "ended: the handler never rested")
end)

S.pass(passed .. " marker cases")
