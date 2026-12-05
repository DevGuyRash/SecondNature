-- The time Defense may take of one frame (issue 264: the former planner took a whole plan in one frame, up to 3 s). Every
-- planning path runs as a coroutine that puts itself down when its slice is spent and is taken up again next frame; between
-- slices the survivor keeps its last plan, or the cheap reflex (Fight.reflex, Tactics.reflex).
--   Budget.slice(frameMs, urgent)  the milliseconds one slice may take: a share of the smoothed frame time, never less than
--                                  MIN_MS nor more than MAX_MS (an urgent plan, one the survivor cannot wait for, takes the
--                                  larger share, and still never past the cap)
--   Budget.pauser(state)           the function a plan calls between its stages: it yields once `state.budget` ms have gone
--                                  since `state.t0` (the planner puts the plan down at its pause points, so a slice can run a
--                                  little over where a stage between two points is long: the arena test measures how much)
--   Budget.now()                   wall-clock milliseconds, the clock all of it reads
-- Time is Clock.wallMs. Nothing runs at load.
local Clock = require "SecondNature/Core/Runtime/Clock"

local Budget = {}

Budget.SHARE = 0.25     -- of a frame, for an ordinary plan
Budget.URGENT_SHARE = 0.6
Budget.URGENT_MAX_MS = 10   -- the cap for a plan the survivor cannot wait for (contact within a few seconds, or no plan yet): still a fraction of a stalled frame
Budget.MIN_MS = 1.5
Budget.MAX_MS = 5       -- the cap on one slice, whatever the frame: a hitch under 6 ms is under a frame at 144 Hz
Budget.FRAME_MS = 16    -- a frame time not yet measured
Budget.RESERVE_MS = 1.2    -- of the allowance, kept back for what the frame does that cannot be put down (close combat's frame, the gait, the path)
Budget.GRANULARITY_MS = 2  -- how far a slice may run past its budget: one pause granule, the longest stretch between two of the planner's pause points

function Budget.now() return Clock.wallMs() end

function Budget.slice(frameMs, urgent)
    local share = urgent and Budget.URGENT_SHARE or Budget.SHARE
    return math.max(Budget.MIN_MS, math.min(urgent and Budget.URGENT_MAX_MS or Budget.MAX_MS, (frameMs or Budget.FRAME_MS) * share))
end

-- `state` is the plan's record (`t0`, `budget`), set by the planner's driver for each slice.
-- One deadline for the whole frame (what every Defense call of a frame draws on: the picture's think, the plan's slice, the
-- weapon search, the chores): `Budget.begin` at the top of a controller's update sets it from the smoothed frame time,
-- `Budget.left()` is what remains, `Budget.over()` is whether it has passed (what a heavy loop with no yield of its own polls).
--   Budget.begin(frameMs, urgent)  start the frame's allowance (the slice for an ordinary plan, the larger for an urgent one)
--   Budget.urgent(frameMs)         widen the allowance to the urgent share (a plan asked for in a hurry)
--   Budget.left()                  ms left of the frame's allowance (the cap, before any frame has begun)
--   Budget.over()                  whether it is spent
local frame = { began = nil, endAt = nil }

function Budget.begin(frameMs, urgent)
    local at = Budget.now()
    frame.began, frame.endAt, frame.urgent = at, at + Budget.slice(frameMs, urgent), urgent == true
end

function Budget.urgent(frameMs)
    if frame.began then frame.endAt, frame.urgent = math.max(frame.endAt, frame.began + Budget.slice(frameMs, true)), true end
end

function Budget.left()
    if not frame.endAt then return Budget.MAX_MS end
    return frame.endAt - Budget.now()
end

-- What a plan or a chore may take of what is left: the reserve stays for the frame's own work.
function Budget.spare() return Budget.left() - Budget.RESERVE_MS end

function Budget.over() return frame.endAt ~= nil and Budget.now() >= frame.endAt end

-- Whether the frame is past the cap (Budget.MAX_MS) whatever its allowance: what work that cannot yield, close combat's
-- choosing, polls so it stops refining rather than take more than a frame can give.
function Budget.capOver() return frame.began ~= nil and Budget.now() >= frame.began + (frame.urgent and Budget.URGENT_MAX_MS or Budget.MAX_MS) end

function Budget.pauser(state)
    return function()
        if Budget.now() - (state.t0 or 0) >= (state.budget or Budget.MIN_MS) then coroutine.yield() end
    end
end

return Budget
