-- The item card: what an item does for this character, beside the game's own
-- tooltip, and how that changes from what it would replace. Stats says what to
-- show and Sections what modules add; this only lays it out and draws it, on the
-- tooltip, so it is the same with the game's tooltip and with a replacement for it.
--
-- Whether the card is drawn at all, and whether it stands in for the game's tooltip, are the caller's
-- (`Card.options`, set by UI/Tooltip): functions of the character, true when they fail.
local Clock = require "SecondNature/Core/Runtime/Clock"
local Theme = require "SecondNature/Core/UI/Theme"
local Hooks = require "SecondNature/Core/Runtime/Hooks"
local Stats = require "SecondNature/Core/UI/Tooltip/Stats"
local Sections = require "SecondNature/Core/UI/Tooltip/Sections"
local Catalog = require "SecondNature/Core/UI/Tooltip/Catalog"
local F = require "SecondNature/Core/UI/Tooltip/Formulas"
local Lines = require "SecondNature/Core/UI/Tooltip/Lines"
local Bait = require "SecondNature/Core/UI/Tooltip/Bait"
local Safe = require "SecondNature/Core/Lang/Safe"
local Num = require "SecondNature/Core/Lang/Num"

local Card = { MIN = 220, MAX = 420, VALUE = 170, GAP = 4, BAR = 3, CACHE_MS = 500 }
local colors = Theme.colors

-- The caller's choices: `enabled(character)` (draw the card) and `only(character)` (it stands in for the game's tooltip).
Card.options = {}
local function chosen(name, character)
    local choice = Card.options[name]
    if type(choice) ~= "function" then return true end
    local ok, value = pcall(choice, character)
    return not ok or value ~= false
end

local PAD, COLUMN = 8, 10

-- A colour by name, or one the model worked out itself.
local tone = Sections.tone

local function text(tip, value, x, y, color, alpha)
    tip:drawText(value, x, y, color.r, color.g, color.b, alpha or 1, Theme.metrics().small)
end

local function right(tip, value, x, y, color)
    tip:drawTextRight(value, x, y, color.r, color.g, color.b, 1, Theme.metrics().small)
end

