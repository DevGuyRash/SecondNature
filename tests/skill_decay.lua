-- Strength and Fitness going untrained, against the game's own rules
-- (XpSystem/XpUpdate.lua, Build 42): every ten game minutes the idle timer
-- rises 10; past 20000 it costs XP whenever timer / 1200 rounds down to a new
-- number; past 31000 it starts again from 0. Expected minutes are worked out
-- by hand from those rules. The clock is on a ten-minute mark, so the game's
-- next step is 10 minutes away.
package.path = "mods/SecondNature/common/media/lua/client/?.lua;" .. package.path
function getGameTime() return {getTimeOfDay = function() return 12 end, getMinutesPerDay = function() return 60 end} end
Perks = {Strength = {id = "Strength"}, Fitness = {id = "Fitness"}, Cooking = {id = "Cooking"}}
local lines = {[5] = 1000, [6] = 1500}
PerkFactory = {getPerk = function() return {getTotalXpForLevel = function(_, level) return lines[level] end} end}
local data, level, xp, fitnessHeld = {}, 5, 1002.5, false
local player = {getModData = function() return data end, getPerkLevel = function() return level end,
    getXp = function() return {getXP = function() return xp end} end,
    getNutrition = function() return {canAddFitnessXp = function() return not fitnessHeld end} end}

local SkillDecay = require "SecondNature/Autopilot/SkillDecay"
local function plain(text) return (text:gsub(" <RGB:[%d%.,]+> ", "")) end

do
    -- A new survivor's timer starts at -50000: losses start when it passes
    -- 20000, after 7001 steps, the first 10 minutes away: 10 + 7000 * 10.
    local f = SkillDecay.forecast(player, "Strength")
    assert(f.next == 70010 and not f.losing and f.over == 2.5, f.next)
    print("skill-decay: a fresh survivor starts losing XP in about 49 days")
end

do
    -- Just before the line (19995): the very next step passes it and costs XP.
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
    -- Both skills replayed in turn keep their own answers (the cache holds both).
    data.strengthUpTimer, data.strengthMod = 20005, 16
    data.fitnessUpTimer, data.fitnessMod = 19995, 0
    for _ = 1, 3 do
        assert(SkillDecay.forecast(player, "Strength").next == 400)
        assert(SkillDecay.forecast(player, "Fitness").next == 10)
    end
    -- No XP means nothing to lose; neither does Fitness while weight holds its XP
    -- (the game ignores Fitness XP either way then).
    xp = 0
    assert(SkillDecay.forecast(player, "Fitness").next == nil)
    assert(plain(SkillDecay.tooltip(SkillDecay.forecast(player, "Fitness"))):find("No XP to lose.", 1, true))
    xp, fitnessHeld = 1002.5, true
    local held = SkillDecay.forecast(player, "Fitness")
    assert(held.held and held.next == nil)
    assert(plain(SkillDecay.tooltip(held)):find("Your weight holds Fitness XP where it is: none is lost while it does.", 1, true))
    assert(SkillDecay.forecast(player, "Strength").next == 400, "weight holds only Fitness")
    fitnessHeld = false
    assert(SkillDecay.forecast(player, "Cooking") == nil, "only Strength and Fitness go untrained")
    print("skill-decay: each skill its own timer; nothing to lose, or held by weight")
end

