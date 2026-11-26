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
    local w, h = 380, 120
    local box = ISModalDialog:new(getCore():getScreenWidth() / 2 - w / 2, getCore():getScreenHeight() / 2 - h / 2, w, h, text, false, nil, nil, 0)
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
    local lines = {}
    for line in string.gmatch(string.gsub(text, "\\n", "\n") .. "\n", "(.-)\n") do lines[#lines + 1] = line end
    local font = Theme.small
    local tm = getTextManager()
    local w = 0
    for _, line in ipairs(lines) do w = math.max(w, tm:MeasureStringX(font, line)) end
    local buttons = { firstLabel, secondLabel, getText("UI_Cancel") }
    local bw = 0
    for _, label in ipairs(buttons) do bw = math.max(bw, tm:MeasureStringX(font, label) + 24) end
    w = math.max(w + 32, bw * 3 + 40)
    local lineH = tm:getFontHeight(font)
    local h = 20 + #lines * lineH + 16 + lineH + 10 + 14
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
    local actions = { function() close(first, "first") end, function() close(second, "second") end, function() close(nil) end }
    for i, label in ipairs(buttons) do
        local button = ISButton:new(x + (i - 1) * (bw + 8), h - lineH - 24, bw, lineH + 10, label, panel, actions[i])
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

-- A yes or no question, for what cannot be undone.
function Ask.confirm(intent, text, fn)
    local trace = Log.begin(intent, { asked = text })
    Log.current = trace.parent
    local w, h = 380, 120
    local box = ISModalDialog:new(getCore():getScreenWidth() / 2 - w / 2, getCore():getScreenHeight() / 2 - h / 2, w, h, text, true, nil, function(_, button)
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
