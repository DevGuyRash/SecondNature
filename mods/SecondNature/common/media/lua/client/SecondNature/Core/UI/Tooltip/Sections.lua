-- What modules add to the item card, as data. A section is a function of the item and the character that returns rows;
-- the card lays them out and draws them in its own look, after its own groups, so a module never draws a tooltip.
--
--   section result: nil (nothing to say), { title = text, rows = { row, ... } } (or the rows in the table itself), or just { row, ... }
--   row, one of
--     { label = text, text = text, tone, delta, deltaTone, bar, wrap, items }
--                                   a label and a value on one line. tone colours the value; delta is a change written
--                                   at the right (deltaTone colours it); bar = { value 0..1, tone, other 0..1 } under
--                                   the row; wrap puts a long value on lines under its label; items = { { text, tone }, ... }
--                                   is a list, one entry a line, under the label
--     { spans = { { text, tone }, ... } }   a line of words, each in its own colour, wrapped at spaces; a span that starts
--                                   without a space sticks to the word before it ("2,200 kcal" then ",")
--     { note = text, tone }         a line of its own in one colour, wrapped
--     { bar = { value, tone, other, height } }   a bar of its own
--     { segments = { { share 0..1, tone }, ... }, height }   one bar in several colours, in order
--     { cells = { { text, tone, swatch }, ... } }   a swatch and a word each, side by side on one line
--     { gap = pixels }              empty space
--   A tone is a palette name (`good`, `warn`, `bad`, `info`, `accent`, `dim`, `faint`, `text`), an accent id of
--   `Theme.accent`, or a colour { r, g, b }. Anything that is not a row is left out, and a section gives at most
--   `Sections.MAX_ROWS` rows. A section that fails is logged once and left out (and rests after repeated failures).
-- Built for Autopilot's food tooltip rows (spans, a line, a bar of shares, a progress bar, cells, a gap) and for
-- Logistics' "goes to" lines.
local Theme = require "SecondNature/Core/UI/Theme"
local Log = require "SecondNature/Core/Runtime/Log"
local Sort = require "SecondNature/Core/Lang/Sort"

local Sections = { MAX_ROWS = 60, ORDER = 100 }

-- Changes with every registration, so the card knows its kept model is out of date.
Sections.version = 0

local list, serial = {}, 0

local function number(value, low, high)
    if type(value) ~= "number" or value ~= value then return nil end
    return math.max(low, math.min(high, value))
end

-- A tone as the colour it is now (palette colours change in place with the contrast setting).
function Sections.tone(name)
    if type(name) == "table" then return name end
    return Theme.colors[name or "text"] or Theme.accent(name) or Theme.colors.text
end

local function bar(spec)
    if type(spec) ~= "table" then return nil end
    local out = { tone = spec.tone, height = number(spec.height, 2, 20) }
    out.value = number(spec.value, 0, 1) or 0
    out.other = number(spec.other, 0, 1)
    return out
end

local function parts(list)
    local out = {}
    for _, part in ipairs(type(list) == "table" and list or {}) do
        if type(part) == "table" then out[#out + 1] = { share = number(part.share, 0, 1) or 0, tone = part.tone } end
    end
    return #out > 0 and out or nil
end

local function words(source)
    local out = {}
    for _, entry in ipairs(type(source) == "table" and source or {}) do
        if type(entry) == "table" and entry.text ~= nil then out[#out + 1] = { text = tostring(entry.text), tone = entry.tone } end
    end
    return out
end

-- One public row as the card's row, or nil when it is not one.
function Sections.row(spec)
    if type(spec) ~= "table" then return nil end
    if spec.gap ~= nil then
        local gap = number(spec.gap, 0, 40)
        return gap and { gap = gap } or nil
    end
    if spec.spans then
        local spans = {}
        for _, word in ipairs(words(spec.spans)) do spans[#spans + 1] = { word.text, Sections.tone(word.tone) } end
        if #spans == 0 then return nil end
        local joined = Theme.joinSpans(spans)
        return { plain = true, label = joined, text = joined, spans = spans }
    end
    if spec.note ~= nil then
        return { plain = true, label = tostring(spec.note), text = tostring(spec.note), valueTone = spec.tone }
    end
    if spec.cells then
        local cells = {}
        for _, cell in ipairs(type(spec.cells) == "table" and spec.cells or {}) do
            if type(cell) == "table" and cell.text ~= nil then
                cells[#cells + 1] = { text = tostring(cell.text), tone = cell.tone, swatch = cell.swatch }
            end
        end
        return #cells > 0 and { cells = cells } or nil
    end
    if spec.segments then
        local made = parts(spec.segments)
        return made and { meter = { parts = made, height = number(spec.height, 2, 20) } } or nil
    end
    if spec.label == nil and spec.text == nil then
        local meter = bar(spec.bar)
        return meter and { meter = meter } or nil
    end
    local row = { label = tostring(spec.label == nil and "" or spec.label), text = tostring(spec.text == nil and "" or spec.text),
        valueTone = spec.tone, delta = spec.delta ~= nil and tostring(spec.delta) or nil, tone = spec.deltaTone, wrap = spec.wrap == true,
        bar = bar(spec.bar) }
    if type(spec.items) == "table" then
        row.items = words(spec.items)
        if #row.items == 0 then row.items = nil end
    end
    return row
end

-- A section's result as a group of card rows, or nil when it has none.
function Sections.group(result, title)
    if type(result) ~= "table" then return nil end
    local source = type(result.rows) == "table" and result.rows or result
    title = result.title or title
    local rows = {}
    for _, spec in ipairs(source) do
        if #rows >= Sections.MAX_ROWS then break end
        local made = Sections.row(spec)
        if made then rows[#rows + 1] = made end
    end
    if #rows == 0 then return nil end
    return { name = title ~= nil and tostring(title) or "", rows = rows }
end

local function ordered()
    Sort.sort(list, function(a, b)
        if a.order ~= b.order then return a.order < b.order end
        return a.serial < b.serial
    end)
end

-- Registers (or replaces, under the same module and id) a section. opts.order puts it earlier (lower) or later; default
-- 100, in the order registered among equals. opts.title names the section when its result gives no title.
function Sections.add(module, id, fn, opts)
    if type(fn) ~= "function" then return false end
    opts = opts or {}
    local key = tostring(module) .. "." .. tostring(id)
    serial = serial + 1
    local entry = { key = key, fn = fn, order = tonumber(opts.order) or Sections.ORDER, title = opts.title, serial = serial }
    for index, old in ipairs(list) do
        if old.key == key then
            entry.serial = old.serial
            list[index] = entry
            Sections.version = Sections.version + 1
            ordered()
            return true
        end
    end
    list[#list + 1] = entry
    Sections.version = Sections.version + 1
    ordered()
    return true
end

function Sections.remove(module, id)
    local key = tostring(module) .. "." .. tostring(id)
    for index, entry in ipairs(list) do
        if entry.key == key then
            table.remove(list, index)
            Sections.version = Sections.version + 1
            return true
        end
    end
    return false
end

function Sections.count() return #list end

-- Every section's group for this item and character, in order. ctx: { all, standalone, stackWeight, playerIndex }.
function Sections.groups(item, character, ctx)
    local out = {}
    for _, entry in ipairs(list) do
        local group = Sections.group(Log.guard("tooltip.section." .. entry.key, entry.fn, item, character, ctx), entry.title)
        if group then out[#out + 1] = group end
    end
    return out
end

return Sections