do
    -- The hover: the stock text first, then the forecast; other skills untouched.
    data.strengthUpTimer, data.strengthMod = 20005, 16
    local Bar = {updateTooltip = function(self) self.message = "Strength Level 6" end}
    SkillDecay.installTooltip(Bar)
    local bar = setmetatable({perk = {getId = function() return "Strength" end}, char = player}, {__index = Bar})
    Bar.updateTooltip(bar, 5)
    local text = plain(bar.message)
    -- 400 minutes is 6h 40m; at an hour a day, 1000 real seconds, 17m.
    assert(text:find("^Strength Level 6 <LINE><LINE> Second Nature: going untrained"), text)
    assert(text:find("Losing XP about every 20h: next in 6h 40m (17m real).", 1, true), text)
    assert(text:find("2.5 XP above level 5's line; none is lost while asleep.", 1, true), text)
    -- A new survivor's level sits right on its line: the next loss takes it.
    xp = 1000
    Bar.updateTooltip(bar, 5)
    assert(plain(bar.message):find("Right on level 5's line: the next loss takes the level (none is lost while asleep).", 1, true), plain(bar.message))
    xp = 1002.5
    Bar.updateTooltip(bar, 5)
    text = plain(bar.message)
    -- While losing, a little training only moves the timer back over losses already taken.
    assert(text:find("Each Strength XP gain winds the timer back 2d 2h: a little only repeats losses already taken, enough stops them.", 1, true), text)
    -- Not losing yet: when it starts.
    data.strengthUpTimer, data.strengthMod = 19995, 0
    Bar.updateTooltip(bar, 5)
    assert(plain(bar.message):find("Starts losing XP in 10m (25s real), then about every 20h for a week.", 1, true), plain(bar.message))
    assert(plain(bar.message):find("Each Strength XP gain winds the timer back 2d 2h, up to a limit.", 1, true))
    -- The pause after the last loss of a run (30500, last loss 25) is not
    -- "losing": 51 steps take it past 31000 (31010) and back to 0, 2001 more to
    -- 20010 and the next loss, on the 2052nd step: 10 + 2051 * 10.
    data.strengthUpTimer, data.strengthMod = 30500, 25
    local pause = SkillDecay.forecast(player, "Strength")
    assert(not pause.losing and pause.next == 10 + 2051 * 10, pause.next)
    -- On a server the server's timer counts; the client follows it from the
    -- timer it had on joining, and says it is an estimate.
    function isClient() return true end
    clock = 0
    function getTimestampMs() return clock end
    player.getPlayerNum = function() return 0 end
    data.strengthUpTimer, data.strengthMod = 20005, 16
    Bar.updateTooltip(bar, 5)
    text = plain(bar.message)
    assert(text:find("Losing XP about every 20h: next in 6h 40m", 1, true), text)
    assert(text:find("On a server this is an estimate", 1, true), text)
    assert(SkillDecay.events(player)[1].text == "Strength loses XP (untrained, estimated)")
    -- The client's own copy moving (it is never wound back there) changes nothing.
    data.strengthUpTimer = 25000
    assert(SkillDecay.forecast(player, "Strength").next == 400)
    -- Training: XP rises, the server took 3000 off (20005 -> 17005); the next
    -- loss is when the timer reaches 20400 again: the 340th step, 10 + 339 * 10.
    xp = 1003.5
    SkillDecay.watch(player)
    local f = SkillDecay.forecast(player, "Strength")
    assert(not f.losing and f.next == 3400, f.next)
    -- Ten minutes on, as the server steps it: one step nearer.
    SkillDecay.tenMinutes()
    assert(SkillDecay.forecast(player, "Strength").next == 3390)
    -- A loss puts the timer on the line it just crossed: seen with the mirror
    -- a step behind (21590), the server is at 21600; the next loss is at 22800,
    -- 120 steps on: 10 + 119 * 10.
    SkillDecay.mirrors[0].Strength.timer = 21590
    -- Long after the step, a fall is the server correcting a guess, not a loss.
    clock = 60000
    xp = 1003.4
    SkillDecay.watch(player)
    assert(SkillDecay.mirrors[0].Strength.timer == 21590)
    SkillDecay.tenMinutes()
    SkillDecay.mirrors[0].Strength.timer = 21590
    clock = 62000
    xp = 1002.5
    SkillDecay.watch(player)
    f = SkillDecay.forecast(player, "Strength")
    -- (21605, the middle of the step past 21600: 22805 is 120 steps on.)
    assert(f.losing and f.next == 1200 and SkillDecay.mirrors[0].Strength.mod == 18, f.next)
    -- The first loss of a run comes on the first step past 20000, not on a
    -- multiple of 1200: seen with the mirror at 20010, the server is at about
    -- 20005 (mod 16) and the next loss is at 20400, 40 steps on: 10 + 39 * 10.
    SkillDecay.tenMinutes(); clock = clock + 1000
    SkillDecay.mirrors[0].Strength.timer, SkillDecay.mirrors[0].Strength.mod = 20010, 0
    xp = 1001.5
    SkillDecay.watch(player)
    f = SkillDecay.forecast(player, "Strength")
    assert(SkillDecay.mirrors[0].Strength.timer == 20005 and SkillDecay.mirrors[0].Strength.mod == 16 and f.next == 400, f.next)
    xp = 1002.5
    -- The mirror starts when the survivor is first seen (they join), not on the
    -- first hover: training before anyone looks is counted.
    local joined = setmetatable({}, {__index = player})
    data.strengthUpTimer, data.strengthMod = 25000, 20
    SkillDecay.watch(joined)
    xp = 1012.5
    SkillDecay.watch(joined)
    assert(SkillDecay.mirrors[0].player == joined and SkillDecay.mirrors[0].Strength.timer == 22000)
    xp = 1002.5
    -- A new survivor in the slot starts a new mirror from their own timer.
    local other = setmetatable({}, {__index = player})
    data.strengthUpTimer, data.strengthMod = 19995, 0
    assert(SkillDecay.forecast(other, "Strength").next == 10)
    -- The events only act on a server, and only for this computer's survivors.
    local handlers = {}
    Events = {EveryTenMinutes = {Add = function(fn) handlers.ten = fn end, Remove = function() end},
        OnPlayerUpdate = {Add = function(fn) handlers.update = fn end, Remove = function() end}}
    SkillDecay.install()
    other.isLocalPlayer = function() return false end
    xp = 1010
    handlers.update(other)
    assert(SkillDecay.mirrors[0].Strength.timer == 19995, "another computer's survivor is not watched")
    other.isLocalPlayer = function() return true end
    handlers.update(other)
    assert(SkillDecay.mirrors[0].Strength.timer == 16995)
    handlers.ten()
    assert(SkillDecay.mirrors[0].Strength.timer == 17005)
    isClient = nil
    handlers.ten()
    assert(SkillDecay.mirrors[0].Strength.timer == 17005, "single player keeps the game's own timer")
    Events, xp = nil, 1002.5
    local cooking = setmetatable({perk = {getId = function() return "Cooking" end}, char = player}, {__index = Bar})
    Bar.updateTooltip(cooking, 2)
    assert(cooking.message == "Strength Level 6", "another skill's hover is left alone")
    print("skill-decay: the Strength and Fitness hovers say when the next loss comes")
