-- Sneak practice: Sneaking and Lightfooted, trained together. The game gives their XP only through a zombie's spotting check, when
-- the survivor is sneaking and moving and the zombie neither sees nor could see them, so this sneak-walks a short line indoors
-- at the spot with the most zombies near that a wall hides. It never opens a door or a window, stops and keeps still when a zombie
-- sees or targets the survivor, breaks in or comes close, and runs while the player is here unless Settings allows it away. The game
-- may not roll for a zombie a wall hides (Movement.lua), so the plan's XP watch sets it aside when no XP comes.
local Movement = require "AutoMindful/Movement"
local Progress = require "AutoMindful/Progress"
local Theme = require "AutoMindful/Theme"

-- What the row says about the zombies near (Movement keeps the search a few seconds: it costs a line of sight per zombie and square).
local function nearby(player)
    local ok, line, count = pcall(Movement.sneakSpot, player)
    if ok and line then return count, nil end
    return 0, ok and count or "Could not look for zombies."
end

local function describe(player, status)
    local colors = Theme.colors
    local sub, spans = {}, {}
    for _, name in ipairs({"Sneak", "Lightfoot"}) do
        local progress = Perks and Perks[name] and Progress.perk(player, Perks[name])
        if progress then
            local text = Theme.skillName(name) .. " " .. (progress.capped and "10" or progress.level)
            sub[#sub + 1] = text
        end
    end
    local text = table.concat(sub, ", ")
    spans[1] = {text, colors.text}
    local current = status.plan and status.plan.current
    if current and current.id == "sneak" then
        local pace = current.perMinute and string.format(", about %s XP a minute", Progress.number(math.floor(current.perMinute + 0.5))) or ""
        text = text .. ". " .. tostring(current.label) .. pace
        spans[#spans + 1] = {". " .. tostring(current.label) .. pace, colors.muted}
        return {sub = text, subSpans = spans}
    end
    local count, why = nearby(player)
    local more = count > 0 and (count .. " zombies near behind walls") or why
    if more then
        text = text .. ". " .. more
        spans[#spans + 1] = {". " .. more, count > 0 and colors.muted or colors.warn}
    end
    return {sub = text, subSpans = spans, tone = count == 0 and "warn" or nil}
end

-- The entry's level is the lower of its two skills, so it is done when both have reached the goal.
local function progress(player)
    local low
    for _, name in ipairs({"Sneak", "Lightfoot"}) do
        local value = Perks and Perks[name] and Progress.perk(player, Perks[name])
        if value and (not low or value.level < low.level or (value.level == low.level and value.fraction < low.fraction)) then low = value end
    end
    return low
end

return {
    id = "sneak", kind = "training", title = "Sneak practice", skills = {"Sneak", "Lightfoot"},
    color = {r = 0.50, g = 0.58, b = 0.78, a = 1}, icon = "Sneak", iconStock = "Item_ShoesSlippers",
    exposure = "moving", unattended = false, minTurnMs = 1000, walks = true,
    summary = "Sneak-walks a short line indoors where walls hide zombies near the building. Stops and keeps still when one sees you, breaks in or comes close.",
    describe = describe, progress = progress,
    ready = function(ctx)
        local why = Movement.sneakHeld(ctx.player, ctx.now) or Movement.blocked(ctx.player) or Movement.sneakDanger(ctx.player)
        return why == nil, why
    end,
    holds = function(player) return Movement.blocked(player) or Movement.sneakDanger(player) end,
    methods = {{
        id = "sneak", label = "Sneak back and forth", noXp = "sneaking",
        choose = function(ctx)
            local line, count = Movement.sneakSpot(ctx.player, Movement.origin(ctx.plan, ctx.player))
            if not line then return nil, count end
            return {label = "Sneaking along " .. line.length .. " tiles with " .. count .. " zombies behind walls", line = line, count = count, gather = {}}
        end,
        -- Each zombie rolls 1 in 1100 a frame for each skill (x the game's inverse speed multiplier): about 1.6 raw XP a real
        -- minute a zombie at 30 frames a second and normal speed.
        rate = function(_, setup) return {xp = Movement.sneakPerZombie * (setup and setup.count or 1), ms = 60000} end,
        odds = function() return Movement.sneakChance(Movement.legs.sneak[1]) end,
        step = function(ctx, setup) return Movement.step(ctx, setup, {phase = "sneak", want = "sneak"}) end,
    }},
    phases = {sneak = "Sneaking back and forth"},
}
