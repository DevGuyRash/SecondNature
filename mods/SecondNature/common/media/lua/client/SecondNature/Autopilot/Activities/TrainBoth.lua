-- Train Both: Yoga and Meditation in turns, with its own cycle in the Controller.
local policyText = {alternate="Switches after each session", lowest="Trains whichever is behind", closest="Finishes whichever is ahead"}

return {
    id = "both", kind = "training", title = "Yoga and Meditation", sessionTitle = "Training", skills = {"Meditation", "Yoga"},
    color = {r=0.76, g=0.76, b=0.52, a=1}, icon = "Mindful", needs = "lifestyle",
    -- Offered while the two are on the same side of level 10.
    offer = function(status) return ((status.meditation or 0) >= 10) == ((status.yoga or 0) >= 10) end,
    describe = function(_, status)
        return {sub=(status.meditation or 0) >= 10 and "Both at level 10. Takes turns while you are idle"
            or policyText[require("SecondNature/Autopilot/Options").cyclePolicy()]}
    end,
    -- The strip follows whichever practice the cycle is on.
    dispatch = "controller", run = function(ctx) return ctx.advanceTraining(ctx.player, ctx.state) end,
    progressKind = function(status) return status.cycle and (status.cycle.nextKind or status.cycle.due) end,
}