end

do
    -- Coming up on the Body tab: each skill's next loss, a warning when little
    -- XP is left above the level's line (2.5 here).
    data.strengthUpTimer, data.strengthMod = 20005, 16
    data.fitnessUpTimer, data.fitnessMod = nil, nil
    local events = {}
    for _, e in ipairs(SkillDecay.events(player)) do events[e.text] = e end
    assert(events["Strength loses XP (untrained)"].minutes == 400 and events["Strength loses XP (untrained)"].tone == "warn")
    assert(events["Fitness loses XP (untrained)"].minutes == 70010)
    -- The card only speaks in Coming up, and only of the coming day: Fitness's
    -- loss 49 days away is left out, and with nothing near it says nothing.
    local near = SkillDecay.card.read(player)
    assert(SkillDecay.card.timelineOnly and #near == 1 and near[1].text == "Strength loses XP (untrained)")
    data.strengthUpTimer, data.strengthMod = nil, nil
    assert(SkillDecay.card.read(player) == nil)
    print("skill-decay: the Body tab's timeline knows the next loss")
end

do
    -- The replay against a plain copy of XpUpdate.everyTenMinutes, step by step
    -- (no skipping), from many timers and loss counts.
    local function reference(timer, mod, count)
        local out, step = {}, 0
        while #out < count and step < 20000 do
            timer = timer + 10
            if timer > 20000 and mod ~= math.floor(timer / 1200) then
                mod = math.floor(timer / 1200)
                out[#out + 1] = 10 + step * 10
            end
            if timer > 31000 then timer = 0 end
            step = step + 1
        end
        return out
    end
    -- The game's Kahlua has no math.randomseed: a small fixed generator instead.
    local seed = 42
    local function random(low, high)
        seed = (seed * 1103515245 + 12345) % 2147483648
        return low + seed % (high - low + 1)
    end
    for _ = 1, 400 do
        local timer, mod, count = random(-5000, 3100) * 10 + random(0, 9), random(0, 26), random(1, 12)
        local ours, theirs = SkillDecay.replay(timer, mod, count, 10), reference(timer, mod, count)
        assert(#ours == #theirs, timer .. " " .. mod)
        for index = 1, #ours do assert(ours[index] == theirs[index], timer .. " " .. mod .. " #" .. index) end
    end
    print("skill-decay: the replay matches the game's loop from 400 random timers")
end
