-- One-line text prompt using the game's own dialog. The interaction is logged to
-- its real end: what was entered, or that it was cancelled.
local Log = require "KnoxAtlas/Log"
local Ask = {}

function Ask.text(intent, title, default, fn)
    local trace = Log.begin(intent, { asked = title, default = default })
    Log.current = trace.parent -- other things may happen while it is open
    local w, h = 360, 150
    local box = ISTextBox:new(getCore():getScreenWidth() / 2 - w / 2, getCore():getScreenHeight() / 2 - h / 2, w, h, title, default or "", nil,
        function(_, button)
            local value = string.gsub(string.gsub(button.parent.entry:getText(), "^%s+", ""), "%s+$", "")
            if button.internal ~= "OK" or value == "" then
                trace:finish(false, "cancelled")
                return
            end
            Log.current = trace
            local ok = Log.guard("ask:" .. intent, fn, value)
            trace:finish(ok, ok and "done" or "failed", { entered = value })
        end, 0)
    box.noEmpty = true
    box:initialise()
    box:addToUIManager()
    box:setAlwaysOnTop(true)
    box.entry.onCommandEntered = function() if box.yes.enable then box:onClick(box.yes) end end
    box.entry.onOtherKey = function(_, key) if key == Keyboard.KEY_ESCAPE then box:onClick(box.no) end end
    box.entry:focus()
    box.entry:selectAll()
    if JoypadState.players[1] then setJoypadFocus(0, box) end
    return box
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
