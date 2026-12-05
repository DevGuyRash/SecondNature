-- Fitness: squats, the most Fitness for the endurance, or burpees when the plan trains Strength too (see Exercise.lua). Starts at
-- Endurance moodle 1 or less and lets the game end the set at 3; the plan trains something that costs no endurance while it recovers.
local Exercise = require "SecondNature/Autopilot/Exercise"

return {
    id = "fitness", kind = "training", skills = {"Fitness"},
    color = {r = 0.88, g = 0.45, b = 0.42, a = 1}, icon = "Fitness", iconStock = "Item_Rope",
    exposure = "still", unattended = true, minTurnMs = 1000, restoreAfter = true,
    summary = "Squats until tired (burpees when the plan trains Strength too), then lets the rest of the plan run while Endurance recovers.",
    ready = function(ctx) local why = Exercise.blocked(ctx.player, "Fitness", ctx.plan); return why == nil, why end,
    holds = Exercise.holds, recovers = Exercise.recovering,
    admit = function(player) local why = Exercise.weightBlock(player, "Fitness"); return why == nil, why end,
    methods = {Exercise.method{entry = "fitness", perk = "Fitness", kind = "squats", label = "Squats", pair = false},
        Exercise.method{entry = "fitness", perk = "Fitness", kind = "burpees", label = "Burpees", pair = true}},
    capture = Exercise.capture, restore = Exercise.restore,
    phases = {fitness = "Exercising", ["fitness-restore"] = "Taking back what was in hand"},
}
