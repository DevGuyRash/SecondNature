-- Nimble: a goal a plan can hold, trained through Yoga only. Lifestyle's poses give a third of their XP to Nimble
-- (LSYogaAction.addPerkXP, div 3) and nothing else in the game trains it on its own, so this entry runs Yoga sessions
-- (Runner.nativeOf) and counts the same session as Yoga's turn. It is not started by itself (not listed).
return {
    id = "nimble", kind = "training", title = "Nimble", skills = {"Nimble"},
    color = {r = 0.62, g = 0.78, b = 0.45, a = 1}, icon = "Nimble",
    needs = "lifestyle", work = true, practiceClass = "LSYogaAction", via = "yoga", listed = false,
    exposure = "still", unattended = false, restful = true,
    summary = "Trained through Yoga: Lifestyle's poses give a third of their XP to Nimble.",
    dispatch = "controller", run = function(ctx) return ctx.train(ctx.player, ctx.state, "yoga") end,
}
