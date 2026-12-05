-- Cooking practice. Autopilot runs it in its idle time by calling Kitchen.practice itself; the
-- Start list and the menus also offer it as a job of its own: Autopilot, with every care step
-- ahead of it, asked to cook spare raw food now. The Controller starts it as that (state.cooking).
local Progress = require "SecondNature/Autopilot/Progress"
local Theme = require "SecondNature/Autopilot/Theme"

local function describe(player, status)
    local colors = Theme.colors
    local progress = Perks and Perks.Cooking and Progress.perk(player, Perks.Cooking)
    local note = "Cooks spare raw food from the cupboards and puts it back cold"
    if not progress then return {sub = note, subSpans = {{note, colors.muted}}} end
    local level, xp = "Level " .. progress.level, ""
    if progress.capped then
        level = "Level 10"
    else
        xp = string.format(", %s of %s XP", Progress.number(math.floor(progress.current)), Progress.number(progress.required))
    end
    return {sub = level .. xp .. ". " .. note, fraction = not progress.capped and progress.fraction or nil,
        subSpans = {{level, colors.text}, {xp, colors.muted}, {". " .. note, colors.muted}}}
end

return {
    id = "cooking", kind = "training", title = "Cooking", skills = {"Cooking"},
    color = {r = 0.95, g = 0.72, b = 0.36, a = 1}, icon = "Cooking", iconStock = "Item_Pan",
    describe = describe,
    dispatch = "controller", run = function(ctx) return ctx.advanceRecovery(ctx.player, ctx.state, ctx.now) end,
    practising = function(status)
        local Options = require "SecondNature/Autopilot/Options"
        return status.cooking == true
            or status.mode == "recovery" and Options.cookMeals() and Options.cookTraining() ~= "off"
    end,
}
