-- Shared by the UI/Tooltip suites. `T.theme(spec)` stands a Theme in for the item card's text measures so the card's layout
-- is checked against numbers worked out by hand: a character is 6 wide and a line 10 high in any font (what the item-card
-- suites always assumed), and `spec` may carry what a suite needs different: colors, wrap, fit, width, LINE, FONT.
-- Suites that want the real Theme (tooltip_hook, tooltip_sections) do not call it.
local T = {}

local WHITE = { r = 1, g = 1, b = 1, a = 1 }

-- Installs the stand-in as SecondNature/Core/UI/Theme and returns it. Calling it again replaces it.
function T.theme(spec)
    local theme = spec or {}
    theme.LINE = theme.LINE or 10
    theme.FONT = theme.FONT or "small"
    theme.colors = theme.colors or setmetatable({}, { __index = function() return WHITE end })
    theme.width = theme.width or function(text) return #tostring(text == nil and "" or text) * 6 end
    theme.fit = theme.fit or function(text) return text end
    theme.wrap = theme.wrap or function(text) return { text } end
    theme.line = function() return theme.LINE end
    theme.metrics = function() return { small = theme.FONT, smallH = theme.LINE } end
    theme.accent = theme.accent or function() return nil end
    theme.joinSpans = function(spans)
        local out = {}
        for _, span in ipairs(spans or {}) do out[#out + 1] = tostring(span[1] or "") end
        return table.concat(out)
    end
    -- Words of one line, one after the other with a 6-wide space (the real layout measures; this one is by hand).
    theme.wrapSpans = theme.wrapSpans or function(spans, width)
        local lines, line, x = {}, {}, 0
        for _, span in ipairs(spans) do
            for word in tostring(span[1]):gmatch("%S+") do
                local w = theme.width(word)
                if x > 0 and x + 6 + w > width then lines[#lines + 1], line, x = line, {}, 0 end
                if x > 0 then x = x + 6 end
                line[#line + 1] = { text = word, color = span[2], x = x }
                x = x + w
            end
        end
        if #line > 0 then lines[#lines + 1] = line end
        return lines
    end
    theme.version = 0
    package.loaded["SecondNature/Core/UI/Theme"] = theme
    return theme
end

return T
