-- Found by game test batch 9a (tools/trace.py row SYS-06): lab/limits.lua run twice in the game put the revisit pairs remembered for the
-- correlation rule at 5,120 against a limit of 2,000. The second run's revisits were dated earlier than the first run's last ones (as after a
-- world's clock goes back, a restored world), and the eviction stopped at the first pair whose window was not before the one being counted:
-- every later window was kept, so nothing was let go. Expected values are worked out by hand below, never taken from the code under test.
--   lua5.1 tests/run.lua [path to the game's media folder] lab_b9a_fixes
package.path = "tests/?.lua;" .. package.path
local T = require "lib"
local test, eq = T.test, T.eq

T.quietLog()
local Revisit = require "KnoxAtlas/Revisit"

test("revisit pairs of windows after the one counted are let go when the clock went back; the window counted is still kept", function()
    Revisit.reset()
    local saved = Revisit.MOST_SEEN
    Revisit.MOST_SEEN = 3
    -- Windows 10, 11 and 12 (24 hours each): three pairs, the most kept.
    Revisit.observe("g|sp|k|1", "a", 240, true) Revisit.observe("g|sp|k|1", "b", 264, true) Revisit.observe("g|sp|k|1", "c", 288, true)
    eq(Revisit.seenCount, 3)
    -- The clock goes back to window 2: a fourth pair, so the first counted (a in window 10) goes.
    Revisit.observe("g|sp|k|1", "d", 48, true)
    eq(Revisit.seenCount, 3, "kept to the most")
    eq(Revisit.seen["g|sp/a@10"], nil, "the first counted went, though its window is after the one counted")
    eq(Revisit.seen["g|sp/d@2"], true)
    -- Two more in window 2: b and c go, in the order counted.
    Revisit.observe("g|sp|k|1", "e", 50, true) Revisit.observe("g|sp|k|1", "f", 52, true)
    eq(Revisit.seenCount, 3)
    eq(Revisit.seen["g|sp/b@11"], nil) eq(Revisit.seen["g|sp/c@12"], nil)
    -- Pairs of the window being counted are never let go for room: past the most, as before.
    Revisit.observe("g|sp|k|1", "g", 54, true)
    eq(Revisit.seenCount, 4, "d, e, f and g are all of window 2, the one being counted")
    eq(Revisit.observe("g|sp|k|1", "d", 56, true), "correlated", "and still known")
    Revisit.MOST_SEEN = saved
    Revisit.reset()
end)

T.finish()
