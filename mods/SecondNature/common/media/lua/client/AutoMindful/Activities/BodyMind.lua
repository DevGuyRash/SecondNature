-- Body and mind: a preset plan, started from the Start list. Each turn is chosen by Endurance from what the plan's entries ask
-- of it: Yoga (and with it Nimble) when Lifestyle lets it start (Endurance above 0.6 at the default Yoga.Exhaustion); an
-- exercise set when the game lets one start, which in a plan with Yoga to train waits until Endurance is above Yoga's limit
-- (Exercise.yogaHold); Sprinting while Endurance is above 0.6 (it rests until 0.9); Meditation while Endurance recovers
-- (Runner.restFill, and a turn of its own in the cycle). The existing plan runner does the choosing: entries take turns in this
-- order, one that cannot run yet is passed over and keeps its turn (TrainingCycle.pick), so Yoga goes first whenever it can.
-- Without Lifestyle it is Fitness, Strength, Sprinting and Nimble (walked aimed), with Reloading when a gun or magazine is carried,
-- and a book fills the waits as in any plan. Sprinting and the aimed walk are left out where movement XP is not earned (on a
-- server). Fitness is left out while the weight rule holds Fitness XP, which would refuse the whole plan (Strength then trains
-- with push-ups).
local Tiers = require "AutoMindful/TierTargets"
local Exercise = require "AutoMindful/Exercise"
local Firearms = require "AutoMindful/Firearms"
local Movement = require "AutoMindful/Movement"

-- Whether something carried can be reloaded for practice (the same three ways the Reloading entry tries).
local function reloadable(player)
    local ctx = {player = player, level = 0, cache = {}}
    local ok, found = pcall(function()
        for _, method in ipairs({Firearms.looseSetup, Firearms.fillSetup, Firearms.insertSetup}) do
            if method(ctx) then return true end
        end
    end)
    return ok and found == true
end

return {
    id = "bodymind", kind = "training", title = "Body and mind",
    color = {r = 0.74, g = 0.60, b = 0.86, a = 1}, icon = "BodyMind", iconStock = "Item_Whistle",
    summary = "Fitness, Strength, Sprinting, Nimble, Yoga and Meditation together, by Endurance. Nimble is trained through Yoga, or by walking aimed without Lifestyle.",
    -- The plan this starts (a spec as Runner.parse reads it), by what the survivor has.
    preset = function(player)
        local fitness = Exercise.weightBlock(player, "Fitness") == nil
        local moves = Movement.unavailable() == nil
        if not (Tiers.lifestylePresent() and Tiers.wellnessEnabled()) then
            local ids = {}
            if fitness then ids[#ids + 1] = "fitness" end
            ids[#ids + 1] = "strength"
            if moves then ids[#ids + 1] = "sprinting"; ids[#ids + 1] = "aimwalk" end
            if reloadable(player) then ids[#ids + 1] = "reloading" end
            return table.concat(ids, ",") .. "|alternate"
        end
        return "yoga,nimble," .. (fitness and "fitness," or "") .. "strength," .. (moves and "sprinting," or "") .. "meditation|alternate"
    end,
}
