-- UI/Banner: the one banner at the top centre (the safety ladder's countdown, a module's note), on the game's ISUI doubles:
-- placed in the middle of the screen 72 pixels down, its lines wrapped inside it, a bar for the time left, one Kit button
-- whose press runs the caller's function, one panel reused, gone when hidden, and never the keyboard or the game speed.
-- Sizes are worked by hand from the double's monospace font (7 pixels a character, 16 a line, Medium 20).
local S = loadTest and loadTest("core/support.lua") or dofile("tests/core/support.lua")
local game = S.game()
local D = S.load("core/ui/doubles.lua")
local check, eq = S.check, S.eq
S.clock(100000)
S.fresh "SecondNature/Core/Runtime/Log"
local Theme = S.fresh "SecondNature/Core/UI/Theme"
S.fresh "SecondNature/Core/UI/Kit"
local Banner = S.fresh "SecondNature/Core/UI/Banner"

D.reset_all()
Theme.forget()
Theme.apply("normal", "normal")
D.speedTouched, D.pausedMessage = nil, nil

local pressed = 0
local text = "Press any key within 15 seconds or Second Nature will log off to keep the survivor safe."
Banner.show({ kind = "countdown", title = "Zombies nearby", text = text, tone = "bad", fraction = 1, button = "I am here",
    onButton = function() pressed = pressed + 1 end })
eq(#D.ui, 1, "one element in the UI manager")
local panel = D.ui[1].lua
eq(Banner.kind(), "countdown", "the countdown is on show")
eq(Banner.shown().text, text, "its text, whole")
eq(Banner.shown().fraction, 1, "all of the time left")
-- 1920 wide: max(420, floor(1920 * 0.38) = 729) = 729 wide, centred at (1920 - 729) / 2 = 595, 72 down.
eq(panel.width, 729, "width")
eq(panel.x, 595, "centred")
eq(panel.y, 72, "near the top")
-- Lines wrap in 729 - 18 - 120 - 30 = 561 pixels: 80 characters at 7 each.
check(#panel.lines == 2, "the text in two lines: " .. #panel.lines)
-- 10 + 20 + 4 + 2 * (16 + 2) + 16 + 10 = 96 high.
eq(panel.height, 96, "height")
D.reset(); panel:render()
check(D.find("Zombies nearby") ~= nil, "the title is drawn")
check(D.insideBoxes(panel, "banner") >= 3, "title and both lines inside the banner")
local bar = 0
for _, e in ipairs(D.drawn) do if e.kind == "rect" and e.owner == panel and e.h == 6 then bar = bar + 1 end end
eq(bar, 2, "the bar: its track and what is left")
eq(panel.button.title, "I am here", "the button")
eq(panel.button.x, 729 - 12 - 120, "at the right")
D.click(panel.button, 2, 2)
eq(pressed, 1, "a press runs the caller's function")
eq(D.ui[1].wantKeys == true, false, "it never takes the keyboard")

-- The note reuses the panel; no bar.
Banner.show({ kind = "note", title = "Second Nature logged off", text = "Logged off at 14:32.", button = "Close",
    onButton = function() Banner.hide() end })
eq(#D.ui, 1, "the same panel")
eq(Banner.kind(), "note", "now the note")
eq(Banner.shown().fraction, nil, "no bar")
eq(panel.button.title, "Close", "its button")
D.reset(); panel:render()
bar = 0
for _, e in ipairs(D.drawn) do if e.kind == "rect" and e.owner == panel and e.h == 6 then bar = bar + 1 end end
eq(bar, 0, "nothing runs down")
D.click(panel.button, 2, 2)
eq(Banner.kind(), nil, "Close hides it")
eq(Banner.shown(), nil, "nothing on show")
eq(#D.ui, 0, "out of the UI manager")
eq(D.speedTouched, nil, "the game speed is never touched")
eq(D.pausedMessage, nil, "nor the paused message")
S.pass("core/ui/banner")
