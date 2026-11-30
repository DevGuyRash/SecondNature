-- Strength and Fitness going untrained, against the game's own rules
-- (XpSystem/XpUpdate.lua, Build 42): every ten game minutes the idle timer
-- rises 10; past 20000 it costs 1 XP whenever timer / 1200 rounds down to a
-- new number; past 31000 it starts again from 0. Expected minutes are worked
-- out by hand from those rules. The clock is on a ten-minute mark, so the
-- game's next step is 10 minutes away.
package.path = "mods/SecondNature/common/media/lua/client/?.lua;" .. package.path
function getGameTime() return {getTimeOfDay = function() return 12 end, getMinutesPerDay = function() return 60 end} end
Perks = {Strength = {id = "Strength"}, Fitness = {id = "Fitness"}, Cooking = {id = "Cooking"}}
local lines = {[5] = 1000, [6] = 1500}
PerkFactory = {getPerk = function() return {getTotalXpForLevel = function(_, level) return lines[level] end} end}
local data, level, xp = {}, 5, 1002.5
local player = {getModData = function() return data end, getPerkLevel = function() return level end,
    getXp = function() return {getXP = function() return xp end} end}

local SkillDecay = require "AutoMindful/SkillDecay"

do
    -- A new survivor's timer starts at -50000: losses start when it passes
    -- 20000, after 7001 steps, the first 10 minutes away: 10 + 7000 * 10.
    local f = SkillDecay.forecast(player, "Strength")
    assert(f.next == 70010 and not f.losing, f.next)
    -- Level 5's line is 1000 XP and it holds 1002.5: the third loss takes it
    -- below. Losses come at 20010 (16 = floor(20010 / 1200), a new number),
    -- then at 20400 and 21600: 7001, 7040 and 7160 steps on.
    assert(f.levelIn == 10 + 7159 * 10, f.levelIn)
    print("skill-decay: a fresh survivor starts losing XP in about 49 days")
end

do
    -- Just before the line (19995): the very next step passes it and costs 1 XP.
    data.strengthUpTimer, data.strengthMod = 19995, 0
    local f = SkillDecay.forecast(player, "Strength")
    assert(f.next == 10 and not f.losing)
    -- Losing already (20005, last loss at 16): the next is when it reaches 20400,
    -- the 40th step (20405), 400 minutes away; then every 1200.
    data.strengthUpTimer, data.strengthMod = 20005, 16
    f = SkillDecay.forecast(player, "Strength")
    assert(f.losing and f.next == 400, f.next)
    local times = SkillDecay.replay(20005, 16, 3, 10)
    assert(times[2] - times[1] == 1200 and times[3] - times[2] == 1200)
    -- At 30995, past the last loss (25): the step to 31005 costs nothing and
    -- starts the timer again from 0; the next loss is at 20010, 2001 steps
    -- later: 10 + 2001 * 10.
    data.strengthUpTimer, data.strengthMod = 30995, 25
    f = SkillDecay.forecast(player, "Strength")
    assert(f.next == 20020, f.next)
    print("skill-decay: the game's ten-minute steps, a loss each 20 hours, the reset")
end

do
    -- Fitness has its own timer; no XP means nothing to lose.
    data.fitnessUpTimer, data.fitnessMod = 19995, 0
    xp = 0
    local f = SkillDecay.forecast(player, "Fitness")
    assert(f.next == nil)
    assert(SkillDecay.tooltip(f):find("No XP to lose.", 1, true))
    xp = 1002.5
    assert(SkillDecay.forecast(player, "Cooking") == nil, "only Strength and Fitness go untrained")
    print("skill-decay: only skills with XP to lose, only Strength and Fitness")
end

do
    -- The hover: the stock text first, then the forecast; other skills untouched.
    data.strengthUpTimer, data.strengthMod = 20005, 16
    local function plain(text) return (text:gsub(" <RGB:[%d%.,]+> ", "")) end
    local Bar = {updateTooltip = function(self) self.message = "Strength Level 6" end}
    SkillDecay.installTooltip(Bar)
    local bar = setmetatable({perk = {getId = function() return "Strength" end}, char = player}, {__index = Bar})
    Bar.updateTooltip(bar, 5)
    local text = plain(bar.message)
    -- 400 minutes is 6h 40m; at an hour a day, 1000 real seconds, 17m.
    assert(text:find("^Strength Level 6 <LINE><LINE> Second Nature: going untrained"), text)
    assert(text:find("Losing 1 XP every 20h: next in 6h 40m (17m real).", 1, true), text)
    -- The third loss (20400, 21600, 22800): 400 + 2400 minutes, 1d 22h 40m.
    assert(text:find("Level 5 lost in 1d 22h (1h 57m real) if not trained.", 1, true), text)
    assert(text:find("Any Strength XP puts it off 2d 2h.", 1, true), text)
    local cooking = setmetatable({perk = {getId = function() return "Cooking" end}, char = player}, {__index = Bar})
    Bar.updateTooltip(cooking, 2)
    assert(cooking.message == "Strength Level 6", "another skill's hover is left alone")
    print("skill-decay: the Strength and Fitness hovers say when the next loss comes")
end

do
    -- Coming up on the Body tab: the next loss of each, and a level going.
    data.fitnessUpTimer, data.fitnessMod = nil, nil
    local events = {}
    for _, e in ipairs(SkillDecay.events(player)) do events[e.text] = e.minutes end
    assert(events["Strength loses 1 XP (untrained)"] == 400 and events["Strength drops to level 4"] == 2800)
    assert(events["Fitness loses 1 XP (untrained)"] == 70010)
    -- XP exactly on the line (a new survivor's starting level): the next loss
    -- takes the level, so the timeline says that once.
    xp = 1000
    events = {}
    for _, e in ipairs(SkillDecay.events(player)) do events[e.text] = e.minutes end
    assert(events["Strength drops to level 4"] == 400 and not events["Strength loses 1 XP (untrained)"])
    xp = 1002.5
    print("skill-decay: the Body tab's timeline knows the next loss")
end
