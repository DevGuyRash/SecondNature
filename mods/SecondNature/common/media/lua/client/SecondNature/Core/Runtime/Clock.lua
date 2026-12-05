-- Time for deadlines and timers, one place for all of it.
--   Clock.now()     real milliseconds that stop while the game is paused and cap a long frame, so a
--                   deadline is not used up by a pause or a stall
--   Clock.wall()    wall-clock seconds, for the few places that must ignore pauses
--   Clock.wallMs()  the same in whole milliseconds (what a step is bounded by)
--   Clock.every(ms[, wall])  a due-check: `t:due()` is true once every `ms` (the first call is due at once);
--                   `t:reset()` starts the wait again from now
-- Built from LootBox's Clock, Defense's wall clock and KnoxAtlas's tick clock. No game call is made at load.
local Clock = {}

-- A frame longer than this counts as this much (a stall, a load, a breakpoint).
local FRAME_CAP_MS = 250
local last, total = nil, 0

local function stamp() return getTimestampMs and getTimestampMs() or 0 end

function Clock.wallMs() return stamp() end

function Clock.wall() return stamp() / 1000 end

function Clock.now()
    local at = stamp()
    if at == last then return total end
    local passed = last and not (isGamePaused and isGamePaused()) and at - last or 0
    total = total + math.max(0, math.min(FRAME_CAP_MS, passed))
    last = at
    return total
end

local Timer = {}
Timer.__index = Timer

function Timer:due()
    local at = self.wall and stamp() or Clock.now()
    -- A clock that went back (a new session, a test) starts the wait again rather than waiting for ever.
    if self.at == nil or at < self.at or at - self.at >= self.ms then
        self.at = at
        return true
    end
    return false
end

function Timer:reset()
    self.at = self.wall and stamp() or Clock.now()
end

function Clock.every(ms, wall)
    return setmetatable({ ms = ms, wall = wall == true, at = nil }, Timer)
end

return Clock
