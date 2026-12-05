-- Practise Yoga until a Zen tier, then stop. Name, skill, colour and icon are Yoga's own.
return {
    id = "yogaTo", kind = "training", parent = "yoga", listed = false, tierKind = "yoga", family = "Zen",
    cardXP = false, dispatch = "controller", run = function(ctx) return ctx.advanceTierGoal(ctx.player, ctx.state) end,
}
