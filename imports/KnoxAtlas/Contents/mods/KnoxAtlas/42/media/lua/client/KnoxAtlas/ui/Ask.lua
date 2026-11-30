-- One-line text prompt using the game's own dialog. The interaction is logged to
-- its real end: what was entered, or that it was cancelled.
local Log = require "KnoxAtlas/Log"
local Theme = require "KnoxAtlas/ui/Theme"
local Ask = {}

-- `empty` allows an empty answer (clearing a note); `longest` limits what can be typed.
function Ask.text(intent, title, default, fn, empty, longest)
    local trace = Log.begin(intent, { asked = title, default = default })
    Log.current = trace.parent -- other things may happen while it is open
    local w, h = 360, 150
    local box = ISTextBox:new(getCore():getScreenWidth() / 2 - w / 2, getCore():getScreenHeight() / 2 - h / 2, w, h, title, default or "", nil,
        function(_, button)
            local value = string.gsub(string.gsub(button.parent.entry:getText(), "^%s+", ""), "%s+$", "")
            if button.internal ~= "OK" or (value == "" and not empty) then
                trace:finish(false, "cancelled")
                return
            end
            Log.current = trace
            local ok = Log.guard("ask:" .. intent, fn, value)
            trace:finish(ok, ok and "done" or "failed", { entered = value })
        end, 0)
    box.noEmpty = not empty
    box:initialise()
    box.entry:setMaxTextLength(longest or 200)
    box:addToUIManager()
    box:setAlwaysOnTop(true)
    box.entry.onCommandEntered = function() if box.yes.enable then box:onClick(box.yes) end end
    box.entry.onOtherKey = function(_, key) if key == Keyboard.KEY_ESCAPE then box:onClick(box.no) end end
    box.entry:focus()
    box.entry:selectAll()
    if JoypadState.players[1] then setJoypadFocus(0, box) end
    return box
end

-- Something to know, with only an OK.
function Ask.tell(intent, text)
    Log.info("ask", { intent = intent, told = text })
    local shown = Ask.wrap(text)
    local w, h = ISModalDialog.CalcSize(380, 120, shown)
    local box = ISModalDialog:new(getCore():getScreenWidth() / 2 - w / 2, getCore():getScreenHeight() / 2 - h / 2, w, h, shown, false, nil, nil, 0)
    box:initialise()
    box:addToUIManager()
    box:setAlwaysOnTop(true)
    if JoypadState.players[1] then setJoypadFocus(0, box) end
    return box
end

