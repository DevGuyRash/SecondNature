-- The HUD settings window: its tabs, switches, choices and sliders change the
-- settings and the panels follow; stats are ticked, set how they show and
-- which way they count, and dragged into order; groups hidden or shown all or
-- none; warning lines dragged (snapping to the moodle's lines, never to 0 around
-- an ideal); right-click
-- puts a row back; the footer resets a tab, or everything on a second click;
-- every row says what it does. Places are worked out by hand from the window's
-- layout (500 x 640, 16 px text, 7 px a letter in these doubles).
local D = loadTest and loadTest("hud_doubles.lua") or assert(loadfile("tests/hud_doubles.lua"))()
local player, close = D.player, D.close
-- The mod's options have their own tests: the HUD key unset here.
package.loaded["AutoMindful/Options"] = {hudKey = function() return 0 end}

local HudSettings = require "AutoMindful/Hud/HudSettings"
local Metrics = require "AutoMindful/Hud/Metrics"
local Hud = require "AutoMindful/Hud/Hud"
local Studio = require "AutoMindful/Hud/Studio"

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
    assert(HudSettings.get(0, "vitals") == false and Hud.panels[0].vitals == nil)
    frame()
    click(100, 60 + 38 + 10)
    assert(HudSettings.store(0).vitals == nil and Hud.panels[0].vitals)
    -- Hold to move: its buttons from x 183 (36% of 472, after the 14 px edge),
    -- each its text plus 16, 4 apart: Instant 183, Short 252, Normal 307, Long 369.
    frame()
    local hold = item(function(it) return it.entry and it.entry.key == "hold" end)
    assert(hold.buttons[4].x == 369 and hold.buttons[4].choice[2] == "Long" and hold.h == 30)
    click(380, screenY(hold, 8))
    assert(HudSettings.get(0, "hold") == 700)
    -- Right-click a row: back to its default.
    studio:onRightMouseUp(100, screenY(hold, 8))
    assert(HudSettings.store(0).hold == nil and HudSettings.get(0, "hold") == 400)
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
    -- Live while dragged, written to the file only when let go.
    assert(HudSettings.get(0, "width") == 380 and not (D.files["AutoMindful/hud-0.txt"] or ""):find("width=380", 1, true))
    D.button = false
    studio:onMouseUp(183 + 251 * 0.5, screenY(width, 10))
    assert(HudSettings.get(0, "width") == 380 and D.files["AutoMindful/hud-0.txt"]:find("width=380", 1, true))
    Hud.panels[0].vitals.nextRefresh = 0; Hud.panels[0].vitals:update()
    assert(Hud.panels[0].vitals.width == 380)
    -- Every row says what it does, and what its default is.
    studio:render()
    local tip = studio:tipText(width)
    assert(tip:find("How wide the Vitals panel", 1, true) and tip:find("Default: 230 px", 1, true), tip)
    assert(studio:tipText(vitals):find("Default: On", 1, true))
    -- Reset Layout: the width back to 230; the Style tab's theme untouched.
    HudSettings.set(0, "theme", "ember")
    frame()
    click(studio.resetTab[1] + 4, studio.resetTab[2] + 4)
    assert(HudSettings.store(0).width == nil and HudSettings.get(0, "theme") == "ember")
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
    -- Which way it counts: Food (down) turned to Hunger (up), and back.
    frame()
    click(hunger.dir[1] + 4, hunger.dir[2] + 4)
    assert(not HudSettings.flipped(0, all.HUNGER))
    frame()
    click(hunger.dir[1] + 4, hunger.dir[2] + 4)
    assert(HudSettings.flipped(0, all.HUNGER) and HudSettings.store(0)["dir.HUNGER"] == nil)
    -- Its tooltip: its name as shown, what it is, how it shows.
    local tip = studio:tipText(hunger)
    assert(tip:find("Food", 1, true) and tip:find("How hungry", 1, true) and tip:find("Auto", 1, true), tip)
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
    studio:onMouseDown(10, screenY(endurance, 6))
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
    -- Moved more than 8 px before the hold is up: no drag at all, whatever the wait.
    frame()
    hunger = statItem("HUNGER")
    D.button, D.mouseY = true, 500
    studio:onMouseDown(200, screenY(hunger, 6))
    D.mouseY = 520; studio:update()
    D.now = D.now + 900; studio:update()
    assert(not studio.press.dragging, "wandered: no drag")
    D.button = false
    studio:onMouseUp(200, screenY(hunger, 6))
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
    -- Warnings: Hunger counts down here (Food), so its line reads "below 85%"
    -- (0.15 hungry), and its slider runs the other way: 70% along is 0.3.
    frame()
    click(80, 45)
    frame()
    local all = D.byId(Metrics.all())
    local hunger = item(function(it) return it.kind == "warning" and it.metric.id == "HUNGER" end)
    D.drawn = {}
    studio:render()
    assert(table.concat(D.drawn, "|"):find("below 85%", 1, true))
    local track = hunger.track
    studio:slide(hunger, track[1] + track[2] * 0.7)
    assert(close(HudSettings.warn(0, all.HUNGER), 0.3), tostring(HudSettings.warn(0, all.HUNGER)))
    -- Near a moodle line (0.26, within 1.5% of the range of 0.25), it snaps to the line.
    studio:slide(hunger, track[1] + track[2] * (1 - 0.26))
    assert(HudSettings.warn(0, all.HUNGER) == 0.25)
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
    assert(text:find("below 75%", 1, true), text)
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
    -- Open and still, the window makes no garbage frame after frame (each tab,
    -- the pointer on a row and its tooltip). Measured in standard Lua only.
    if pcall(collectgarbage, "stop") then
        collectgarbage("restart")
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
            -- (Under 30 bytes a frame.)
            assert(grown < 9, string.format("%s: %.1f KB of garbage in 300 frames", tab, grown))
        end
        D.recording = true
        studio:close()
        print("hud studio: 300 frames of each tab leave next to no garbage")
    end
end
print("HUD STUDIO PASS")
