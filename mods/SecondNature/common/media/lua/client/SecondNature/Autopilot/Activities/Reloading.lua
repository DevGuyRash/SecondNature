-- Reloading: the first activity the plan runs. It trains by filling and emptying a magazine,
-- by loading and unloading a gun that takes loose rounds, or by taking a magazine out and
-- seating it again, whichever earns most, and puts every gun and magazine back as it was.
-- Everything it does lives in Firearms.lua; this is the declaration (an activity file never
-- requires the Registry, which would be a require cycle in the game's load order).
local Clock = require "SecondNature/Core/Runtime/Clock"
local Firearms = require "SecondNature/Autopilot/Firearms"
local Progress = require "SecondNature/Autopilot/Progress"
local Theme = require "SecondNature/Core/UI/Theme"

-- What the Start row says about what is at hand, kept for a few seconds: reading the bags is
-- not free and the window asks on every refresh.
local lastLook

local function carried(player)
    local at = Clock.wallMs()
    if lastLook and lastLook.player == player and at >= lastLook.at and at - lastLook.at < 3000 then return lastLook.text, lastLook.ready end
    local ctx = {player = player, level = 0, cache = {}}
    local text, ready
    local ok = pcall(function()
        for _, method in ipairs({Firearms.looseSetup, Firearms.fillSetup, Firearms.insertSetup}) do
            local setup = method(ctx)
            if setup then text, ready = setup.label, true; return end
        end
        local _, reason = Firearms.need(ctx)
        text, ready = reason, false
    end)
    if not ok then text, ready = "Needs a firearm or magazine with rounds", false end
    lastLook = {player = player, at = at, text = text, ready = ready}
    return text, ready
end

local function describe(player, status)
    local colors = Theme.colors
    local progress = Perks and Perks.Reloading and Progress.perk(player, Perks.Reloading)
    local sub, spans, tone = "", {}, nil
    if progress and not progress.capped then
        local level = "Level " .. progress.level
        local xp = string.format(", %s of %s XP", Progress.number(math.floor(progress.current)), Progress.number(progress.required))
        sub = level .. xp
        spans = {{level, colors.text}, {xp, colors.dim}}
    elseif progress then
        sub, spans = "Level 10", {{"Level 10", colors.text}}
    end
    local running = status.plan and status.plan.current and status.plan.current.id == "reloading"
    local fraction = progress and not progress.capped and progress.fraction or nil
    if running then
        local current = status.plan.current
        local pace = current.perMinute and string.format(", about %s XP a minute", Progress.number(math.floor(current.perMinute + 0.5))) or ""
        sub = sub .. ". " .. tostring(current.label) .. pace
        spans[#spans + 1] = {". ", colors.dim}
        spans[#spans + 1] = {tostring(current.label) .. pace, colors.text}
    else
        local text, ready = carried(player)
        if text then
            sub = sub .. ". " .. (ready and "Ready: " or "") .. text
            spans[#spans + 1] = {". ", colors.dim}
            if ready then spans[#spans + 1] = {"Ready: ", colors.good} end
            spans[#spans + 1] = {text, ready and colors.dim or colors.warn}
            tone = not ready and "warn" or nil
        end
    end
    return {sub = sub, subSpans = spans, tone = tone, fraction = fraction}
end

local function method(id, label, setup, step)
    return {id = id, label = label, levels = {0, 10}, choose = setup,
        ammo = id ~= "insert",
        rate = function(ctx) return Firearms.seed(id, ctx.level, ctx.panic) end,
        odds = function(ctx) return Firearms.odds(id, ctx.level) end,
        step = step}
end

return {
    id = "reloading", kind = "training", skills = {"Reloading"},
    color = {r = 0.85, g = 0.52, b = 0.40, a = 1}, icon = "Reloading", iconStock = "Item_BerettaClip",
    exposure = "still", unattended = true, restful = true,
    summary = "Fills and empties magazines, or loads and unloads a gun, and puts everything back.",
    describe = describe,
    wants = function() return {"gun", "magazine", "rounds"} end,
    ready = function(ctx) return Perks ~= nil and Perks.Reloading ~= nil, "This skill is not in this version of the game." end,
    need = Firearms.need,
    methods = {
        method("loose", "Load and unload a gun", Firearms.looseSetup, Firearms.looseStep),
        method("fill", "Fill and empty a magazine", Firearms.fillSetup, Firearms.fillStep),
        method("insert", "Insert and eject a magazine", Firearms.insertSetup, Firearms.insertStep),
    },
    capture = Firearms.capture,
    restore = Firearms.restoreStep,
    settleRestore = Firearms.settleRestore,
    differences = Firearms.differences,
    liveState = function(ctx, record) return Firearms.live(ctx.player, record) end,
    menu = Firearms.menu,
    phases = {reloading = "Reloading for practice", ["reloading-restore"] = "Putting the guns and magazines back as they were",
        ["reloading-reseat"] = "Putting the magazine back in the gun"},
}
