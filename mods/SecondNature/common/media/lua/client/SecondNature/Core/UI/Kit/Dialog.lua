-- Dialogs: ask (a line of text), confirm (yes or no), choose (two ways and a cancel) and tell (something to know). They
-- are panels of the core's own, not the game's ISModalDialog or ISTextBox: those call SetCurrentGameSpeed(1) when they
-- close and ISTextBox shows the paused message, and a window of this mod must never touch the game's speed. A dialog is
-- only elements in the UI manager: nothing waits on it and nothing is paused.
--
-- From the keyboard (the game's ISModalDialog has no keys of its own): Return or the keypad's Enter is yes, OK or the
-- entered text, and Escape is no or cancel; in `choose` 1 and 2 give the two answers (each button says its number) and
-- Escape cancels. A key answers on its release, and only if it was pressed while the dialog was up, so the key that
-- opened the dialog does not answer it too; the keys a dialog uses are kept from the window under it and from the game.
-- The controller: the dialog's controls (the entry, then the answer buttons) are in its navigation, so the D-pad reaches each
-- and A presses it (on the entry A opens the on-screen keyboard); where there are two answers A is the first and B the last,
-- in `choose` and `ask` B cancels. A text too long for the viewport scrolls (wheel; up and down on a controller) above
-- answer buttons that stay in view.
--
-- opts, for every dialog: text, player (the local player index: the dialog is centred on that player's screen), intent
-- (a name for the log). ask: default, ok(value), cancel(), empty (an empty answer is allowed), longest (characters).
-- confirm: yes(), no(), yesLabel, noLabel. choose: first = {label, run}, second = {label, run}. tell: ok().
-- Built from the Map module's Ask (the keys, the text entry's Return and Escape, wrapping to the screen).
local Kit = require "SecondNature/Core/UI/Kit"
local Theme = require "SecondNature/Core/UI/Theme"
local Log = require "SecondNature/Core/Runtime/Log"
local Text = require "SecondNature/Core/Lang/Text"
require "ISUI/ISPanelJoypad"

local Dialog = {}
local colors = Theme.colors

local Box = ISPanelJoypad:derive("SecondNatureDialog")

-- The widest a line of a dialog's text may be: 40% of the screen, never less than 370 pixels and never wider than the
-- screen less 40.
function Dialog.maxTextWidth()
    local screen = getCore():getScreenWidth()
    return math.min(math.max(370, math.floor(screen * 0.4)), screen - 40)
end

-- `text` as lines: a line break (a real one, or "\n" written as the game writes it) starts a line, a paragraph longer than
-- the room is wrapped between words, and a word wider than the room is broken between characters.
function Dialog.lines(text, width)
    local all = string.gsub(tostring(text or ""), "\\n", "\n")
    return Theme.wrap(all, width or Dialog.maxTextWidth(), Theme.metrics().small)
end

-- The keys of a dialog. `answers` maps a key to { as = what it answers (for the log), run = function() }.
function Dialog.keys(box, answers)
    local down, held = {}, {}
    for key in pairs(answers) do if Keyboard.isKeyDown(key) then held[key] = true end end
    -- A key already held when the dialog opens is taken only after it has been let go: the game's snapshot of the keys runs
    -- a frame behind its events. Its letting go is looked for in the live state at each UI tick, since the release of a
    -- key the manager consumed is passed to no one.
    local update = box.update
    box.update = function(self, ...)
        for key in pairs(held) do if not Keyboard.isKeyDown(key) then held[key] = nil end end
        if update then return update(self, ...) end
    end
    box:setWantKeyEvents(true)
    box.isKeyConsumed = function(_, key) return answers[key] ~= nil end
    box.onKeyPress = function(_, key) if answers[key] and not held[key] then down[key] = true end end
    box.onKeyRelease = function(self, key)
        local answer = answers[key]
        held[key] = nil
        if not (answer and down[key]) then return end
        down[key] = nil
        if not self:isVisible() then return end
        Log.module("core"):event("ui.answer", { intent = self.intent, answered = answer.as, key = key }, self.player)
        answer.run()
    end
end

local function screenOf(player)
    if player ~= nil and getPlayerScreenWidth then
        return getPlayerScreenLeft(player), getPlayerScreenTop(player), getPlayerScreenWidth(player), getPlayerScreenHeight(player)
    end
    return 0, 0, getCore():getScreenWidth(), getCore():getScreenHeight()
end

function Box:prerender()
    ISPanelJoypad.prerender(self)
    local m = Theme.metrics()
    local c = colors.text
    -- Only the lines in view are drawn, inside their own stencil: the text never reaches the answers below it.
    self:setStencilRect(0, self.textTop, self.width, self.visibleLines * m.smallH)
    for index = self.scroll + 1, math.min(#self.lines, self.scroll + self.visibleLines) do
        self:drawTextCentre(self.lines[index], self.width / 2, self.textTop + (index - self.scroll - 1) * m.smallH, c.r, c.g, c.b, 1, m.small)
    end
    self:clearStencilRect()
    if self.visibleLines < #self.lines then
        local room = self.visibleLines * m.smallH
        local span = math.max(8, room * self.visibleLines / #self.lines)
        local top = self.scroll / (#self.lines - self.visibleLines) * (room - span)
        self:drawRect(self.width - 5, self.textTop + top, 3, span, 0.6, colors.dim.r, colors.dim.g, colors.dim.b)
    end
    if self.okButton and self.entry then
        local value = Text.trim(self.entry:getText())
        self.okButton:setEnable(self.empty or value ~= "")
    end
end

-- The controller's way around: the entry (if any) on the first line, the answers on the next, so up and down move between
-- them, left and right along the answers, A presses the one that is focused. B is the last answer; A is the first only
-- where there are two answers and no entry (a question is answered at once).
function Box:onGainJoypadFocus(joypadData)
    ISPanelJoypad.onGainJoypadFocus(self, joypadData)
    self.joypadButtonsY, self.joypadButtons, self.joypadIndexY, self.joypadIndex = {}, {}, 1, 1
    if self.entry then self:insertNewLineOfButtons(self.entry) end
    self:insertNewLineOfButtons(unpack(self.buttons))
    if self.entry then self.entry:setJoypadFocused(true, joypadData) end
    if self.bind.a and self.buttons[1] then self:setISButtonForA(self.buttons[1]) end
    if self.bind.b and self.buttons[#self.buttons] then self:setISButtonForB(self.buttons[#self.buttons]) end
end

function Box:onJoypadDirDown(joypadData)
    if self.entry and self.joypadIndexY == 1 then self.entry:setJoypadFocused(false, joypadData) end
    if self.entry or self.visibleLines >= #self.lines then ISPanelJoypad.onJoypadDirDown(self, joypadData)
    else self:scrollBy(1) end
end
function Box:onJoypadDirUp(joypadData)
    if self.entry or self.visibleLines >= #self.lines then
        ISPanelJoypad.onJoypadDirUp(self, joypadData)
        if self.entry and self.joypadIndexY == 1 then self.entry:setJoypadFocused(true, joypadData) end
    else self:scrollBy(-1) end
end

-- Lines of text that do not all fit are scrolled.
function Box:scrollBy(lines)
    self.scroll = math.max(0, math.min(#self.lines - self.visibleLines, self.scroll + lines))
end
function Box:onMouseWheel(delta)
    if self.visibleLines >= #self.lines then return false end
    self:scrollBy(delta > 0 and 1 or -1)
    return true
end

-- Closes the dialog, then runs what the answer was: the dialog is gone before anything it starts can open another.
function Box:answer(run, as)
    if self.closed then return end
    self.closed = true
    if self.entry then self.entry:unfocus() end
    self:setVisible(false)
    self:removeFromUIManager()
    if self.joypad then pcall(setJoypadFocus, self.player, self.prevFocus) end
    Log.module("core"):event("ui.dialog", { intent = self.intent, answered = as }, self.player)
    if run then Log.guard(tostring(self.module or "core") .. ":dialog." .. tostring(self.intent or "dialog"), run, self.value and self.value(self)) end
end

-- Builds the panel: `lines` of text, an optional entry, and the buttons ({label, run, as, tone, primary}).
local function build(opts, buttons, bind)
    local m = Theme.metrics()
    local sx, sy, sw, sh = screenOf(opts.player)
    local roomW = math.min(Dialog.maxTextWidth(), sw - 72)
    local lines = Dialog.lines(opts.text, roomW)
    local widest = 0
    for _, line in ipairs(lines) do widest = math.max(widest, Theme.width(line, m.small)) end
    -- Buttons sized by their labels, not by the text; a label is cut only when one button alone cannot fit the screen.
    local labelMax = sw - 80 - 2 * m.pad
    -- A button that carries a controller glyph (32 pixels and 5 either side, as ISButton:setWidthToTitle adds) is that much wider.
    local joypad = opts.player ~= nil and JoypadState and JoypadState.players[opts.player + 1] ~= nil
    local bw = 0
    for index, b in ipairs(buttons) do
        b.shown = Theme.fit(b.label, labelMax, m.small)
        local glyph = joypad and ((bind.a and index == 1) or (bind.b and index == #buttons))
        bw = math.max(bw, Theme.width(b.shown, m.small) + 2 * m.pad + (glyph and 37 or 0))
    end
    -- Side by side where they fit the screen, else one under another.
    local stacked = bw * #buttons + (#buttons - 1) * m.gap + 40 > sw - 40
    local rowW = stacked and bw or (bw * #buttons + (#buttons - 1) * m.gap)
    local entryH = opts.entry and (m.entry + m.pad) or 0
    local width = math.min(sw - 20, math.max(widest + 2 * m.pad, rowW + 2 * m.pad, opts.entry and 360 or 0))
    local buttonsH = stacked and (#buttons * (m.button + m.gap)) or m.button
    -- The text takes what the viewport leaves above the entry and the answers, which stay in view; the rest scrolls.
    local fixed = m.pad + m.pad + entryH + buttonsH + m.pad
    local visibleLines = math.max(1, math.min(#lines, math.floor((sh - 20 - fixed) / m.smallH)))
    local height = m.pad + visibleLines * m.smallH + m.pad + entryH + buttonsH + m.pad
    local box = Box:new(sx + math.floor((sw - width) / 2), sy + math.floor((sh - height) / 2), width, height)
    box:initialise()
    box.backgroundColor = { r = colors.window.r, g = colors.window.g, b = colors.window.b, a = 0.97 }
    box.borderColor = colors.border
    box.moveWithMouse = true
    box.lines, box.textTop, box.intent, box.player, box.buttons = lines, m.pad, opts.intent, opts.player, {}
    box.visibleLines, box.scroll, box.bind, box.module = visibleLines, 0, bind or {}, opts.module
    box.entryTop = m.pad + visibleLines * m.smallH + m.pad
    local top = box.entryTop + entryH
    for index, b in ipairs(buttons) do
        local x = stacked and math.floor((width - bw) / 2) or math.floor((width - rowW) / 2) + (index - 1) * (bw + m.gap)
        local y = stacked and (top + (index - 1) * (m.button + m.gap)) or top
        local widget = Kit.button(box, b.shown, function() box:answer(b.run, b.as) end, { tone = b.tone, width = bw, id = opts.module })
        widget:setX(x)
        widget:setY(y)
        b.widget = widget
        box.buttons[#box.buttons + 1] = widget
    end
    return box
end

local function show(box, opts)
    box:addToUIManager()
    box:setAlwaysOnTop(true)
    box:bringToTop()
    local joy = JoypadState and opts.player ~= nil and JoypadState.players[opts.player + 1]
    if joy then
        box.joypad, box.prevFocus = true, joy.focus
        pcall(setJoypadFocus, opts.player, box)
    end
    return box
end

-- Something to know, with only an OK. Return, Enter and Escape close it.
function Dialog.tell(opts)
    local buttons = { { label = getText("UI_Ok"), as = "ok", tone = "primary", run = opts.ok } }
    local box = build(opts, buttons, { a = true })
    local close = { as = "ok", run = function() box:answer(opts.ok, "ok") end }
    Dialog.keys(box, { [Keyboard.KEY_RETURN] = close, [Keyboard.KEY_NUMPADENTER] = close, [Keyboard.KEY_ESCAPE] = close })
    return show(box, opts)
end

-- A yes or no question, for what cannot be undone. Return answers yes and Escape no.
function Dialog.confirm(opts)
    local buttons = {
        { label = opts.yesLabel or getText("UI_Yes"), as = "yes", tone = "primary", run = opts.yes },
        { label = opts.noLabel or getText("UI_No"), as = "no", run = opts.no },
    }
    local box = build(opts, buttons, { a = true, b = true })
    local yes = { as = "yes", run = function() box:answer(opts.yes, "yes") end }
    local no = { as = "no", run = function() box:answer(opts.no, "no") end }
    Dialog.keys(box, { [Keyboard.KEY_RETURN] = yes, [Keyboard.KEY_NUMPADENTER] = yes, [Keyboard.KEY_ESCAPE] = no })
    return show(box, opts)
end

-- Two ways of doing something and a cancel. 1 and 2 give the two answers, as the game's seat window takes 1 to N for its
-- seats and draws each seat's number on it; Escape cancels.
function Dialog.choose(opts)
    local first, second = opts.first or {}, opts.second or {}
    local buttons = {
        { label = "1. " .. tostring(first.label), as = "first", tone = "primary", run = first.run },
        { label = "2. " .. tostring(second.label), as = "second", tone = "primary", run = second.run },
        { label = getText("UI_Cancel"), as = "cancel", run = opts.cancel },
    }
    local box = build(opts, buttons, { b = true })
    Dialog.keys(box, {
        [Keyboard.KEY_1] = { as = "first", run = function() box:answer(first.run, "first") end },
        [Keyboard.KEY_2] = { as = "second", run = function() box:answer(second.run, "second") end },
        [Keyboard.KEY_ESCAPE] = { as = "cancel", run = function() box:answer(opts.cancel, "cancel") end },
    })
    return show(box, opts)
end

-- A line of text. The answer is trimmed; an empty one counts as cancelled unless `empty` allows it.
function Dialog.ask(opts)
    local ok, cancel = opts.ok, opts.cancel
    local buttons = {
        { label = getText("UI_Ok"), as = "ok", tone = "primary" },
        { label = getText("UI_Cancel"), as = "cancel", run = cancel },
    }
    local box = build({ text = opts.text, player = opts.player, intent = opts.intent, module = opts.module, entry = true }, buttons, { b = true })
    box.empty = opts.empty == true
    local entry = ISTextEntryBox:new(tostring(opts.default or ""), 0, 0, box.width - 2 * Theme.metrics().pad, Theme.metrics().entry)
    entry:initialise()
    entry:instantiate()
    entry:setX(Theme.metrics().pad)
    entry:setY(box.entryTop)
    box:addChild(entry)
    box.entry, box.okButton = entry, box.buttons[1]
    entry:setMaxTextLength(opts.longest or 200)
    entry:setText(tostring(opts.default or ""))
    local function submit()
        local value = Text.trim(entry:getText())
        if value == "" and not box.empty then return box:answer(cancel, "cancel") end
        box.value = function() return value end
        box:answer(ok, "ok")
    end
    -- The OK button runs the same.
    for _, b in ipairs(buttons) do b.widget.onclick = function(_, self) if b.as == "ok" then submit() else box:answer(cancel, "cancel") end end end
    -- The entry gives the keyboard back first: while a text entry has it, the game offers no key to the UI manager and
    -- gives Return and Escape to the entry again, so a question the answer asks could not be answered from the keyboard.
    -- The Enter that entered the text is eaten, as the game's own spawn screen does, so it does not also answer what comes next.
    entry.onCommandEntered = function()
        if not box.okButton.enable then return end
        local pressed = Keyboard.getEventKey()
        if GameKeyboard and (pressed == Keyboard.KEY_RETURN or pressed == Keyboard.KEY_NUMPADENTER) then GameKeyboard.eatKeyPress(pressed) end
        submit()
    end
    entry.onOtherKey = function(_, pressed) if pressed == Keyboard.KEY_ESCAPE then box:answer(cancel, "cancel") end end
    local enter = { as = "ok", run = submit }
    Dialog.keys(box, { [Keyboard.KEY_RETURN] = enter, [Keyboard.KEY_NUMPADENTER] = enter,
        [Keyboard.KEY_ESCAPE] = { as = "cancel", run = function() box:answer(cancel, "cancel") end } })
    show(box, opts)
    entry:focus()
    entry:selectAll()
    return box
end

return Dialog
