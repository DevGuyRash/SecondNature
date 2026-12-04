-- Body and mind: a preset plan, started from the Start list. Each turn is chosen by Endurance, from what the plan's entries
-- ask of it: Yoga (and with it Nimble) when Lifestyle lets it start (Endurance above 0.6 at the default Yoga.Exhaustion) and
-- its goals are behind; an exercise set when the game lets one start (Endurance moodle 1 or less) and a Fitness or Strength
-- goal is behind (burpees for both together, squats or push-ups for one: see Exercise.lua); Meditation while Endurance
-- recovers (Runner.restFill, and a turn of its own in the cycle). The existing plan runner does the choosing: entries take
-- turns in the order below, one that cannot run yet is passed over and keeps its turn (TrainingCycle.pick).
-- Without Lifestyle it is Fitness and Strength; a wait is filled by a book, as in any plan.
--
-- Who goes first, from the game's numbers (Fitness XP per real minute at normal speed, a survivor at Fitness 5 and no fatigue):
--   * Endurance comes back at 0.0000930 / 3 x 48 a second (ZomboidGlobals.ImobileEnduranceIncrease; GameTime.getMultiplier is
--     48 a real second) x (0.7 + 0.1 x Fitness level) while standing: 0.0018 a second, a full bar in 9 minutes.
--     Sitting, as Meditation does, is x5 (IsoPlayer.updateEnduranceWhileSitting): 0.0089 a second.
--   * Squats are 4 XP for 0.015 Endurance, and the 3 seconds of a rep recover some themselves, so a rep costs 8.4 seconds
--     with the rest taken standing and 4.1 with it taken sitting: 29 XP a minute standing, 59 sitting (Fitness 8: 36 and 64).
--   * Yoga costs no Endurance. A session is poses x 330 + 550 Lifestyle seconds, 12 of them a real second, and pays
--     Fitness the pose's XP x (efficiency 1 to 4) rounded up each pose, plus a bonus of 1/3 to all of what the poses paid:
--     6 XP a minute at Yoga rank 0 to 1, 7 at 2, 21 at 3, 23 at 4 to 5, 49 at 6 to 7, 52 at 8, 85 at 9, 61 at 10
--     (a Zen moodle adds a half to a third again).
--   So Yoga alone gives more Fitness XP than squats with a standing rest from rank 6, but more than squats with the rest
--   taken sitting (what Meditation gives) only at rank 9. Below 9 the exercise goes first; from 9 Yoga does.
local Tiers = require "AutoMindful/TierTargets"
local Progress = require "AutoMindful/Progress"

local yogaFirstRank = 9

return {
    id = "bodymind", kind = "training", title = "Body and mind",
    color = {r = 0.74, g = 0.60, b = 0.86, a = 1}, icon = "BodyMind", iconStock = "Item_Headband",
    summary = "Fitness, Strength, Nimble, Yoga and Meditation together, by Endurance. Nimble is trained through Yoga only.",
    -- The plan this starts (a spec as Runner.parse reads it), by what the survivor has.
    preset = function(player)
        if not (Tiers.lifestylePresent() and Tiers.wellnessEnabled()) then return "fitness,strength|alternate" end
        local yoga = Progress.yoga(player)
        local order = yoga and yoga.level >= yogaFirstRank and "yoga,nimble,fitness,strength,meditation"
            or "fitness,strength,yoga,nimble,meditation"
        return order .. "|alternate"
    end,
}
