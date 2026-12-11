-- The HUD settings window: its tabs, switches, choices and sliders change the
-- settings and the panels follow; stats are ticked, set how they show and
-- which way they count, and dragged into order; groups hidden or shown all or
-- none; warning lines dragged (snapping to the moodle's lines, never to 0 around
-- an ideal); right-click
-- puts a row back; the footer resets a tab, or everything on a second click;
-- every row says what it does. Places are worked out by hand from the window's
-- layout (500 x 640, 16 px text, 7 px a letter in these doubles).
local D = loadTest and loadTest("autopilot/hud_doubles.lua") or assert(loadfile("tests/autopilot/hud_doubles.lua"))()
local Store = require "SecondNature/Core/Data/Store"
local function hudFile(n) return Store.load("autopilot/hud-" .. (n or 0)) or {} end
local player, close = D.player, D.close
-- The mod's options have their own tests: the HUD key unset here.
package.loaded["SecondNature/Autopilot/Options"] = {hudKey = function() return 0 end}

local HudSettings = require "SecondNature/Autopilot/Hud/HudSettings"
local Metrics = require "SecondNature/Autopilot/Hud/Metrics"
local Hud = require "SecondNature/Autopilot/Hud/Hud"
local Studio = require "SecondNature/Autopilot/Hud/Studio"
-- The panels are pieces of the core's HUD (as Hud.install puts them), whose own settings go to a file of the core's.
local CoreHud = require "SecondNature/Core/UI/Hud"
local frames = {}
CoreHud.configure({load = function(num) return frames[num] end,
    save = function(num, values) local copy = {} for k, v in pairs(values) do copy[k] = v end frames[num] = copy end})
CoreHud.piece("autopilot", "vitals", require("SecondNature/Autopilot/Hud/Vitals").piece())
CoreHud.piece("autopilot", "body", require("SecondNature/Autopilot/Hud/Body").piece())
local function vitalsState() return require("SecondNature/Autopilot/Hud/Vitals").stateOf(player) end

-- Before any setting changes (a game just loaded), the revision caches are stamped with is already a number.
assert(HudSettings.revision == 0, tostring(HudSettings.revision))
HudSettings.set(0, "body", "off")
Hud.sync(player)
local studio = Hud.openSettings(player, "layout")
local function frame() studio:update(); studio:prerender(); studio:render() end
-- A click at a point of the window, as the game sends it.
local function click(x, y) studio:onMouseDown(x, y); studio:onMouseUp(x, y) end
local function item(test) for _, it in ipairs(studio.items) do if test(it) then return it end end end
local function screenY(it, dy) return studio.bodyTop + it.y - studio.scroll + (dy or 2) end

