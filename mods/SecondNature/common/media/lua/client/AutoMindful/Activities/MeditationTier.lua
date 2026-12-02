-- Practise Meditation until a Mindfulness tier, then stop.
local Meditation = require "AutoMindful/Activities/Meditation"

return {
    id = "meditateTo", kind = "training", title = "Meditation", skills = {"Meditation"}, listed = false, needs = "lifestyle",
    color = Meditation.color, icon = Meditation.icon, tierKind = "meditation", family = "Mindfulness", cardXP = false,
}
