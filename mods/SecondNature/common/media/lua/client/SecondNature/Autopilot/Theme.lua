-- Colors, icons and measured text. Neutral charcoal like the stock panels; one
-- accent per kind of work so a glance says what is running.
local Theme = {}
-- The mod's name wherever a player reads it. The mod ID is SecondNature.
Theme.brand = "Second Nature"
Theme.brandMark = string.upper(Theme.brand)

local function rgb(r, g, b, a) return {r=r, g=g, b=b, a=a or 1} end

Theme.colors = {
    window = rgb(0.045, 0.047, 0.050, 0.97),
    raised = rgb(1, 1, 1, 0.045),
    hover = rgb(1, 1, 1, 0.10),
    line = rgb(1, 1, 1, 0.13),
    border = rgb(0.36, 0.37, 0.38, 1),
    text = rgb(0.92, 0.92, 0.90),
    muted = rgb(0.62, 0.63, 0.63),
    -- Quiet, but still readable on a hovered row or over a bright scene.
    faint = rgb(0.50, 0.51, 0.51),
    tier = rgb(0.72, 0.62, 0.90),
    good = rgb(0.49, 0.80, 0.49),
    warn = rgb(0.95, 0.72, 0.36),
    bad = rgb(0.93, 0.43, 0.38),
}

-- A job's accent is declared with the job: colors[<job id>] (and Autopilot's
-- blue, colors.recovery, which other panels use as their plain accent) reads
-- its registry entry. Required on use, because the registry reads this file, and
-- every time, so a reloaded registry is the one it reads.
setmetatable(Theme.colors, {__index = function(_, id)
    if type(id) ~= "string" then return nil end
    return require("SecondNature/Autopilot/Registry").color(id)
end})

-- Log levels as colour (DecisionHistory.level): errors red, warnings amber,
-- successes green, ordinary steps in text colour, waiting quieter.
Theme.levels = {error = Theme.colors.bad, warn = Theme.colors.warn, success = Theme.colors.good,
    info = Theme.colors.text, noise = Theme.colors.muted}

-- Time left as colour: strong green when a span has just begun, through
-- amber and red to dark red as it runs out. fraction: 1 full .. 0 empty.
local timeStops = {
    {0, rgb(0.62, 0.10, 0.08)}, {0.25, rgb(0.90, 0.30, 0.22)}, {0.5, rgb(0.96, 0.74, 0.28)}, {1, rgb(0.26, 0.82, 0.38)},
}
function Theme.timeLeft(fraction)
    fraction = math.max(0, math.min(1, fraction or 0))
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

-- Shipped art first; a client-only loader that restores Lua without mounting
-- loose images gets a symbol from the game's own texture packs instead.
-- Jobs declare their own fallback texture with the icon (Registry.define).
-- The icon for anything that names none.
Theme.defaultIcon = "Mindful"
Theme.stock = {[Theme.defaultIcon]="FavoriteStar"}
local cache = {}

-- A texture still loading is fine: it appears a frame later. Treating it as
-- missing would leave a menu on its fallback symbol.
function Theme.usable(texture)
    if not texture then return false end
    local ok, good = pcall(function()
        local name = texture.getName and texture:getName()
        return name ~= "EngineErrorTexture" and name ~= "EngineErrorTexture.png"
            and not (texture.isFailure and texture:isFailure()) and not (texture.isDestroyed and texture:isDestroyed())
    end)
    return ok and good
end

local function lookup(key)
    if not getTexture or not key then return nil end
    local ok, texture = pcall(getTexture, key)
    if ok and Theme.usable(texture) then return texture end
end

-- fileExists consults the game's file system, so an unmounted path never
-- reaches the engine's texture miss cache. Only a real texture is cached.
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

function Theme.icon(name)
    return Theme.file("media/ui/SecondNature/" .. name .. ".png") or lookup(Theme.stock[name]) or lookup("media/ui/Perks/" .. name .. ".png")
end

function Theme.preload()
    require "SecondNature/Autopilot/Registry"
    for name in pairs(Theme.stock) do Theme.icon(name) end
end

local moodles = {
    water="Status_Thirst", food="Status_Hunger", fatigue="Mood_Sleepy", endurance="Mood_Exhausted", boredom="Mood_Bored",
    stress="Mood_Stressed", unhappiness="Mood_Sad", pain="Mood_Pained", panic="Mood_Panicked",
    bleeding="Status_Bleeding", zombies="Mood_Scared", health="Status_InjuredMajor",
}
function Theme.moodle(need)
    return moodles[need] and Theme.file("media/ui/Moodles/48/" .. moodles[need] .. ".png")
end

