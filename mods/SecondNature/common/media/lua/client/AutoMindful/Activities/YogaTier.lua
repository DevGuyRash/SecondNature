-- Practise Yoga until a Zen tier, then stop.
local Yoga = require "AutoMindful/Activities/Yoga"

return {
    id = "yogaTo", kind = "training", title = "Yoga", skills = {"Yoga"}, listed = false, needs = "lifestyle",
    color = Yoga.color, icon = Yoga.icon, tierKind = "yoga", family = "Zen", cardXP = false,
}
