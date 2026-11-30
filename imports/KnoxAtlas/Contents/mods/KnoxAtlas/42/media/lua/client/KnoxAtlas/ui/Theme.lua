-- Shared look: the game's own dark panels, fonts and map symbols.
local Theme = {}

-- Text size and contrast follow two settings. Colours are changed in place, so panels
-- holding them see the change at once; sizes are read again when panels lay out.
local NORMAL = { bg = { 0.05, 0.05, 0.06, 0.92 }, line = { 0.38, 0.38, 0.4 }, text = { 0.95, 0.95, 0.95 }, dim = { 0.66, 0.66, 0.68 }, accent = { 1, 0.82, 0.25 },
    route = { 0.16, 0.45, 0.95 }, good = { 0.45, 0.85, 0.45 }, bad = { 1, 0.42, 0.38 } }
local HIGH = { bg = { 0, 0, 0, 0.98 }, line = { 0.85, 0.85, 0.85 }, text = { 1, 1, 1 }, dim = { 0.88, 0.88, 0.88 }, accent = { 1, 0.9, 0.1 },
    route = { 0.1, 0.55, 1 }, good = { 0.35, 1, 0.35 }, bad = { 1, 0.3, 0.25 } }

Theme.bg, Theme.line = { r = 0, g = 0, b = 0, a = 1 }, { r = 0, g = 0, b = 0, a = 1 }
Theme.text, Theme.dim, Theme.accent, Theme.route, Theme.good, Theme.bad = {}, {}, {}, {}, {}, {}

Theme.version = 0
function Theme.apply(large, high)
    Theme.version = Theme.version + 1
    Theme.small = large and UIFont.Medium or UIFont.Small
    Theme.medium = large and UIFont.Large or UIFont.Medium
    Theme.smallH = getTextManager():getFontHeight(Theme.small)
    Theme.mediumH = getTextManager():getFontHeight(Theme.medium)
    Theme.pad = large and 10 or 8
    Theme.row = math.max(Theme.smallH * 2 + 8, 38)
    Theme.button = Theme.smallH + 8
    local c = high and HIGH or NORMAL
    Theme.bg.r, Theme.bg.g, Theme.bg.b, Theme.bg.a = c.bg[1], c.bg[2], c.bg[3], c.bg[4]
    Theme.line.r, Theme.line.g, Theme.line.b = c.line[1], c.line[2], c.line[3]
    for _, name in ipairs({ "text", "dim", "accent", "route", "good", "bad" }) do
        for i = 1, 3 do Theme[name][i] = c[name][i] end
    end
end

Theme.apply(false, false)

function Theme.t(id, ...)
    return getText("UI_KnoxAtlas_" .. id, ...)
end

-- A floor in words: "2 up", "1 below ground", and the ground floor named only when
-- `ground` asks for it (nil otherwise). An unknown floor is nil.
function Theme.floor(z, ground)
    if z == nil then return nil end
    if z < 0 then return Theme.t("floorBelowN", tostring(-z)) end
    if z > 0 then return Theme.t("floorUp", tostring(z)) end
    return ground and Theme.t("floor0") or nil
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

function Theme.width(text, font) return getTextManager():MeasureStringX(font or Theme.small, text) end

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

-- The second half of a character outside the basic plane (an emoji): the game's strings are Java strings, and its Lua's
-- string.byte gives a UTF-16 unit (Kahlua StringLib.stringByte: String.charAt), so a cut before such a unit splits a character.
local function lowHalf(word, i)
    local u = string.byte(word, i)
    return u ~= nil and u >= 0xDC00 and u <= 0xDFFF
end

-- The longest start of `word` that fits `width`: at least one character, never half of one.
local function fitting(word, width, font)
    local lo, hi = 1, #word
    while lo < hi do
        local mid = math.ceil((lo + hi) / 2)
        if Theme.width(string.sub(word, 1, mid), font) <= width then lo = mid else hi = mid - 1 end
    end
    if lowHalf(word, lo + 1) then lo = lo > 1 and lo - 1 or lo + 1 end
    return lo
end

-- Text broken into lines that fit a width, at spaces where it can be. A word wider than the width alone (a long
-- address with no space) is broken where it must, a line for each piece that fits; nothing is cut or dropped.
function Theme.wrap(text, width, font)
    local lines, line = {}, ""
    for word in string.gmatch(text, "%S+") do
        local try = line == "" and word or (line .. " " .. word)
        if Theme.width(try, font) <= width then line = try
        else
            if line ~= "" then lines[#lines + 1] = line end
            line = word
            while #line > 1 and Theme.width(line, font) > width do
                local n = fitting(line, width, font)
                if n >= #line then break end
                lines[#lines + 1] = string.sub(line, 1, n)
                line = string.sub(line, n + 1)
            end
        end
    end
    if line ~= "" then lines[#lines + 1] = line end
    return lines
end

-- The font the game draws its context menus in, as the player chose it (ISContextMenu:setFontFromOption: Large, Small,
-- or Medium by default).
function Theme.menuFont()
    local option = getCore():getOptionContextMenuFont()
    if option == "Large" then return UIFont.Large elseif option == "Small" then return UIFont.Small end
    return UIFont.Medium
end

-- The widest line of an information row in a context menu, in the menu's own font: 560 px, and less on a screen narrower
-- than 960 px (the screen less 400), so a menu with its margins (about 60 px in Medium) fits the screen with room to be placed.
function Theme.menuLine()
    return math.min(560, getCore():getScreenWidth() - 400)
end

-- A label readable on the light map paper.
function Theme.chip(ui, text, x, y, c, centred)
    local w = Theme.width(text) + 8
    if centred then x = x - w / 2 end
    ui:drawRect(x, y, w, Theme.smallH + 2, 0.78, 0.05, 0.05, 0.06)
    c = c or Theme.text
    ui:drawText(text, x + 4, y + 1, c[1], c[2], c[3], 1, Theme.small)
    return w
end

return Theme
