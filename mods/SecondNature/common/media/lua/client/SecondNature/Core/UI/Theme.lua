-- One palette, one set of fonts and sizes, and one text service for every module's windows, menus and cards.
-- Nothing runs at load: fonts, text heights and textures are read from the game on first use.
--
-- Palette: `Theme.colors.<name>` is {r, g, b, a}, updated in place by `Theme.apply`, so a panel that holds one sees the
-- change at once. Names: window, raised, hover, pick, line, border, text, dim, faint, accent, good, warn, bad, info.
-- Module-specific colours (a meaning only one module has) are accents by id: `Theme.accent(id)` and
-- `Theme.setAccent(id, color)`. The core ships two, whose meanings are not any one module's: `tier` (the quality
-- tier a goal level reaches) and `route` (a planned path). Autopilot registers one per job.
--
-- Text: `Theme.width`, `Theme.fit` and `Theme.wrap` keep their answers in bounded caches (when one is full it is let
-- go and fills again, which costs only measures); the lists `wrap` returns are shared, read them, never change them.
-- Built from Autopilot's Theme (the look, rich text and span layout), the Map module's Theme (size and contrast applied in
-- place, bounded caches, `t`), the Logistics module's UIKit colours and Defense's activity palette.
local Safe = require "SecondNature/Core/Lang/Safe"
local Num = require "SecondNature/Core/Lang/Num"

local Theme = {}

Theme.brand = "Second Nature"
Theme.brandMark = string.upper(Theme.brand)

-- Palette ------------------------------------------------------------------------------------------------------------

local function rgb(r, g, b, a) return { r = r, g = g, b = b, a = a or 1 } end

local NORMAL = {
    window = rgb(0.045, 0.047, 0.050, 0.97), raised = rgb(1, 1, 1, 0.045), hover = rgb(1, 1, 1, 0.10),
    pick = rgb(0.46, 0.68, 0.90, 0.16), line = rgb(1, 1, 1, 0.13), border = rgb(0.36, 0.37, 0.38, 1),
    text = rgb(0.92, 0.92, 0.90), dim = rgb(0.62, 0.63, 0.63), faint = rgb(0.50, 0.51, 0.51),
    accent = rgb(0.46, 0.68, 0.90), good = rgb(0.49, 0.80, 0.49), warn = rgb(0.95, 0.72, 0.36),
    bad = rgb(0.93, 0.43, 0.38), info = rgb(0.45, 0.78, 0.78),
    tier = rgb(0.72, 0.62, 0.90), route = rgb(0.16, 0.45, 0.95),
}
local HIGH = {
    window = rgb(0, 0, 0, 0.99), raised = rgb(1, 1, 1, 0.10), hover = rgb(1, 1, 1, 0.22),
    pick = rgb(0.55, 0.78, 1, 0.32), line = rgb(1, 1, 1, 0.55), border = rgb(0.85, 0.85, 0.85, 1),
    text = rgb(1, 1, 1), dim = rgb(0.88, 0.88, 0.88), faint = rgb(0.78, 0.78, 0.78),
    accent = rgb(0.55, 0.78, 1), good = rgb(0.35, 1, 0.35), warn = rgb(1, 0.85, 0.3),
    bad = rgb(1, 0.45, 0.40), info = rgb(0.5, 0.95, 0.95),
    tier = rgb(0.82, 0.72, 1), route = rgb(0.3, 0.6, 1),
}

local SHARED = { "window", "raised", "hover", "pick", "line", "border", "text", "dim", "faint", "accent", "good", "warn", "bad", "info" }
Theme.names = SHARED

Theme.colors = {}
local accents = {}
for name, c in pairs(NORMAL) do
    local live = rgb(c.r, c.g, c.b, c.a)
    if name == "tier" or name == "route" then accents[name] = live else Theme.colors[name] = live end
end

function Theme.accent(id) return accents[id] end