-- A skill's name as the game (or Lifestyle, for its hidden Yoga) shows it:
-- translated where a translation exists, the English name otherwise.
function Theme.skillName(name)
    local perk = Perks and Perks[name]
    if perk and PerkFactory and PerkFactory.getPerkName then
        local ok, text = pcall(PerkFactory.getPerkName, perk)
        if ok and type(text) == "string" and text ~= "" then return text end
    end
    if getTextOrNull then
        local ok, text = pcall(getTextOrNull, "IGUI_perks_" .. name)
        if ok and type(text) == "string" and text ~= "" then return text end
    end
    return name
end

function Theme.line(font) return getTextManager():getFontHeight(font or UIFont.Small) end
function Theme.width(text, font) return getTextManager():MeasureStringX(font or UIFont.Small, text) end

-- Lifestyle and the game hand out rich-text markup; these rows draw plain text.
function Theme.plain(text)
    if type(text) ~= "string" then return nil end
    local value = text:gsub("%b<>", " "):gsub("[%c]", " "):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")
    if value ~= "" then return value end
end

-- One leading unit plus its continuation bytes: whole characters both in
-- Kahlua (UTF-16 units) and in portable Lua (UTF-8 bytes).
local function glyphs(word) return word:gmatch("[^\128-\191][\128-\191]*") end

