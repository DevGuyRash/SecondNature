-- The HUD's Vitals and Body panels: the metric registry built from the game's
-- own stat list (every stat and moodle), how bad a value is and its colour,
-- which way a stat counts, how it shows, the settings saved, reset and read
-- back; the panels made and removed with the survivor, their rows, groups
-- folded and hidden, hold to move, resize from the grip, clicks through
-- while aiming, docking, the body figure, and frames without garbage.
-- Expected values are worked out by hand from the game's tier lines (Build 42
-- MoodleStat), the stats' ranges, the ramps' colour stops, BodyRegions' boxes
-- and the layout rules (16 px text, 7 px a letter in these doubles).
local D = loadTest and loadTest("autopilot/hud_doubles.lua") or assert(loadfile("tests/autopilot/hud_doubles.lua"))()
local Store = require "SecondNature/Core/Data/Store"
local function hudFile(n) return Store.load("autopilot/hud-" .. (n or 0)) or {} end
local player, values, close = D.player, D.values, D.close

local Metrics = require "SecondNature/Autopilot/Hud/Metrics"
local HudSettings = require "SecondNature/Autopilot/Hud/HudSettings"
local Style = require "SecondNature/Autopilot/Hud/Style"
local Hud = require "SecondNature/Autopilot/Hud/Hud"
local Theme = require "SecondNature/Core/UI/Theme"
-- The core's HUD holds the panels' frames; their settings go to a file of its own (what Boot gives it in the game),
-- kept here as a table per player.
local CoreHud = require "SecondNature/Core/UI/Hud"
local frames = {}
CoreHud.configure({load = function(num) return frames[num] end,
    save = function(num, values, done) local copy = {} for k, v in pairs(values) do copy[k] = v end frames[num] = copy if done then done(true) end end})
local function hudFrames(n) return frames[n or 0] or {} end

