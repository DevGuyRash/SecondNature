-- Runtime/Clock: expected values are worked by hand from the contract (milliseconds, a 250 ms frame cap, zero while
-- paused, advanced only by the per-frame tick).
local S = (loadTest and loadTest("core/support.lua")) or assert(loadfile("tests/core/support.lua"))()
local game = S.clock(1000000)
local Clock = S.fresh "SecondNature/Core/Runtime/Clock"

-- The clock moves on the tick only: reading changes nothing.
Clock.tick()
S.eq(Clock.now(), 0, "first tick starts at zero")
game.ms = game.ms + 16
S.eq(Clock.now(), 0, "reading does not advance")
Clock.tick()
S.eq(Clock.now(), 16, "one frame")
game.ms = game.ms + 100
Clock.tick()
S.eq(Clock.now(), 116, "a longer frame")
game.ms = game.ms + 5000
Clock.tick()
S.eq(Clock.now(), 116 + 250, "a stall counts as one capped frame")
game.paused = true
game.ms = game.ms + 40
Clock.tick()
S.eq(Clock.now(), 366, "a paused frame adds nothing")
game.paused = false
game.ms = game.ms + 20
Clock.tick()
S.eq(Clock.now(), 386, "first frame after resume")
game.ms = game.ms - 500
Clock.tick()
S.eq(Clock.now(), 386, "a clock that went back adds nothing")
game.ms = game.ms + 10
Clock.tick()
S.eq(Clock.now(), 396, "and counts on from there")

-- wallMs ignores pause.
game.paused = true
game.ms = 1234567
S.eq(Clock.wallMs(), 1234567, "wall milliseconds")
game.paused = false

-- every: due at once, then once per period of counted time.
local t = Clock.every(1000)
S.check(t:due(), "due at once")
S.check(not t:due(), "not due again in the same moment")
local function frames(n, ms) for _ = 1, n do game.ms = game.ms + ms; Clock.tick() end end
frames(2, 250)
S.check(not t:due(), "500 ms is not a period of 1000")
game.paused = true
frames(1, 5000)
S.check(not t:due(), "paused time does not count")
game.paused = false
frames(1, 250)
S.check(not t:due(), "750 ms of play, still waiting")
frames(1, 250)
S.check(t:due(), "1000 ms of play: due")
S.check(not t:due(), "and waits again")
t:reset()
frames(1, 250)
S.check(not t:due(), "reset restarts the wait")

-- A timer polled far less often than once a frame is still due on time: 2 s of play between polls, 1 s period.
local slow = Clock.every(1000)
S.check(slow:due(), "slow timer due at once")
local dueAt = 0
for poll = 1, 4 do
    frames(8, 250)     -- 2000 ms of 250 ms frames between polls
    if slow:due() then dueAt = dueAt + 1 end
end
S.eq(dueAt, 4, "due at every poll: no time is lost between polls")

-- No game clock at all (outside the game): zero, never an error.
getTimestampMs, isGamePaused = nil, nil
local bare = S.fresh "SecondNature/Core/Runtime/Clock"
bare.tick()
bare.tick()
S.eq(bare.now(), 0, "no clock: now")
S.eq(bare.wallMs(), 0, "no clock: wall")
S.pass("runtime/clock")
