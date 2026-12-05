-- Practise Meditation until a Mindfulness tier, then stop. Name, skill,
-- colour and icon are Meditation's own.
return {
    id = "meditateTo", kind = "training", parent = "meditation", listed = false, tierKind = "meditation", family = "Mindfulness",
    cardXP = false, dispatch = "controller", run = function(ctx) return ctx.advanceTierGoal(ctx.player, ctx.state) end,
}