do
    -- Every stat the game registers is a metric, another mod's too (in Other,
    -- named from its id); the raw zombie infection stat is not: the Knox
    -- infection has its own metric.
    -- Every moodle the game has with no stat behind it is one too, read as its
    -- tier; a moodle this game lacks (Injured, here) is not offered.
    local all = D.byId(Metrics.all())
    for _, id in ipairs({"HUNGER", "ENDURANCE", "STRESS", "MORALE", "TEMPERATURE", "health", "heat", "infection", "knox", "cold", "carry", "weight",
            "BLEEDING", "HYPOTHERMIA", "FOOD_EATEN"}) do
        assert(all[id], "offers " .. id)
    end
    assert(not all.ZOMBIE_INFECTION and not all.ZombieInfection and not all.INJURED, "no raw infection stat twice, nothing the game lacks")
    -- The Knox infection: a body part's own mark of it (sent to a server's
    -- players, cleared by a cure), and how far it has gone from the level.
    -- Deadly at any level, so red at once, and only shown when infected.
    local knox = all.knox
    assert(Metrics.value(knox, player) == 0 and knox.format(0) == "None" and not Metrics.problem(knox, 0))
    D.partInfected = true
    local marked = Metrics.value(knox, player)
    assert(marked > 0 and marked < 1 and knox.format(marked) == "Infected" and Metrics.problem(knox, marked))
    D.values.ZombieInfection = 12
    assert(Metrics.value(knox, player) == 12 and knox.format(12) == "12%" and Metrics.severity(knox, 12) == 1 and Metrics.tone(knox, 12) == "bad")
    -- On a server the player's copy of the level jumps between updates: just Infected.
    isClient = function() return true end
    assert(knox.format(12) == "Infected" and Metrics.value(knox, player) == 100, "a full bar, not the jumping level")
    -- Cured on the server: the marks go, and a level the player's copy grew on its own counts for nothing.
    D.partInfected = false
    assert(Metrics.value(knox, player) == 0, "cured: gone")
    -- Alone, the game's own flag counts only off a server (a server's player never sees it cleared).
    D.infected = true
    assert(Metrics.value(knox, player) == 0)
    isClient = nil
    assert(Metrics.value(knox, player) == 12)
    -- Where the sandbox makes it never kill, it says so and is a warning, not deadly.
    SandboxVars = {ZombieLore = {Mortality = 7}}
    assert(knox.format(12) == "12%, not fatal" and Metrics.severity(knox, 12) == 0.5 and Metrics.tone(knox, 12) == "warn")
    SandboxVars = nil
    D.infected, D.values.ZombieInfection = false, nil
    assert(Metrics.value(knox, player) == 0 and not knox.percent, "nothing to count down")
    -- A metric the game draws no picture for gets one of Second Nature's own
    -- (the Knox infection shares Infection's); one the game has keeps the game's.
    local dir = "media/ui/SecondNature/hud/icons/"
    assert(all.heat.icon == dir .. "heat.png" and all.knox.icon == dir .. "infection.png" and all.weight.icon == dir .. "weight.png")
    assert(all.HUNGER.icon == "media/ui/Moodles/48/Status_Hunger.png")
    -- (The game's Lua has no files to open: checked in standard Lua.)
    for id, file in pairs(io and Metrics.ownIcons or {}) do
        local handle = io.open("mods/SecondNature/common/" .. dir .. file .. ".png", "rb")
        assert(handle, id .. ": its picture ships")
        handle:close()
    end
    assert(all.OthermodHomesick.group == "Other" and all.OthermodHomesick.label == "Othermod homesick" and all.OthermodHomesick.good == nil)
    assert(all.BLEEDING.group == "Moodles" and all.BLEEDING.level and all.BLEEDING.format(2) == "Tier 2" and all.BLEEDING.format(0) == "None")
    -- What each is, for its hover: every metric says something.
    for id, metric in pairs(all) do assert(type(metric.about) == "string" and #metric.about > 10, id .. " says what it is") end
    -- A stat a moodle shows takes the moodle's lines, and its first tier as the warning line:
    -- Hungry from 0.15, Endurance (falling) from 0.75.
    assert(all.HUNGER.moodle == "HUNGRY" and all.HUNGER.warn == 0.15 and all.HUNGER.good == "low")
    assert(all.ENDURANCE.falling and all.ENDURANCE.warn == 0.75 and all.ENDURANCE.good == "high")
    -- Stress reads through the moodle's own value (with the craving for a smoke).
    assert(Metrics.value(all.STRESS, player) == 0.1)
    -- Groups in order: Survival, Mental, Body, Nutrition, Moodles, Other.
    local order, rank = {}, {Survival = 1, Mental = 2, Body = 3, Nutrition = 4, Moodles = 5, Other = 6}
    for _, m in ipairs(Metrics.all()) do order[#order + 1] = rank[m.group] end
    for i = 2, #order do assert(order[i] >= order[i - 1], "grouped") end
    -- A moodle another mod registers (the game's moodle registry) is offered
    -- too, named from its id; the game's own are not offered twice.
    Registries = {MOODLE_TYPE = {values = function()
        local list = {"HUNGRY", "BLEEDING", {name = "othermod:homesick"}}
        setmetatable(list[3], {__tostring = function(t) return t.name end})
        return {size = function() return #list end, get = function(_, i) return list[i + 1] end}
    end}}
    local withMods = D.byId(Metrics.all())
    assert(withMods["moodle:othermod:homesick"] and withMods["moodle:othermod:homesick"].label == "Homesick")
    assert(not withMods["moodle:HUNGRY"] and not withMods["moodle:BLEEDING"])
    Registries = nil
    print("hud: every game stat and moodle (another mod's too), each saying what it is, the Knox infection from the game's own level and mark")
end

do
    local all = D.byId(Metrics.all())
    -- How bad, 0 to 1, each moodle tier a quarter and smooth between the lines.
    -- Hungry's lines 0.15, 0.25, 0.45, 0.7: 0.1 is 2/3 of the way to the first
    -- (1/6); 0.3 is in tier 2, a quarter of the way to 0.45 ((2 + 0.25) / 4);
    -- 0.7 is not past 0.7 (tier 3, at its end: 1); 0.9 is tier 4.
    assert(close(Metrics.severity(all.HUNGER, 0.1), 1 / 6) and close(Metrics.severity(all.HUNGER, 0.3), 0.5625))
    assert(close(Metrics.severity(all.HUNGER, 0.7), 1) and Metrics.severity(all.HUNGER, 0.9) == 1)
    -- Endurance falls from 1: 0.9 is 0.4 of the way to 0.75 (0.1); 0.6 is in tier 1, 0.6 of the way to 0.5 (0.4).
    assert(close(Metrics.severity(all.ENDURANCE, 0.9), 0.1) and close(Metrics.severity(all.ENDURANCE, 0.6), 0.4))
    assert(Metrics.tier(all.ENDURANCE, 0.75) == 1 and Metrics.problem(all.ENDURANCE, 0.75), "on the line is in the tier, as the game counts it")
    -- Health, good high with its line at 75: 87.5 is half way to the line (0.125); 50 a third of the way from 75 to 0 (0.5).
    assert(Metrics.severity(all.health, 100) == 0 and close(Metrics.severity(all.health, 87.5), 0.125) and close(Metrics.severity(all.health, 50), 0.5))
    -- Temperature, a degree either side of 37: 37.5 is half way (0.125); 38.5 is half a degree past it, of three more (0.375).
    assert(close(Metrics.severity(all.TEMPERATURE, 37.5), 0.125) and close(Metrics.severity(all.TEMPERATURE, 38.5), 0.375))
    assert(not Metrics.problem(all.TEMPERATURE, 37.8) and Metrics.problem(all.TEMPERATURE, 38.2) and Metrics.problem(all.TEMPERATURE, 35.9))
    -- Words for it: under a quarter good, under three quarters warn, else bad.
    assert(Metrics.tone(all.HUNGER, 0.3) == "warn" and Metrics.tone(all.HUNGER, 0.5) == "bad" and Metrics.tone(all.HUNGER, 0.1) == "good")
    -- A player's own line for Hunger (0.45, the third tier): 0.3 is two thirds of the way there, so fine (1/6).
    assert(not Metrics.problem(all.HUNGER, 0.3, 0.45) and close(Metrics.severity(all.HUNGER, 0.3, 0.45), 1 / 6))
    -- Moodles read as tiers: Bleeding 2 is a problem; Well fed never is.
    assert(Metrics.problem(all.BLEEDING, 2) and close(Metrics.severity(all.BLEEDING, 2), (2 + 0.5) / 4))
    assert(not Metrics.problem(all.FOOD_EATEN, 3) and Metrics.severity(all.FOOD_EATEN, 3) == 0)
    -- Carried: 6 of 12 is half, no problem; past what can be carried (the Heavy Load line, 1) it is.
    assert(not Metrics.problem(all.carry, 0.5) and Metrics.problem(all.carry, 1.1) and all.carry.format(0.5, player) == "6.0 / 12")
    -- Body weight in its band: 45 kg red, 80 healthy. Calories between the game's lines are fine.
    local Nutrition = require "SecondNature/Autopilot/Nutrition"
    assert(Metrics.tone(all.weight, 45) == "bad" and Nutrition.band(45).tone == "bad" and Metrics.tone(all.weight, 80) == "good")
    local gain, loss = Nutrition.lines(80, false, false)
    assert(not Metrics.problem(all.calories, (gain + loss) / 2, nil, player) and Metrics.problem(all.calories, loss - 100, nil, player))
    assert(Metrics.problem(all.proteins, -350) and not Metrics.problem(all.proteins, 0))
    print("hud: how bad each value is, smooth between the moodle's tier lines or from the warning line")
end

do
    -- Colours along the ramps, from their stops: standard 0 green (0.45, 0.79,
    -- 0.51), 0.5 amber (0.96, 0.71, 0.28); 0.375 half way between the 0.25 stop
    -- (0.80, 0.82, 0.36) and amber. At moodle tiers, 0.6 takes tier 2's (0.5).
    local c = {}
    Style.rampInto(c, "standard", 0)
    assert(close(c.r, 0.45) and close(c.g, 0.79) and close(c.b, 0.51))
    Style.rampInto(c, "standard", 0.375)
    assert(close(c.r, 0.88) and close(c.g, 0.765) and close(c.b, 0.32))
    Style.rampInto(c, "standard", 0.6, true)
    assert(close(c.r, 0.96) and close(c.g, 0.71) and close(c.b, 0.28))
    Style.rampInto(c, "colourblind", 1)
    assert(close(c.r, 0.84) and close(c.g, 0.37) and close(c.b, 0))
    -- Quiet when fine: the green half way to grey (x 0.55 + 0.30).
    Style.calmInto(c, "standard")
    assert(close(c.r, 0.45 * 0.55 + 0.3) and close(c.g, 0.79 * 0.55 + 0.3))
    print("hud: colours along the ramps, smooth or at moodle tiers, quiet while fine")
end

do
    local all = D.byId(Metrics.all())
    -- Names are the game's own (its stats panel's): FATIGUE is Fatigue, not a
    -- word of ours; a stat the game has no name for is its id in words.
    assert(all.HUNGER.label == "Hunger" and all.ENDURANCE.label == "Endurance" and all.OthermodHomesick.label == "Othermod homesick")
    assert(Metrics.gameName("FATIGUE") == "Fatigue" and Metrics.gameName("INTOXICATION") == "Intoxication")
    assert(Metrics.gameName("NICOTINE_WITHDRAWAL") == "Stress From Nicotine Withdrawal" and Metrics.gameName("FOOD_SICKNESS") == "Food Sickness")
    assert(Metrics.gameName("OthermodHomesick") == nil)
    assert(HudSettings.flipped(0, all.HUNGER) and not HudSettings.flipped(0, all.STRESS))
    assert(Metrics.text(all.HUNGER, 0.25, true, player) == "75%" and Metrics.fraction(all.HUNGER, 0.25, true) == 0.75)
    assert(Metrics.text(all.HUNGER, 0, true, player) == "100%" and Metrics.text(all.HUNGER, 1, true, player) == "0%")
    assert(Metrics.text(all.health, 80, true, player) == "20%")
    -- Health and Morale are good high: full when fine already, not flipped.
    assert(not HudSettings.flipped(0, all.health) and HudSettings.direction(0, all.health) == "left" and not HudSettings.flipped(0, all.MORALE))
    -- An explicit global setting includes the other needs.
    HudSettings.set(0, "needs", "left")
    assert(HudSettings.flipped(0, all.HUNGER) and HudSettings.flipped(0, all.STRESS))
    -- Not Infection, Pain and the like: they run up as the game keeps them.
    assert(not HudSettings.flipped(0, all.infection))
    assert(Metrics.labelFor(all.HUNGER, true) == "Hunger" and Metrics.text(all.HUNGER, 0.04, true, player) == "96%")
    assert(close(Metrics.fraction(all.HUNGER, 0.04, true), 0.96))
    HudSettings.set(0, "needs", nil)
    -- One stat turned its own way, and back (nothing stored).
    HudSettings.setDirection(0, all.infection, "left")
    assert(HudSettings.flipped(0, all.infection) and Metrics.labelFor(all.infection, true) == "Infection")
    HudSettings.setDirection(0, all.infection, "need")
    assert(HudSettings.store(0)["dir.infection"] == nil, "back to its own way, nothing stored")
    -- Not a percentage (carried weight), not one-way (temperature), no direction (another mod's): never flipped.
    HudSettings.setDirection(0, all.carry, "left")
    assert(not HudSettings.flipped(0, all.carry) and not HudSettings.flipped(0, all.TEMPERATURE) and not HudSettings.flipped(0, all.OthermodHomesick))
    HudSettings.set(0, "dir.carry", nil)
    assert(Metrics.text(all.TEMPERATURE, 37.2, false, player) == "37.2 C")
    print("hud: reversed bar percentages, global and per-stat directions, native units")
end

do
    -- A registry that returns the other survival stats out of order.
    local registered = CharacterStat.REGISTRY:values().opaque
    for _, id in ipairs({"FATIGUE", "THIRST"}) do
        local stat = setmetatable({id = id}, {__index = CharacterStat.HUNGER})
        CharacterStat[id], registered[#registered + 1] = stat, stat
    end
    local function survival(num)
        local out = {}
        for _, m in ipairs(HudSettings.metrics(num)) do
            if m.group == "Survival" then out[#out + 1] = m.id .. "=" .. HudSettings.direction(num, m) end
        end
        return table.concat(out, ",")
    end
    assert(survival(0) == "health=left,ENDURANCE=left,HUNGER=left,THIRST=left,FATIGUE=need", survival(0))
    Store.save("autopilot/hud-2", {settings = 2, needs = "need", ["dir.THIRST"] = "left", order = "FATIGUE,HUNGER,THIRST,ENDURANCE,health"})
    assert(survival(2) == "FATIGUE=need,HUNGER=need,THIRST=left,ENDURANCE=left,health=left", survival(2))
    for _, id in ipairs({"THIRST", "FATIGUE"}) do CharacterStat[id] = nil; table.remove(registered) end
end

do
    local all = D.byId(Metrics.all())
    -- How each shows: by default Hunger is Auto, Morale Off, Infection only as a problem.
    assert(HudSettings.mode(0, all.HUNGER) == "auto" and HudSettings.mode(0, all.MORALE) == "off" and HudSettings.mode(0, all.infection) == "problem")
    assert(HudSettings.visible(0, all.HUNGER, false) and not HudSettings.visible(0, all.infection, false) and HudSettings.visible(0, all.infection, true))
    -- Only show problems: Auto waits for a problem; Always does not.
    HudSettings.set(0, "onlyProblems", true)
    assert(not HudSettings.visible(0, all.HUNGER, false) and HudSettings.visible(0, all.HUNGER, true))
    HudSettings.setMode(0, all.HUNGER, "always")
    assert(HudSettings.visible(0, all.HUNGER, false))
    HudSettings.setMode(0, all.HUNGER, "auto")
    assert(HudSettings.store(0)["mode.HUNGER"] == nil, "the default is stored as nothing")
    HudSettings.set(0, "onlyProblems", nil)
    -- Settings from before (shown, pinned) read the same way.
    HudSettings.set(0, "pin.MORALE", true)
    assert(HudSettings.mode(0, all.MORALE) == "always")
    HudSettings.set(0, "pin.MORALE", nil); HudSettings.set(0, "show.HUNGER", false)
    assert(HudSettings.mode(0, all.HUNGER) == "off")
    HudSettings.set(0, "show.HUNGER", nil)
    -- Saved and read back after a reload; a key with a colon (another mod's stat) too.
    assert(HudSettings.get(0, "width") == 230 and HudSettings.get(0, "theme") == "field" and HudSettings.get(0, "opacity") == 0.72)
    HudSettings.set(0, "width", 300); HudSettings.set(0, "theme", "ember")
    HudSettings.setMode(0, all.MORALE, "always"); HudSettings.setWarn(0, all.HUNGER, 0.45)
    HudSettings.setGroupHidden(0, "Mental", true); HudSettings.setFolded(0, "Body", true)
    HudSettings.set(0, "mode.OtherMod:Need", "always")
    HudSettings.forget()
    assert(HudSettings.get(0, "width") == 300 and HudSettings.get(0, "theme") == "ember" and HudSettings.mode(0, all.MORALE) == "always")
    assert(HudSettings.warn(0, all.HUNGER) == 0.45 and HudSettings.groupHidden(0, "Mental") and HudSettings.folded(0, "Body"))
    assert(HudSettings.store(0)["mode.OtherMod:Need"] == "always")
    -- Reset one tab at a time: Style takes the theme only; Warnings the lines;
    -- Stats the modes, order, groups; Layout the width. Places are kept.
    CoreHud.set(0, "autopilot.vitals.x", 0.25)
    HudSettings.reset(0, "style")
    assert(HudSettings.get(0, "theme") == "field" and HudSettings.get(0, "width") == 300 and HudSettings.warn(0, all.HUNGER) == 0.45)
    HudSettings.reset(0, "warnings")
    assert(HudSettings.warn(0, all.HUNGER) == 0.15 and HudSettings.mode(0, all.MORALE) == "always")
    HudSettings.reset(0, "stats")
    assert(HudSettings.mode(0, all.MORALE) == "off" and not HudSettings.groupHidden(0, "Mental") and not HudSettings.folded(0, "Body"))
    assert(HudSettings.store(0)["mode.OtherMod:Need"] == nil and HudSettings.get(0, "width") == 300)
    HudSettings.set(0, "theme", "night")
    HudSettings.reset(0, "all")
    assert(HudSettings.get(0, "width") == 230 and HudSettings.get(0, "theme") == "field" and CoreHud.get(0, "autopilot.vitals.x") == 0.25)
    CoreHud.set(0, "autopilot.vitals.x", nil)
    -- Settings from before 0.9 had one background for both panels: the
    -- figure's starts from it (once); the Vitals panel keeps it.
    Store.save("autopilot/hud-0", {opacity = 0, width = 260})
    HudSettings.forget()
    assert(HudSettings.get(0, "bodyOpacity") == 0 and HudSettings.get(0, "opacity") == 0 and HudSettings.get(0, "width") == 260)
    HudSettings.set(0, "bodyOpacity", 0.5)
    HudSettings.forget()
    assert(HudSettings.get(0, "bodyOpacity") == 0.5, "migrated once, then the player's")
    HudSettings.reset(0, "all"); HudSettings.set(0, "opacity", nil)
    -- Saved before the frames were the core HUD's: their settings move there once. A place in pixels becomes a share of
    -- the 1920 x 1080 screen (400 / 1920 = 0.208333, 300 / 1080 = 0.277778); a separated figure stays separated.
    Store.save("autopilot/hud-0", {settings = 2, ["vitals.x"] = 400, ["vitals.y"] = 300, dock = false, lock = true, theme = "ember"})
    HudSettings.forget()
    assert(HudSettings.get(0, "lock") == true and HudSettings.get(0, "theme") == "ember")
    assert(CoreHud.get(0, "autopilot.vitals.x") == 0.208333 and CoreHud.get(0, "autopilot.vitals.y") == 0.277778)
    assert(CoreHud.get(0, "autopilot.body.dock") == "none" and hudFrames().lock == true)
    local left = hudFile()
    assert(left.settings == 3 and left.lock == nil and left["vitals.x"] == nil and left.dock == nil and left.theme == "ember", "moved, not copied")
    for _, key in ipairs({"autopilot.vitals.x", "autopilot.vitals.y", "autopilot.body.dock"}) do CoreHud.set(0, key, nil) end
    HudSettings.reset(0, "all")
    -- Reset everything brings the panels back too, even hidden with the HUD key.
    HudSettings.set(0, "hidden", true)
    HudSettings.reset(0, "all")
    assert(HudSettings.get(0, "hidden") == false and CoreHud.get(0, "hidden") == false)
    -- A temperature line of 0 counts any step off as past it, and 37 exactly as fine (not a broken number).
    assert(Metrics.severity(all.TEMPERATURE, 37, 0) == 0 and Metrics.severity(all.TEMPERATURE, 37.1, 0) > 0.25)
    -- Sliders on their steps and inside their range: 237 px is 240; 9999 is 600; 72% shows as "72%".
    local width = HudSettings.byKey.width
    assert(HudSettings.clampSlider(width, 237) == 240 and HudSettings.clampSlider(width, 9999) == 600)
    assert(HudSettings.format(HudSettings.byKey.opacity, 0.72) == "72%" and HudSettings.label("width", 300) == "300 px")
    -- The player's order: Endurance put before Hunger, within Survival only.
    assert(HudSettings.place(0, all.ENDURANCE, all.HUNGER))
    local ids = {}
    for _, m in ipairs(Metrics.all(HudSettings.rank(0))) do if m.group == "Survival" then ids[#ids + 1] = m.id end end
    assert(table.concat(ids, ",") == "health,ENDURANCE,HUNGER", table.concat(ids, ","))
    -- Put last of its group: after Hunger.
    HudSettings.place(0, all.ENDURANCE, nil)
    ids = {}
    for _, m in ipairs(Metrics.all(HudSettings.rank(0))) do if m.group == "Survival" then ids[#ids + 1] = m.id end end
    assert(table.concat(ids, ",") == "health,HUNGER,ENDURANCE", table.concat(ids, ","))
    HudSettings.set(0, "order", nil)
    -- Nutrition off in the sandbox: no weight or food rows. No registry to read: the stats known by name still come.
    SandboxVars = {Nutrition = false}
    local off = D.byId(Metrics.all())
    assert(not off.weight and not off.calories and not off.proteins and off.carry)
    SandboxVars = nil
    local registry = CharacterStat.REGISTRY
    CharacterStat.REGISTRY = nil
    local fallback = D.byId(Metrics.all())
    assert(fallback.HUNGER and fallback.STRESS and not fallback.ZOMBIE_INFECTION)
    CharacterStat.REGISTRY = registry
    print("hud: how each stat shows, settings saved and read back, reset a tab or everything, order within a group")
end

-- The pieces, as Hud.install puts them in the core's HUD.
CoreHud.piece("autopilot", "vitals", require("SecondNature/Autopilot/Hud/Vitals").piece())
CoreHud.piece("autopilot", "body", require("SecondNature/Autopilot/Hud/Body").piece())

-- The rows a panel shows: headings and stats, by the label it shows.
local function labels(state)
    local out = {}
    for _, row in ipairs(state.rows) do out[#out + 1] = row.heading or row.label end
    return table.concat(out, ",")
end
-- A right-click as the game sends it: pressed, then let go, on the frame.
local function rightClick(frame, x, y)
    frame:onRightMouseDown(x, y)
    return frame:onRightMouseUp(x, y)
end
-- The pieces as the core's HUD (Core/UI/Hud) holds them: each one's frame (what the player moves, resizes and clicks)
-- and what it shows (the piece's state for the survivor).
local Vitals, Figure = require "SecondNature/Autopilot/Hud/Vitals", require "SecondNature/Autopilot/Hud/Body"
local function stateOf(frame) return frame.key == "autopilot.vitals" and Vitals.stateOf(player) or Figure.stateOf(player) end
-- A frame of the game a second later, the piece read again.
local function tick(frame)
    D.now = D.now + 1000
    stateOf(frame).nextRefresh = 0
    frame:update()
end
-- The options of the newest menu, by name, and as a list.
local function newest()
    local menu = D.menus[#D.menus]
    local names, byName = {}, {}
    for _, o in ipairs(menu and menu.options or {}) do names[#names + 1] = o.name; byName[o.name] = o end
    return byName, table.concat(names, ","), menu
end
-- Where a frame was left, in pixels of an 800-wide, 600-high screen (the core keeps it as a share, to six decimals).
local function kept(key, axis) local share = CoreHud.get(0, key .. "." .. axis); return share and share * (axis == "x" and 800 or 600) end
local function near(a, b) return a ~= nil and math.abs(a - b) < 0.01 end

do
    -- The panel is made with the survivor, follows the settings, and goes when they die.
    HudSettings.set(0, "body", "off")
    Hud.sync(player)
    local vitals, vs = Hud.frame(0, "vitals"), Vitals.stateOf(player)
    assert(vitals and vitals.added)
    vitals:update()
    -- Shown by default here: Survival (Health, Endurance, Hunger),
    -- Mental (Stress), Body (Temperature; Infection and Cold only once
    -- a problem), Nutrition (Carried, Weight); Moodles only as problems.
    assert(labels(vs) == "Survival,Overall Body Health,Endurance,Hunger,Mental,Stress,Body,Temperature,Nutrition,Carried,Weight", labels(vs))
    -- One problem (Hunger 0.3, past 0.15): the title says so.
    assert(vs.problems == 1 and vs.summary == "1 to watch")
    D.drawn = {}
    vitals:prerender(); vitals:render()
    local text = table.concat(D.drawn, "|")
    assert(text:find("VITALS", 1, true) and text:find("1 to watch", 1, true) and text:find("Hunger", 1, true) and text:find("70%", 1, true)
        and text:find("6.0 / 12", 1, true), text)
    local all = D.byId(Metrics.all())
    -- Keep compact rows compact, but show additional precision when the player inspects one.
    do
        local function hover(id)
            for _, row in ipairs(vs.rows) do
                if row.metric and row.metric.id == id then
                    return row, assert(vs:tipAt(row.left + 1, row.top + 1))
                end
            end
            error("missing vital " .. id)
        end
        local previousHunger = D.values.Hunger
        D.values.Hunger = 0.0034
        tick(vitals)
        local row, tip = hover("HUNGER")
        assert(row.text == "100%" and not row.problem)
        assert(tip:find("99.66%", 1, true), "hover must distinguish 99.66% from rounded 100%")

        HudSettings.setDirection(0, all.HUNGER, "need")
        tick(vitals)
        row, tip = hover("HUNGER")
        assert(row.text == "0%" and tip:find("0.34%", 1, true), tip)
        HudSettings.setWarn(0, all.HUNGER, 0.1542)
        D.values.Hunger = 0.1544
        tick(vitals)
        row, tip = hover("HUNGER")
        assert(row.problem and row.text == "15%" and tip:find("15.44%", 1, true)
            and tip:find("Counts as a problem above 15.42%.", 1, true), tip)

        HudSettings.setDirection(0, all.HUNGER, "left")
        tick(vitals)
        row, tip = hover("HUNGER")
        assert(row.problem and row.text == "85%" and tip:find("84.56%", 1, true)
            and tip:find("Counts as a problem below 84.58%.", 1, true), tip)
        local temperature, temperatureTip = hover("TEMPERATURE")
        assert(temperatureTip:find(temperature.text, 1, true) and temperature.text:find(" C", 1, true), temperatureTip)
        local carry, carryTip = hover("carry")
        assert(carry.text == "6.0 / 12" and carryTip:find("6.0 / 12", 1, true), carryTip)

        HudSettings.set(0, "decimals", "right")
        HudSettings.set(0, "values", "bar")
        tick(vitals)
        row, tip = hover("HUNGER")
        assert(row.valueBeside and not row.valueInBar and row.text == "84.56%" and close(row.fraction, 0.8456))
        assert(tip:find("85%", 1, true) and not tip:find("84.56%", 1, true)
            and tip:find("Counts as a problem below 84.58%.", 1, true), tip)
        temperature, temperatureTip = hover("TEMPERATURE")
        assert(temperature.valueInBar and temperatureTip:find(temperature.text, 1, true) and temperature.text:find(" C", 1, true))
        HudSettings.set(0, "values", "off")
        tick(vitals)
        row, tip = hover("HUNGER")
        assert(not row.valueInBar and not row.valueBeside and tip:find("84.56%", 1, true))
        HudSettings.set(0, "values", nil)
        HudSettings.set(0, "decimals", nil)
        HudSettings.setWarn(0, all.HUNGER, nil)
        D.values.Hunger = previousHunger
        tick(vitals)
        print("hud: percentage hover distinguishes close readings and warning lines without changing compact rows or native units")
    end
    D.values.Endurance = 0.75
    tick(vitals)
    local endurance = vs.rows[3]
    assert(endurance.problem and endurance.text == "75%" and vs:tipFor(endurance):find("Counts as a problem at or below 75%.", 1, true))
    HudSettings.setDirection(0, all.ENDURANCE, "need")
    tick(vitals)
    endurance = vs.rows[3]
    assert(endurance.problem and endurance.text == "25%" and vs:tipFor(endurance):find("Counts as a problem at or above 25%.", 1, true))
    HudSettings.setDirection(0, all.ENDURANCE, "left")
    D.values.Endurance = 0.9
    -- Losing 20 of 100 health fills an up-counting bar to 20%. Below 75 health
    -- becomes a warning above 25% lost; carried weight stays in native units.
    HudSettings.setDirection(0, all.health, "need")
    D.health = 80
    tick(vitals)
    local health = vs.rows[2]
    local tip = vs:tipFor(health)
    assert(health.text == "20%" and close(health.fraction, 0.2) and tip:find("Counts as a problem above 25%", 1, true), tip)
    assert(not tip:find("counts down", 1, true), tip)
    HudSettings.setDirection(0, all.health, "left")
    D.health = 100
    HudSettings.set(0, "dir.carry", "left")
    tick(vitals)
    local carry = vs.rows[10]
    local loadTip = vs:tipFor(carry)
    assert(carry.text == "6.0 / 12" and loadTip:find("Counts as a problem above 12.0 / 12", 1, true), loadTip)
    HudSettings.set(0, "dir.carry", nil)
    -- Bleeding (tier 2) is a problem now: the Moodles group appears with it.
    D.moodleLevels.BLEEDING = 2
    tick(vitals)
    assert(labels(vs):find("Moodles,Bleeding", 1, true) and vs.problems == 2 and vs.summary == "2 to watch", labels(vs))
    D.moodleLevels.BLEEDING = nil
    -- A folded group keeps its heading and counts its problems; its rows go.
    HudSettings.setFolded(0, "Survival", true)
    tick(vitals)
    assert(vs.rows[1].heading == "Survival" and vs.rows[1].folded and vs.rows[1].problems == 1 and vs.rows[2].heading == "Mental", labels(vs))
    assert(vs.rows[1].countText == "1")
    -- A click on its heading opens it again; hidden from the settings, a group is gone.
    vs:clicked(10, vs.rows[1].top + 2)
    tick(vitals)
    assert(not HudSettings.folded(0, "Survival") and vs.rows[2].label == "Overall Body Health")
    HudSettings.setGroupHidden(0, "Mental", true)
    tick(vitals)
    assert(not labels(vs):find("Mental", 1, true) and not labels(vs):find("Stress", 1, true))
    HudSettings.setGroupHidden(0, "Mental", false)
    -- With only problems on, a folded group that holds none goes too: nothing
    -- showing still means nothing is wrong. (Survival holds Hunger's.)
    HudSettings.setFolded(0, "Body", true); HudSettings.setFolded(0, "Survival", true)
    Hud.set(player, "onlyProblems", true)
    tick(vitals)
    assert(labels(vs) == "Survival", labels(vs))
    Hud.set(player, "onlyProblems", false)
    HudSettings.setFolded(0, "Body", false); HudSettings.setFolded(0, "Survival", false)
    -- Click a heading to fold it, off: a click does nothing.
    HudSettings.set(0, "foldClick", false)
    tick(vitals)
    vs:clicked(10, vs.rows[1].top + 2)
    assert(not HudSettings.folded(0, "Survival"))
    HudSettings.set(0, "foldClick", nil)
    -- Only problems: Hunger shows; the rest is fine and hides, unless Always.
    Hud.set(player, "onlyProblems", true)
    tick(vitals)
    assert(labels(vs) == "Survival,Hunger", labels(vs))
    local all = D.byId(Metrics.all())
    HudSettings.setMode(0, all.MORALE, "always")
    tick(vitals)
    assert(labels(vs) == "Survival,Hunger,Mental,Morale", labels(vs))
    -- Nothing wrong at all: the panel says so instead of showing an empty box.
    values.Hunger = 0.05
    HudSettings.setMode(0, all.MORALE, "off")
    tick(vitals)
    D.drawn = {}
    vitals:prerender(); vitals:render()
    assert(#vs.rows == 0 and vs.summary == "All well" and table.concat(D.drawn, "|"):find("All well", 1, true))
    values.Hunger = 0.3
    Hud.set(player, "onlyProblems", false)
    -- The right-click menu: the frame's Lock in place and Hide this panel, then the panel's own (the settings window,
    -- the quick toggles, the groups), then the frame's place.
    D.menus = {}
    rightClick(vitals, 10, 5)
    local options, names = newest()
    assert(names == "Lock in place,Hide this panel,HUD settings...,Only show problems,Fold all groups,Open all groups,Reset position", names)
    options["Fold all groups"].fn()
    assert(HudSettings.folded(0, "Survival") and HudSettings.folded(0, "Nutrition"), "folded them all")
    options["Open all groups"].fn()
    assert(not HudSettings.folded(0, "Survival"))
    options["Hide this panel"].fn()
    assert(Hud.frame(0, "vitals") == nil and not vitals.added and HudSettings.get(0, "vitals") == false, "hidden from its own menu")
    Hud.set(player, "vitals", true)
    assert(Hud.frame(0, "vitals") and HudSettings.store(0).vitals == nil, "turned back on: the default, stored as nothing")
    -- The HUD key hides every panel and brings them back, each panel's own choice untouched.
    Hud.toggle(player)
    assert(Hud.frame(0, "vitals") == nil and HudSettings.get(0, "vitals") == true)
    Hud.toggle(player)
    assert(Hud.frame(0, "vitals"), "the HUD key brings them back")
    -- Set to cycle: every stat, then only problems, then hidden, then every stat again.
    HudSettings.set(0, "keyAction", "cycle")
    Hud.toggle(player)
    assert(HudSettings.get(0, "onlyProblems") == true and Hud.frame(0, "vitals"))
    Hud.toggle(player)
    assert(HudSettings.get(0, "hidden") == true and Hud.frame(0, "vitals") == nil and HudSettings.get(0, "onlyProblems") == false)
    Hud.toggle(player)
    assert(HudSettings.get(0, "hidden") == false and Hud.frame(0, "vitals") and HudSettings.get(0, "onlyProblems") == false)
    HudSettings.set(0, "keyAction", nil)
    -- Hidden with the key: turning on a panel that was off brings the HUD back.
    Hud.toggle(player)
    Hud.set(player, "body", "always")
    assert(Hud.frame(0, "vitals") and Hud.frame(0, "body") and HudSettings.get(0, "hidden") == false)
    Hud.set(player, "body", "off")
    -- The survivor dies: the panel goes.
    D.dead = true
    Hud.sync(player)
    assert(Hud.frame(0, "vitals") == nil)
    D.dead = false
    Hud.sync(player)
    print("hud: rows by group, problems counted in the title and on folded groups, hidden groups, only problems, quick menu, HUD key")
end

do
    -- The layout, worked out by hand. Rows 16 + 7 = 23 high, headings too; the
    -- title bar 16 + 7, rows from 25, 6 below. Survival (3), Mental (1), Body
    -- (1), Nutrition (2): 4 headings and 7 stats, 253 px: 25 + 253 + 6 = 284.
    function getPlayerScreenLeft() return 0 end
    function getPlayerScreenTop() return 0 end
    function getPlayerScreenWidth() return 800 end
    function getPlayerScreenHeight() return 600 end
    local vitals, vs = Hud.frame(0, "vitals"), Vitals.stateOf(player)
    tick(vitals)
    assert(vitals.width == 230 and vitals.height == 284, vitals.width .. "x" .. vitals.height)
    -- The hover boxes are the current rows': a heading is no stat (no tooltip).
    assert(vs:rowAt(10, 30) == vs.rows[1] and vs.rows[1].heading and vs:rowAt(10, 50) == vs.rows[2])
    assert(vs:tipAt(10, 30) == nil and vs:tipAt(10, 50):find("Overall Body Health", 1, true))
    -- Compact: 16 + 3 a row, padding 6 (4 below): 25 + 11 x 19 + 4 = 238.
    HudSettings.set(0, "compact", true)
    tick(vitals)
    assert(vitals.height == 238, vitals.height)
    HudSettings.set(0, "compact", nil)
    -- Two columns: the second starts at the heading nearest half of 253 px
    -- (Mental at 92, Body at 138, Nutrition at 184): Body. Survival and Mental
    -- (6 rows, 138) on the left: 25 + 138 + 6 = 169 high, 460 wide.
    HudSettings.set(0, "columns", 2)
    tick(vitals)
    assert(vitals.width == 460 and vitals.height == 169 and vs.rows[7].heading == "Body" and vs.rows[7].x0 == 230 and vs.rows[7].y == 25,
        vitals.width .. "x" .. vitals.height)
    -- No room for two side by side (a 400 px screen): one column.
    function getPlayerScreenWidth() return 400 end
    tick(vitals)
    assert(vitals.width == 230)
    function getPlayerScreenWidth() return 800 end
    HudSettings.set(0, "columns", nil)
    -- Cut at the screen's edge: 150 px leaves 150 - 25 - 6 = 119, less a line
    -- for "+N more" (18): 101: Survival, Health, Endurance, Hunger (92) fit,
    -- Mental (115) does not, nor anything after it. Four stats counted.
    function getPlayerScreenHeight() return 150 end
    tick(vitals)
    local shown = {}
    for _, row in ipairs(vs.rows) do if row.shown then shown[#shown + 1] = row.heading or row.label end end
    assert(table.concat(shown, ",") == "Survival,Overall Body Health,Endurance,Hunger" and vs.more == 4 and vs.moreText == "+4 more (screen edge)",
        table.concat(shown, ",") .. " " .. vs.more)
    -- On the screen whole: the frame moved up as far as it needed.
    assert(vitals.y >= 0 and vitals.y + vitals.height <= 150, vitals.y .. " " .. vitals.height)
    function getPlayerScreenHeight() return 600 end
    -- Values in the bar: the bar as tall as the text plus 2, the value on it; too narrow, beside it.
    HudSettings.set(0, "values", "bar")
    tick(vitals)
    local health = vs.rows[2]
    assert(health.barH == 18 and health.valueInBar and not health.valueBeside)
    HudSettings.set(0, "values", nil)
    -- Segments: split at the moodle's lines as the bar reads (Hunger counts
    -- up: its lines 0.15, 0.25, 0.45, 0.7 where they are; counting down, the
    -- other way round, at 0.3, 0.55, 0.75, 0.85).
    local clock = require "SecondNature/Autopilot/MoodleClock"
    values.Hunger = 0.2
    clock.sample(player, 0)
    tick(vitals)
    values.Hunger = 0.29
    clock.sample(player, 10)
    HudSettings.set(0, "needs", "need")
    HudSettings.set(0, "bar", "segments")
    tick(vitals)
    local food = vs.rows[4]
    assert(#food.segments == 5 and close(food.segments[1][2], 0.15) and close(food.segments[4][2], 0.7) and food.segments[5][2] == 1)
    assert(food.trend == 1 and food.worsening)
    values.Hunger = 0.3
    HudSettings.set(0, "needs", "left"); tick(vitals)
    food = vs.rows[4]
    assert(#food.segments == 5 and close(food.segments[1][2], 0.3) and close(food.segments[4][2], 0.85) and food.segments[5][2] == 1)
    -- With 70% remaining, the bar falls toward hunger as a problem below 85%.
    local tip = vs:tipFor(food)
    assert(tip:find("Hunger", 1, true) and tip:find("70%", 1, true) and tip:find("Counts as a problem below 85%", 1, true), tip)
    assert(food.trend == -1 and food.worsening)
    -- A reversal between game-minute updates: the panel follows this
    -- reading even though the long forecast and the rounded 70% haven't changed.
    values.Hunger, D.health = 0.299, 99.96
    tick(vitals)
    food = vs.rows[4]
    assert(clock.rate(player, "HUNGRY") > 0 and food.text == "70%")
    assert(food.trend == 1 and food.worsening == false, "the remaining bar is rising now")
    assert(vs.rows[2].trend == -1 and vs.rows[2].worsening, "health has no moodle clock")
    -- The actual arrow heads: a single top point for up, a bottom point for down.
    local arrows, draw = {}, vitals.drawTextureAllPoint
    function vitals:drawTextureAllPoint(_, x1, y1, x2, y2, x3, y3, x4, y4)
        if close(y3 - y1, 4.9) and y1 == y2 and y3 == y4 then arrows[#arrows + 1] = x1 == x2 and "up" or "down" end
    end
    vitals:prerender(); vitals:render()
    assert(table.concat(arrows, ",") == "down,up", table.concat(arrows, ","))
    local right = food.valueRight
    arrows = {}
    tick(vitals)
    vitals:prerender(); vitals:render()
    vitals.drawTextureAllPoint = draw
    assert(#arrows == 0 and vs.rows[4].trend == 0 and vs.rows[2].trend == 0 and vs.rows[4].valueRight == right, "flat, no moving column")
    HudSettings.set(0, "trend", false)
    values.Hunger = 0.4
    tick(vitals)
    assert(vs.rows[4].trend == 0)
    HudSettings.set(0, "trend", nil)
    values.Hunger, D.health = 0.3, 100
    tick(vitals)
    assert(vs.rows[4].trend == 0 and vs.rows[2].trend == 0, "first reading after enabling")
    clock.forget(player)
    HudSettings.set(0, "needs", nil)
    HudSettings.set(0, "bar", nil)
    -- The first notch on the default Hunger bar marks 30% remaining.
    tick(vitals)
    food = vs.rows[4]
    assert(#food.ticks == 4 and food.ticks[1] == food.barX + math.floor(food.barW * 0.3 + 0.5))
    -- The horizontal strip: cells side by side in one line on a wide screen,
    -- wrapping on a narrow one; titled and counted as before.
    -- (No pictures in these doubles: each cell is twice 74 wide, 148; seven need a 1600 px screen.)
    function getPlayerScreenWidth() return 1600 end
    HudSettings.set(0, "columns", "strip")
    tick(vitals)
    local ys = {}
    for _, row in ipairs(vs.rows) do if row.metric then ys[row.y] = true end end
    local lines = 0
    for _ in pairs(ys) do lines = lines + 1 end
    assert(lines == 1, "one line")
    function getPlayerScreenWidth() return 300 end
    tick(vitals)
    ys, lines = {}, 0
    for _, row in ipairs(vs.rows) do if row.metric then ys[row.y] = true end end
    for _ in pairs(ys) do lines = lines + 1 end
    assert(lines > 1 and vitals.width <= 300, "wraps")
    -- The strip draws no headings: a folded group's stats still show there, and
    -- it sizes itself to its cells, so it has no resize grip.
    HudSettings.setFolded(0, "Survival", true)
    tick(vitals)
    assert(vs.rows[2].label == "Overall Body Health" and not vitals:inGrip(vitals.width - 4, vitals.height - 4))
    HudSettings.setFolded(0, "Survival", false)
    function getPlayerScreenWidth() return 800 end
    HudSettings.set(0, "columns", nil)
    tick(vitals)
    print("hud: rows, compact rows, two columns, cut at the edge, values in the bar, segments, notches, the strip")
end

do
    -- Moving: hold the button (0.4 s), then drag. Pressed at (500, 500) on a
    -- row (not the title bar), the mouse wandering 20 px before the hold is up:
    -- not a hold, nothing moves.
    local vitals, vs = Hud.frame(0, "vitals"), Vitals.stateOf(player)
    tick(vitals)
    local x0, y0 = vitals.x, vitals.y
    D.button, D.mouseX, D.mouseY = true, 500, 500
    vitals:onMouseDown(20, 60)
    D.now = D.now + 200; vitals:update()
    D.mouseX = 520
    D.now = D.now + 400; vitals:update()
    assert(not vitals.moving and vitals.x == x0, "wandered: no move")
    D.button = false; vitals:onMouseUp(20, 60)
    -- Held still for 0.45 s: it lifts, follows the mouse (+100, +60), and is
    -- remembered where it is let go, even outside the panel.
    D.button, D.mouseX, D.mouseY = true, 500, 500
    vitals:onMouseDown(20, 60)
    D.now = D.now + 450; vitals:update()
    assert(vitals.moving, "lifted after the hold")
    D.mouseX, D.mouseY = 600, 560
    vitals:update()
    assert(vitals.x == x0 + 100 and vitals.y == y0 + 60, vitals.x .. "," .. vitals.y)
    D.button = false; vitals:onMouseUpOutside(0, 0)
    assert(not vitals.moving and near(kept("autopilot.vitals", "x"), x0 + 100) and near(kept("autopilot.vitals", "y"), y0 + 60))
    -- The title bar holds like the rest: a quick drag across it moves nothing.
    D.button, D.mouseX, D.mouseY = true, 300, 300
    vitals:onMouseDown(20, 5)
    D.now = D.now + 100; D.mouseX = 330; vitals:update()
    assert(not vitals.moving)
    D.button = false; vitals:onMouseUp(20, 5)
    assert(near(kept("autopilot.vitals", "x"), x0 + 100))
    -- Hold to move set to Instant: a press moves it at once, anywhere.
    HudSettings.set(0, "hold", 0)
    vitals:update()
    D.button, D.mouseX, D.mouseY = true, 300, 300
    vitals:onMouseDown(20, 60)
    assert(vitals.moving)
    D.mouseX = 330; vitals:update()
    D.button = false; vitals:onMouseUp(20, 60)
    assert(near(kept("autopilot.vitals", "x"), x0 + 130))
    HudSettings.set(0, "hold", nil)
    -- Locked: no hold moves it.
    HudSettings.set(0, "lock", true)
    vitals:update()
    D.button, D.mouseX, D.mouseY = true, 300, 300
    vitals:onMouseDown(20, 60)
    D.now = D.now + 2000; D.mouseX = 400; vitals:update()
    assert(not vitals.moving and near(kept("autopilot.vitals", "x"), x0 + 130))
    D.button = false; vitals:onMouseUp(20, 60)
    HudSettings.set(0, "lock", nil)
    -- A quick click on a heading folds it, and saves no place.
    vitals:resetPosition()
    tick(vitals)
    D.button = true
    vitals:onMouseDown(10, vs.rows[1].top + 2)
    D.now = D.now + 100
    D.button = false
    vitals:onMouseUp(10, vs.rows[1].top + 2)
    assert(HudSettings.folded(0, "Survival") and CoreHud.get(0, "autopilot.vitals.x") == nil)
    HudSettings.setFolded(0, "Survival", false)
    tick(vitals)
    -- Resize: the grip in the bottom right corner, dragged 50 px right: 280 wide
    -- (on 10 px steps); released, it is saved. Twice quickly: back to the default.
    D.button, D.mouseX, D.mouseY = true, 700, 700
    vitals:onMouseDown(vitals.width - 4, vitals.height - 4)
    assert(vitals.resizing)
    local revision = HudSettings.revision
    D.mouseX = 753; vitals:update()
    assert(HudSettings.get(0, "width") == 280)
    -- Laid out at once from the new width, without every setting reader hearing of it.
    assert(vitals.width == 280 and HudSettings.revision == revision, "a drag is not a settings change")
    D.button = false; vitals:onMouseUp(vitals.width - 4, vitals.height - 4)
    tick(vitals)
    assert(vitals.width == 280 and not vitals.resizing and hudFrames()["autopilot.vitals.width"] == 280)
    D.now = D.now + 1000
    vitals:onMouseDown(vitals.width - 4, vitals.height - 4); vitals:onMouseUp(vitals.width - 4, vitals.height - 4)
    D.now = D.now + 200
    vitals:onMouseDown(vitals.width - 4, vitals.height - 4); vitals:onMouseUp(vitals.width - 4, vitals.height - 4)
    tick(vitals)
    assert(vitals.width == 230 and HudSettings.isDefault(0, "width"), "double-click: the default size")
    -- Up or down: the height follows the arrangement. Dragged up by more than a
    -- third of its height, one column becomes two; dragged back down, one again.
    local tall = vitals.height
    D.button, D.mouseX, D.mouseY = true, 700, 700
    vitals:onMouseDown(vitals.width - 4, vitals.height - 4)
    D.mouseY = 700 - math.floor(tall / 3) - 2; vitals:update()
    assert(HudSettings.get(0, "columns") == 2 and vitals.width == 460 and vitals.height < tall, "two columns, shorter")
    D.mouseY = 700; vitals:update()
    assert(HudSettings.get(0, "columns") == 1 and vitals.height == tall, "back where it started mid-drag: one column again")
    D.mouseY = 700 - math.floor(tall / 3) - 2; vitals:update()
    D.button = false; vitals:onMouseUp(vitals.width - 4, vitals.height - 4)
    assert(hudFile().columns == 2, "saved on release")
    local short = vitals.height
    D.now = D.now + 1000
    D.button, D.mouseX, D.mouseY = true, 700, 700
    vitals:onMouseDown(vitals.width - 4, vitals.height - 4)
    D.mouseY = 700 + math.floor(short / 2) + 2; vitals:update()
    D.button = false; vitals:onMouseUp(vitals.width - 4, vitals.height - 4)
    tick(vitals)
    assert(HudSettings.get(0, "columns") == 1 and HudSettings.store(0).columns == nil and vitals.height == tall, "one column again")
    -- Wider and up at once: the width the drag set holds still while the pointer
    -- does, though the arrangement it switched to splits the drag differently.
    D.now = D.now + 1000
    D.button, D.mouseX, D.mouseY = true, 700, 700
    vitals:onMouseDown(vitals.width - 4, vitals.height - 4)
    D.mouseX, D.mouseY = 800, 700 - math.floor(tall / 3) - 2
    vitals:update()
    local held = vitals.width
    vitals:update(); vitals:update()
    assert(HudSettings.get(0, "columns") == 2 and vitals.width == held, "steady: " .. held)
    -- From the switch on, the right edge keeps to the pointer: 20 px further is 20 px wider.
    D.mouseX = 820; vitals:update()
    assert(vitals.width == held + 20, vitals.width .. " vs " .. held)
    D.button = false; vitals:onMouseUp(vitals.width - 4, vitals.height - 4)
    HudSettings.set(0, "width", nil); HudSettings.set(0, "columns", nil)
    tick(vitals)
    -- Where two columns would not fit side by side, dragging up keeps one.
    local wide = getPlayerScreenWidth
    function getPlayerScreenWidth() return 400 end
    D.now = D.now + 1000
    D.button, D.mouseX, D.mouseY = true, 300, 700
    vitals:onMouseDown(vitals.width - 4, vitals.height - 4)
    D.mouseY = 700 - math.floor(tall / 3) - 2; vitals:update()
    D.button = false; vitals:onMouseUp(vitals.width - 4, vitals.height - 4)
    assert(HudSettings.get(0, "columns") == 1 and HudSettings.store(0).columns == nil, "no room: one column")
    -- A screen with room for two: dragged up, two columns; then sideways at the
    -- same height, it stays two, though two no longer fit (the switch is made).
    function getPlayerScreenWidth() return 470 end
    tick(vitals)
    D.now = D.now + 1000
    D.button, D.mouseX, D.mouseY = true, 300, 700
    vitals:onMouseDown(vitals.width - 4, vitals.height - 4)
    D.mouseY = 700 - math.floor(tall / 3) - 2; vitals:update()
    assert(HudSettings.get(0, "columns") == 2 and vitals.width == 460, "two: " .. vitals.width)
    D.mouseX = 320; vitals:update()
    D.button = false; vitals:onMouseUp(vitals.width - 4, vitals.height - 4)
    assert(HudSettings.get(0, "columns") == 2, "still two")
    HudSettings.set(0, "columns", nil); HudSettings.set(0, "width", nil)
    function getPlayerScreenWidth() return 400 end
    tick(vitals)
    -- Already two columns (one shows for want of room): a drag sideways keeps the choice.
    HudSettings.set(0, "columns", 2); tick(vitals)
    D.now = D.now + 1000
    D.button, D.mouseX, D.mouseY = true, 300, 700
    vitals:onMouseDown(vitals.width - 4, vitals.height - 4)
    D.mouseX = 320; vitals:update()
    D.button = false; vitals:onMouseUp(vitals.width - 4, vitals.height - 4)
    assert(HudSettings.get(0, "columns") == 2, "kept")
    -- Dragged down to one and back up within the same drag: the two it started
    -- with comes back, though two still do not fit (it was never this drag's switch).
    D.now = D.now + 1000
    local startHeight = vitals.height
    D.button, D.mouseX, D.mouseY = true, 300, 700
    vitals:onMouseDown(vitals.width - 4, vitals.height - 4)
    D.mouseY = 700 + math.floor(startHeight / 2) + 2; vitals:update()
    assert(HudSettings.get(0, "columns") == 1, "down: one")
    D.mouseY = 700; vitals:update()
    assert(HudSettings.get(0, "columns") == 2, "back up: two again")
    -- One column shows (two do not fit), so sideways the edge keeps to the pointer: 40 px is 40 px.
    local before = vitals.width
    D.mouseX = 340; vitals:update()
    assert(vitals.width == before + 40, vitals.width .. " vs " .. before)
    D.button = false; vitals:onMouseUp(vitals.width - 4, vitals.height - 4)
    HudSettings.set(0, "columns", nil); HudSettings.set(0, "width", nil)
    getPlayerScreenWidth = wide
    tick(vitals)
    -- In two columns the grip's drag is split across them: 100 px wider is 50 a column.
    HudSettings.set(0, "columns", 2)
    tick(vitals)
    D.button, D.mouseX, D.mouseY = true, 700, 700
    vitals:onMouseDown(vitals.width - 4, vitals.height - 4)
    D.mouseX = 800; vitals:update()
    D.button = false; vitals:onMouseUp(vitals.width - 4, vitals.height - 4)
    assert(HudSettings.get(0, "width") == 280, tostring(HudSettings.get(0, "width")))
    HudSettings.set(0, "width", nil); HudSettings.set(0, "columns", nil)
    tick(vitals)
    -- While aiming, clicks pass through the panel to the world.
    local consumed
    vitals.javaObject = {setConsumeMouseEvents = function(_, v) consumed = v end}
    D.aiming = true; vitals:update()
    assert(consumed == false and vitals.passing)
    -- The panel's own handlers let the click go too (nil: not consumed), and nothing starts.
    assert(vitals:onMouseDown(20, 60) == nil and vitals.press == nil and vitals:onMouseUp(20, 60) == nil and vitals:onRightMouseDown(20, 60) == nil and vitals:onRightMouseUp(20, 60) == nil)
    D.aiming = false; vitals:update()
    assert(consumed == true and not vitals.passing)
    HudSettings.set(0, "clickThrough", false)
    D.aiming = true; vitals:update()
    assert(consumed == true, "not when turned off")
    D.aiming = false; HudSettings.set(0, "clickThrough", nil)
    vitals.javaObject = nil
    -- The survivor leaves the slot: the panel goes with them.
    local real = getSpecificPlayer
    getSpecificPlayer = function() return nil end
    vitals:update()
    assert(Hud.frame(0, "vitals") == nil and not vitals.added)
    getSpecificPlayer = real
    Hud.sync(player)
    print("hud: hold to move (a click or a wandering press never moves it), the title bar drags at once, lock, resize from the grip (both ways, laid out live), clicks through while aiming")
end

do
    -- The body figure. Wounds come from Wounds.read (its own tests cover the
    -- rules); here a list stands in for it.
    local Wounds = require "SecondNature/Autopilot/Wounds"
    local CareMenu = require "SecondNature/Autopilot/CareMenu"
    local wounds = {}
    local realOpen = CareMenu.openGameMenu
    Wounds.read = function() return wounds end
    local function part(name) return {name = name, bleeding = function() return name == "Hand_L" end} end
    local hand = part("Hand_L")
    local function wound(type, tone, tags, extra)
        local w = {type = type, name = type:gsub("_", " "), part = part(type), tone = tone, danger = 0, tags = tags}
        for k, v in pairs(extra or {}) do w[k] = v end
        return w
    end
    local female = false
    player.isFemale = function() return female end
    local bs = Figure.stateOf(player)
    -- Plain geometry first: no title bar, no health bar.
    HudSettings.set(0, "title", false); HudSettings.set(0, "healthBar", "off")
    Hud.set(player, "body", "hurt")
    -- A second later: the wounds read again, the figure shown or not (the core asks the piece), and laid out.
    local body
    local function step()
        D.now = D.now + 1000
        bs.nextRefresh, bs.nextWounds = 0, 0
        Hud.sync(player)
        body = Hud.frame(0, "body")
        if body then body:update() end
    end
    step()
    assert(body == nil, "no wound, no figure")
    -- A bleeding hand: shown, its badge "!" drawn on the figure.
    wounds = {wound("Hand_L", "bad", {{text = "Bleeding", tone = "bad", glyph = "!"}}, {part = hand, danger = 1})}
    step()
    assert(body and body.added and body.key == "autopilot.body" and bs.byType.Hand_L.glyph == "!" and bs.byType.Hand_L.bleeding)
    -- Size 190: the figure 190 high, 400/900 of that wide (84), 8 each side: 100
    -- wide; 8 + 190 + 4 + 8 - 4 = 206 high.
    assert(body.width == 100 and body.height == 206, body.width .. "x" .. body.height)
    D.drawn = {}
    body:render()
    assert(table.concat(D.drawn, "|"):find("!", 1, true), "the badge")
    -- The hit test, in BodyRegions' male boxes scaled by 190/900 from (8, 8):
    -- the left hand's middle (358, 480) is the hand; where the forearm's box
    -- (y to 443) overlaps the hand's (from 442), the smaller box, the hand, wins;
    -- between the thighs (199, 500) is no part.
    local s = 190 / 900
    local function at(x, y) return 8 + x * s, 8 + y * s end
    assert(bs:partAt(at(358, 480)) == "Hand_L" and bs:partAt(at(340, 442.5)) == "Hand_L")
    assert(bs:partAt(at(340, 400)) == "ForeArm_L" and bs:partAt(at(199, 500)) == nil)
    -- A female survivor gets the female figure: her head's box starts at 10, not 17.
    female = true; step()
    assert(bs.figure == "female" and bs:partAt(at(200, 12)) == "Head")
    female = false; step()
    assert(bs.figure == "male" and bs:partAt(at(200, 12)) == nil, "above the male head")
    -- Healed: still up for the linger (20 s), then gone; never from under the pointer.
    wounds = {}
    step()
    assert(body, "lingers")
    D.now = D.now + 20001; step()
    assert(body == nil, "gone after the linger")
    wounds = {wound("Hand_L", "bad", {{text = "Bleeding", tone = "bad", glyph = "!"}}, {part = hand, danger = 1})}
    step()
    wounds = {}
    D.now = D.now + 20001
    body.mouseOver = true
    step()
    assert(body, "not while pointed at")
    body.mouseOver = false
    -- Another mod's body part has no place on the figure: a line under it (16 + 2 high).
    Hud.set(player, "body", "always")
    wounds = {wound("Tail", "warn", {{text = "Scratch", tone = "warn"}})}
    step()
    assert(#bs.others == 1 and body.height == 206 + 18 and bs:partAt(10, 202 + 5) == "Tail", body.height)
    -- With the title bar (23) and the health bar below (a row of 16 + 4): the
    -- figure from 27, the bar under it at 221, the figure as before. The title
    -- needs "BODY" and "Unhurt" or "1 needs care" (+ 32): 28 + 84 + 32 = 144 wide.
    HudSettings.set(0, "title", nil); HudSettings.set(0, "healthBar", nil)
    wounds = {wound("Hand_L", "bad", {{text = "Bleeding", tone = "bad", glyph = "!"}}, {part = hand, danger = 1})}
    D.health = 64
    step()
    assert(bs.summary == "1 needs care" and body.width == 144 and bs.figureY == 27 and bs.figureX == 30, body.width .. " " .. bs.figureY)
    assert(bs.bar and bs.bar.textY == 221 and bs.healthText == "64%" and body.height == 221 + 20 + 4, tostring(body.height))
    -- The title bar says how things stand, in the warning colour.
    D.drawn = {}
    body:prerender()
    assert(table.concat(D.drawn, "|"):find("BODY|1 needs care", 1, true), table.concat(D.drawn, "|"))
    -- Health 64 is past its line (75), a seventh of the way from 75 to 0: its bar's colour from 0.25 + 0.75 x 11/75.
    local c = Style.rampInto({}, "standard", 0.25 + 0.75 * 11 / 75)
    assert(close(bs.healthColor.r, c.r) and close(bs.healthColor.g, c.g) and not bs.healthFine)
    D.health = 100
    -- Hover text: the wounds in words, when it heals, how to act.
    wounds = {wound("Hand_L", "bad", {{text = "Bleeding", tone = "bad", glyph = "!"}, {text = "Laceration", tone = "warn"}}, {part = hand, danger = 1, heal = 600})}
    step()
    local tip = bs:tipFor("Hand_L")
    assert(tip:find("Bleeding", 1, true) and tip:find("Laceration", 1, true) and tip:find("Heals in about", 1, true) and tip:find("Right-click to treat", 1, true), tip)
    wounds = {wound("Hand_L", "bad", {{text = "Broken bone", tone = "bad", glyph = "/"}}, {part = hand, bone = 40000, boneSplinted = 8000})}
    step()
    tip = bs:tipFor("Hand_L")
    assert(tip:find("Bone mends in about", 1, true) and tip:find("once splinted", 1, true) and tip:find("Unsplinted it takes", 1, true), tip)
    -- Right-click on the hand: the game's own menu for that part, and the HUD's options in a submenu at its end.
    local fx, fy = bs.figureX, bs.figureY
    local hx, hy = fx + 358 * s, fy + 480 * s
    local context = D.newMenu()
    context.shown = true
    function getPlayerContextMenu() return context end
    local asked
    CareMenu.openGameMenu = function(p, bodyPart, origin) asked = {p, bodyPart, origin}; context.origin = origin; return true end
    rightClick(body, hx, hy)
    assert(asked[1] == player and asked[2].name == "Hand_L" and asked[3] == body)
    local last = context.options[#context.options]
    local inside = {}
    for _, o in ipairs(last.sub and last.sub.options or {}) do inside[#inside + 1] = o.name end
    assert(last.name == "Second Nature HUD" and table.concat(inside, ","):find("HUD settings...", 1, true), table.concat(inside, ","))
    -- While that menu is open the figure stays, even with nothing to show.
    Hud.set(player, "body", "hurt")
    wounds = {}
    D.now = D.now + 30000; step()
    assert(body, "kept while its menu is open")
    context.shown = false
    step()
    assert(body == nil, "hidden once the menu closes")
    getPlayerContextMenu = nil
    -- A quick click on a part: the game's Health tab, as its Health button opens it.
    Hud.set(player, "body", "always")
    step()
    local toggled
    xpSystemText = {health = "Health"}
    function getPlayerInfoPanel() return {toggleView = function(_, name) toggled = name end} end
    -- (Unhurt, the title is narrower and the figure sits further left.)
    hx, hy = bs.figureX + 358 * s, bs.figureY + 480 * s
    D.button = true; body:onMouseDown(hx, hy); D.now = D.now + 100; D.button = false; body:onMouseUp(hx, hy)
    assert(toggled == "Health")
    toggled = nil
    D.button = true; body:onMouseDown(2, 30); D.button = false; body:onMouseUp(2, 30)
    assert(toggled == nil, "not off the figure")
    -- Letting go of aim over the figure (a release with no press on it) opens nothing.
    D.menus = {}
    body:onRightMouseUp(2, 30)
    assert(#D.menus == 0, "no menu mid-fight")
    -- Right-click off the figure: the frame's menu, with the figure's own (no Vitals-only options).
    D.menus = {}
    rightClick(body, 2, 30)
    local _, names, opened = newest()
    assert(names == "Lock in place,Hide this panel,HUD settings...,Show when hurt,Show always,Separate the panels,Reset position", names)
    assert(opened.origin == body, "a menu of the figure's: it keeps the figure up while open")
    -- Treat all on the figure's menus: absent with nothing to treat, one request for every wound
    -- (a nil part, as the Wounds card's Treat all asks), greyed out with the reason when not allowed.
    do
        local Treat = require "SecondNature/Autopilot/Treat"
        local plan, allow, request = Treat.plan, Treat.allowed, Treat.request
        local requests, allowed = {}, true
        Treat.plan = function() return {count = 2, steps = {}, missing = {}, items = {}} end
        Treat.cost = function() return "2 steps, uses Bandage" end
        Treat.allowed = function() return allowed, "Waits: zombies are close." end
        Treat.request = function(p, bodyPart, choice) requests[#requests + 1] = {p, bodyPart, choice} end
        local function menuNames(menu) local out = {} for _, o in ipairs(menu.options) do out[#out + 1] = o.name end return table.concat(out, ",") end
        -- Off the figure: the first of the figure's own entries, ahead of the HUD settings.
        local saved = wounds
        wounds = {wound("Hand_L", "bad", {{text = "Bleeding", tone = "bad"}}, {part = hand, danger = 1}), wound("Head", "warn", {{text = "Scratch", tone = "warn"}}, {danger = 1})}
        step()
        hx, hy = bs.figureX + 358 * s, bs.figureY + 480 * s
        D.menus = {}
        rightClick(body, 2, 30)
        local options, list = newest()
        local first = options[Theme.brand .. ": treat all 2 wounds"]
        assert(first and not first.notAvailable and list:find("Hide this panel," .. Theme.brand .. ": treat all 2 wounds,HUD settings...", 1, true), list)
        first.fn()
        assert(#requests == 1 and requests[1][1] == player and requests[1][2] == nil and requests[1][3] == nil)
        -- Not allowed: greyed out, the reason in the tooltip.
        allowed = false
        D.menus = {}
        rightClick(body, 2, 30)
        first = newest()[Theme.brand .. ": treat all 2 wounds"]
        assert(first.notAvailable and first.toolTip.description:find("^Waits: zombies are close%."))
        allowed = true
        -- On a part with no game menu to give: the part's care entries and Treat all.
        CareMenu.openGameMenu = function() return false end
        local CareMenuReal = require "SecondNature/Autopilot/CareMenu"
        local fill = CareMenuReal.fill
        CareMenuReal.fill = function() end
        D.menus = {}
        rightClick(body, hx, hy)
        assert(D.menus[1].options[1].name == Theme.brand .. ": treat all 2 wounds", menuNames(D.menus[1]))
        CareMenuReal.fill = fill
        -- Nothing to treat: no entry.
        Treat.plan = function() return {count = 0, steps = {}, missing = {}, items = {}} end
        D.menus = {}
        rightClick(body, 2, 30)
        local _, none = newest()
        assert(not none:find("treat all", 1, true), none)
        Treat.plan, Treat.allowed, Treat.request, Treat.cost = plan, allow, request, function() return nil end
        wounds = saved
    end
    -- Paused, a right-click on a part opens the frame's menu (the game treats nothing then).
    asked = false
    CareMenu.openGameMenu = function() asked = true; return true end
    UIManager = {getSpeedControls = function() return {getCurrentGameSpeed = function() return 0 end} end}
    D.menus = {}
    rightClick(body, hx, hy)
    assert(not asked and newest()["HUD settings..."])
    UIManager = nil
    -- When hurt: stitches only waiting to come out (muted) do not bring the
    -- figure up; a bleeding, broken shin does, with both badges.
    Hud.set(player, "body", "hurt")
    bs.hurtUntil = 0
    wounds = {wound("LowerLeg_R", "muted", {{text = "Stitches can come out", tone = "muted"}}, {danger = 5})}
    step()
    assert(body == nil, "nothing to do now")
    wounds = {wound("LowerLeg_R", "bad", {{text = "Bleeding", tone = "bad", glyph = "!"}, {text = "Broken bone", tone = "bad", glyph = "/"},
        {text = "Laceration", tone = "warn"}}, {danger = 100})}
    step()
    assert(body and bs.byType.LowerLeg_R.glyph == "!/")
    -- Badges off: none drawn. Its own background opacity.
    HudSettings.set(0, "badges", false); HudSettings.set(0, "bodyOpacity", 0.3)
    step()
    assert(#bs.badges == 0 and body:opacityNow() == 0.3 and Hud.frame(0, "vitals"):opacityNow() == 0.72)
    HudSettings.set(0, "badges", nil); HudSettings.set(0, "bodyOpacity", nil)
    -- Resize from its grip. The figure keeps its shape (400 by 900), so a drag
    -- counts in height: across times 900 / 400, and down. 60 px down: 250.
    Hud.set(player, "body", "always")
    step()
    local function drag(dx, dy)
        D.now = D.now + 1000
        D.button, D.mouseX, D.mouseY = true, 0, 0
        body:onMouseDown(body.width - 4, body.height - 4)
        D.mouseX, D.mouseY = dx, dy; body:update()
        return HudSettings.get(0, "bodySize")
    end
    local function letGo()
        D.button = false; body:onMouseUp(body.width - 4, body.height - 4)
        step()
    end
    assert(drag(0, 60) == 250); letGo()
    assert(bs.figureHeight == 250)
    HudSettings.set(0, "bodySize", nil); step()
    -- Across counts too, the corner following the farther way: 40 px right is
    -- 90 of height, more than the 10 down (190 + 90 = 280).
    assert(drag(40, 10) == 280); letGo()
    HudSettings.set(0, "bodySize", nil); step()
    -- One way across, the other down, they add up, so nothing jumps where one
    -- overtakes the other: 40 right (+90) and 89 up is +1 (190); 91 up, -1 (190).
    assert(drag(40, -89) == 190)
    D.mouseY = -91; body:update()
    assert(HudSettings.get(0, "bodySize") == 190); letGo()
    HudSettings.set(0, "bodySize", nil); step()
    -- The right-click hint: the longest wording that fits beside the title, else
    -- the short one, else none. At 7 px a letter "BODY" is 28 px, "Right-click
    -- for options" 161 and "Right-click" 77, with 26 px of margins and gap.
    HudSettings.set(0, "title", true); HudSettings.set(0, "hint", true)
    body:refreshLook()
    local function hintAt(width)
        body.width, body.mouseOver, body.press = width, true, nil
        D.drawn = {}
        body:prerender()
        local text = table.concat(D.drawn, "|")
        return text:find("Right-click for options", 1, true) and "long" or text:find("Right-click", 1, true) and "short" or "none"
    end
    assert(hintAt(215) == "long" and hintAt(214) == "short" and hintAt(131) == "short" and hintAt(130) == "none")
    -- Without a title bar it sits under the panel, the same rule over the panel's width.
    HudSettings.set(0, "title", false); body:refreshLook()
    body.width = 100; D.drawn = {}; body:hintBelow()
    local below = table.concat(D.drawn, "|")
    assert(below:find("Right-click", 1, true) and not below:find("for options", 1, true), below)
    HudSettings.set(0, "title", nil); HudSettings.set(0, "hint", nil)
    body.mouseOver = false
    step()
    CareMenu.openGameMenu = realOpen
    print("hud: body figure when hurt and after, badges, hit test, both figures, title and health bar, hover, menus, Health tab, resize either way, the hint that fits")

    -- Docking, on an 800 x 600 screen: the figure 4 px off the Vitals panel's right, level with it.
    function getPlayerScreenWidth() return 800 end
    function getPlayerScreenHeight() return 600 end
    Hud.set(player, "body", "always")
    step()
    local vitals = Hud.frame(0, "vitals")
    local function both() tick(vitals); tick(body) end
    local function flush() return body.x == vitals.x + vitals.width + 4 and body.y == vitals.y end
    both()
    assert(vitals.x == 70 and vitals.y == 120 and flush(), body.x .. "," .. body.y)
    -- Moving the Vitals panel by its title brings the figure; both places are kept.
    local function drag(panel, dx, dy)
        D.button, D.mouseX, D.mouseY = true, 100, 100
        panel:onMouseDown(10, 5)
        D.now = D.now + 500; panel:update()
        D.mouseX, D.mouseY = 100 + dx, 100 + dy; panel:update()
        D.button = false; panel:onMouseUp(10, 5)
    end
    drag(vitals, 15, 5)
    assert(vitals.x == 85 and vitals.y == 125 and flush() and near(kept("autopilot.body", "x"), 85 + 230 + 4), tostring(kept("autopilot.body", "x")))
    -- Dragged far right: the pair stops at the screen's edge as one box.
    drag(vitals, 1000, 0)
    both()
    assert(flush() and body.x + body.width == 800, vitals.x .. " " .. body.x)
    -- Separated from the frame's menu: each on its own.
    D.menus = {}
    rightClick(vitals, 10, 5)
    newest()["Separate the panels"].fn()
    assert(CoreHud.get(0, "autopilot.body.dock") == "none")
    local bx = body.x
    drag(vitals, -300, 0)
    assert(body.x == bx, "no longer moves the figure")
    -- Dropped 10 px from the Vitals panel's right side, overlapping it: docked again.
    vitals.x, vitals.y = 70, 120
    drag(body, 70 + 230 + 10 - body.x, 130 - body.y)
    assert(CoreHud.get(0, "autopilot.body.dock") == "autopilot.vitals|right" and flush(), body.x .. "," .. body.y)
    -- Dropped 10 px off its left side, it docks there and stays.
    CoreHud.set(0, "autopilot.body.dock", "none")
    vitals.x = 300
    drag(body, 300 - body.width - 10 - body.x, 120 - body.y)
    assert(CoreHud.get(0, "autopilot.body.dock") == "autopilot.vitals|left" and body.x + body.width + 4 == vitals.x and body.y == vitals.y, body.x)
    both()
    assert(body.x + body.width + 4 == vitals.x, "stays on the left")
    vitals:resetPosition()
    both()
    assert(vitals.x == 70 and flush() and CoreHud.get(0, "autopilot.body.dock") == nil)
    print("hud: panels dock on either side, move and stay on screen together, and separate")

    -- A frame draws without making garbage: a thousand frames of both panels,
    -- with the art loaded, leave under 1 KB. The busiest: two columns, values in
    -- the bar, the pointer on a stat and on a body part, the title's hint.
    local realExists, realTexture = fileExists, getTexture
    local art = {getName = function() return "art" end}
    fileExists = function() return true end
    getTexture = function() return art end
    D.recording = false
    HudSettings.set(0, "columns", 2); HudSettings.set(0, "values", "bar")
    D.moodleLevels.BLEEDING = 2
    both()
    local playerMenu = {getIsVisible = function() return false end}
    getPlayerContextMenu = function() return playerMenu end
    local vs = Vitals.stateOf(player)
    vitals.mouseOver, vitals.mouseX, vitals.mouseY = true, 10, 50
    body.mouseOver, body.mouseX, body.mouseY = true, bs.figureX + 358 * s, bs.figureY + 480 * s
    assert(vs:rowAt(10, 50))
    vitals:prerender(); vitals:render(); body:prerender(); body:render()
    -- The game's Lua (Kahlua) cannot pause its collector: measured in standard Lua only.
    if pcall(collectgarbage, "stop") then
        collectgarbage("restart"); collectgarbage("collect"); collectgarbage("stop")
        local before = collectgarbage("count")
        for _ = 1, 1000 do vitals:prerender(); vitals:render(); body:prerender(); body:render() end
        local grown = collectgarbage("count") - before
        collectgarbage("restart")
        assert(grown < 1, string.format("%.1f KB of garbage in 1000 frames", grown))
        HudSettings.set(0, "columns", "strip"); both()
        vitals.mouseX, vitals.mouseY = 10, 30
        vitals:render()
        collectgarbage("collect"); collectgarbage("stop")
        before = collectgarbage("count")
        for _ = 1, 1000 do vitals:prerender(); vitals:render() end
        local strip = collectgarbage("count") - before
        collectgarbage("restart")
        assert(strip < 1, string.format("%.1f KB of garbage in 1000 strip frames", strip))
        print(string.format("hud: 1000 frames of both panels leave %.2f KB", grown))
    else
        print("hud: 1000 frames of both panels drawn (garbage is measured in standard Lua)")
    end
    D.recording, fileExists, getTexture = true, realExists, realTexture
    D.moodleLevels.BLEEDING = nil
    getPlayerContextMenu, vitals.mouseOver, body.mouseOver = nil, nil, nil
    HudSettings.set(0, "columns", nil); HudSettings.set(0, "values", nil)
    getPlayerScreenLeft, getPlayerScreenTop, getPlayerScreenWidth, getPlayerScreenHeight = nil, nil, nil, nil
    for _, key in ipairs({"autopilot.vitals.x", "autopilot.vitals.y", "autopilot.body.x", "autopilot.body.y", "autopilot.body.dock"}) do CoreHud.set(0, key, nil) end
    HudSettings.set(0, "body", nil)
end
do
    -- Skills: one row per perk the game lists (PerkFactory.PerkList), a group
    -- for each category (the perk's parent), in the game's order, a modded
    -- perk and a modded category too. Expected values are worked out by hand
    -- from the fake XP lines (hud_doubles: 100 * n * (n + 1) / 2 XP at level n
    -- for the game's perks; 50 * n for the modded Cobbling).
    HudSettings.set(0, "body", "off")
    Hud.sync(player)
    local realTexture = getTexture
    getTexture = function(path) if path == "media/ui/SecondNature/hud/skills/Strength.png" then return {} end return realTexture(path) end
    -- What the game ties to a skill, as Java lists: skill books (an item's
    -- SkillTrained; the lowest volume's icon), traits and professions (their
    -- XP boosts, as transformIntoKahluaTable makes them, and their icons).
    local function jlist(t) return {size = function() return #t end, get = function(_, i) return t[i + 1] end} end
    local function tex(name) return {getName = function() return name end} end
    local function key(id) return {getId = function() return id end} end
    local function book(skill, level, icon)
        return {getSkillTrained = function() return skill end, getLevelSkillTrained = function() return level end, getNormalTexture = function() return tex(icon) end}
    end
    -- A boost is a Java Integer, userdata to Lua: tostring reads it, tonumber does not.
    local Integer = {__tostring = function(i) return tostring(i.value) end}
    local function def(cost, boosts, icon)
        local map = {}
        for id, amount in pairs(boosts) do map[key(id)] = setmetatable({value = amount}, Integer) end
        return {getCost = function() return cost end, getXpBoosts = function() return map end, getTexture = function() return tex(icon) end}
    end
    local realScripts, realTraits, realProfessions, realTransform = getScriptManager, CharacterTraitDefinition, CharacterProfessionDefinition, transformIntoKahluaTable
    transformIntoKahluaTable = function(map) return map end
    local Set = {__tostring = function(t) return "[" .. table.concat(t, ", ") .. "]" end}
    local apple = {getSkillTrained = function() return nil end, getWeaponCategories = function() return setmetatable({}, Set) end}
    local function weapon(damage, shown, icon, ...)
        local cats = setmetatable({...}, Set)
        return {getSkillTrained = function() return nil end, getWeaponCategories = function() return cats end, getNormalTexture = function() return tex(icon) end,
            getMaxDamage = function() return damage end, getDisplayCategory = function() return shown end}
    end
    getScriptManager = function() return {getAllItems = function()
        return jlist({apple,
            -- Axe: a made tool beats harder-hitting crafted, improvised and broken
            -- ones; of two tools, the harder hitting.
            weapon(3, "WeaponCrafted", "Item_Cudgel_Sawblade", "base:axe"),
            weapon(4, "WeaponCrafted", "Item_Hatchet_Stone", "base:improvised", "base:axe"),
            weapon(5, "BrokenWeapon", "Item_Axe_Broken", "base:axe"),
            weapon(1, "ToolWeapon", "Item_HandAxe", "base:axe"),
            weapon(2, "ToolWeapon", "Item_Axe", "base:axe"),
            -- Spear: one the game files as a Weapon beats a harder-hitting tool.
            weapon(3, "ToolWeapon", "Item_PitchFork", "base:spear"), weapon(1.7, "Weapon", "Item_SpearLong", "base:spear"),
            book("Carpentry", 3, "Item_BookCarpentry3"), book("Carpentry", 1, "Item_BookCarpentry1"),
            -- The generic book two skills share says nothing for either; it is
            -- every skill's picture of last resort (Spellcraft's).
            book("Spellcraft", 1, "Item_Book_Generic"), book("Cobbling", 1, "Item_Book_Generic"),
            -- A cover shared with another skill's later volume is no picture either (Endurance).
            book("Endurance", 1, "Item_BookRed"), book("Spellcraft", 2, "Item_BookRed"),
            -- A skill with a trait takes the trait's picture before its book's.
            book("Fitness", 1, "Item_BookFitness")}) end} end
    CharacterTraitDefinition = {getTraits = function() return jlist({
        def(10, {Fitness = 4}, "trait_athletic"),
        -- A weakness boosting Sprinting more is no picture for it. Of two +1s,
        -- the trait boosting fewer skills is the more particular (the jogger,
        -- though the runner is listed first).
        def(-6, {Sprinting = 2}, "trait_out"), def(5, {Sprinting = 1, Axe = 1}, "trait_runner"), def(4, {Sprinting = 1}, "trait_jogger"),
        def(3, {Sneak = 1}, "trait_sneaky"), def(2, {Cobbling = 1}, "trait_cobbler")}) end}
    -- Traits and professions together: the stronger boost wins (Sneaking: the
    -- burglar's +2 over a +1 trait); at the same boost and as particular, the trait (Cobbling).
    CharacterProfessionDefinition = {getProfessions = function() return jlist({def(-4, {Sneak = 2, Nimble = 2}, "prof_burglar"),
        def(0, {Cobbling = 1}, "prof_cobbler")}) end}
    Metrics.gameIcons()
    local P = D.installPerks()
    local all = D.byId(Metrics.all())
    -- Fitness is a skill: one row, in Skills, and the Fitness stat is no row of its own.
    assert(all["perk:Fitness"] and all["perk:Fitness"].group == "Skills" and all["perk:Fitness"].sub == "Passiv", "Fitness under Skills")
    assert(all["perk:Fitness"].label == "Fitness" and all["perk:Fitness"].subLabel == "Passive")
    assert(not all.FITNESS and not all.Fitness, "no second Fitness")
    local ids, subs, last = {}, {}, nil
    for _, m in ipairs(Metrics.all()) do
        if m.group == "Skills" then
            ids[#ids + 1] = m.id
            if m.subLabel ~= last then subs[#subs + 1] = m.subLabel; last = m.subLabel end
        end
    end
    assert(table.concat(ids, ",") == "perk:Sprinting,perk:Sneak,perk:Axe,perk:Fitness,perk:Strength,perk:Carpentry,perk:Cobbling,perk:Spellcraft,perk:Endurance,perk:FoodEaten",
        table.concat(ids, ","))
    -- The categories in the game's order, the modded one (Arcana) with them; Skills after every other group.
    assert(table.concat(subs, ",") == "Agility,Combat,Passive,Crafting,Arcana", table.concat(subs, ","))
    local groups, seen = {}, {}
    for _, m in ipairs(Metrics.all()) do if not seen[m.group] then seen[m.group] = true; groups[#groups + 1] = m.group end end
    assert(groups[#groups] == "Skills" and groups[#groups - 1] == "Other", table.concat(groups, ","))
    -- Level and progress from the fake lines. Sprinting level 3, 650 XP: lines 600 and 1000, so 50 / 400 along.
    D.perkLevels.Sprinting, D.perkXp.Sprinting = 3, 650
    local sprinting = all["perk:Sprinting"]
    local value = Metrics.value(sprinting, player)
    assert(close(value, 3.125) and sprinting.format(value) == "Lv 3" and close(Metrics.fraction(sprinting, value), 0.125))
    -- Fitness level 5 at 1800 XP: lines 1500 and 2100, half way. Axe level 0, 30 XP: 30 of the first 100.
    D.perkLevels.Fitness, D.perkXp.Fitness = 5, 1800
    assert(close(Metrics.value(all["perk:Fitness"], player), 5.5) and all["perk:Fitness"].format(5.5) == "Lv 5")
    D.perkXp.Axe = 30
    assert(close(Metrics.fraction(all["perk:Axe"], Metrics.value(all["perk:Axe"], player)), 0.3))
    -- A modded perk on its own lines (50 XP a level): level 2 at 120 XP is 20 of 50 along; short of its line, none.
    D.perkLevels.Cobbling, D.perkXp.Cobbling = 2, 120
    assert(close(Metrics.fraction(all["perk:Cobbling"], Metrics.value(all["perk:Cobbling"], player)), 0.4))
    D.perkXp.Cobbling = 90
    assert(close(Metrics.value(all["perk:Cobbling"], player), 2), "XP short of the line is no progress")
    -- Level 10: full bar, whatever the XP.
    D.perkLevels.Carpentry = 10
    local top = Metrics.value(all["perk:Carpentry"], player)
    assert(top == 10 and Metrics.fraction(all["perk:Carpentry"], top) == 1 and all["perk:Carpentry"].format(top) == "Lv 10")
    -- Icons: the perk's own texture file where there is one (Strength: the
    -- dumbbell); else the truest weapon that trains it (Axe: the harder-hitting
    -- of two made tools, before its traits); else the good trait
    -- boosting it most (Fitness: Athletic, though it has a book too;
    -- Sprinting: Jogger, the more particular +1, not the weakness Out of
    -- Shape; Sneaking: the burglar profession's stronger +2; Cobbling: the
    -- trait, at the profession's +1); else a book that trains it and no other
    -- skill (Carpentry: volume 1, though volume 3 is listed first; not a cover
    -- another skill's books share); else a good moodle of its name
    -- (the modded Feasting perk, FoodEaten: Well fed), never a bad one
    -- (Endurance: Exhausted); a mod or later art can name a texture for any metric.
    assert(all["perk:Strength"].icon == "media/ui/SecondNature/hud/skills/Strength.png")
    assert(all["perk:Carpentry"].icon == "Item_BookCarpentry1", tostring(all["perk:Carpentry"].icon))
    assert(all["perk:Fitness"].icon == "trait_athletic", tostring(all["perk:Fitness"].icon))
    assert(all["perk:Sprinting"].icon == "trait_jogger", tostring(all["perk:Sprinting"].icon))
    assert(all["perk:Axe"].icon == "Item_Axe", tostring(all["perk:Axe"].icon))
    assert(all["perk:Sneak"].icon == "prof_burglar", tostring(all["perk:Sneak"].icon))
    assert(all["perk:Cobbling"].icon == "trait_cobbler", tostring(all["perk:Cobbling"].icon))
    assert(all["perk:FoodEaten"].icon == "media/ui/Moodles/48/Mood_Happy.png", tostring(all["perk:FoodEaten"].icon))
    -- (Endurance, Exhausted); and last the cover most skill books share, so every skill has a picture.
    assert(all["perk:Endurance"].icon == "Item_Book_Generic", tostring(all["perk:Endurance"].icon))
    assert(all["perk:Spellcraft"].icon == "Item_Book_Generic", tostring(all["perk:Spellcraft"].icon))
    Metrics.icons["perk:Sprinting"], Metrics.icons.health = "media/ui/Mod/Sprint.png", "media/ui/Mod/Health.png"
    local custom = D.byId(Metrics.all())
    assert(custom["perk:Sprinting"].icon == "media/ui/Mod/Sprint.png" and custom.health.icon == "media/ui/Mod/Health.png")
    Metrics.icons = {}
    assert(D.byId(Metrics.all())["perk:Sprinting"].icon == "trait_jogger" and D.byId(Metrics.all()).health.icon ~= "media/ui/Mod/Health.png")
    assert(Metrics.gameIcons().weapons.spear == "Item_SpearLong", tostring(Metrics.gameIcons().weapons.spear))
    getScriptManager, CharacterTraitDefinition, CharacterProfessionDefinition, transformIntoKahluaTable = realScripts, realTraits, realProfessions, realTransform
    -- Every skill hidden until turned on.
    for _, id in ipairs({"Fitness", "Strength", "Sprinting", "Sneak", "Axe", "Carpentry", "Cobbling", "Spellcraft", "Endurance"}) do
        assert(HudSettings.mode(0, all["perk:" .. id]) == "off", id .. " hidden by default")
    end
    -- The perk list is cached until it changes: the same metrics until the game lists another perk.
    local a = D.byId(Metrics.all())["perk:Sprinting"]
    assert(a == D.byId(Metrics.all())["perk:Sprinting"], "cached")
    -- Working the game's pictures out again makes the skills' rows anew too.
    Metrics.gameIcons()
    assert(D.byId(Metrics.all())["perk:Sprinting"] ~= a, "the rows follow the pictures")
    a = D.byId(Metrics.all())["perk:Sprinting"]
    D.perkList[#D.perkList + 1] = P.Cobbling
    assert(D.byId(Metrics.all())["perk:Sprinting"] ~= a, "a changed list is read again")
    table.remove(D.perkList)

    -- The panel: no skills until one is turned on; then Skills last, a heading
    -- for each category (Fitness and Strength turned on here).
    Hud.sync(player)
    local vitals, vs = Hud.frame(0, "vitals"), Vitals.stateOf(player)
    vs.nextMetrics = 0; tick(vitals)
    assert(labels(vs) == "Survival,Overall Body Health,Endurance,Hunger,Mental,Stress,Body,Temperature,Nutrition,Carried,Weight", labels(vs))
    HudSettings.setMode(0, all["perk:Fitness"], "auto"); HudSettings.setMode(0, all["perk:Strength"], "auto")
    tick(vitals)
    assert(labels(vs) == "Survival,Overall Body Health,Endurance,Hunger,Mental,Stress,Body,Temperature,Nutrition,Carried,Weight,Skills,Passive,Fitness,Strength", labels(vs))
    local rows = vs.rows
    assert(rows[12].group == "Skills" and rows[12].depth == 0 and rows[13].group == "Skills/Passiv" and rows[13].depth == 1 and rows[13].heading == "Passive")
    assert(rows[14].text == "Lv 5" and close(rows[14].fraction, 0.5) and rows[15].text == "Lv 0" and rows[15].fraction == 0)
    -- Turned on in the settings, another skill shows under its category, in the game's order.
    HudSettings.setMode(0, all["perk:Sprinting"], "auto"); HudSettings.setMode(0, all["perk:Spellcraft"], "auto")
    tick(vitals)
    assert(labels(vs):find("Skills,Agility,Sprinting,Passive,Fitness,Strength,Arcana,Spellcraft", 1, true), labels(vs))
    -- A category folds on its heading's click, and counts what it hides; the group folds all its categories.
    local passive = vs.rows[15]
    assert(passive.group == "Skills/Passiv", passive.group)
    vs:clicked(10, passive.top + 2)
    tick(vitals)
    assert(HudSettings.folded(0, "Skills/Passiv") and not labels(vs):find("Fitness", 1, true) and labels(vs):find("Sprinting", 1, true))
    assert(vs.rows[15].folded and vs.rows[15].hidden == 2 and vs.rows[15].countText == "2")
    vs:clicked(10, vs.rows[12].top + 2)
    tick(vitals)
    assert(HudSettings.folded(0, "Skills") and labels(vs):sub(-6) == "Skills", labels(vs))
    vs:clicked(10, vs.rows[12].top + 2)
    HudSettings.setFolded(0, "Skills/Passiv", false)
    -- Hidden in the settings: a category, or the whole group.
    HudSettings.setGroupHidden(0, "Skills/Passiv", true)
    tick(vitals)
    assert(not labels(vs):find("Passive", 1, true) and labels(vs):find("Sprinting", 1, true))
    HudSettings.setGroupHidden(0, "Skills/Passiv", false)
    HudSettings.setGroupHidden(0, "Skills", true)
    tick(vitals)
    assert(not labels(vs):find("Skills", 1, true) and not labels(vs):find("Sprinting", 1, true))
    HudSettings.setGroupHidden(0, "Skills", false)
    -- Only problems: a skill is none, so Skills goes (nothing showing still means nothing is wrong).
    Hud.set(player, "onlyProblems", true)
    tick(vitals)
    assert(not labels(vs):find("Skills", 1, true), labels(vs))
    -- Fitness going untrained (SkillDecay's forecast: past the line, a loss within 1210 minutes) is a problem to watch.
    local realTime = getGameTime
    getGameTime = function() return {getTimeOfDay = function() return 12 end, getMinutesPerDay = function() return 60 end} end
    D.modData.fitnessUpTimer, D.modData.fitnessMod = 20005, 16
    tick(vitals)
    assert(labels(vs):find("Skills,Passive,Fitness", 1, true) and not labels(vs):find("Strength", 1, true), labels(vs))
    assert(vs.problems == 2 and vs.rows[#vs.rows].severity == 0.45, vs.problems)
    D.modData.fitnessUpTimer, D.modData.fitnessMod, getGameTime = nil, nil, realTime
    Hud.set(player, "onlyProblems", false)
    HudSettings.set(0, "mode.perk:Sprinting", nil); HudSettings.reset(0, "stats")
    -- (Fitness and Strength on again, for the moves below.)
    HudSettings.setMode(0, all["perk:Fitness"], "auto"); HudSettings.setMode(0, all["perk:Strength"], "auto")
    tick(vitals)

    -- Categories move up and down; the order is kept, reset, and read back.
    assert(table.concat(HudSettings.groupOrder(0, "groups"), ",") == "Survival,Mental,Body,Nutrition,Moodles,Other,Skills")
    assert(HudSettings.reorder(0, "groups", "Skills", "Survival") and HudSettings.store(0).groupOrder == "Skills,Survival,Mental,Body,Nutrition,Moodles,Other")
    assert(not HudSettings.reorder(0, "groups", "Skills", "Survival"), "already there")
    tick(vitals)
    assert(labels(vs):find("^Skills,Passive,Fitness,Strength,Survival,Overall Body Health"), labels(vs))
    -- Right-click on a heading: Move down puts it past the heading below (Mental, with Survival hidden away, is next of what shows).
    local function menuAt(row)
        D.menus = {}
        vitals.mouseX, vitals.mouseY = row.left + 5, row.top + 2
        rightClick(vitals, row.left + 5, row.top + 2)
        local names, byName = {}, {}
        for _, o in ipairs(D.menus[1].options) do names[#names + 1] = o.name; byName[o.name] = o end
        return byName, table.concat(names, ",")
    end
    local menu, names = menuAt(vs.rows[1])
    assert(menu["Move down"] and not menu["Move up"] and menu["Reset group order"], names)
    menu["Move down"].fn()
    tick(vitals)
    assert(labels(vs):find("^Survival,Overall Body Health,Endurance,Hunger,Skills,Passive,Fitness,Strength,Mental"), labels(vs))
    assert(table.concat(HudSettings.groupOrder(0, "groups"), ","):find("^Survival,Skills,Mental"))
    menu = menuAt(vs.rows[5])
    assert(menu["Move up"] and menu["Move down"])
    menu["Move up"].fn()
    tick(vitals)
    assert(labels(vs):find("^Skills,Passive,Fitness,Strength,Survival"), labels(vs))
    -- It is saved, and read back from the file.
    HudSettings.forget()
    assert(HudSettings.store(0).groupOrder == "Skills,Survival,Mental,Body,Nutrition,Moodles,Other")
    -- A heading in the middle of the panel has both; the only category in its group (Passive) has neither.
    tick(vitals)
    menu = menuAt(vs.rows[5])
    assert(menu["Move up"] and menu["Move down"])
    menu = menuAt(vs.rows[2])
    assert(not menu["Move up"] and not menu["Move down"])
    -- Back to the default, from the menu.
    menu = menuAt(vs.rows[1])
    menu["Reset group order"].fn()
    assert(HudSettings.store(0).groupOrder == nil and HudSettings.groupOrderIsDefault(0))
    tick(vitals)
    assert(labels(vs):find("^Survival,Overall Body Health") and labels(vs):find("Skills,Passive,Fitness,Strength$"), labels(vs))
    -- The categories inside Skills move the same way (with Sprinting and Spellcraft showing).
    HudSettings.setMode(0, all["perk:Sprinting"], "auto"); HudSettings.setMode(0, all["perk:Spellcraft"], "auto")
    assert(table.concat(HudSettings.groupOrder(0, "skills"), ",") == "Skills/Agility,Skills/Combat,Skills/Passiv,Skills/Crafting,Skills/Arcana")
    assert(HudSettings.reorder(0, "skills", "Skills/Arcana", "Skills/Agility"))
    tick(vitals)
    assert(labels(vs):find("Skills,Arcana,Spellcraft,Agility,Sprinting,Passive,Fitness,Strength", 1, true), labels(vs))
    menu = menuAt(vs.rows[13])
    assert(not menu["Move up"] and menu["Move down"], "first of its kind: no Move up")
    menu["Move down"].fn()
    tick(vitals)
    assert(labels(vs):find("Skills,Agility,Sprinting,Arcana,Spellcraft,Passive", 1, true), labels(vs))
    assert(HudSettings.reorder(0, "skills", "Skills/Arcana"), "to the end")
    tick(vitals)
    assert(labels(vs):find("Skills,Agility,Sprinting,Passive,Fitness,Strength,Arcana,Spellcraft", 1, true), labels(vs))
    assert(HudSettings.store(0).skillOrder == nil, "the default order is stored as nothing")
    assert(not HudSettings.reorder(0, "skills", "Skills/Nonsense", nil), "an unknown category is no move")
    -- A key not in the game's lists is dropped from a saved order; one the game gained comes last.
    assert(table.concat(Metrics.order("skills", {"Skills/Gone", "Skills/Arcana"}), ",") == "Skills/Arcana,Skills/Agility,Skills/Combat,Skills/Passiv,Skills/Crafting")
    -- Reset the Stats tab or everything: both orders go.
    HudSettings.reorder(0, "groups", "Skills", "Survival"); HudSettings.reorder(0, "skills", "Skills/Arcana", "Skills/Agility")
    assert(HudSettings.store(0).groupOrder and HudSettings.store(0).skillOrder)
    HudSettings.reset(0, "stats")
    assert(HudSettings.store(0).groupOrder == nil and HudSettings.store(0).skillOrder == nil)
    HudSettings.reorder(0, "groups", "Skills", "Survival")
    HudSettings.reset(0, "all")
    assert(HudSettings.store(0).groupOrder == nil)
    -- The layout keeps working with the new headings: a strip, and two columns.
    HudSettings.setMode(0, all["perk:Sprinting"], "auto")
    HudSettings.set(0, "columns", "strip")
    tick(vitals)
    assert(vs.style.strip and #vs.rows > 0)
    HudSettings.set(0, "columns", 2)
    tick(vitals)
    assert(vitals.width == 460, vitals.width)
    HudSettings.set(0, "columns", nil)
    -- With every skill on and the headings drawn, a frame makes no garbage (standard Lua only).
    for _, m in ipairs(Metrics.all()) do if m.skill then HudSettings.setMode(0, m, "always") end end
    tick(vitals)
    if pcall(collectgarbage, "stop") then
        collectgarbage("restart"); D.recording = false
        vitals:prerender(); vitals:render(); collectgarbage("collect"); collectgarbage("stop")
        local before = collectgarbage("count")
        for _ = 1, 1000 do vitals:prerender(); vitals:render() end
        local grown = collectgarbage("count") - before
        collectgarbage("restart"); D.recording = true
        assert(grown < 1, string.format("%.1f KB of garbage in 1000 frames with skills", grown))
    end
    HudSettings.reset(0, "all")
    D.removePerks()
    getTexture = realTexture
    vs.nextMetrics = 0; tick(vitals)
    assert(labels(vs) == "Survival,Overall Body Health,Endurance,Hunger,Mental,Stress,Body,Temperature,Nutrition,Carried,Weight", "no perks, no Skills: " .. labels(vs))
    print("hud: skills from the game's perk list, a group per category in its order (a modded perk and category too), levels and progress from its XP lines, icons, Fitness only as a skill, groups and categories moved, kept and reset")
end
print("HUD PASS")