-- Registers (or replaces, in place) a module's own colour. Contrast does not touch it: it is the module's meaning.
function Theme.setAccent(id, color)
    if type(id) ~= "string" or type(color) ~= "table" then return nil end
    local live = accents[id]
    if not live then live = rgb(1, 1, 1, 1); accents[id] = live end
    live.r, live.g, live.b, live.a = color.r or 1, color.g or 1, color.b or 1, color.a or 1
    return live
end

-- Log levels as colour (errors red, warnings amber, successes green, steps in text colour, waiting quieter).
Theme.levels = { error = Theme.colors.bad, warn = Theme.colors.warn, success = Theme.colors.good, info = Theme.colors.text, noise = Theme.colors.dim }

-- Zombie activity as the ring and the status line show it: how loud (rank), how it is drawn (shape) and its colour.
Theme.activity = {
    attack = { rank = 6, shape = "solid", color = rgb(1.0, 0.18, 0.18) },
    chase = { rank = 5, shape = "solid", color = rgb(1.0, 0.55, 0.15) },
    closing = { rank = 5, shape = "solid", color = rgb(1.0, 0.55, 0.15) },
    noise = { rank = 3, shape = "dotted", color = rgb(0.72, 0.52, 1.0) },
    search = { rank = 2, shape = "outline", color = rgb(1.0, 0.9, 0.3) },
    elsewhere = { rank = 1, shape = "mark", color = rgb(0.6, 0.7, 0.85) },
    idle = { rank = 1, shape = "mark", color = rgb(0.75, 0.75, 0.75) },
}

