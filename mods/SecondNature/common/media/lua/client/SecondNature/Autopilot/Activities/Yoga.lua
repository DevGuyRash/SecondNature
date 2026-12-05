-- Yoga: Lifestyle's native practice, driven by Controller.train.
local Progress = require "SecondNature/Autopilot/Progress"

return {
    id = "yoga", kind = "training", title = "Yoga", skills = {"Yoga"},
    color = {r=0.93, g=0.70, b=0.36, a=1}, icon = "Yoga", iconStock = "Item_Dumbbell",
    needs = "lifestyle", work = true, practiceClass = "LSYogaAction", progress = Progress.yoga,
    phases = {yoga="Practicing Yoga", ["yoga-gate"]="Lifestyle is blocking Yoga"}, gatePhase = "yoga-gate",
    exposure = "still", unattended = true, restful = true,
    dispatch = "controller", run = function(ctx) return ctx.train(ctx.player, ctx.state, "yoga") end,
}
