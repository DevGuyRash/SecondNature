-- Strength: push-ups, the most Strength for the endurance; a dumbbell or barbell exercise when it is carried and push-ups
-- are set aside (they rank lower: 7.2 XP per rep at 1.3 times the endurance against 6 at 1). See Exercise.lua.
local Exercise = require "AutoMindful/Exercise"

return {
    id = "strength", kind = "training", skills = {"Strength"},
    color = {r = 0.78, g = 0.55, b = 0.30, a = 1}, icon = "Strength", iconStock = "Item_Barbell",
    exposure = "still", unattended = true, minTurnMs = 1000,
    summary = "Push-ups until tired, then lets the rest of the plan run while Endurance recovers.",
    ready = function(ctx) local why = Exercise.blocked(ctx.player, "Strength"); return why == nil, why end,
    methods = {
        Exercise.method{entry = "strength", perk = "Strength", kind = "pushups", label = "Push-ups"},
        Exercise.method{entry = "strength", perk = "Strength", kind = "dumbbellpress", label = "Dumbbell press", weight = "dumbbell"},
        Exercise.method{entry = "strength", perk = "Strength", kind = "barbellcurl", label = "Barbell curl", weight = "barbell"},
    },
    capture = Exercise.capture, restore = Exercise.restore,
    phases = {strength = "Exercising", ["strength-restore"] = "Taking back what was in hand"},
}
