-- Sprinting: runs back and forth along a straight line indoors (6 to 10 tiles) while Endurance is above the game's warning (0.5),
-- then lets the rest of the plan run (Meditation, Reloading, a book) until it is back at 0.6. The game gives Sprinting and Fitness XP
-- only to a running or sprinting survivor who moves, from IsoPlayer's update in single player, so this is single player only (see
-- Movement.lua). It runs rather than sprints: the same XP a minute for far less Endurance, so far less resting.
local Movement = require "SecondNature/Autopilot/Movement"

return {
    id = "sprinting", kind = "training", skills = {"Sprinting"},
    color = {r = 0.90, g = 0.62, b = 0.38, a = 1}, icon = "Sprinting", iconStock = "Item_ShoesRunningBlue",
    exposure = "moving", unattended = false, minTurnMs = 1000, walks = true,
    summary = "Runs back and forth along a hallway indoors until Endurance is at 0.5, then lets the plan rest until it is back at 0.6. Single player only.",
    admit = function() local why = Movement.unavailable(); return why == nil, why end,
    ready = function(ctx)
        local why = Movement.unavailable() or Movement.blocked(ctx.player)
        if why then return false, why end
        if Movement.resting(ctx.player) then return false, "Resting until Endurance is back at " .. Movement.rested .. "." end
        return true
    end,
    holds = function(player) return Movement.tiredNow(player) and "tired" or Movement.blocked(player) end,
    recovers = function(player) return Movement.resting(player) end,
    methods = {{
        id = "sprint", label = "Run back and forth", noXp = "running",
        choose = function(ctx)
            local line, why = Movement.line(ctx.player:getSquare(), "jog", Movement.origin(ctx.plan, ctx.player))
            if not line then return nil, why end
            return {label = "Running along " .. line.length .. " tiles", line = line, gather = {}}
        end,
        -- About 3 raw XP a real minute (one roll a second at 1 in 20); the shortest leg's chance, so a miss is not a verdict.
        rate = function() return {xp = 3, ms = 60000} end,
        odds = function() return Movement.legChance(Movement.legs.jog[1], Movement.speed.run) end,
        step = function(ctx, setup) return Movement.step(ctx, setup, {phase = "sprinting", want = "run"}) end,
    }},
    phases = {sprinting = "Running back and forth"},
}
