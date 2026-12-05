-- Mechanics: takes parts off the car the player designated and puts every one back, only parts whose chance of success is at
-- least the lowest the player allows (100% by default) and that still pay XP (see VehicleWork.lua in the folder above).
local Progress = require "SecondNature/Autopilot/Progress"
local Theme = require "SecondNature/Autopilot/Theme"
local VehicleWork = require "SecondNature/Autopilot/VehicleWork"

local function describe(player, status)
    local colors = Theme.colors
    local progress = Perks and Perks.Mechanics and Progress.perk(player, Perks.Mechanics)
    local sub, spans = "", {}
    if progress and not progress.capped then
        local level = "Level " .. progress.level
        local xp = string.format(", %s of %s XP", Progress.number(math.floor(progress.current)), Progress.number(progress.required))
        sub, spans = level .. xp, {{level, colors.text}, {xp, colors.muted}}
    elseif progress then
        sub, spans = "Level 10", {{"Level 10", colors.text}}
    end
    local current = status.plan and status.plan.current
    local text, tone
    if current and current.id == "mechanics" then
        text = tostring(current.label)
    else
        local car = VehicleWork.designated(player)
        text = car and ("Car: " .. tostring(car.name)) or "Right-click a car and choose to use it for Mechanics"
        tone = not car and "warn" or nil
    end
    sub = sub .. ". " .. text
    spans[#spans + 1] = {". ", colors.muted}
    spans[#spans + 1] = {text, tone and colors.warn or colors.text}
    return {sub = sub, subSpans = spans, tone = tone, fraction = progress and not progress.capped and progress.fraction or nil}
end

return {
    id = "mechanics", kind = "training", skills = {"Mechanics"},
    color = {r = 0.45, g = 0.62, b = 0.82, a = 1}, icon = "Mechanics", iconStock = "Item_Wrench",
    exposure = "outdoor", walks = true,
    summary = "Takes parts off the car you chose and puts every one back, only parts that cannot fail at your level unless you allow a lower chance in Settings. Right-click a car to choose it.",
    describe = describe,
    admit = function(player)
        if VehicleWork.designated(player) then return true end
        return false, "Right-click a car and choose to use it for Mechanics first."
    end,
    ready = function(ctx)
        local car = VehicleWork.designated(ctx.player)
        if not car then return false, "Right-click a car and choose to use it for Mechanics first." end
        local vehicle, why = VehicleWork.find(ctx.player)
        if not vehicle then return false, why or ("The " .. tostring(car.name) .. " is not loaded here: go near it.") end
        local refused = VehicleWork.refusal(ctx.player, vehicle)
        return refused == nil, refused
    end,
    need = VehicleWork.need,
    restoreAfter = true,
    methods = {{id = "parts", label = "Parts off and back on", levels = {0, 10}, choose = VehicleWork.choose, rate = VehicleWork.rate, step = VehicleWork.step}},
    capture = VehicleWork.capture, restore = VehicleWork.restore, settleRestore = VehicleWork.settleRestore,
    liveState = VehicleWork.liveState, differences = VehicleWork.differences,
    phases = {mechanics = "Taking a part off the car", ["mechanics-restore"] = "Putting the part back on the car"},
}
