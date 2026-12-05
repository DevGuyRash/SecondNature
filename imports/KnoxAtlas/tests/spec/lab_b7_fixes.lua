-- A defect found by game test batch 7 (tools/trace.py row TEL-02): a leg driven with the game paused for a while was not
-- timed at all. Game.timeLegs left the paused time out of the active clock but also gave the leg up because
-- getGameSpeed() is 0 while paused (it is 0 for a pause, 1 at normal speed and above 1 when sped up, read in the game), so the
-- clock's rule for pauses never counted for a leg. Expected values are written out by hand here, never taken from the code:
--   a leg of 100 tiles at a pace of 10 tiles a second is expected to take 10 s; ticks come every 250 ms; the car drives 10 s,
--   the game is paused for 20 s, it drives 5 s more and the leg ends on the next tick (its 250 ms count): the active clock reads
--   15.25 s and the leg took 1.525 times as long as expected, so the trip's sample is log(15.25 / 10) = 0.421994. Without a pause
--   a leg of 8 s and its closing tick is 8.25 s: log(8.25 / 10) = -0.192372. With the game sped up for part of the leg it is not timed.
--   lua5.1 tests/run.lua [path to the game's media folder] lab_b7_fixes
package.path = "tests/?.lua;" .. package.path
local T = require "lib"
local test, eq, near = T.test, T.eq, T.near

local Route = require "KnoxAtlas/Route"
local Trip = require "KnoxAtlas/Trip"
local Travel = require "KnoxAtlas/Travel"
local Log = T.quietLog()

local files, resetId, worldName = {}, "7", "Test"
T.installGame({ files = function() return files end, resetId = function() return resetId end, worldName = function() return worldName end })
T.installFonts()
local Game = T.loadKeepingEnv("KnoxAtlas/Game")
-- Game set Route.env and Trip.env of its own; the legs are timed against the pace and the player's vehicle only.
Route.env = { position = function() return 0, 0 end, driving = function() return true end }

local paused, speed = false, 1
isGamePaused = function() return paused end
getGameSpeed = function() return speed end

-- One trip of one stop 100 tiles ahead, driven in a car, from the first tick.
local function begin()
    Route.pace.drive, Route.pace.prior = 10, 0
    Travel.reset()
    Travel.pending = nil
    Game.activeMs = 0
    local stop = { id = 1, name = "Far end", x = 100, y = 0 }
    Route.plan = { trip = "t1", stops = { stop }, active = true, vias = {}, avoid = {} }
    Route.legs = {}
    Trip.view = { stop = stop, remaining = 100 }
    return stop, { getVehicle = function() return {} end }
end

-- Calls timeLegs every 250 ms from `from` to `to` (milliseconds on the real clock) and returns the last time.
local function tick(player, from, to)
    for t = from, to, 250 do Game.timeLegs(player, t) end
    return to
end

test("a leg with a pause in it is timed by the active clock: 10 s driven, 20 s paused, 5 s driven (and the closing tick)", function()
    local stop, player = begin()
    tick(player, 0, 10000)
    paused, speed = true, 0
    tick(player, 10250, 30000)
    eq(Game.activeMs, 10000, "the active clock did not move over the pause")
    paused, speed = false, 1
    tick(player, 30250, 35000)
    eq(Game.activeMs, 15000, "10 s and 5 s")
    -- The stop is reached and there is no stop to follow: the leg is over and the trip with it.
    stop.done = true
    Trip.view = nil
    Game.timeLegs(player, 35250)
    eq(Travel.eta ~= nil and Travel.eta.n, 1, "one trip is a sample")
    near(Travel.eta.mean, math.log(15.25 / 10), 1e-9, "10 s and 5 s driven and the closing tick: log(15.25 / 10) = 0.421994")
end)

test("a leg driven with the game sped up is not timed, a pause or not", function()
    local stop, player = begin()
    tick(player, 0, 5000)
    speed = 2
    tick(player, 5250, 6000)
    speed = 1
    tick(player, 6250, 10000)
    stop.done = true
    Trip.view = nil
    Game.timeLegs(player, 10250)
    eq(Travel.eta, nil, "no sample from a leg driven faster than the game's normal speed")
end)

test("a leg driven at normal speed with no pause is timed as before", function()
    local stop, player = begin()
    tick(player, 0, 8000)
    stop.done = true
    Trip.view = nil
    Game.timeLegs(player, 8250)
    eq(Travel.eta ~= nil and Travel.eta.n, 1)
    near(Travel.eta.mean, math.log(8.25 / 10), 1e-9, "8 s and the closing tick: log(8.25 / 10) = -0.192372")
end)

isGamePaused, getGameSpeed = nil, nil
T.finish()
