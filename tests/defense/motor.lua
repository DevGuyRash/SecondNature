-- Motor's timing (the case of the former model suite that named Motor.seconds): a timed action takes the ticks it names, as
-- the survivor's moods have them, at the engine's clock, which runs 1.6 a thirtieth of a second: 48 ticks a second.
local S = (loadTest and loadTest("core/support.lua")) or assert(loadfile("tests/core/support.lua"))()
local T = (loadTest and loadTest("defense/helper.lua")) or assert(loadfile("tests/defense/helper.lua"))()
local Motor = require "SecondNature/Defense/Motor"

T.case("a timed action takes the ticks it names, as the survivor's moods have them, at the engine's clock", function()
    T.near(Motor.seconds({ maxTime = 120 }), 2.5, 1e-9, "as it says")
    T.near(Motor.seconds({ maxTime = 120, adjustMaxTime = function(_, ticks) return ticks * 1.5 end }), 3.75, 1e-9, "unhappy hands")
    T.near(Motor.seconds({ maxTime = 1, adjustMaxTime = function() error("instant") end }), 1 / 48, 1e-9, "at once")
    -- Core/Body/Actions: the game's until-finished (a negative count) has no known length, not none (the former Motor said 0).
    T.eq(Motor.seconds({ maxTime = -1 }), math.huge, "one without an end of its own")
end)

print("PASS defense/motor")
