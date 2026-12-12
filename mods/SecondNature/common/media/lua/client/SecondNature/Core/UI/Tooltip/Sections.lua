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
--   A section also says where its rows go, per item, with `mode` in its result (or in its registration options): "card" (the
--   default) on the item card, drawn when the card is; "below" on the card when the card is drawn, and in a card of its own
--   after the game's tooltip when it is not (the item card switched off): the nutrition rows under the game's tooltip; "replace" a
--   card of its own standing in for the game's tooltip, and no item card for that item: a food tooltip of a module's own.
--   A result that carries the fish a bait brings in (Tooltip/Bait.rows) says so with `bait = true`; without one, the card adds those rows itself.
--   Whether a module's rows show at all is the module's: it returns nothing for an item it has nothing to say about. The item
--   card's own on/off choice does not touch "below" and "replace".
--   A tone is a palette name (`good`, `warn`, `bad`, `info`, `accent`, `dim`, `faint`, `text`), an accent id of
--   `Theme.accent`, or a colour { r, g, b }. Anything that is not a row is left out, and a section gives at most
--   `Sections.MAX_ROWS` rows. A section that fails is logged once and left out (and rests after repeated failures).
-- The rows are what a food tooltip draws (words in colours, a line, a bar of shares, a progress bar, cells, a gap) and what a
-- "goes to" line needs.
local Clock = require "SecondNature/Core/Runtime/Clock"
local Theme = require "SecondNature/Core/UI/Theme"
local Log = require "SecondNature/Core/Runtime/Log"
local Sort = require "SecondNature/Core/Lang/Sort"
local Num = require "SecondNature/Core/Lang/Num"
local Hooks = require "SecondNature/Core/Runtime/Hooks"

local Sections = { MAX_ROWS = 60, ORDER = 100 }

-- Changes with every registration, so the card knows its kept model is out of date.
Sections.version = 0

local list, serial = {}, 0
local MODES = { card = true, below = true, replace = true }

local function number(value, low, high)
    if type(value) ~= "number" or value ~= value then return nil end
    return Num.clamp(value, low, high)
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
function Sections.group(result, title, mode)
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
    mode = result.mode or mode
    -- `bait` is kept as the result gave it: its rows say which fish a bait brings in (Tooltip/Bait), so the card adds none of its own.
    return { name = title ~= nil and tostring(title) or "", rows = rows, mode = MODES[mode] and mode or "card", bait = result.bait == true or nil }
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
    local entry = { key = key, module = module, id = id, fn = fn, order = tonumber(opts.order) or Sections.ORDER, title = opts.title,
        mode = opts.mode, serial = serial }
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

-- Changes when a section is added or removed and when a section's module is switched off or on: what a kept card or read must
-- match to be used again.
function Sections.signature()
    local off = {}
    for _, entry in ipairs(list) do
        if Hooks.isOff(entry.module) then off[#off + 1] = entry.key end
    end
    return Sections.version .. ":" .. table.concat(off, ",")
end

-- Every live section's group for this item and character, in order, each with its mode. A switched-off module's section is not
-- asked. ctx: { all, standalone, stackWeight, playerIndex }. Failures are logged under the module that registered the section.
function Sections.groups(item, character, ctx)
    local out = {}
    for _, entry in ipairs(list) do
        if not Hooks.isOff(entry.module) then
            local result = Log.guard(tostring(entry.module) .. ".tooltip.section." .. tostring(entry.id), entry.fn, item, character, ctx)
            local group = Sections.group(result, entry.title, entry.mode)
            if group then out[#out + 1] = group end
        end
    end
    return out
end

local KEPT_MS = 500
local kept = {}

-- The groups by mode, { card, below, replace }, kept for half a second for the same item, character and card state (the card and the
-- tooltip both ask every frame).
function Sections.read(item, character, ctx)
    local now = Clock.wallMs()
    local signature = Sections.signature()
    if kept.item == item and kept.character == character and kept.all == ctx.all and kept.stack == ctx.stackWeight
        and kept.standalone == ctx.standalone and kept.signature == signature and now >= kept.at and now - kept.at < KEPT_MS then
        return kept.read
    end
    local read = { card = {}, below = {}, replace = {} }
    kept = { item = item, character = character, all = ctx.all, stack = ctx.stackWeight, standalone = ctx.standalone,
        signature = signature, at = now, read = read }
    for _, group in ipairs(Sections.groups(item, character, ctx)) do
        local into = read[group.mode]
        into[#into + 1] = group
    end
    return read
end

function Sections.forget() kept = {} end

return Sections
