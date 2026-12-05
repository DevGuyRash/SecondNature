-- Meditation: Lifestyle's native practice, driven by Controller.train.
return {
    id = "meditation", kind = "training", title = "Meditation", skills = {"Meditation"},
    color = {r=0.45, g=0.76, b=0.68, a=1}, icon = "Meditate", iconStock = "Item_Candle",
    needs = "lifestyle", readsFirst = true, work = true, practiceClass = "LSMeditateAction",
    phases = {meditation="Meditating", ["meditation-gate"]="Lifestyle is blocking Meditation"}, gatePhase = "meditation-gate",
    exposure = "still", unattended = true, restful = true,
    dispatch = "controller", run = function(ctx) return ctx.train(ctx.player, ctx.state, "meditation") end,
}
