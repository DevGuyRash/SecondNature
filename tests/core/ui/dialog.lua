-- Kit's dialogs: the keys (Return, Escape, 1, 2) as the UI manager delivers them, that a key held when the dialog opens does
-- not answer it, the entry's own Return and Escape, wrapping to the screen, and that the game's speed is never touched.
local S = loadTest and loadTest("core/support.lua") or dofile("tests/core/support.lua")
local game = S.game()
local D = S.load("core/ui/doubles.lua")
local check, eq = S.check, S.eq
local clock = S.clock(100000)
local Log = S.fresh "SecondNature/Core/Runtime/Log"
S.fresh "SecondNature/Core/Runtime/Clock"
local Theme = S.fresh "SecondNature/Core/UI/Theme"
S.fresh "SecondNature/Core/UI/Kit/Rows"
local Kit = S.fresh "SecondNature/Core/UI/Kit"
local Dialog = S.fresh "SecondNature/Core/UI/Kit/Dialog"

local function reset()
    D.reset_all()
    Theme.forget()
    Theme.apply("normal", "normal")
    D.speedTouched, D.pausedMessage = nil, nil
end
local function open() return D.ui[#D.ui] and D.ui[#D.ui].lua end

-- Confirm -----------------------------------------------------------------------------------------------------------------------
reset()
local got = {}
local box = Kit.confirm({ text = "Delete it?", yes = function() got[#got + 1] = "yes" end, no = function() got[#got + 1] = "no" end, intent = "test.confirm" })
eq(open(), box, "the dialog is in the UI manager")
eq(#box.buttons, 2, "yes and no")
eq(box.buttons[1].title, "Yes", "labelled with the game's own words") eq(box.buttons[2].title, "No", "no")
D.key(Keyboard.KEY_RETURN)
eq(got[1], "yes", "Return answers yes")
eq(box:getIsVisible(), false, "and the dialog is gone")
eq(open(), nil, "removed from the UI manager")
D.key(Keyboard.KEY_RETURN)
eq(#got, 1, "a dialog that is gone answers nothing more")
reset(); got = {}
box = Kit.confirm({ text = "Delete it?", yes = function() got[#got + 1] = "yes" end, no = function() got[#got + 1] = "no" end })
D.key(Keyboard.KEY_ESCAPE)
eq(got[1], "no", "Escape answers no")
reset(); got = {}
box = Kit.confirm({ text = "Delete it?", yes = function() got[#got + 1] = "yes" end, no = function() got[#got + 1] = "no" end })
D.key(Keyboard.KEY_NUMPADENTER)
eq(got[1], "yes", "the keypad's Enter is yes too")
reset(); got = {}
box = Kit.confirm({ text = "Delete it?", yes = function() got[#got + 1] = "yes" end })
D.pressKey(65)
eq(D.releaseKey(65), false, "a key the dialog does not use is left to the window and the game")
check(D.pressKey(Keyboard.KEY_ESCAPE), "Escape is kept from them: the dialog consumes it")
D.releaseKey(Keyboard.KEY_ESCAPE)
-- Buttons by click.
reset(); got = {}
box = Kit.confirm({ text = "Sure?", yes = function() got[#got + 1] = "yes" end, no = function() got[#got + 1] = "no" end })
D.click(box.buttons[1], 3, 3)
eq(got[1], "yes", "the yes button") eq(open(), nil, "closes the dialog")
reset(); got = {}
box = Kit.confirm({ text = "Sure?", yes = function() got[#got + 1] = "yes" end, no = function() got[#got + 1] = "no" end })
D.click(box.buttons[2], 3, 3)
eq(got[1], "no", "the no button")
-- The key that opened the dialog does not answer it.
reset(); got = {}
D.keys[Keyboard.KEY_RETURN] = true
box = Kit.confirm({ text = "Sure?", yes = function() got[#got + 1] = "yes" end })
D.releaseKey(Keyboard.KEY_RETURN)
eq(#got, 0, "the Return that was held when the dialog opened does not say yes when it is let go")
D.key(Keyboard.KEY_RETURN)
eq(got[1], "yes", "the next Return does")
-- A press that began before the dialog and is let go after the next tick.
reset(); got = {}
D.keys[Keyboard.KEY_ESCAPE] = true
box = Kit.confirm({ text = "Sure?", no = function() got[#got + 1] = "no" end })
D.pressKey(Keyboard.KEY_ESCAPE)
D.tick()
D.releaseKey(Keyboard.KEY_ESCAPE)
eq(#got, 0, "a key still held at the first tick is not taken as a new press")
-- A callback that throws never reaches the game.
reset()
Log.module("defense")
box = Kit.confirm({ text = "Sure?", yes = function() error("boom") end, intent = "test.throw", module = "defense" })
check(pcall(function() D.key(Keyboard.KEY_RETURN) end), "a failing answer is caught")
check(#Log.module("defense"):recent(50, "site=defense:dialog.test.throw") >= 1, "and logged to the module that opened it")
-- Nothing of the game's speed is touched.
check(not D.speedTouched and not D.pausedMessage, "closing a dialog never touches the game's speed or its paused message")
S.pass("dialog: confirm keys, buttons, held keys, failing answers")

-- Choose --------------------------------------------------------------------------------------------------------------------------
reset(); got = {}
local function choose()
    reset(); got = {}
    return Kit.choose({ text = "Two ways\nor none", first = { label = "Move it", run = function() got[#got + 1] = "first" end },
        second = { label = "Copy it", run = function() got[#got + 1] = "second" end }, cancel = function() got[#got + 1] = "cancel" end })
end
box = choose()
eq(box.buttons[1].title, "1. Move it", "each button says its number") eq(box.buttons[2].title, "2. Copy it", "second") eq(box.buttons[3].title, "Cancel", "and a cancel")
D.key(Keyboard.KEY_1) eq(got[1], "first", "1 is the first answer")
box = choose() D.key(Keyboard.KEY_2) eq(got[1], "second", "2 the second")
box = choose() D.key(Keyboard.KEY_ESCAPE) eq(got[1], "cancel", "Escape cancels")
box = choose() D.key(Keyboard.KEY_RETURN) eq(#got, 0, "Return answers nothing: there are two answers")
check(box:getIsVisible(), "and the dialog stays")
D.click(box.buttons[3], 3, 3) eq(got[1], "cancel", "the cancel button")
S.pass("dialog: choose")

-- Tell --------------------------------------------------------------------------------------------------------------------------
reset(); got = {}
box = Kit.tell({ text = "Done.", ok = function() got[#got + 1] = "ok" end })
eq(#box.buttons, 1, "one button")
D.key(Keyboard.KEY_RETURN) eq(got[1], "ok", "Return is OK")
reset(); got = {}
box = Kit.tell({ text = "Done.", ok = function() got[#got + 1] = "ok" end })
D.key(Keyboard.KEY_ESCAPE) eq(got[1], "ok", "Escape closes it")
S.pass("dialog: tell")

-- Ask ---------------------------------------------------------------------------------------------------------------------------
local function ask(extra)
    reset(); got = {}
    local o = { text = "Name it", default = "Home", ok = function(value) got[#got + 1] = "ok:" .. value end, cancel = function() got[#got + 1] = "cancel" end, intent = "test.ask" }
    for k, v in pairs(extra or {}) do o[k] = v end
    return Kit.ask(o)
end
box = ask()
eq(box.entry:getText(), "Home", "the default is in the entry")
check(box.entry:isFocused(), "and the entry has the keyboard")
box.entry:type("  Cabin  ")
D.eventKey = Keyboard.KEY_RETURN
box.entry:onCommandEntered()
eq(got[1], "ok:Cabin", "Return in the entry answers with the text, trimmed")
eq(box.entry:isFocused(), false, "the entry gave the keyboard back before the answer")
eq(D.eaten[1], Keyboard.KEY_RETURN, "and the Return that entered it was eaten, so it answers nothing else")
box = ask()
box.entry:type("x")
box.entry.onOtherKey(box.entry, Keyboard.KEY_ESCAPE)
eq(got[1], "cancel", "Escape in the entry cancels")
box = ask()
box.entry:type("   ")
box:prerender()
eq(box.okButton.enable, false, "an empty answer cannot be sent")
D.eventKey = Keyboard.KEY_RETURN
box.entry:onCommandEntered()
eq(#got, 0, "Return on an empty entry does nothing")
D.click(box.buttons[2], 3, 3)
eq(got[1], "cancel", "the cancel button")
box = ask({ empty = true })
box.entry:type("")
box:prerender()
eq(box.okButton.enable, true, "an empty answer is allowed when the caller says so (clearing a note)")
D.click(box.buttons[1], 3, 3)
eq(got[1], "ok:", "and arrives as the empty text")
box = ask()
box.entry:type("Fine")
box:prerender()
D.click(box.okButton, 3, 3)
eq(got[1], "ok:Fine", "the OK button")
box = ask({ longest = 12 })
eq(box.entry.maxLength, 12, "the limit on what can be typed")
box = ask()
eq(box.entry.maxLength, 200, "200 by default")
-- With the entry no longer focused, the dialog's own keys work.
box = ask()
box.entry:unfocus()
box.entry:type("Late")
D.key(Keyboard.KEY_RETURN)
eq(got[1], "ok:Late", "Return reaches the dialog when the entry has let go")
box = ask()
box.entry:unfocus()
D.key(Keyboard.KEY_ESCAPE)
eq(got[1], "cancel", "and so does Escape")
S.pass("dialog: ask")

-- Placement and wrapping ----------------------------------------------------------------------------------------------------------
eq(Dialog.maxTextWidth(), 768, "40% of a 1920 wide screen")
D.screen.width = 800
eq(Dialog.maxTextWidth(), 370, "never less than 370")
D.screen.width = 360
eq(Dialog.maxTextWidth(), 320, "never wider than the screen less 40")
D.screen.width = 1920
for _, size in ipairs({ { 5, 13 }, { 7, 16 }, { 10, 22 }, { 14, 30 } }) do
    for _, mode in ipairs({ "normal", "large" }) do
        for _, width in ipairs({ 360, 800, 1920 }) do
            reset()
            D.font(size[1], size[2])
            Theme.apply(mode, "normal")
            D.screen.width = width
            local text = "One long sentence that has to be broken across lines for the room there is.\\nA second line.\n" ..
                "an_unbroken_token_" .. string.rep("x", 90)
            for _, make in ipairs({
                function() return Kit.confirm({ text = text, yes = function() end }) end,
                function() return Kit.choose({ text = text, first = { label = "A rather long first label here" }, second = { label = "Second" } }) end,
                function() return Kit.ask({ text = text, ok = function() end }) end,
                function() return Kit.tell({ text = text }) end,
            }) do
                D.ui = {}
                local b = make()
                D.reset()
                b:prerender()
                for _, button in ipairs(b.buttons) do button:prerender(); button:render() end
                local n = 0
                for _, e in ipairs(D.drawn) do
                    if e.kind == "text" then
                        n = n + 1
                        check(e.x >= -1 and e.x + e.w <= e.boxW + 1, "text inside its box at font " .. size[2] .. " " .. mode .. " on a " .. width .. " screen: '" .. e.text .. "'")
                    end
                end
                check(n > 3, "text was drawn")
                check(b.x >= 0 and b.x + b.width <= width, "the dialog is on the screen (" .. b.x .. ".." .. (b.x + b.width) .. " of " .. width .. ")")
                check(math.abs(b.x + b.width / 2 - width / 2) <= 1 or b.x == 0, "centred on the screen")
                check(b.y >= 0 and b.y + b.height <= D.screen.height, "and inside it vertically")
            end
        end
    end
end
reset()
-- The dialog is for a player: centred on that player's own screen.
D.split(1, 1000, 0, 1000, 1036)
box = Kit.tell({ text = "Hi", player = 1 })
check(math.abs(box.x + box.width / 2 - 1500) <= 1, "centred on player 1's viewport, not the whole screen")
S.pass("dialog: placement and wrapping at every font size and screen width")

-- The controller: every control is in the dialog's navigation ------------------------------------------------------------------------------
do
    reset(); D.controller(0); got = {}
    local slot = JoypadState.players[1]
    local box = Kit.ask({ text = "Name it", default = "Home", player = 0, ok = function(v) got[#got + 1] = "ok:" .. v end, cancel = function() got[#got + 1] = "cancel" end })
    eq(slot.focus, box, "a dialog opened for a controller player takes the controller")
    eq(#box.joypadButtonsY, 2, "two lines of controls: the entry, then the answers")
    eq(box.joypadButtonsY[1][1], box.entry, "the entry is reachable")
    eq(#box.joypadButtonsY[2], 2, "and both answer buttons")
    box:onJoypadDown(Joypad.AButton, slot)
    eq(box.entry.keyboardOpened, 1, "A on the entry opens the on-screen keyboard")
    box:onJoypadDirDown(slot)
    eq(box.joypadIndexY, 2, "down goes to the answers")
    box:onJoypadDown(Joypad.AButton, slot)
    eq(got[1], "ok:Home", "A presses the focused answer")
    -- B cancels.
    box = Kit.ask({ text = "Name it", default = "Home", player = 0, ok = function(v) got[#got + 1] = "ok:" .. v end, cancel = function() got[#got + 1] = "cancel" end })
    box:onJoypadDown(Joypad.BButton, slot)
    eq(got[#got], "cancel", "B cancels")
    -- Choose: the second answer is reachable and selectable.
    local function chooser() return Kit.choose({ text = "Which?", player = 0, first = { label = "First", run = function() got[#got + 1] = "first" end },
        second = { label = "Second", run = function() got[#got + 1] = "second" end }, cancel = function() got[#got + 1] = "cancel" end }) end
    box = chooser()
    box:onJoypadDown(Joypad.AButton, slot)
    eq(got[#got], "first", "A on the first answer")
    box = chooser()
    box:onJoypadDirRight(slot)
    box:onJoypadDown(Joypad.AButton, slot)
    eq(got[#got], "second", "right then A: the second answer, which a controller player could not reach before")
    box = chooser()
    box:onJoypadDown(Joypad.BButton, slot)
    eq(got[#got], "cancel", "B cancels a choice")
    -- Confirm: A and B are yes and no.
    box = Kit.confirm({ text = "Sure?", player = 0, yes = function() got[#got + 1] = "yes" end, no = function() got[#got + 1] = "no" end })
    box:onJoypadDown(Joypad.BButton, slot)
    eq(got[#got], "no", "B is no")
    eq(slot.focus ~= box, true, "an answered dialog gives the controller up")
end

-- The A and B glyphs take room: the labels stay inside their buttons -----------------------------------------------------------------------
for _, size in ipairs({ { 5, 13 }, { 7, 16 }, { 10, 22 }, { 14, 30 } }) do
    for _, mode in ipairs({ "normal", "large" }) do
        reset(); D.controller(0)
        D.font(size[1], size[2]); Theme.forget(); Theme.apply(mode, "normal")
        for _, make in ipairs({
            function() return Kit.confirm({ text = "Sure?", player = 0, yes = function() end }) end,
            function() return Kit.choose({ text = "Which?", player = 0, first = { label = "Move" }, second = { label = "Copy" } }) end,
            function() return Kit.tell({ text = "Done", player = 0 }) end,
            function() return Kit.ask({ text = "Name", player = 0, ok = function() end }) end,
        }) do
            local b = make()
            JoypadState.players[1].focus = nil
            setJoypadFocus(0, b)
            D.reset()
            for _, button in ipairs(b.buttons) do button:prerender(); button:render() end
            check(D.insideBoxes(nil, "glyph buttons at font " .. size[2] .. " " .. mode) >= 1, "labels drawn")
        end
    end
end
reset()

-- A text taller than the viewport scrolls above answers that stay in view -------------------------------------------------------------------
do
    for _, mode in ipairs({ "normal", "large" }) do
        reset()
        D.font(14, 30); Theme.forget(); Theme.apply(mode, "normal")
        D.split(0, 0, 0, 800, 360)
        local text = {}
        for i = 1, 40 do text[i] = "Line number " .. i .. " of a long explanation" end
        for _, make in ipairs({
            function() return Kit.confirm({ text = table.concat(text, "\n"), player = 0, yes = function() end }) end,
            function() return Kit.ask({ text = table.concat(text, "\n"), player = 0, ok = function() end }) end,
        }) do
            local b = make()
            check(b.y >= 0 and b.y + b.height <= 360, "the dialog fits its 360 pixel viewport (" .. b.y .. ".." .. (b.y + b.height) .. ") at " .. mode)
            check(b.visibleLines < #b.lines, "some of the text scrolls")
            for _, button in ipairs(b.buttons) do check(button.y + button.height <= b.height, "an answer button stays inside the dialog") end
            D.reset(); b:prerender()
            local drawn = 0
            for _, e in ipairs(D.drawn) do if e.kind == "text" and e.owner == b then drawn = drawn + 1 end end
            eq(drawn, b.visibleLines, "only the lines in view are drawn")
            local first = D.texts_of(b)[1].text
            b:onMouseWheel(-1)
            eq(b.scroll, 0, "not above the first line")
            for _ = 1, 100 do b:onMouseWheel(1) end
            eq(b.scroll, #b.lines - b.visibleLines, "the wheel reaches the last line")
            D.reset(); b:prerender()
            local lastShown
            for _, e in ipairs(D.drawn) do if e.kind == "text" and e.owner == b then lastShown = e.text end end
            eq(lastShown, "Line number 40 of a long explanation", "and it is drawn")
            D.insideBoxes(b, "scrolled dialog")
            D.ui = {}
        end
    end
end
S.pass("dialog: controller navigation, glyph room, oversized text")
