-- Autopilot: looks after the survivor; practice runs in its idle time.
return {
    id = "recovery", kind = "job", title = "Autopilot",
    color = {r=0.46, g=0.68, b=0.90, a=1}, icon = "Endurance", iconStock = "Moodle_Icon_Endurance",
    dispatch = "controller", run = function(ctx) return ctx.advanceRecovery(ctx.player, ctx.state, ctx.now) end,
    -- The row lists the needs showing now, which the Jobs module reads from the moodles.
    describe = function(player, status) return require("SecondNature/Autopilot/Jobs").recoveryRow(player, status) end,
}