function Theme.wrap(text, width, font)
    local lines, line = {}, ""
    for word in tostring(text or ""):gmatch("%S+") do
        local joined = line == "" and word or (line .. " " .. word)
        if Theme.width(joined, font) <= width then line = joined
        else
            if line ~= "" then lines[#lines + 1] = line end
            line = word
            if Theme.width(word, font) > width then -- never cut a translated word mid-character
                line = ""
                for glyph in glyphs(word) do
                    if line ~= "" and Theme.width(line .. glyph, font) > width then
                        lines[#lines + 1] = line
                        line = ""
                    end
                    line = line .. glyph
                end
            end
        end
    end
    if line ~= "" then lines[#lines + 1] = line end
    return lines
end

-- 2200 -> "2,200", -2176.4 -> "-2,176": whole numbers with thousands separated.
function Theme.number(value)
    local whole = math.floor(math.abs(value or 0) + 0.5)
    local text = tostring(whole):reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
    return ((value or 0) < 0 and whole > 0 and "-" or "") .. text
end

-- Coloured text in one line or paragraph. spans: {{text, color}, ...}; a
-- span without a colour takes the row's. A span that starts without a space
-- sticks to the word before it, so "2,200 kcal" followed by "," stays together.
local function words(spans)
    local list, spaced = {}, true
    for _, span in ipairs(spans) do
        local text, c = tostring(span[1] or ""), span[2]
        for space, word in text:gmatch("(%s*)(%S+)") do
            -- Stuck to the word before only when nothing separates them, in this span or across two.
            list[#list + 1] = {text = word, color = c, glue = space == "" and not spaced}
            spaced = false
        end
        if text ~= "" then spaced = text:match("%s$") ~= nil or (spaced and not text:match("%S")) end
    end
    return list
end

-- Rows are rebuilt twice a second and drawn every frame: a span list keeps its
-- wrapped lines on itself (per font, line height and width), so a frame only
-- reads them and they go when the list does. The game's Lua keeps no weak
-- tables, so nothing is held anywhere else. A font change gives another line
-- height, and so a fresh layout.
local layoutKey = "__layout"

-- Lines of placed words: each word {text, color, x}. Wraps only at spaces.
-- The result is shared: read it, never change it.
function Theme.wrapSpans(spans, width, font)
    local key = tostring(font or UIFont.Small) .. ":" .. Theme.line(font) .. ":" .. tostring(width)
    local known = spans[layoutKey]
    if known and known[key] then return known[key] end
    local lines = Theme.layoutSpans(spans, width, font)
    if not known then known = {}; spans[layoutKey] = known end
    known[key] = lines
    return lines
end

function Theme.layoutSpans(spans, width, font)
    -- A word and whatever sticks to it ("kcal" + ",") wrap as one group.
    -- Within a group each piece starts where the text before it ends, measured
    -- together: the font's advance after a letter like "y" is not the sum of
    -- the parts, and a comma in another colour would otherwise stand apart.
    local groups = {}
    for _, word in ipairs(words(spans)) do
        local last = groups[#groups]
        local previous = last and last.words[#last.words]
        -- Punctuation stuck to a word is drawn with it, in its colour: drawn
        -- alone, a comma does not sit where the font would put it in the word.
        if word.glue and previous and word.text:find("^%p+$") then
            previous.text = previous.text .. word.text
            last.text = last.text .. word.text
        elseif word.glue and last then
            word.offset = #last.text
            last.text = last.text .. word.text
            last.words[#last.words + 1] = word
        else
            word.offset = 0
            groups[#groups + 1] = {words = {word}, text = word.text}
        end
    end
    -- Each word sits where the line's own text before it ends, measured as one
    -- string, so spacing matches the font exactly however the words are coloured.
    local lines, line, text = {}, {}, ""
    for _, group in ipairs(groups) do
        -- Wider than a whole line (a long name, or a sentence in a language
        -- without spaces): broken between characters, never cut off.
        if width < math.huge and Theme.width(group.text, font) > width then
            if #line > 0 then lines[#lines + 1], line, text = line, {}, "" end
            local chunk, color = "", group.words[1].color
            for glyph in glyphs(group.text) do
                if chunk ~= "" and Theme.width(chunk .. glyph, font) > width then
                    lines[#lines + 1] = {{text = chunk, color = color, x = 0}}
                    chunk = ""
                end
                chunk = chunk .. glyph
            end
            group = {words = {{text = chunk, color = color, offset = 0}}, text = chunk}
        end
        local candidate = text == "" and group.text or (text .. " " .. group.text)
        if text ~= "" and Theme.width(candidate, font) > width then
            lines[#lines + 1], line, text, candidate = line, {}, "", group.text
        end
        -- The pen position after a prefix is width(prefix .. word) - width(word):
        -- a string's measured width ends at its last glyph, not where the next begins.
        local prefix = text == "" and "" or (text .. " ")
        for _, word in ipairs(group.words) do
            local before = prefix .. group.text:sub(1, word.offset)
            local x = before == "" and 0 or Theme.width(before .. word.text, font) - Theme.width(word.text, font)
            line[#line + 1] = {text = word.text, color = word.color, x = x}
        end
        text = candidate
    end
    if #line > 0 then lines[#lines + 1] = line end
    return lines
end

-- The plain sentence spans make, for searching and logs.
-- A sentence that names a place ("at 7186, 8336"): the place in the text
-- colour, the rest in the sentence's own. Nil when it names none.
function Theme.placeSpans(text, color)
    if type(text) ~= "string" then return nil end
    local spans, position = {}, 1
    for first, coords, last in text:gmatch("()(%-?%d+, %-?%d+)()") do
        if first > position then spans[#spans + 1] = {text:sub(position, first - 1), color} end
        spans[#spans + 1] = {coords, Theme.colors.text}
        position = last
    end
    if #spans == 0 then return nil end
    if position <= #text then spans[#spans + 1] = {text:sub(position), color} end
    return spans
end

function Theme.joinSpans(spans)
    local out = {}
    for _, span in ipairs(spans or {}) do out[#out + 1] = tostring(span[1] or "") end
    return table.concat(out)
end

-- The width of spans on one line.
function Theme.spansWidth(spans, font)
    local lines = Theme.wrapSpans(spans, math.huge, font)
    local last = lines[1] and lines[1][#lines[1]]
    return last and last.x + Theme.width(last.text, font) or 0
end

-- The game's tooltips take rich text: lines of spans (or plain strings) with
-- each span in its colour. A line that is false or nil is left out.
local function tag(c) return string.format(" <RGB:%.2f,%.2f,%.2f> ", c.r, c.g, c.b) end
function Theme.rich(lines)
    local out = {}
    for _, line in ipairs(lines) do
        if type(line) == "string" then out[#out + 1] = tag(Theme.colors.text) .. line
        elseif type(line) == "table" then
            -- ISRichTextPanel trims the text between tags, so a space at a colour
            -- change is kept with its own <SPACE> command.
            -- Sentence punctuation that opens a span belongs to the span before it:
            -- the panel would otherwise set it apart ("heat , timer"). Only , . ; : ! ?
            -- so a coloured "+5" or "(40m)" keeps its own colour.
            local merged = {}
            for _, span in ipairs(line) do
                local text = tostring(span[1] or "")
                local lead, rest = text:match("^([,.;:!?]+)(.*)$")
                local last = merged[#merged]
                if lead and last and not last[1]:match("%s$") then
                    last[1] = last[1] .. lead
                    text = rest
                end
                if text ~= "" then merged[#merged + 1] = {text, span[2]} end
            end
            line = merged
            local parts, before = {}, ""
            for index, span in ipairs(line) do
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

function Theme.fit(text, width, font)
    text = tostring(text or "")
    if Theme.width(text, font) <= width then return text end
    local out = ""
    for glyph in glyphs(text) do
        if Theme.width(out .. glyph .. "...", font) > width then break end
        out = out .. glyph
    end
    return out .. "..."
end

return Theme