do
    -- 500 x 640, centred on a 1920 x 1080 screen; header 32, tabs 28, footer 38.
    assert(studio.added and studio.width == 500 and studio.height == 640 and studio.x == 710 and studio.y == 220)
    frame()
    assert(studio.bodyTop == 60 and studio.bodyH == 640 - 60 - 38)
    -- Layout: the Panel section's heading (32 high, from 6), then Show the
    -- Vitals panel (28 high, from 38): a click on its row turns it off and the
    -- panel goes; again, back on and stored as nothing (the default).
    local vitals = item(function(it) return it.entry and it.entry.key == "vitals" end)
    assert(vitals.y == 38 and vitals.h == 28, vitals.y)
    click(100, 60 + 38 + 10)
    assert(HudSettings.get(0, "vitals") == false and Hud.frame(0, "vitals") == nil)
    frame()
    click(100, 60 + 38 + 10)
    assert(HudSettings.store(0).vitals == nil and Hud.frame(0, "vitals"))
    -- Hold to move: its buttons from x 183 (36% of 472, after the 14 px edge),
    -- each its text plus 16, 4 apart: Instant 183, Short 252, Normal 307, Long 369.
    frame()
    local hold = item(function(it) return it.entry and it.entry.key == "hold" end)
    assert(hold.buttons[4].x == 369 and hold.buttons[4].choice[2] == "Long" and hold.h == 30)
    click(380, screenY(hold, 8))
    assert(HudSettings.get(0, "hold") == 700)
    -- Right-click a row: back to its default.
    studio:onRightMouseUp(100, screenY(hold, 8))
    assert(HudSettings.isDefault(0, "hold") and HudSettings.get(0, "hold") == 400)
    -- The width slider: from 183, 251 wide (to leave "600 px" and its gap).
    -- Half way is 375, on 10 px steps 380; the panel follows at once.
    local width = item(function(it) return it.entry and it.entry.key == "width" end)
    studio.scroll = width.y - 20
    frame()
    assert(width.track[1] == 183 and width.track[2] == 251, width.track[1] .. " " .. width.track[2])
    studio.mouseX = 183 + 251 * 0.5
    D.button = true
    studio:onMouseDown(183 + 251 * 0.5, screenY(width, 10))
    studio:update()
    -- Live while dragged, and kept: the panel's size is a setting of its frame in the core's HUD, which saves as it goes.
    assert(HudSettings.get(0, "width") == 380)
    D.button = false
    studio:onMouseUp(183 + 251 * 0.5, screenY(width, 10))
    assert(HudSettings.get(0, "width") == 380 and frames[0]["autopilot.vitals.width"] == 380)
    vitalsState().nextRefresh = 0; Hud.frame(0, "vitals"):update()
    assert(Hud.frame(0, "vitals").width == 380)
    -- Every row says what it does, and what its default is.
    studio:render()
    local tip = studio:tipText(width)
    assert(tip:find("How wide the Vitals panel", 1, true) and tip:find("Default: 230 px", 1, true), tip)
    assert(studio:tipText(vitals):find("Default: On", 1, true))
    -- Reset Layout: the width back to 230; the Style tab's theme untouched.
    HudSettings.set(0, "theme", "ember")
    frame()
    click(studio.resetTab[1] + 4, studio.resetTab[2] + 4)
    assert(HudSettings.isDefault(0, "width") and HudSettings.get(0, "theme") == "ember")
    -- Reset everything: the first click asks, the second within 3 s does it.
    frame()
    click(studio.resetAll[1] + 4, studio.resetAll[2] + 4)
    assert(HudSettings.get(0, "theme") == "ember", "only asked")
    frame()
    click(studio.resetAll[1] + 4, studio.resetAll[2] + 4)
    assert(HudSettings.get(0, "theme") == "field")
    -- Too late (more than 3 s after asking), it asks again.
    HudSettings.set(0, "theme", "glass")
    frame()
    click(studio.resetAll[1] + 4, studio.resetAll[2] + 4)
    D.now = D.now + 3500
    frame()
    click(studio.resetAll[1] + 4, studio.resetAll[2] + 4)
    assert(HudSettings.get(0, "theme") == "glass", "asked again")
    HudSettings.set(0, "theme", nil)
    studio.scroll = 0
    -- A release with no press here (pressed outside, let go over a switch) does nothing.
    frame()
    vitals = item(function(it) return it.entry and it.entry.key == "vitals" end)
    studio:onMouseUp(100, screenY(vitals, 10))
    assert(HudSettings.get(0, "vitals") == true, "nothing was pressed here")
    print("hud studio: switches, choices and sliders change the panels at once; right-click, reset a tab, reset everything on a second click")
end

do
    -- Choose each position through Layout, then check what the frame
    -- actually draws and the tooltip the player gets over the same row.
    D.values.Hunger = 0.1544
    local function choose(mode)
        local function setting() return assert(item(function(it) return it.entry and it.entry.key == "decimals" end), "Exact percentages") end
        frame()
        studio.scroll = setting().y - 20
        frame()
        for _, button in ipairs(setting().buttons) do
            if button.choice[1] == mode then click(button.x + 3, button.y + 3); return end
        end
        error("missing decimal choice " .. mode)
    end
    local function reading(number, detail)
        local panel = Hud.frame(0, "vitals")
        D.drawnAt = {}
        panel:update(); panel:prerender(); panel:render()
        for _, row in ipairs(vitalsState().rows) do
            if row.metric and row.metric.id == "HUNGER" then
                local drawn = false
                for _, at in ipairs(D.drawnAt) do
                    if at[1] == number and at[2] == row.valueRight and at[3] == row.textY then drawn = true end
                end
                assert(drawn and row.valueBeside and close(row.fraction, 0.8456), row.text)
                panel.mouseOver, panel.mouseX, panel.mouseY = true, row.left + 1, row.top + 1
                panel:updateTip()
                assert(panel.tip.shown and (panel.tip.description:find("84.56%", 1, true) ~= nil) == detail, panel.tip.description)
                panel.mouseOver = false
                panel:updateTip()
                return
            end
        end
        error("missing Hunger row")
    end
    assert(HudSettings.get(0, "decimals") == "hover")
    choose("right")
    reading("84.56%", false)
    choose("both")
    assert(hudFile().decimals == "both" and HudSettings.get(1, "decimals") == "hover")
    HudSettings.forget()
    reading("84.56%", true)
    HudSettings.set(0, "columns", "strip")
    reading("84.56%", true)
    HudSettings.set(0, "columns", nil)
    choose("hover")
    reading("85%", true)
    assert(hudFile().decimals == nil)
    studio.scroll, D.values.Hunger = 0, 0.3
    print("hud studio: exact percentages on hover, beside the bar or both, including strip, save and reload")
