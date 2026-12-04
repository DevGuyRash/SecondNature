-- Body and mind: a preset plan, started from the Start list. Each turn is chosen by Endurance from what the plan's entries ask
-- of it: Yoga (and with it Nimble) when Lifestyle lets it start (Endurance above 0.6 at the default Yoga.Exhaustion); an
-- exercise set when the game lets one start, which in a plan with Yoga to train waits until Endurance is above Yoga's limit
-- (Exercise.yogaHold); Meditation while Endurance recovers (Runner.restFill, and a turn of its own in the cycle). The existing
-- plan runner does the choosing: entries take turns in this order, one that cannot run yet is passed over and keeps its turn
-- (TrainingCycle.pick), so Yoga goes first whenever it can.
-- Without Lifestyle it is Fitness and Strength, and a book fills the waits as in any plan. Fitness is left out while the weight
-- rule holds Fitness XP, which would refuse the whole plan (Strength then trains with push-ups).
local Tiers = require "AutoMindful/TierTargets"
local Exercise = require "AutoMindful/Exercise"

return {
    id = "bodymind", kind = "training", title = "Body and mind",
    color = {r = 0.74, g = 0.60, b = 0.86, a = 1}, icon = "BodyMind", iconStock = "Item_Whistle",
    summary = "Fitness, Strength, Nimble, Yoga and Meditation together, by Endurance. Nimble is trained through Yoga only.",
    -- The plan this starts (a spec as Runner.parse reads it), by what the survivor has.
    preset = function(player)
        local fitness = Exercise.weightBlock(player, "Fitness") == nil
        if not (Tiers.lifestylePresent() and Tiers.wellnessEnabled()) then
            return (fitness and "fitness,strength" or "strength") .. "|alternate"
        end
        return "yoga,nimble," .. (fitness and "fitness," or "") .. "strength,meditation|alternate"
    end,
}