-- Two answers and a cancel, for a choice between two ways of doing something. Lines in
-- `text` are separated by "\\n" as in the game's own dialogs.
function Ask.choose(intent, text, firstLabel, first, secondLabel, second)
    local trace = Log.begin(intent, { asked = text })
    Log.current = trace.parent
    local font = Theme.small
    local screen = getCore():getScreenWidth()
    -- The text is broken to the paragraph limit (and to what the screen leaves less the 32 px the panel adds); the buttons are sized by their labels, not by it.
    local lines = {}
    for line in string.gmatch(Ask.wrap(text, math.min(Ask.maxTextWidth(), screen - 72), font) .. "\n", "(.-)\n") do lines[#lines + 1] = line end
    local tm = getTextManager()
    local w = 0
    for _, line in ipairs(lines) do w = math.max(w, tm:MeasureStringX(font, line)) end
    -- A label is cut only when one button alone cannot fit the screen (less 40 px for the panel's edges and 24 px of padding).
    local labelMax = screen - 80 - 24
    local buttons = { Theme.fit(firstLabel, labelMax, font), Theme.fit(secondLabel, labelMax, font), Theme.fit(getText("UI_Cancel"), labelMax, font) }
    local bw = 0
    for _, label in ipairs(buttons) do bw = math.max(bw, tm:MeasureStringX(font, label) + 24) end
    -- Three in a row where they fit the screen (the panel widens to them), else one under another.
    local stacked = bw * 3 + 40 > screen - 40
    w = math.max(w + 32, (stacked and bw or bw * 3) + 40)
    local lineH = tm:getFontHeight(font)
    local h = 20 + #lines * lineH + 16 + (stacked and (3 * (lineH + 10) + 16) or (lineH + 10)) + 14
    local panel = ISPanel:new(getCore():getScreenWidth() / 2 - w / 2, getCore():getScreenHeight() / 2 - h / 2, w, h)
    panel:initialise()
    panel.backgroundColor = { r = 0, g = 0, b = 0, a = 0.85 }
    panel.moveWithMouse = true
    local function close(fn, which)
        panel:setVisible(false)
        panel:removeFromUIManager()
        if not fn then trace:finish(false, "cancelled") return end
        Log.current = trace
        local ok, result = Log.guard("ask:" .. intent, fn)
        trace:finish(ok and result ~= false, which)
    end
    local x = (w - (bw * 3 + 16)) / 2
    if stacked then x = (w - bw) / 2 end
    local actions = { function() close(first, "first") end, function() close(second, "second") end, function() close(nil) end }
    for i, label in ipairs(buttons) do
        local bx, by = x + (i - 1) * (bw + 8), h - lineH - 24
        if stacked then bx, by = x, #lines * lineH + 36 + (i - 1) * (lineH + 18) end
        local button = ISButton:new(bx, by, bw, lineH + 10, label, panel, actions[i])
        button:initialise()
        panel:addChild(button)
    end
    panel.render = function(self)
        for i, line in ipairs(lines) do self:drawTextCentre(line, w / 2, 14 + (i - 1) * lineH, 1, 1, 1, 1, font) end
    end
    panel:addToUIManager()
    panel:setAlwaysOnTop(true)
    if JoypadState.players[1] then setJoypadFocus(0, panel) end
    return panel
end

-- The widest a line of a dialog's text may be: 40% of the screen's width, but never less
-- than the dialog's own 380 px (less its 10 px of padding) and never wider than the screen
-- less 40 px. The game's ISModalDialog sizes itself to the longest line it is given (and
-- breaks lines only at "\n"), so one long sentence made a dialog wider than the screen.
function Ask.maxTextWidth()
    local screen = getCore():getScreenWidth()
    return math.min(math.max(370, math.floor(screen * 0.4)), screen - 40)
end

-- `text` as the lines of a dialog, joined by "\n" as ISModalDialog reads them. The text says where its
-- sentences and paragraphs end, with a line break ("\n" as the game writes them, or a real one): each
-- starts a line, and a blank line stays. Nothing is guessed from a full stop, which also ends "St." in a
-- name. A paragraph longer than `width` is broken between its words (Theme.wrap, in `font`, by default the
-- dialog's own UIFont.Small, which is the one it measures with). A word wider than the width alone is cut
-- with "...", not left to widen the dialog.
function Ask.wrap(text, width, font)
    width = width or Ask.maxTextWidth()
    font = font or UIFont.Small
    local lines = {}
    local all = string.gsub(string.gsub(text, "\\n", "\n"), "\n+$", "")
    for paragraph in string.gmatch(all .. "\n", "(.-)\n") do
        if paragraph == "" then lines[#lines + 1] = ""
        else
            for _, line in ipairs(Theme.wrap(paragraph, width, font)) do lines[#lines + 1] = Theme.fit(line, width, font) end
        end
    end
    return table.concat(lines, "\n")
end

-- A yes or no question, for what cannot be undone. The text is wrapped to fit the screen
-- (Ask.wrap); what is logged is the text as it was given.
function Ask.confirm(intent, text, fn)
    local trace = Log.begin(intent, { asked = text })
    Log.current = trace.parent
    local shown = Ask.wrap(text)
    local w, h = ISModalDialog.CalcSize(380, 120, shown)
    local box = ISModalDialog:new(getCore():getScreenWidth() / 2 - w / 2, getCore():getScreenHeight() / 2 - h / 2, w, h, shown, true, nil, function(_, button)
        if button.internal ~= "YES" then
            trace:finish(false, "cancelled")
            return
        end
        Log.current = trace
        local ok = Log.guard("ask:" .. intent, fn)
        trace:finish(ok, ok and "done" or "failed")
    end, 0)
    box:initialise()
    box:addToUIManager()
    box:setAlwaysOnTop(true)
    if JoypadState.players[1] then setJoypadFocus(0, box) end
    return box
end

return Ask