end

do
    D.values.Hunger = 0.25
    local function needsRow()
        return item(function(it) return it.entry and it.entry.key == "needs" end)
    end
    local function selectNeeds(label)
        frame()
        studio.scroll = needsRow().y - 20
        frame()
        for _, button in ipairs(needsRow().buttons) do
            if button.choice[2] == label then click(button.x + 3, button.y + 3); return end
        end
        error("No Needs count choice " .. label)
    end
    local function hunger(text, fraction)
        local panel = vitalsState()
        panel.nextRefresh = 0
        Hud.frame(0, "vitals"):update()
        for _, row in ipairs(panel.rows) do
            if row.metric and row.metric.id == "HUNGER" then
                assert(row.text == text and close(row.fraction, fraction), row.text)
                return
            end
        end
        error("Missing Hunger row")
    end
    hunger("75%", 0.75)
    selectNeeds("Up (empty is fine)")
    hunger("25%", 0.25)
    assert(hudFile().needs == "need")
    HudSettings.forget()
    hunger("25%", 0.25)
    selectNeeds("Down (full is fine)")
    hunger("75%", 0.75)
    assert(hudFile().needs == "left")
    selectNeeds("Per stat")
    hunger("75%", 0.75)
    assert(hudFile().needs == nil)
    selectNeeds("Up (empty is fine)")
    frame()
    studio:onRightMouseUp(100, screenY(needsRow(), 6))
    HudSettings.forget()
    hunger("75%", 0.75)
    assert(hudFile().needs == nil)
    studio.scroll, D.values.Hunger = 0, 0.3
end

