-- Aim-walk: walks back and forth along a straight line indoors while aimed, for Nimble when Lifestyle's Yoga is not there to train
-- it (with Lifestyle, Yoga stays the Nimble source). The game gives Nimble XP to an aiming survivor who moves, from IsoPlayer's
-- update in single player only, and the game keeps an auto-walking survivor aimed on about a sixth of its frames (Movement.lua).
local Movement = require "SecondNature/Autopilot/Movement"

return {
    id = "aimwalk", kind = "training", title = "Aim-walk", skills = {"Nimble"},
    color = {r = 0.55, g = 0.80, b = 0.50, a = 1}, icon = "AimWalk", iconStock = "Item_Dart",
    listed = false, exposure = "moving", unattended = false, minTurnMs = 1000, walks = true,
    summary = "Walks back and forth indoors while aimed, for Nimble. Single player only, and slow: the game aims the survivor on a sixth of its frames.",
    admit = function() local why = Movement.unavailable(); return why == nil, why end,
    ready = function(ctx)
        local why = Movement.unavailable() or Movement.blocked(ctx.player)
        return why == nil, why
    end,
    methods = {{
        id = "aim", label = "Walk aimed", noXp = "walking aimed",
        choose = function(ctx)
            local line, why = Movement.line(ctx.player:getSquare(), "aim", Movement.origin(ctx.plan, ctx.player))
            if not line then return nil, why end
            return {label = "Walking aimed along " .. line.length .. " tiles", line = line, gather = {}}
        end,
        rate = function() return {xp = 3 * Movement.aimShare, ms = 60000} end,
        odds = function() return Movement.legChance(Movement.legs.aim[1], Movement.speed.aim, Movement.aimShare) end,
        step = function(ctx, setup) return Movement.step(ctx, setup, {phase = "aimwalk", want = "aim"}) end,
    }},
    phases = {aimwalk = "Walking back and forth aimed"},
}
