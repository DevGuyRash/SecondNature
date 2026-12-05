-- Time for deadlines and timers, one place for all of it.
--   Clock.tick()    called once a frame by the runtime (Features.boot subscribes it to OnTickEvenPaused); it adds
--                   the real milliseconds since the last tick, nothing while the game is paused, at most 250 for
--                   one long frame. Reading never advances the clock, so a slow reader loses no time.
--   Clock.now()     the milliseconds counted so far
--   Clock.wallMs()  wall-clock whole milliseconds, for what bounds a step and for the few things that must ignore pauses
--   Clock.every(ms) a due-check: `t:due()` is true once every `ms` of Clock.now (the first call is due at once);
--                   `t:reset()` starts the wait again from now
-- Built from LootBox's Clock and KnoxAtlas's tick clock. No game call is made at load.
local Clock = {}

-- A frame longer than this counts as this much (a stall, a load, a breakpoint).
local FRAME_CAP_MS = 250
local last, total = nil, 0

local function stamp() return getTimestampMs and getTimestampMs() or 0 end

function Clock.wallMs() return stamp() end

function Clock.tick()
    local at = stamp()
    local passed = last and not (isGamePaused and isGamePaused()) and at - last or 0
    total = total + math.max(0, math.min(FRAME_CAP_MS, passed))
    last = at
end

function Clock.now() return total end

local Timer = {}
Timer.__index = Timer

function Timer:due()
    local at = Clock.now()
    if self.at == nil or at < self.at or at - self.at >= self.ms then
        self.at = at
        return true
    end
    return false
end

function Timer:reset() self.at = Clock.now() end

function Clock.every(ms)
    return setmetatable({ ms = ms, at = nil }, Timer)
end

return Clock