do
    -- Tabs: Stats 14 to 69, Warnings 73 to 149 (text + 20, 4 apart), along y 32 to 60.
    frame()
    click(80, 45)
    assert(studio.tab == "warnings")
    click(20, 45)
    assert(studio.tab == "stats")
    frame()
    local all = D.byId(Metrics.all())
    local function statItem(id) return item(function(it) return it.kind == "stat" and it.metric.id == id end) end
    local hunger = statItem("HUNGER")
    studio.scroll = 0
    frame()
    -- The checkbox: off, then back to its own default (Auto).
    local box = hunger.check
    click(box[1] + 4, box[2] + 4)
    assert(HudSettings.mode(0, all.HUNGER) == "off")
    frame()
    click(box[1] + 4, box[2] + 4)
    assert(HudSettings.mode(0, all.HUNGER) == "auto" and HudSettings.store(0)["mode.HUNGER"] == nil)
    -- How it shows: Auto, then Always, then If a problem, then Auto.
    frame()
    click(hunger.mode[1] + 4, hunger.mode[2] + 4)
    assert(HudSettings.mode(0, all.HUNGER) == "always")
    frame()
    click(hunger.mode[1] + 4, hunger.mode[2] + 4)
    assert(HudSettings.mode(0, all.HUNGER) == "problem")
    frame()
    click(hunger.mode[1] + 4, hunger.mode[2] + 4)
    assert(HudSettings.mode(0, all.HUNGER) == "auto")
    -- A quarter hungry reads 75% remaining, then 25% hungry, then 75% again.
    D.values.Hunger = 0.25
    D.now = D.now + 1000
    frame()
    assert(studio:tipText(statItem("HUNGER")):find("75%", 1, true))
    click(hunger.dir[1] + 4, hunger.dir[2] + 4)
    assert(not HudSettings.flipped(0, all.HUNGER))
    -- Its tooltip: its name (the game's, whichever way it runs), what it is, how it shows.
    frame()
    local tip = studio:tipText(statItem("HUNGER"))
    assert(tip:find("Hunger", 1, true) and not tip:find("Food", 1, true) and tip:find("How hungry", 1, true) and tip:find("Auto", 1, true) and tip:find("25%", 1, true), tip)
    click(hunger.dir[1] + 4, hunger.dir[2] + 4)
    frame()
    assert(studio:tipText(statItem("HUNGER")):find("75%", 1, true))
    assert(HudSettings.flipped(0, all.HUNGER) and HudSettings.store(0)["dir.HUNGER"] == nil)
    D.values.Hunger = 0.3
    -- Right-click: every choice for it back to the defaults.
    HudSettings.setMode(0, all.HUNGER, "always"); HudSettings.setDirection(0, all.HUNGER, "need")
    frame()
    studio:onRightMouseUp(100, screenY(hunger, 6))
    assert(HudSettings.mode(0, all.HUNGER) == "auto" and HudSettings.flipped(0, all.HUNGER))
    -- Held a moment (Hold to move: 0.4 s), Endurance is dragged before Health,
    -- the first of Survival: a line shows where; Survival's order changes, and
    -- so does the panel's.
    frame()
    local health, endurance = statItem("health"), statItem("ENDURANCE")
    studio.mouseY = screenY(endurance, 6)
    D.button, D.mouseY = true, 500
    studio:onMouseDown(150, screenY(endurance, 6))
    studio:update()
    assert(not studio.press.dragging, "not before the hold")
    D.now = D.now + 450; studio:update()
    assert(studio.press.dragging, "held: it drags")
    studio.mouseY = screenY(health, 2)
    studio:update(); studio:render()
    assert(studio:dropTarget() == health)
    D.button = false
    studio:onMouseUp(10, screenY(health, 2))
    local ids = {}
    for _, m in ipairs(Metrics.all(HudSettings.rank(0))) do if m.group == "Survival" then ids[#ids + 1] = m.id end end
    assert(table.concat(ids, ",") == "ENDURANCE,health,HUNGER", table.concat(ids, ","))
    -- Moved more than 8 px up or down, no hold needed: it drags.
    frame()
    hunger = statItem("HUNGER")
    D.button, D.mouseY = true, 500
    studio:onMouseDown(150, screenY(hunger, 6))
    D.mouseY = 505; studio:update()
    assert(not studio.press.dragging, "a little jitter: still a click")
    D.mouseY = 512; studio:update()
    assert(studio.press.dragging, "moved: it drags")
    D.button = false
    studio:onMouseUp(150, screenY(hunger, 6))
    -- From its handle (the dots at the left), it drags at once.
    frame()
    hunger = statItem("HUNGER")
    D.button, D.mouseY = true, 500
    studio:onMouseDown(studio.pad, screenY(hunger, 6))
    studio:update()
    assert(studio.press.dragging, "the handle: at once")
    -- No hold at all: dropped on Health's top half (Endurance first from before), Hunger goes before Health.
    studio.mouseY = screenY(statItem("health"), 2)
    studio:update(); studio:render()
    D.button = false
    studio:onMouseUp(studio.pad, screenY(statItem("health"), 2))
    ids = {}
    for _, m in ipairs(Metrics.all(HudSettings.rank(0))) do if m.group == "Survival" then ids[#ids + 1] = m.id end end
    assert(table.concat(ids, ",") == "ENDURANCE,HUNGER,health", table.concat(ids, ","))
    HudSettings.set(0, "order", nil)
    -- A group: Hidden takes it off the panel; All ticks every stat in it, None none.
    frame()
    local mental = item(function(it) return it.kind == "group" and it.group == "Mental" end)
    studio.scroll = mental.y - 20
    frame()
    click(mental.buttons.hide[1] + 4, mental.buttons.hide[2] + 4)
    assert(HudSettings.groupHidden(0, "Mental"))
    frame()
    click(mental.buttons.all[1] + 4, mental.buttons.all[2] + 4)
    assert(not HudSettings.groupHidden(0, "Mental") and HudSettings.mode(0, all.MORALE) == "auto" and HudSettings.mode(0, all.STRESS) == "auto")
    frame()
    click(mental.buttons.none[1] + 4, mental.buttons.none[2] + 4)
    assert(HudSettings.mode(0, all.MORALE) == "off" and HudSettings.mode(0, all.STRESS) == "off")
    HudSettings.reset(0, "stats")
    studio.scroll = 0
    print("hud studio: stats ticked, how they show, which way they count, dragged into order (the handle at once, a row once held), groups hidden, all or none")
end

do
    -- Raw hunger above 15% and food remaining below 85% describe the same warning.
    HudSettings.set(0, "needs", "need")
    frame()
    click(80, 45)
    frame()
    local all = D.byId(Metrics.all())
    local hunger = item(function(it) return it.kind == "warning" and it.metric.id == "HUNGER" end)
    D.drawn = {}
    studio:render()
    assert(table.concat(D.drawn, "|"):find("above 15%", 1, true), table.concat(D.drawn, "|"))
    HudSettings.set(0, "needs", "left")
    frame()
    hunger = item(function(it) return it.kind == "warning" and it.metric.id == "HUNGER" end)
    D.drawn = {}
    studio:render()
    assert(table.concat(D.drawn, "|"):find("below 85%", 1, true))
    local track = hunger.track
    studio:slide(hunger, track[1] + track[2] * 0.7)
    assert(close(HudSettings.warn(0, all.HUNGER), 0.3), tostring(HudSettings.warn(0, all.HUNGER)))
    -- Near a moodle line (0.26, within 1.5% of the range of 0.25), it snaps to the line.
    studio:slide(hunger, track[1] + track[2] * (1 - 0.26))
    assert(HudSettings.warn(0, all.HUNGER) == 0.25)
    -- Held still there, frame after frame, the setting does not change again (nothing is made again).
    local held = HudSettings.revision
    for _ = 1, 4 do studio:slide(hunger, track[1] + track[2] * (1 - 0.26)) end
    assert(HudSettings.revision == held, "revision moved while held: " .. held .. " -> " .. HudSettings.revision)
    HudSettings.set(0, "needs", nil)
    -- A changed line has a Reset; right-click does the same. (The rows are made
    -- again when a setting changes.)
    frame()
    hunger = item(function(it) return it.kind == "warning" and it.metric.id == "HUNGER" end)
    assert(hunger.reset)
    studio:onRightMouseUp(100, screenY(hunger, 6))
    assert(HudSettings.warn(0, all.HUNGER) == 0.15 and HudSettings.store(0)["warn.HUNGER"] == nil)
    -- Health (good high) reads "below 75%"; body weight keeps the game's own rule.
    D.drawn = {}
    frame()
    local text = table.concat(D.drawn, "|")
    assert(text:find("Overall Body Health|below 75%|", 1, true) and text:find("Endurance|at or below 75%|", 1, true), text)
    HudSettings.setDirection(0, all.health, "need")
    HudSettings.setDirection(0, all.ENDURANCE, "need")
    D.drawn = {}
    frame()
    text = table.concat(D.drawn, "|")
    assert(text:find("Overall Body Health|above 25%|", 1, true) and text:find("Endurance|at or above 25%|", 1, true), text)
    HudSettings.setDirection(0, all.ENDURANCE, "left")
    local health = item(function(it) return it.kind == "warning" and it.metric.id == "health" end)
    assert(not studio:tipText(health):find("counts down", 1, true))
    HudSettings.setDirection(0, all.health, "left")
    -- Temperature in the game's degrees: a degree either side reads "more than
    -- 1 C off", or with Fahrenheit shown, "more than 1.8 F off".
    D.drawn = {}
    local temperature = item(function(it) return it.kind == "warning" and it.metric.id == "TEMPERATURE" end)
    studio.scroll = temperature.y - 20
    frame()
    assert(table.concat(D.drawn, "|"):find("more than 1 C off", 1, true))
    local realCore = getCore
    getCore = function() return {getOptionDisplayAsCelsius = function() return false end, getScreenWidth = function() return 1920 end,
        getScreenHeight = function() return 1080 end, isDoingTextEntry = function() return false end} end
    HudSettings.set(0, "theme", "field")
    D.drawn = {}
    frame()
    assert(table.concat(D.drawn, "|"):find("more than 1.8 F off", 1, true), table.concat(D.drawn, "|"))
    getCore = realCore
    HudSettings.set(0, "theme", nil)
    studio.scroll = 0
    print("hud studio: warning lines as the panel reads them, snapping to the moodle's lines, reset, in the game's degrees")
end

do
    -- Moved by its header, it remembers where; Close closes it; open again,
    -- it comes back there, on the tab asked for.
    frame()
    D.button, D.mouseX, D.mouseY = true, 800, 230
    studio:onMouseDown(100, 10)
    D.mouseX, D.mouseY = 760, 250
    studio:update()
    D.button = false
    studio:onMouseUp(100, 10)
    assert(studio.x == 670 and studio.y == 240 and HudSettings.get(0, "studio.x") == 670)
    frame()
    click(studio.closeButton[1] + 4, studio.closeButton[2] + 4)
    assert(not studio.added and Studio.windows[0] == nil)
    studio = Hud.openSettings(player, "body")
    assert(studio.x == 670 and studio.y == 240 and studio.tab == "body")
    frame()
    local bodyFigure = item(function(it) return it.entry and it.entry.key == "body" end)
    assert(bodyFigure and bodyFigure.kind == "choice")
    studio:close()
    print("hud studio: moved by its header and remembered, closed, opened on the tab asked for")
end
do
    -- Skills in the Stats tab: a group, a heading for each category (indented,
    -- the game's order, a modded one too), a row for every perk, all hidden but
    -- Fitness and Strength until ticked; none on the Warnings tab. Groups and
    -- categories are held and dragged into order, like stat rows.
    local realTexture = getTexture
    D.installPerks()
    studio = Hud.openSettings(player, "stats")
    studio.scroll = 0
    studio.tab = "stats"
    studio:build()
    frame()
    local function groupItem(key) return item(function(it) return it.kind == "group" and it.group == key end) end
    local function statItem(id) return item(function(it) return it.kind == "stat" and it.metric.id == id end) end
    local keys = {}
    for _, it in ipairs(studio.items) do if it.kind == "group" and it.scope == "skills" then keys[#keys + 1] = it.group .. "=" .. it.label end end
    assert(table.concat(keys, ",") == "Skills/Agility=Agility,Skills/Combat=Combat,Skills/Passiv=Passive,Skills/Crafting=Crafting,Skills/Arcana=Arcana", table.concat(keys, ","))
    assert(groupItem("Skills").scope == "groups" and groupItem("Skills/Agility").depth == 1 and groupItem("Skills/Agility").top == "Skills")
    assert(statItem("perk:Cobbling") and statItem("perk:Spellcraft") and statItem("perk:Fitness") and not statItem("FITNESS"), "every perk, modded too")
    assert(groupItem("Skills").y < groupItem("Skills/Agility").y and groupItem("Skills/Agility").y < statItem("perk:Sprinting").y)
    -- All on a category ticks each of its skills, saved once, not once a skill.
    local saves, realSave = 0, HudSettings.save
    HudSettings.save = function(...) saves = saves + 1; return realSave(...) end
    local agility = groupItem("Skills/Agility")
    studio.scroll = agility.y - 20
    frame()
    click(agility.buttons.all[1] + 4, agility.buttons.all[2] + 4)
    HudSettings.save = realSave
    local now = D.byId(Metrics.all())
    assert(saves == 1 and HudSettings.mode(0, now["perk:Sprinting"]) == "auto" and HudSettings.mode(0, now["perk:Sneak"]) == "auto", "saves: " .. saves)
    HudSettings.reset(0, "stats")
    -- All on a hidden category shows it too, still in one save.
    HudSettings.setGroupHidden(0, "Skills/Agility", true)
    studio:build(); frame()
    agility = groupItem("Skills/Agility")
    saves = 0
    HudSettings.save = function(...) saves = saves + 1; return realSave(...) end
    click(agility.buttons.all[1] + 4, agility.buttons.all[2] + 4)
    HudSettings.save = realSave
    now = D.byId(Metrics.all())
    assert(saves == 1 and not HudSettings.groupHidden(0, "Skills/Agility"), "one save, shown: " .. saves)
    assert(HudSettings.mode(0, now["perk:Sprinting"]) == "auto" and HudSettings.mode(0, now["perk:Sneak"]) == "auto", "its skills ticked too")
    HudSettings.reset(0, "stats")
    -- Drawing looks nothing up: what each row shows is worked out on its first
    -- frame after a change, then kept (on Stats and on Warnings).
    studio:build(); frame()
    studio:prerender(); studio:render()
    local lookups, realHidden, realMode, realFlipped, realDirection = 0, HudSettings.groupHidden, HudSettings.mode, HudSettings.flipped, HudSettings.direction
    HudSettings.groupHidden = function(...) lookups = lookups + 1; return realHidden(...) end
    HudSettings.mode = function(...) lookups = lookups + 1; return realMode(...) end
    HudSettings.flipped = function(...) lookups = lookups + 1; return realFlipped(...) end
    HudSettings.direction = function(...) lookups = lookups + 1; return realDirection(...) end
    studio:prerender(); studio:render(); studio:prerender(); studio:render()
    local onStats = lookups
    studio.tab = "warnings"; frame(); studio:prerender(); studio:render()
    local warmed = lookups
    studio:prerender(); studio:render(); studio:prerender(); studio:render()
    lookups = onStats + (lookups - warmed)
    HudSettings.groupHidden, HudSettings.mode, HudSettings.flipped, HudSettings.direction = realHidden, realMode, realFlipped, realDirection
    studio.tab = "stats"; frame()
    assert(lookups == 0, "lookups while drawing: " .. lookups)
    -- With Skills hidden, a category's button says its own choice (Shown), so a
    -- click hides the category itself; shown again, Skills keeps it hidden.
    HudSettings.setGroupHidden(0, "Skills", true)
    studio:build(); frame()
    agility = groupItem("Skills/Agility")
    local function labelIn(box)
        for _, at in ipairs(D.drawnAt) do
            if at[2] >= box[1] and at[2] <= box[1] + box[3] and at[3] >= box[2] and at[3] <= box[2] + box[4] then return at[1] end
        end
    end
    D.drawn, D.drawnAt = {}, {}
    frame()
    assert(labelIn(agility.buttons.hide) == "Shown", tostring(labelIn(agility.buttons.hide)))
    click(agility.buttons.hide[1] + 4, agility.buttons.hide[2] + 4)
    HudSettings.setGroupHidden(0, "Skills", false)
    assert(HudSettings.groupHidden(0, "Skills/Agility"), "its own choice")
    HudSettings.setGroupHidden(0, "Skills/Agility", false)
    studio.scroll = 0
    -- A perk the game adds while the window is open turns up within a couple of
    -- seconds, from the window's own update (nothing else has to rebuild it).
    studio:build(); frame()
    studio.nextSkills = D.now + Studio.skillsMs
    D.addPerk("Ritual", "Ritual", "Arcana")
    local builtAt = HudSettings.revision
    frame()
    assert(HudSettings.revision == builtAt and not statItem("perk:Ritual"), "not yet: no setting changed, the poll has not come round")
    -- Not under a drag: the rows stay as they are while the window is held, and come after.
    studio.press = {kind = "window", mx = getMouseX(), my = getMouseY(), x = studio:getX(), y = studio:getY()}
    D.now = D.now + Studio.skillsMs + 1
    frame()
    assert(not statItem("perk:Ritual"), "not while dragging")
    studio.press = nil
    D.now = D.now + 300
    frame()
    assert(statItem("perk:Ritual"), "the new perk is listed")
    -- Off the lists (Layout), the poll rebuilds nothing, however often it comes round.
    -- A perk added while it shows does not rebuild it, poll after poll; back on Stats, it is listed.
    local builds, realBuild = 0, studio.build
    studio.tab = "layout"; frame()
    D.addPerk("Hexing", "Hexing", "Arcana")
    studio.build = function(...) builds = builds + 1; return realBuild(...) end
    for _ = 1, 3 do D.now = D.now + Studio.skillsMs + 1; frame() end
    studio.build = realBuild
    assert(builds == 0, "rebuilds on Layout: " .. builds)
    studio.tab = "stats"; frame()
    assert(statItem("perk:Hexing"), "listed back on Stats")
    -- Ticked on from its checkbox (every skill is hidden by default).
    studio.scroll = statItem("perk:Sprinting").y - 100
    frame()
    local sprinting = statItem("perk:Sprinting")
    assert(HudSettings.mode(0, D.byId(Metrics.all())["perk:Sprinting"]) == "off" and HudSettings.mode(0, D.byId(Metrics.all())["perk:Fitness"]) == "off")
    click(sprinting.check[1] + 4, sprinting.check[2] + 4)
    assert(HudSettings.mode(0, D.byId(Metrics.all())["perk:Sprinting"]) == "auto")
    -- A skill's value as the panel reads it (Level 3).
    D.perkLevels.Sprinting, D.perkXp.Sprinting = 3, 650
    studio.values, studio.texts = {}, {}
    frame()
    D.drawn = {}
    studio:render()
    assert(table.concat(D.drawn, "|"):find("Lv 3", 1, true), table.concat(D.drawn, "|"))
    -- Hidden: a category on its own, and the group over it (its rows grey out; the buttons say so).
    -- (A group's button, found on a fresh frame: the rows are made again after every change.)
    local function groupButton(key, name)
        studio.scroll = math.max(0, groupItem(key).y - 20)
        frame()
        local box = groupItem(key).buttons[name]
        click(box[1] + 4, box[2] + 4)
    end
    groupButton("Skills/Agility", "hide")
    assert(HudSettings.groupHidden(0, "Skills/Agility") and not HudSettings.groupHidden(0, "Skills"))
    groupButton("Skills/Agility", "hide")
    assert(not HudSettings.groupHidden(0, "Skills/Agility"))
    -- All and None on a category: its skills, no others.
    groupButton("Skills/Agility", "all")
    local all = D.byId(Metrics.all())
    assert(HudSettings.mode(0, all["perk:Sneak"]) == "auto" and HudSettings.mode(0, all["perk:Axe"]) == "off")
    HudSettings.setMode(0, all["perk:Fitness"], "auto")
    groupButton("Skills/Agility", "none")
    assert(HudSettings.mode(0, all["perk:Sneak"]) == "off" and HudSettings.mode(0, all["perk:Sprinting"]) == "off" and HudSettings.mode(0, all["perk:Fitness"]) == "auto")
    HudSettings.reset(0, "stats")
    -- Held a moment, the Mental heading is dragged before Survival: the groups' order changes and is saved.
    studio.scroll = 0
    frame()
    local mental, survival = groupItem("Mental"), groupItem("Survival")
    studio.mouseY = screenY(mental, 6)
    D.button, D.mouseY = true, 500
    studio:onMouseDown(200, screenY(mental, 6))
    assert(studio.press and studio.press.kind == "group")
    studio:update()
    assert(not studio.press.dragging, "not before the hold")
    D.now = D.now + 450; studio:update()
    assert(studio.press.dragging, "held: it drags")
    studio.mouseY = screenY(survival, 2)
    studio:update(); studio:render()
    assert(studio:groupDropTarget() == survival)
    D.button = false
    studio:onMouseUp(10, screenY(survival, 2))
    assert(HudSettings.store(0).groupOrder == "Mental,Survival,Body,Nutrition,Moodles,Other,Skills", tostring(HudSettings.store(0).groupOrder))
    frame()
    assert(studio.items[2].kind == "group" and studio.items[2].group == "Mental")
    -- A quick press on a heading is no drag: its Shown / Hidden button still clicks.
    local mentalNow = groupItem("Mental")
    click(mentalNow.buttons.hide[1] + 4, mentalNow.buttons.hide[2] + 4)
    assert(HudSettings.groupHidden(0, "Mental") and HudSettings.store(0).groupOrder)
    HudSettings.setGroupHidden(0, "Mental", false)
    -- A category inside Skills is dragged before another (Combat before Agility); dropped past the last, it goes last.
    studio.scroll = groupItem("Skills/Agility").y - 20
    frame()
    local combat, agility2 = groupItem("Skills/Combat"), groupItem("Skills/Agility")
    D.button, D.mouseY = true, 500
    studio.mouseY = screenY(combat, 6)
    studio:onMouseDown(10, screenY(combat, 6))
    D.now = D.now + 450; studio:update()
    studio.mouseY = screenY(agility2, 2)
    studio:update(); studio:render()
    assert(studio:groupDropTarget() == agility2)
    D.button = false
    studio:onMouseUp(10, screenY(agility2, 2))
    assert(HudSettings.store(0).skillOrder == "Skills/Combat,Skills/Agility,Skills/Passiv,Skills/Crafting,Skills/Arcana", tostring(HudSettings.store(0).skillOrder))
    frame()
    local keys2 = {}
    for _, it in ipairs(studio.items) do if it.kind == "group" and it.scope == "skills" then keys2[#keys2 + 1] = it.label end end
    assert(table.concat(keys2, ",") == "Combat,Agility,Passive,Crafting,Arcana", table.concat(keys2, ","))
    -- Reset Stats puts both orders back; so does a right-click on... the footer's Reset Stats.
    frame()
    click(studio.resetTab[1] + 4, studio.resetTab[2] + 4)
    assert(HudSettings.store(0).groupOrder == nil and HudSettings.store(0).skillOrder == nil)
    -- The Warnings tab has no skills (nothing to warn about): no Skills heading, no skill rows.
    studio.tab, studio.scroll = "warnings", 0
    frame()
    for _, it in ipairs(studio.items) do
        assert(not (it.metric and it.metric.skill) and not (it.kind == "group" and (it.group == "Skills" or it.scope == "skills")), "no skills on Warnings")
    end
    studio.tab = "stats"
    HudSettings.reset(0, "all")
    D.removePerks()
    getTexture = realTexture
    studio:close()
    print("hud studio: skills and their categories in the Stats tab (ticked, hidden, all or none), groups and categories dragged into order and reset, none on Warnings")
end
do
    -- Open and still, the window makes no garbage frame after frame (each tab,
    -- the pointer on a row and its tooltip). Measured in standard Lua only.
    if pcall(collectgarbage, "stop") then
        collectgarbage("restart")
        D.installPerks(); D.perkLevels.Sprinting, D.perkXp.Sprinting = 3, 650
        studio = Hud.openSettings(player, "stats")
        D.recording = false
        for _, tab in ipairs({"stats", "warnings", "layout"}) do
            studio.tab, studio.scroll = tab, 0
            studio.mouseOver, studio.mouseX, studio.mouseY = true, 200, 150
            frame(); frame()
            collectgarbage("collect"); collectgarbage("stop")
            local before = collectgarbage("count")
            for _ = 1, 300 do studio:prerender(); studio:render() end
            local grown = collectgarbage("count") - before
            collectgarbage("restart")
            -- (Under 30 bytes a frame, with every skill listed in the Stats tab.)
            assert(grown < 9, string.format("%s: %.1f KB of garbage in 300 frames", tab, grown))
        end
        D.recording = true
        studio:close(); D.removePerks()
        print("hud studio: 300 frames of each tab leave next to no garbage")
    end
end
print("HUD STUDIO PASS")
