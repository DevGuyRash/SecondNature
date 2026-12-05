-- Defense's lines in the core log (Core/Runtime/Log, module "defense"): one place that turns the planner's and the
-- tactics' free-text notes into log lines. Nothing is printed and no file of its own is written. Notes are detail lines
-- (the detailed level only, rate-limited by the core); a plan is one decision-summary line, never one per option or offer.
-- Nothing runs at load.
local Log = require "SecondNature/Core/Runtime/Log"

local Journal = {}

local logger
function Journal.logger()
    if not logger then logger = Log.module("defense") end
    return logger
end

-- Whether a detail line would be written, so a caller can skip building one.
function Journal.on() return Journal.logger():enabled("detailed") end

local function join(...)
    local parts = {}
    for i = 1, select("#", ...) do parts[#parts + 1] = tostring((select(i, ...))) end
    return table.concat(parts, " ")
end

-- A note: `Journal.say("window escape done")`. Built only when the detailed level is on.
function Journal.say(...)
    if not Journal.on() then return end
    Journal.logger():detail("note", { text = join(...) })
end

-- A decision that is news at the normal level (takes and gives back control).
function Journal.event(name, fields, character) Journal.logger():event(name, fields, character) end
function Journal.detail(name, fields, character) Journal.logger():detail(name, fields, character) end
function Journal.warn(name, fields, character) Journal.logger():warn(name, fields, character) end

return Journal
