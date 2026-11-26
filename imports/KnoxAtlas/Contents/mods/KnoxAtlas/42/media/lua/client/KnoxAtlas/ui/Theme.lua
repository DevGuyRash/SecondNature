-- Shared look: the game's own dark panels, fonts and map symbols.
local Theme = {}

Theme.small = UIFont.Small
Theme.medium = UIFont.Medium
Theme.smallH = getTextManager():getFontHeight(UIFont.Small)
Theme.mediumH = getTextManager():getFontHeight(UIFont.Medium)
Theme.pad = 8
Theme.row = math.max(Theme.smallH * 2 + 8, 38)
Theme.button = Theme.smallH + 8

Theme.bg = { r = 0.05, g = 0.05, b = 0.06, a = 0.92 }
Theme.line = { r = 0.38, g = 0.38, b = 0.4, a = 1 }
Theme.text = { 0.95, 0.95, 0.95 }
Theme.dim = { 0.66, 0.66, 0.68 }
Theme.accent = { 1, 0.82, 0.25 }
Theme.route = { 0.16, 0.45, 0.95 }
Theme.good = { 0.45, 0.85, 0.45 }
Theme.bad = { 1, 0.42, 0.38 }

function Theme.t(id, ...)
    return getText("UI_KnoxAtlas_" .. id, ...)
end

local icons = {}
function Theme.icon(name)
    local icon = icons[name]
    if not icon then
        icon = getTexture("media/ui/LootableMaps/" .. name .. ".png")
        icons[name] = icon
    end
    return icon
end

function Theme.width(text, font) return getTextManager():MeasureStringX(font or UIFont.Small, text) end

-- Shortens text to fit, measuring rather than guessing by character count.
function Theme.fit(text, width, font)
    if Theme.width(text, font) <= width then return text end
    local lo, hi = 0, #text
    while lo < hi do
        local mid = math.ceil((lo + hi) / 2)
        if Theme.width(string.sub(text, 1, mid) .. "...", font) <= width then lo = mid else hi = mid - 1 end
    end
    return string.sub(text, 1, lo) .. "..."
end

-- Text broken into lines that fit a width, at spaces where it can be.
function Theme.wrap(text, width, font)
    local lines, line = {}, ""
    for word in string.gmatch(text, "%S+") do
        local try = line == "" and word or (line .. " " .. word)
        if Theme.width(try, font) <= width or line == "" then line = try
        else
            lines[#lines + 1] = line
            line = word
        end
    end
    if line ~= "" then lines[#lines + 1] = Theme.fit(line, width, font) end
    return lines
end

-- A label readable on the light map paper.
function Theme.chip(ui, text, x, y, c, centred)
    local w = Theme.width(text) + 8
    if centred then x = x - w / 2 end
    ui:drawRect(x, y, w, Theme.smallH + 2, 0.78, 0.05, 0.05, 0.06)
    c = c or Theme.text
    ui:drawText(text, x + 4, y + 1, c[1], c[2], c[3], 1, UIFont.Small)
    return w
end

return Theme
