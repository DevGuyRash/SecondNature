-- Strength: push-ups, the most Strength for the endurance of the exercises the game has, or burpees when the plan trains
-- Fitness too (see Exercise.lua).
local Exercise = require "SecondNature/Autopilot/Exercise"

return {
    id = "strength", kind = "training", skills = {"Strength"},
    color = {r = 0.78, g = 0.55, b = 0.30, a = 1}, icon = "Strength", iconStock = "Item_Barbell",
    exposure = "still", unattended = true, minTurnMs = 1000, restoreAfter = true,
    summary = "Push-ups until tired (burpees when the plan trains Fitness too), then lets the rest of the plan run while Endurance recovers.",
    ready = function(ctx) local why = Exercise.blocked(ctx.player, "Strength", ctx.plan); return why == nil, why end,
    holds = Exercise.holds, recovers = Exercise.recovering,
    methods = {Exercise.method{entry = "strength", perk = "Strength", kind = "pushups", label = "Push-ups", pair = false},
        Exercise.method{entry = "strength", perk = "Strength", kind = "burpees", label = "Burpees", pair = true}},
    capture = Exercise.capture, restore = Exercise.restore,
    phases = {strength = "Exercising", ["strength-restore"] = "Taking back what was in hand"},
}