-- The words of the summary, each with its tone, broken into lines that fit.
local function chips(summary, width)
    local lines, line, used = {}, {}, 0
    local space = Theme.width("   ")
    for _, chip in ipairs(summary or {}) do
        local size = Theme.width(chip.text)
        if #line > 0 and used + space + size > width then lines[#lines + 1], line, used = line, {}, 0 end
        line[#line + 1] = { text = chip.text, tone = chip.tone, x = used > 0 and used + space or 0 }
        used = (used > 0 and used + space or 0) + size
    end
    if #line > 0 then lines[#lines + 1] = line end
    return lines
end

local function rowHeight(row) return Theme.line() + (row.bar and Card.BAR + 2 or 0) end

-- Rows that are not a label and a value: a gap, a bar of their own, and cells (a swatch and a word each, on one line).
local METER = 6
local function extraHeight(row)
    if row.gap then return row.gap end
    if row.meter then return (row.meter.height or METER) + 4 end
    return Theme.line()
end

local function cellsWidth(cells)
    local width = 0
    for _, cell in ipairs(cells) do width = width + Theme.width(cell.text) + Theme.line() + 4 end
    return width
end

-- Sizes every part once, so drawing only places them. A card taller than
-- maxHeight goes on in a further column, beside the first, so every row stays
-- on screen, a long list split between columns line by line; a group's name
-- or a list's name is never left at the foot of a column. Columns that would
-- go past maxWidth are left out, and the card says how many lines that hides.
function Card.layout(model, maxHeight, maxWidth)
    -- What another mod drew is drawn whole or not at all: not where it would not fit on screen.
    local function fits(drawing)
        return (not maxWidth or drawing.w + PAD * 2 <= maxWidth) and (not maxHeight or drawing.h + PAD * 2 + Theme.line() * 3 <= maxHeight)
    end
    local label, value, delta, entry, drawn = 0, 0, 0, 0, 0
    for _, group in ipairs(model.groups) do
        for _, row in ipairs(group.rows) do
            if row.drawing then
                if fits(row.drawing) then drawn = math.max(drawn, row.drawing.w) end
            elseif row.cells then
                entry = math.max(entry, cellsWidth(row.cells))
            elseif row.plain then
                -- A line of its own is as wide as it is (it wraps where the card ends), and says nothing of the label and value columns.
                entry = math.max(entry, Theme.width(row.text))
            elseif row.gap or row.meter then
                -- Only a height.
            else
                label = math.max(label, Theme.width(row.label))
                -- A value too wide for its column is written under its name instead.
                local wide = Theme.width(row.text) > Card.VALUE
                if not row.wrap and not row.items and not wide then value = math.max(value, Theme.width(row.text)) end
                if row.delta then delta = math.max(delta, Theme.width(row.delta)) end
                for _, item in ipairs(row.items or {}) do entry = math.max(entry, Theme.width(item.text) + COLUMN) end
            end
        end
    end
    local columns = math.max(label + COLUMN + value + (delta > 0 and COLUMN + delta or 0), entry)
    local head = Theme.width(model.title) + (model.vs and COLUMN + Theme.width(model.vs) or 0)
    -- What another mod drew keeps its own width, so the card widens for it.
    local width = math.max(Card.MIN, math.min(Card.MAX, math.max(columns, head) + PAD * 2), drawn + PAD * 2)
    local inner = width - PAD * 2
    local layout = { column = width, inner = inner, label = label, value = value, delta = delta,
        chips = chips(model.summary, inner), notes = {}, lines = {} }
    for _, note in ipairs(model.notes or {}) do
        for _, line in ipairs(Theme.wrap(note.text, inner)) do layout.notes[#layout.notes + 1] = { text = line, tone = note.tone } end
    end
    -- A name too long for the card wraps; what it is set against then goes on a line of its own.
    layout.title = Theme.wrap(model.title, inner)
    layout.twoLineHead = model.vs ~= nil and (head + PAD * 2 > width or #layout.title > 1)
    local top = #layout.title * Theme.line() + (layout.twoLineHead and Theme.line() or 0) + #layout.chips * Theme.line() + (#layout.chips > 0 and 2 or 0) + #layout.notes * Theme.line()
    layout.head = top
    local foot = model.folded and model.folded > 0 and Theme.line() or 0
    -- Every group name, row and line in order, then dealt into columns. A
    -- list is one entry a line and a long value wraps under its name, each
    -- line its own unit, wrapped again when wider than the column.
    local units = {}
    for _, group in ipairs(model.groups) do
        if group.name and group.name ~= "" then units[#units + 1] = { group = group, height = Theme.line() + 2, keep = true } end
        for _, row in ipairs(group.rows) do
            local lines = nil
            if row.gap or row.meter or row.cells then
                lines = false
            elseif row.drawing then
                lines = nil
            elseif row.items then
                lines = {}
                for _, item in ipairs(row.items) do
                    for _, line in ipairs(Theme.wrap(item.text, inner - COLUMN)) do lines[#lines + 1] = { text = line, tone = item.tone } end
                end
            elseif row.plain then
                -- A line of its own, as another mod or a section wrote it, and nothing else: words each in
                -- their own colour (spans), wrapped at spaces, or one text in one colour.
                lines = {}
                if row.spans then
                    for _, words in ipairs(Theme.wrapSpans(row.spans, inner)) do lines[#lines + 1] = { words = words, flush = true } end
                else
                    for _, line in ipairs(Theme.wrap(row.text, inner)) do lines[#lines + 1] = { text = line, tone = row.valueTone, flush = true } end
                end
            elseif row.wrap or Theme.width(row.text) > Card.VALUE then
                lines = {}
                for _, line in ipairs(Theme.wrap(row.text, inner - COLUMN)) do lines[#lines + 1] = { text = line, tone = row.valueTone } end
            end
            if lines == false then
                units[#units + 1] = { extra = row, height = extraHeight(row) }
            elseif row.drawing then
                if fits(row.drawing) then units[#units + 1] = { drawing = row.drawing, height = row.drawing.h + 2 } end
            elseif lines and row.plain then
                for _, line in ipairs(lines) do units[#units + 1] = { line = line, height = Theme.line() } end
            elseif lines then
                layout.lines[row] = lines
                units[#units + 1] = { label = row, height = Theme.line(), keep = true }
                for _, line in ipairs(lines) do units[#units + 1] = { line = line, height = Theme.line() } end
                -- A wrapped value keeps its bar, under its lines.
                if row.bar then units[#units + 1] = { bar = row, height = Card.BAR + 2 } end
            else
                units[#units + 1] = { row = row, height = rowHeight(row) }
            end
        end
    end
    -- What must start a column with the unit after it: a name and what it names.
    local function needed(index)
        local unit = units[index]
        if not unit then return 0 end
        return unit.height + (unit.keep and needed(index + 1) or 0)
    end
    local fit = maxWidth and math.max(1, math.floor(maxWidth / width)) or math.huge
    local function deal(footHeight)
        local limit = maxHeight and maxHeight - PAD * 2 - top - footHeight or math.huge
        local dealt, current, used = {}, {}, 0
        for index, unit in ipairs(units) do
            if #current > 0 and used + needed(index) > limit then
                dealt[#dealt + 1], current, used = current, {}, 0
            end
            current[#current + 1] = unit
            used = used + unit.height
        end
        if #current > 0 then dealt[#dealt + 1] = current end
        local hidden = 0
        while #dealt > fit do
            for _, unit in ipairs(table.remove(dealt)) do if unit.line or unit.row or unit.drawing or unit.extra then hidden = hidden + 1 end end
        end
        return dealt, hidden
    end
    local dealt, hidden = deal(foot)
    -- Saying what is hidden takes the foot line too.
    if hidden > 0 and foot == 0 then foot = Theme.line(); dealt, hidden = deal(foot) end
    local tallest = 0
    for _, column in ipairs(dealt) do
        local used = 0
        for _, unit in ipairs(column) do used = used + unit.height end
        tallest = math.max(tallest, used)
    end
    layout.columns, layout.hidden, layout.foot = dealt, hidden, foot
    layout.width = width * math.max(1, #dealt)
    layout.height = PAD * 2 + top + tallest + foot
    return layout
end

-- A bar for how much of the most either item has: filled for this item, an
-- outline where the item it would replace stands. `height` is the bar's own (a bar with a row of its own is
-- taller); `parts` fills it in several colours, {share, tone} each, in order.
local function bar(tip, row, x, y, width, height)
    height = height or Card.BAR
    local fill, line = tone(row.bar.tone or row.tone or "accent"), colors.line
    tip:drawRect(x, y, width, height, line.a, line.r, line.g, line.b)
    if row.bar.parts then
        local at = x
        for _, part in ipairs(row.bar.parts) do
            local size = math.min(math.floor(width * math.max(0, part.share or 0) + 0.5), x + width - at)
            local c = tone(part.tone or "accent")
            if size > 0 then tip:drawRect(at, y, size, height, 0.85, c.r, c.g, c.b) end
            at = at + size
        end
    else
        local mine = Num.clamp(row.bar.value or 0, 0, 1)
        if mine > 0 then tip:drawRect(x, y, math.max(1, width * mine), height, 0.85, fill.r, fill.g, fill.b) end
    end
    local other = row.bar.other
    if other then
        local at = x + math.floor(width * Num.clamp(other, 0, 1))
        local t = colors.text
        tip:drawRect(math.min(at, x + width - 2), y - 2, 2, height + 4, 0.9, t.r, t.g, t.b)
    end
end

-- A gap, a bar of its own, or cells, at x, y.
local function extra(tip, row, x, y, width)
    if row.meter then
        bar(tip, { bar = row.meter }, x, y + 2, width, row.meter.height or METER)
    elseif row.cells then
        local line = Theme.line()
        for _, cell in ipairs(row.cells) do
            local swatch = tone(cell.swatch or cell.tone or "accent")
            tip:drawRect(x, y + math.floor(line / 2) - 3, 6, 6, 1, swatch.r, swatch.g, swatch.b)
            text(tip, cell.text, x + 10, y, tone(cell.tone))
            x = x + 10 + Theme.width(cell.text) + line - 6
        end
    end
end

-- Where the card goes: beside everything already drawn around the tooltip
-- (the tooltip, a box another mod drew next to it, the section boxes), away from
-- the cursor and the window it hovers: to the right, else above, else to the
-- left, else below, whichever first fits on screen; rows meant to go below the
-- tooltip (`prefer` "below") try underneath first. Without room anywhere it is
-- kept on screen to the right.
function Card.place(tip, layout, prefer)
    local screenW, screenH = getCore():getScreenWidth(), getCore():getScreenHeight()
    local ax, ay = tip:getAbsoluteX(), tip:getAbsoluteY()
    local w, h = layout.width, layout.height
    local mine = tip.secondNature or {}
    local left, right = math.min(0, mine.left or 0), math.max(tip.width, mine.right or 0)
    local top, bottom = math.min(0, mine.above or 0), math.max(tip.height, mine.below or 0)
    local function clampX(x) return math.max(-ax, math.min(screenW - ax - w, x)) end
    local function clampY(y) return math.max(-ay, math.min(screenH - ay - h, y)) end
    local function fits(x, y) return ax + x >= 0 and ay + y >= 0 and ax + x + w <= screenW and ay + y + h <= screenH end
    local spots = {
        { right + Card.GAP, clampY(0) },
        { clampX(0), top - h - Card.GAP },
        { left - w - Card.GAP, clampY(0) },
        { clampX(0), bottom + Card.GAP },
    }
    -- Standing in for a tooltip that hangs above its window (a controller's), the card hangs above it too.
    if mine.up then table.insert(spots, 1, table.remove(spots, 2)) end
    if prefer == "below" then table.insert(spots, 1, table.remove(spots, 4)) end
    for _, spot in ipairs(spots) do
        if fits(spot[1], spot[2]) then return spot[1], spot[2] end
    end
    return clampX(right + Card.GAP), clampY(0)
end

function Card.draw(tip, model, layout, prefer)
    layout = layout or Card.layout(model)
    local x, y = Card.place(tip, layout, prefer)
    local b, e = tip.backgroundColor, tip.borderColor
    tip:drawRect(x, y, layout.width, layout.height, math.max(b.a, 0.95), b.r, b.g, b.b)
    tip:drawRectBorder(x, y, layout.width, layout.height, e.a, e.r, e.g, e.b)
    local left, edge = x + PAD, x + layout.column - PAD
    local top = y + PAD
    for index, line in ipairs(layout.title or { model.title }) do
        if index > 1 then top = top + Theme.line() end
        text(tip, line, left, top, colors.accent)
    end
    if model.vs then
        if layout.twoLineHead then top = top + Theme.line(); text(tip, model.vs, left, top, colors.dim)
        else right(tip, model.vs, edge, top, colors.dim) end
    end
    top = top + Theme.line()
    for _, line in ipairs(layout.chips) do
        for _, chip in ipairs(line) do text(tip, chip.text, left + chip.x, top, tone(chip.tone)) end
        top = top + Theme.line()
    end
    if #layout.chips > 0 then top = top + 2 end
    for _, note in ipairs(layout.notes) do
        text(tip, note.text, left, top, tone(note.tone or "dim"))
        top = top + Theme.line()
    end
    local bottom = top
    for index, column in ipairs(layout.columns) do
        local cx = left + (index - 1) * layout.column
        local cedge = cx + layout.inner
        local valueRight = layout.delta > 0 and cedge - layout.delta - COLUMN or cedge
        local cy = top
        for _, unit in ipairs(column) do
            if unit.group then
                local line, name = colors.line, unit.group.name
                text(tip, name, cx, cy + 2, colors.dim)
                local after = cx + Theme.width(name) + 6
                if after < cedge then tip:drawRect(after, cy + 2 + math.floor(Theme.line() / 2), cedge - after, 1, line.a, line.r, line.g, line.b) end
            elseif unit.label then
                local row = unit.label
                text(tip, Theme.fit(row.label, layout.inner - (row.delta and layout.delta + COLUMN or 0)), cx, cy, colors.dim)
                -- A value written under its name keeps its change beside the name.
                if row.delta then right(tip, row.delta, cedge, cy, tone(row.tone or "dim")) end
            elseif unit.line then
                local indent = unit.line.flush and 0 or COLUMN
                if unit.line.words then
                    for _, word in ipairs(unit.line.words) do text(tip, word.text, cx + indent + word.x, cy, tone(word.color)) end
                else
                    text(tip, Theme.fit(unit.line.text, layout.inner - indent), cx + indent, cy, tone(unit.line.tone))
                end
            elseif unit.drawing then
                Lines.replay(tip, unit.drawing, cx, cy)
            elseif unit.bar then
                bar(tip, unit.bar, cx, cy, layout.inner)
            elseif unit.extra then
                extra(tip, unit.extra, cx, cy, layout.inner)
            else
                local row = unit.row
                text(tip, Theme.fit(row.label, valueRight - cx - layout.value - COLUMN), cx, cy, colors.dim)
                right(tip, row.text, valueRight, cy, row.valueTone and tone(row.valueTone) or colors.text)
                if row.delta then right(tip, row.delta, cedge, cy, tone(row.tone or "dim")) end
                if row.bar then bar(tip, row, cx, cy + Theme.line(), layout.inner) end
            end
            cy = cy + unit.height
        end
        bottom = math.max(bottom, cy)
    end
    local foot = {}
    if model.folded and model.folded > 0 then foot[#foot + 1] = "Shift: " .. model.folded .. " more" end
    if layout.hidden and layout.hidden > 0 then
        foot[#foot + 1] = layout.hidden .. (layout.hidden == 1 and " more line" or " more lines") .. " than fit on screen"
    end
    if #foot > 0 then text(tip, Theme.fit(table.concat(foot, ", "), layout.width - PAD * 2), left, bottom, colors.faint) end
    return x, y
end

local function shift()
    return isKeyDown ~= nil and Keyboard ~= nil and (isKeyDown(Keyboard.KEY_LSHIFT) or isKeyDown(Keyboard.KEY_RSHIFT)) == true
end

-- The card for what a tooltip shows, made again at most every CACHE_MS or
-- when the item, the hands or Shift change.
local known = {}
-- What other mods add to the tooltip, under the card's own rows: what they drew,
-- drawn again as they drew it, and rows they wrote into its layout, but for a
-- row that says what the card already says, or the item's name.
function Card.withLines(model, found, item)
    if not model or not found then return model end
    local said = { [model.title] = true }
    for _, method in ipairs({ "getDisplayName", "getName" }) do
        local name = item and Catalog.call(item, method)
        if name then said[tostring(name)] = true end
    end
    for _, group in ipairs(model.groups) do
        for _, row in ipairs(group.rows) do said[tostring(row.label) .. "\0" .. tostring(row.text)] = true end
    end
    local rows = {}
    if found.drawing then rows[1] = { drawing = found.drawing } end
    for _, line in ipairs(found.lines or {}) do
        local key = line.label .. "\0" .. tostring(line.text)
        if not said[line.label] and not said[key] then
            said[key] = true
            if line.text then
                rows[#rows + 1] = { label = line.label, text = line.text, valueTone = line.valueColor }
            else
                rows[#rows + 1] = { plain = true, label = line.label, text = line.label, valueTone = line.labelColor }
            end
        end
    end
    if #rows > 0 then model.groups[#model.groups + 1] = { name = "From other mods", rows = rows } end
    return model
end

-- A group of bait rows without the "cooked" note, which the card's own "As bait" row says; nil when that was all of it. The
-- group a section gave is kept as it is (it is kept for the next read), so a changed one is a copy.
local function unsaid(group)
    local rows = {}
    for _, row in ipairs(group.rows) do
        if not (row.plain and row.text == Bait.COOKED) then rows[#rows + 1] = row end
    end
    if #rows == #group.rows then return group end
    if #rows == 0 then return nil end
    return { name = group.name, rows = rows, mode = group.mode, bait = group.bait }
end

-- What modules add (UI/Tooltip `section`), after the card's own rows: a model for an item the card has nothing to say
-- about is made when a section has something to say about it. The rows that go "below" the game's tooltip join the card when it
-- is drawn. A bait's fish (Tooltip/Bait) are the card's own when no section gives them (its group is marked `bait`), so they
-- show with Autopilot off, and once when a section does. Only the groups that join this card count as giving them: a
-- "replace" group is drawn instead of the card, and when it cannot be, this card is what is left to say them.
function Card.withSections(model, item, chr, ctx)
    local read = Sections.read(item, chr, ctx)
    local given = false
    for _, mode in ipairs({ read.card, read.below }) do
        for _, group in ipairs(mode) do given = given or group.bait == true end
    end
    local groups = {}
    local function take(group)
        if group and group.bait then group = unsaid(group) end
        if group then groups[#groups + 1] = group end
    end
    for _, group in ipairs(read.card) do take(group) end
    for _, group in ipairs(read.below) do take(group) end
    -- Bait.rows is nil for anything but a bait (a lookup kept per item type), so other items cost nothing more here.
    local own = not given and Safe.read(function() return Bait.rows(chr, item) end, nil) or nil
    if own then take(Sections.group({ rows = own, bait = true }, Catalog.text("Tooltip_fishing_bait", "Bait"), "card")) end
    if #groups == 0 then return model end
    if not model then
        model = { title = Stats.title(item, chr), summary = {}, notes = {}, groups = {}, folded = 0, compared = false }
    end
    for _, group in ipairs(groups) do model.groups[#model.groups + 1] = group end
    return model
end

function Card.model(item, playerIndex, stackWeight, standalone, lines)
    local chr = getSpecificPlayer(playerIndex)
    if not chr then return nil end
    local all, now = shift(), Clock.wallMs()
    local primary, secondary = chr:getPrimaryHandItem(), chr:getSecondaryHandItem()
    if known.item == item and known.player == playerIndex and known.all == all and known.primary == primary
        and known.secondary == secondary and known.stack == stackWeight and known.standalone == standalone and known.lines == lines
        and known.sections == Sections.signature() and now >= known.stamp and now - known.stamp < Card.CACHE_MS then
        return known.model, known.layout
    end
    -- Kept before it is made, so an item the card cannot read fails once a
    -- half second rather than every frame.
    known = { item = item, player = playerIndex, all = all, primary = primary, secondary = secondary, stack = stackWeight,
        standalone = standalone, lines = lines, sections = Sections.signature(), stamp = now }
    local model = Stats.card(item, chr, { all = all, stackWeight = stackWeight, standalone = standalone })
    model = Card.withSections(model, item, chr, { all = all, standalone = standalone, stackWeight = stackWeight, playerIndex = playerIndex })
    model = Card.withLines(model, lines, item)
    known.model = model
    known.layout = model and Card.layout(model, getCore():getScreenHeight() - Card.GAP * 2, getCore():getScreenWidth() - Card.GAP * 2) or nil
    return known.model, known.layout
end

local function interrupted()
    return ISContextMenu and ISContextMenu.instance and ISContextMenu.instance.visibleCheck
end

-- A tooltip the card is drawn on: an item's, with no right-click menu in front of it.
local function cardFor(tip, playerIndex)
    if tip.contextMenu or not tip.item or not tip:isVisible() then return nil end
    local chr = getSpecificPlayer(playerIndex)
    if not chosen("enabled", chr) then return nil end
    if interrupted() then return nil end
    if not instanceof(tip.item, "InventoryItem") then return nil end
    -- The pane hands the game's tooltip the weight of the stack under the pointer.
    local native = tip.tooltip
    local stack = native and native.getWeightOfStack and native:getWeightOfStack() or nil
    return Card.model(tip.item, playerIndex, stack, chosen("only", chr), (tip.secondNature or {}).lines)
end

-- True once the card is drawn.
function Card.show(tip, playerIndex)
    local model, layout = cardFor(tip, playerIndex)
    if not model then return false end
    Card.draw(tip, model, layout)
    return true
end

-- What the sections say about the item under this tooltip, by mode (Tooltip/Sections), whether or not the item card is on: nil where
-- there is no item tooltip to speak for (a menu's, a menu in front of it).
function Card.read(tip, playerIndex)
    if tip.contextMenu or not tip.item or not tip:isVisible() or interrupted() or not instanceof(tip.item, "InventoryItem") then return nil end
    local chr = getSpecificPlayer(playerIndex)
    if not chr then return nil end
    local native = tip.tooltip
    local stack = native and native.getWeightOfStack and native:getWeightOfStack() or nil
    local all = isKeyDown ~= nil and Keyboard ~= nil and (isKeyDown(Keyboard.KEY_LSHIFT) or isKeyDown(Keyboard.KEY_RSHIFT)) == true
    return Sections.read(tip.item, chr, { all = all, standalone = chosen("only", chr), stackWeight = stack, playerIndex = playerIndex })
end

local shown = {}

-- A card of its own for some groups (a section's "replace" or "below" rows), drawn where the card goes (`prefer` as
-- Card.place has it). True once drawn.
function Card.showGroups(tip, playerIndex, groups, prefer)
    if not groups or #groups == 0 then return false end
    if shown.groups ~= groups then
        local chr = getSpecificPlayer(playerIndex)
        local model = { title = Stats.title(tip.item, chr), summary = {}, notes = {}, groups = groups, folded = 0, compared = false }
        shown = { groups = groups, model = model,
            layout = Card.layout(model, getCore():getScreenHeight() - Card.GAP * 2, getCore():getScreenWidth() - Card.GAP * 2) }
    end
    Card.draw(tip, shown.model, shown.layout, prefer)
    return true
end

-- Every line the game's tooltip has for this item is on the card, but for what the
-- Lua API cannot read: a durability component's material and hit points, outside debug.
function Card.covers(item)
    return Catalog.call(item, "getDurabilityComponent") == nil or F.durabilityHitPoints(item) ~= nil
end

-- Whether the card stands in for the game's tooltip on this one: the player wants
-- only the card, it is drawn here, and it has every line the tooltip would.
function Card.replaces(tip, playerIndex)
    if not chosen("only", getSpecificPlayer(playerIndex)) or not tip.item or not Card.covers(tip.item) then return false end
    return cardFor(tip, playerIndex) ~= nil
end

-- Whether to read other mods' lines for this tooltip: only where the card may stand in for it.
function Card.mayReplace(tip, playerIndex)
    local chr = getSpecificPlayer(playerIndex)
    if not chosen("only", chr) or not chosen("enabled", chr) then return false end
    if tip.contextMenu or not tip.item or not instanceof(tip.item, "InventoryItem") then return false end
    if interrupted() then return false end
    return Card.covers(tip.item)
end

function Card.forget() known, shown = {}, {}; Sections.forget() end

-- Which guns, magazines, rounds and parts go together is read once, as the
-- game starts, rather than on the first hover.
function Card.install()
    Hooks.on("core", "OnGameStart", function() require("SecondNature/Core/UI/Tooltip/Links").build() end, "tooltip.links")
end

return Card
