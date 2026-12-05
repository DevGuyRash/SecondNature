-- Runtime/Clock: expected values are worked by hand from the contract (milliseconds, a 250 ms frame cap, zero while paused).
local S = (loadTest and loadTest("core/support.lua")) or assert(loadfile("tests/core/support.lua"))()
local game = S.clock(1000000)
local Clock = S.fresh "SecondNature/Core/Runtime/Clock"

-- now: the first read starts at zero; frames add what really passed; asking twice in a frame adds nothing.
S.eq(Clock.now(), 0, "first read")
game.ms = game.ms + 16
S.eq(Clock.now(), 16, "one frame")
S.eq(Clock.now(), 16, "same frame twice")
game.ms = game.ms + 100
S.eq(Clock.now(), 116, "a longer frame")

-- A stall counts as one capped frame, not the whole stall.
game.ms = game.ms + 5000
S.eq(Clock.now(), 116 + 250, "capped at 250")

-- Paused time does not count, and the frame after resuming counts only itself.
game.paused = true
game.ms = game.ms + 40
S.eq(Clock.now(), 366, "paused frame adds nothing")
game.paused = false
game.ms = game.ms + 20
S.eq(Clock.now(), 386, "first frame after resume")

-- A wall clock that goes backwards (another session) adds nothing and does not go negative.
game.ms = game.ms - 500
S.eq(Clock.now(), 386, "clock went back")
game.ms = game.ms + 10
S.eq(Clock.now(), 396, "and counts on from there")

-- wall: seconds and whole milliseconds, ignoring pause.
game.paused = true
game.ms = 1234567
S.eq(Clock.wall(), 1234.567, "wall seconds")
S.eq(Clock.wallMs(), 1234567, "wall milliseconds")
game.paused = false

-- every: due at once, then once per period of Clock.now time; paused time does not bring it due.
local t = Clock.every(1000)
S.check(t:due(), "due at once")
S.check(not t:due(), "not due again in the same moment")
game.ms = game.ms + 250
Clock.now()
game.ms = game.ms + 250
Clock.now()
S.check(not t:due(), "500 ms is not a period of 1000")
game.paused = true
game.ms = game.ms + 5000
Clock.now()
S.check(not t:due(), "paused time does not count toward a period")
game.paused = false
game.ms = game.ms + 250; Clock.now()
S.check(not t:due(), "750 ms of play, still waiting")
game.ms = game.ms + 250
Clock.now()
S.check(t:due(), "1000 ms of play: due")
S.check(not t:due(), "and waits again")
t:reset()
game.ms = game.ms + 250
Clock.now()
S.check(not t:due(), "reset restarts the wait")

-- every on the wall clock counts through a pause.
local w = Clock.every(2000, true)
S.check(w:due(), "wall timer due at once")
game.paused = true
game.ms = game.ms + 1999
S.check(not w:due(), "1999 ms of wall time")
game.ms = game.ms + 1
S.check(w:due(), "2000 ms of wall time, paused or not")
game.ms = game.ms - 10000
S.check(w:due(), "a clock that went back starts the wait again")

-- No game clock at all (outside the game): zero, never an error.
getTimestampMs, isGamePaused = nil, nil
local bare = S.fresh "SecondNature/Core/Runtime/Clock"
S.eq(bare.now(), 0, "no clock: now")
S.eq(bare.wall(), 0, "no clock: wall")
print("PASS runtime/clock")