-- Time left as colour: green when a span has just begun, through amber and red to dark red. fraction: 1 full .. 0 empty.
local timeStops = {
    { 0, rgb(0.62, 0.10, 0.08) }, { 0.25, rgb(0.90, 0.30, 0.22) }, { 0.5, rgb(0.96, 0.74, 0.28) }, { 1, rgb(0.26, 0.82, 0.38) },
}
function Theme.timeLeft(fraction)
    fraction = Num.clamp(tonumber(fraction) or 0, 0, 1)
    for index = 2, #timeStops do
        local low, high = timeStops[index - 1], timeStops[index]
        if fraction <= high[1] then
            local t = (fraction - low[1]) / (high[1] - low[1])
            local a, b = low[2], high[2]
            return rgb(a.r + (b.r - a.r) * t, a.g + (b.g - a.g) * t, a.b + (b.b - a.b) * t)
        end
    end
    return timeStops[#timeStops][2]
end

-- Size and contrast ----------------------------------------------------------------------------------------------------

local sizeName, contrastName = "normal", "normal"
local current -- the metrics for this size, read from the game once
Theme.version = 0

local function paint(source)
    for _, name in ipairs(SHARED) do
        local live, c = Theme.colors[name], source[name]
        live.r, live.g, live.b, live.a = c.r, c.g, c.b, c.a
    end
    for _, name in ipairs({ "tier", "route" }) do
        local live, c = accents[name], source[name]
        live.r, live.g, live.b, live.a = c.r, c.g, c.b, c.a
    end
end

-- `size` "normal" or "large" (text one font step bigger), `contrast` "normal" or "high". Anything else is normal.
-- Colours change in place; fonts and measures are read again at the next layout (`Theme.version` says when).
function Theme.apply(size, contrast)
    sizeName = size == "large" and "large" or "normal"
    contrastName = contrast == "high" and "high" or "normal"
    paint(contrastName == "high" and HIGH or NORMAL)
    current = nil
    Theme.version = Theme.version + 1
end
function Theme.size() return sizeName end
function Theme.contrast() return contrastName end

-- Fonts and the spacings that follow them. Read it again when `Theme.version` changes, not once at load:
-- { small, medium, large (fonts), smallH, mediumH, largeH (heights), pad, gap, row, entry, button }.
function Theme.metrics()
    if current then return current end
    local big = sizeName == "large"
    local m = { version = Theme.version }
    m.small = big and UIFont.Medium or UIFont.Small
    m.medium = big and UIFont.Large or UIFont.Medium
    m.large = big and (UIFont.Massive or UIFont.Large) or UIFont.Large
    local tm = getTextManager()
    m.smallH, m.mediumH, m.largeH = tm:getFontHeight(m.small), tm:getFontHeight(m.medium), tm:getFontHeight(m.large)
    m.pad = math.max(6, math.floor(m.smallH * 0.6))
    m.gap = math.max(4, math.floor(m.smallH * 0.4))
    m.row = m.smallH + 12
    m.entry = m.smallH + 8
    m.button = m.smallH + 8
    current = m
    return m
end

-- Text ---------------------------------------------------------------------------------------------------------------

local KEPT_MAX = 2000
local widths, widthsN, fits, fitsN, wraps, wrapsN = {}, 0, {}, 0, {}, 0
local heights = {}
local icons = {}

-- Lets every kept measure, cut and wrap go (a font reload, or the tests, which stand in fonts of other sizes).
function Theme.forget()
    widths, widthsN, fits, fitsN, wraps, wrapsN, heights, current = {}, 0, {}, 0, {}, 0, {}, nil
    icons = {}
end

-- How many measures, cuts and wraps are kept (the tests read it).
function Theme.kept() return widthsN, fitsN, wrapsN end
Theme.KEPT_MAX = KEPT_MAX

local function fontOf(font) return font or Theme.metrics().small end

function Theme.line(font)
    font = fontOf(font)
    local h = heights[font]
    if not h then
        h = getTextManager():getFontHeight(font)
        heights[font] = h
    end
    return h
end

local function measure(text, font) return getTextManager():MeasureStringX(font, text) end

function Theme.width(text, font)
    font = fontOf(font)
    text = tostring(text == nil and "" or text)
    local byFont = widths[font]
    local w = byFont and byFont[text]
    if w then return w end
    if widthsN >= KEPT_MAX then widths, widthsN, byFont = {}, 0, nil end
    if not byFont then byFont = {}; widths[font] = byFont; widthsN = widthsN + 1 end
    w = measure(text, font)
    byFont[text], widthsN = w, widthsN + 1
    return w
end

-- A unit that continues the character before it. In the game's Lua a string is a Java string and string.byte gives a
-- UTF-16 unit: only the second half of a surrogate pair (an emoji) continues a character, and a unit such as the degree
-- sign (176) is a character of its own. In plain Lua a string is bytes of UTF-8, and a byte 0x80..0xBF continues one. (A
-- literal "\195\169" is one unit in the game's Lua and two bytes in plain Lua: that tells the two apart.)
local UTF16 = #"\195\169" == 1
local function continues(text, i)
    local u = string.byte(text, i)
    if u == nil then return false end
    if UTF16 then return u >= 0xDC00 and u <= 0xDFFF end
    return u >= 0x80 and u <= 0xBF
end

-- The longest start of `text` (in units) for which `ok(start)` holds, never ending inside a character; 0 when none.
local function longest(text, ok)
    local lo, hi = 0, #text
    while lo < hi do
        local mid = math.ceil((lo + hi) / 2)
        if ok(string.sub(text, 1, mid)) then lo = mid else hi = mid - 1 end
    end
    while lo > 0 and continues(text, lo + 1) do lo = lo - 1 end
    return lo
end

-- Pieces of one word that each fit `width` (at least one character each), never cutting a character.
local function pieces(word, width, font)
    local out = {}
    while #word > 0 do
        local n = longest(word, function(start) return measure(start, font) <= width end)
        if n < 1 then
            n = 1
            while continues(word, n + 1) do n = n + 1 end
        end
        out[#out + 1] = string.sub(word, 1, n)
        word = string.sub(word, n + 1)
    end
    return out
end
Theme.pieces = pieces

local function fitted(text, width, font)
    if measure(text, font) <= width then return text end
    local dots = "..."
    if measure(dots, font) > width then return "" end
    local n = longest(text, function(start) return measure(start .. dots, font) <= width end)
    return string.sub(text, 1, n) .. dots
end

-- The text shortened with "..." so it is no wider than `width`; "" when not even the dots fit.
function Theme.fit(text, width, font)
    font = fontOf(font)
    text = tostring(text == nil and "" or text)
    -- A width that is not a number (NaN never equals itself) is measured as it is, not kept.
    if width ~= width or type(width) ~= "number" then return fitted(text, 0, font) end
    local byFont = fits[font]
    local byWidth = byFont and byFont[width]
    local out = byWidth and byWidth[text]
    if out then return out end
    out = fitted(text, width, font)
    if fitsN + 3 > KEPT_MAX then fits, fitsN, byFont, byWidth = {}, 0, nil, nil end
    if not byFont then byFont = {}; fits[font] = byFont; fitsN = fitsN + 1 end
    if not byWidth then byWidth = {}; byFont[width] = byWidth; fitsN = fitsN + 1 end
    byWidth[text], fitsN = out, fitsN + 1
    return out
end

local function wrapped(text, width, font)
    local lines = {}
    for paragraph in (text .. "\n"):gmatch("(.-)\r?\n") do
        local line = ""
        for word in paragraph:gmatch("%S+") do
            local joined = line == "" and word or (line .. " " .. word)
            if measure(joined, font) <= width then line = joined
            else
                if line ~= "" then lines[#lines + 1] = line end
                line = word
                -- Wider than a line alone (a long name, an address): broken between characters, never cut off.
                if measure(word, font) > width then
                    local parts = pieces(word, width, font)
                    for i = 1, #parts - 1 do lines[#lines + 1] = parts[i] end
                    line = parts[#parts]
                end
            end
        end
        lines[#lines + 1] = line
    end
    -- Trailing empty lines (a text that ends in a newline) are not lines.
    while #lines > 1 and lines[#lines] == "" do lines[#lines] = nil end
    if #lines == 1 and lines[1] == "" then return {} end
    return lines
end

-- Text broken into lines no wider than `width`: at spaces where it can be, a paragraph for each line break (a blank
-- line stays), a word wider than the width alone broken between characters. Shared: do not change the result.
function Theme.wrap(text, width, font)
    font = fontOf(font)
    text = tostring(text == nil and "" or text)
    if width ~= width or type(width) ~= "number" then return wrapped(text, 0, font) end
    local byFont = wraps[font]
    local byWidth = byFont and byFont[width]
    local out = byWidth and byWidth[text]
    if out then return out end
    out = wrapped(text, width, font)
    if wrapsN + 3 > KEPT_MAX then wraps, wrapsN, byFont, byWidth = {}, 0, nil, nil end
    if not byFont then byFont = {}; wraps[font] = byFont; wrapsN = wrapsN + 1 end
    if not byWidth then byWidth = {}; byFont[width] = byWidth; wrapsN = wrapsN + 1 end
    byWidth[text], wrapsN = out, wrapsN + 1
    return out
end

-- At most `max` wrapped lines; when there is more, the last one ends in "..." (not shared: a new list).
function Theme.lines(text, width, font, max)
    local all = Theme.wrap(text, width, font)
    local out = {}
    for i = 1, math.min(#all, max or #all) do out[i] = all[i] end
    if max and #all > max then out[max] = Theme.fit(out[max] .. " ...", width, font) end
    return out
end

-- Translated text: `UI_SecondNature_<id>` with the game's %1 .. %n arguments. The core's own few strings have English
-- defaults here until a translation file carries them; an id with neither is returned as it is.
Theme.defaults = {
    menuWorking = "Working...", menuEmpty = "Nothing to show", menuMore = "More...",
}
function Theme.t(id, ...)
    local key = "UI_SecondNature_" .. tostring(id)
    local text
    if getTextOrNull and getTextOrNull(key, ...) == nil then text = nil elseif getText then text = getText(key, ...) end
    if text == nil or text == key then
        text = Theme.defaults[id]
        if text then
            local args = { ... }
            text = string.gsub(text, "%%(%d)", function(n) local v = args[tonumber(n)]; return v ~= nil and tostring(v) or nil end)
        else
            text = key
        end
    end
    return text
end

-- Icons --------------------------------------------------------------------------------------------------------------

-- A texture still loading is fine (it appears a frame later); one the engine failed to find is not.
-- With `ready`, one still loading is not usable either (a caller that draws it this frame).
function Theme.usable(texture, ready)
    if not texture then return false end
    local ok, good = pcall(function()
        local name = texture.getName and texture:getName()
        return name ~= "EngineErrorTexture" and name ~= "EngineErrorTexture.png"
            and not (texture.isFailure and texture:isFailure()) and not (texture.isDestroyed and texture:isDestroyed())
            and (not ready or not texture.isReady or texture:isReady())
    end)
    return ok and good == true
end

-- A texture's name (nil when it has none), so two lookups of one texture compare equal.
function Theme.textureName(texture)
    if not texture then return nil end
    return Safe.call(texture, "getName")
end

local function lookup(key)
    if not getTexture or not key then return nil end
    local ok, texture = pcall(getTexture, key)
    if ok and Theme.usable(texture) then return texture end
end

local cache = {}

-- Shipped art by path. `fileExists` asks the game's file system first, so an unmounted path never reaches the
-- engine's texture miss cache; only a real texture is kept.
function Theme.file(path)
    if Theme.usable(cache[path]) then return cache[path] end
    cache[path] = nil
    if fileExists then
        local ok, exists = pcall(fileExists, path)
        if ok and exists then cache[path] = lookup(path) end
    end
    return cache[path]
end

-- A texture the game itself ships, by its own name ("Item_Pan", "Quest_Failed").
function Theme.game(name) return lookup(name) end

-- Art with a stock fallback: a client-only loader that restores Lua without mounting loose images gets a symbol from the
-- game's own texture packs instead. `Theme.stock[name]` is that fallback, set by the module that ships the art.
Theme.stock = {}

-- The icon `name`: shipped art (media/ui/SecondNature/<name>.png), else its stock fallback, else the game's perk art.
-- What was found, and that nothing was, is kept per name: a row asks for its icon every frame. `Theme.setStock` and
-- `Theme.forget` let it go.
function Theme.icon(name)
    if not name then return nil end
    local kept = icons[name]
    if kept ~= nil and (kept == false or Theme.usable(kept)) then return kept or nil end
    local texture = Theme.file("media/ui/SecondNature/" .. name .. ".png") or lookup(Theme.stock[name]) or lookup("media/ui/Perks/" .. name .. ".png")
    icons[name] = texture or false
    return texture
end

-- The stock texture a name falls back to when its art is not mounted.
function Theme.setStock(name, texture)
    Theme.stock[name] = texture
    icons[name] = nil
end

-- Coloured text ------------------------------------------------------------------------------------------------------

-- Spans: {{text, color}, ...}; a span without a colour takes the row's. A span that starts without a space sticks to
-- the word before it, so "2,200 kcal" followed by "," stays together.
local function words(spans)
    local list, spaced = {}, true
    for _, span in ipairs(spans) do
        local text, c = tostring(span[1] or ""), span[2]
        for space, word in text:gmatch("(%s*)(%S+)") do
            list[#list + 1] = { text = word, color = c, glue = space == "" and not spaced }
            spaced = false
        end
        if text ~= "" then spaced = text:match("%s$") ~= nil or (spaced and not text:match("%S")) end
    end
    return list
end

local layoutKey = "__layout"

-- Lines of placed words, each word {text, color, x}; wraps only at spaces. A span list keeps its layouts on itself
-- (per font, line height and width, the last four): a row is rebuilt twice a second and drawn every frame, so a frame only reads
-- them, and they go when the list does. The result is shared: read it, never change it.
function Theme.wrapSpans(spans, width, font)
    font = fontOf(font)
    local key = tostring(font) .. ":" .. Theme.line(font) .. ":" .. tostring(width)
    local known = spans[layoutKey]
    if known and known[key] then return known[key] end
    local lines = Theme.layoutSpans(spans, width, font)
    -- A few layouts only (a window dragged wider would otherwise leave one per width on a list that is kept).
    if not known or (known.count or 0) >= 4 then known = { count = 0 }; spans[layoutKey] = known end
    known[key] = lines
    known.count = known.count + 1
    return lines
end

function Theme.layoutSpans(spans, width, font)
    font = fontOf(font)
    -- A word and whatever sticks to it ("kcal" + ",") wrap as one group, each piece starting where the text before
    -- it ends, measured together: the font's advance after a letter is not the sum of the parts.
    local groups = {}
    for _, word in ipairs(words(spans)) do
        local last = groups[#groups]
        local previous = last and last.words[#last.words]
        if word.glue and previous and word.text:find("^%p+$") then
            previous.text = previous.text .. word.text
            last.text = last.text .. word.text
        elseif word.glue and last then
            word.offset = #last.text
            last.text = last.text .. word.text
            last.words[#last.words + 1] = word
        else
            word.offset = 0
            groups[#groups + 1] = { words = { word }, text = word.text }
        end
    end
    local lines, line, text = {}, {}, ""
    for _, group in ipairs(groups) do
        -- Wider than a whole line: broken between characters, never cut off.
        if width < math.huge and Theme.width(group.text, font) > width then
            if #line > 0 then lines[#lines + 1], line, text = line, {}, "" end
            local color = group.words[1].color
            local parts = pieces(group.text, width, font)
            for i = 1, #parts - 1 do lines[#lines + 1] = { { text = parts[i], color = color, x = 0 } } end
            group = { words = { { text = parts[#parts], color = color, offset = 0 } }, text = parts[#parts] }
        end
        local candidate = text == "" and group.text or (text .. " " .. group.text)
        if text ~= "" and Theme.width(candidate, font) > width then
            lines[#lines + 1], line, text, candidate = line, {}, "", group.text
        end
        -- The pen position after a prefix is width(prefix .. word) - width(word).
        local prefix = text == "" and "" or (text .. " ")
        for _, word in ipairs(group.words) do
            local before = prefix .. group.text:sub(1, word.offset)
            local x = before == "" and 0 or Theme.width(before .. word.text, font) - Theme.width(word.text, font)
            line[#line + 1] = { text = word.text, color = word.color, x = x }
        end
        text = candidate
    end
    if #line > 0 then lines[#lines + 1] = line end
    return lines
end

-- The width of spans on one line.
function Theme.spansWidth(spans, font)
    local lines = Theme.wrapSpans(spans, math.huge, font)
    local last = lines[1] and lines[1][#lines[1]]
    return last and last.x + Theme.width(last.text, font) or 0
end

function Theme.joinSpans(spans)
    local out = {}
    for _, span in ipairs(spans or {}) do out[#out + 1] = tostring(span[1] or "") end
    return table.concat(out)
end

-- The game's tooltips take rich text: lines of spans (or plain strings), each span in its colour. A line that is false
-- or nil is left out. Text is not escaped here (see Lang/Text.escapeRich).
local function tag(c) return string.format(" <RGB:%.2f,%.2f,%.2f> ", c.r, c.g, c.b) end
function Theme.rich(lines)
    local out = {}
    for _, line in ipairs(lines) do
        if type(line) == "string" then out[#out + 1] = tag(Theme.colors.text) .. line
        elseif type(line) == "table" then
            -- ISRichTextPanel trims the text between tags, so a space at a colour change is kept with <SPACE>.
            -- Sentence punctuation that opens a span belongs to the span before it (only , . ; : ! ?).
            local merged = {}
            for _, span in ipairs(line) do
                local text = tostring(span[1] or "")
                local lead, rest = text:match("^([,.;:!?]+)(.*)$")
                local last = merged[#merged]
                if lead and last and not last[1]:match("%s$") then
                    last[1] = last[1] .. lead
                    text = rest
                end
                if text ~= "" then merged[#merged + 1] = { text, span[2] } end
            end
            local parts, before = {}, ""
            for index, span in ipairs(merged) do
                local text = tostring(span[1] or "")
                if index > 1 and (before:match("%s$") or text:match("^%s")) then parts[#parts + 1] = " <SPACE> " end
                parts[#parts + 1] = tag(span[2] or Theme.colors.text) .. text
                if text ~= "" then before = text end
            end
            out[#out + 1] = table.concat(parts)
        end
    end
    return table.concat(out, " <LINE> ")
end

return Theme
