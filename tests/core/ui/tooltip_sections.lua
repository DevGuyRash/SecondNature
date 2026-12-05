-- Sections: what a module adds to the item card, as data. Expected values are worked by hand from the contract in
-- Tooltip/Sections and from Card's layout (a character is 6 wide and a line 10 high, the card at least 220 wide with an
-- 8-pixel padding, so its inner width is 204). The rows of Autopilot's food tooltip (spans, a line, a bar of shares, a
-- progress bar, cells and a gap: SecondNature/Autopilot/FoodHover.lua `drawRows`) are written as section data and drawn.
local S = (loadTest and loadTest("core/support.lua")) or assert(loadfile("tests/core/support.lua"))()
local T = S.load("core/ui/tooltip_support.lua")
local eq, check = S.eq, S.check
next = nil -- Kahlua has none

S.game()
local P = "SecondNature/Core/UI/Tooltip/"
local RED, GREEN, BLUE = { r = 1, g = 0, b = 0, a = 1 }, { r = 0, g = 1, b = 0, a = 1 }, { r = 0, g = 0, b = 1, a = 1 }
local WHITE = { r = 1, g = 1, b = 1, a = 1 }
local theme = T.theme { colors = { text = WHITE, dim = { r = 0.5, g = 0.5, b = 0.5, a = 1 }, good = GREEN, bad = RED, accent = BLUE,
    warn = { r = 1, g = 1, b = 0, a = 1 }, line = { r = 0.2, g = 0.2, b = 0.2, a = 0.5 }, faint = { r = 0.3, g = 0.3, b = 0.3, a = 1 } } }
theme.accent = function(id) if id == "route" then return { r = 0.1, g = 0.2, b = 0.9, a = 1 } end end

local f
function getTimestampMs() return f.now end
function getCore() return { getScreenWidth = function() return 1000 end, getScreenHeight = function() return 800 end } end
function getSpecificPlayer(index) return f.players[index] end
function instanceof(object, class) return type(object) == "table" and object.class == class end
package.loaded["ISUI/ISToolTipInv"] = true
ISToolTipInv = { render = function() end }
Keyboard = { KEY_LSHIFT = 42, KEY_RSHIFT = 54 }
function isKeyDown() return false end

local Log = S.fresh("SecondNature/Core/Runtime/Log")
S.fresh("SecondNature/Core/Runtime/Hooks")
-- The card's other readers are not under test: the base card is whatever the test hands it.
package.loaded[P .. "Stats"] = { card = function() return f.base and f.base() or nil end, title = function(item) return "Title of " .. item.name end }
package.loaded[P .. "Catalog"] = { call = function(item, method) return item[method] end }
package.loaded[P .. "Formulas"] = {}
package.loaded[P .. "Lines"] = { active = function() return false end, read = function() return { lines = {} } end, replay = function() end }
local Sections = S.fresh(P .. "Sections")
local Card = S.fresh(P .. "Card")
local Tooltip = S.fresh("SecondNature/Core/UI/Tooltip")

local function reset()
    f = { now = 100000, players = { [0] = { getPrimaryHandItem = function() end, getSecondaryHandItem = function() end } } }
    for _, id in ipairs({ "a", "b", "c", "d" }) do Tooltip.removeSection("mod", id) end
    Card.forget()
end
local passed = 0
local function test(name, run) reset(); run(); passed = passed + 1; S.pass(name) end

test("a label row keeps its fields, clamps its bar and writes its numbers as text", function()
    local row = Sections.row({ label = "Hunger", text = -12, tone = "good", delta = "+3", deltaTone = "bad", wrap = true,
        bar = { value = 2, tone = "warn", other = -1 } })
    eq(row.label, "Hunger", "label")
    eq(row.text, "-12", "a number is written as text")
    eq(row.valueTone, "good", "the value's tone")
    eq(row.delta, "+3", "delta")
    eq(row.tone, "bad", "the delta's tone")
    eq(row.wrap, true, "wrap")
    eq(row.bar.value, 1, "a bar's value is held to 0..1")
    eq(row.bar.other, 0, "so is the other mark")
    eq(row.bar.tone, "warn", "bar tone")
    local plain = Sections.row({ label = "Weight" })
    eq(plain.text, "", "a row without text has an empty value")
    local list = Sections.row({ label = "Fits", items = { { text = "Rifle", tone = "good" }, { text = 7 }, {}, "x" } })
    eq(#list.items, 2, "list entries without text are left out")
    eq(list.items[2].text, "7", "an entry's text is text")
    eq(list.items[1].tone, "good", "entry tone")
end)

test("spans, notes, bars, segments, cells and gaps become the card's rows; what is not a row is left out", function()
    local spans = Sections.row({ spans = { { text = "Eating it all: ", tone = "dim" }, { text = "+600 kcal" }, { notext = 1 }, "x" } })
    check(spans.plain and spans.spans, "a line of words")
    eq(#spans.spans, 2, "a span without text is left out")
    eq(spans.spans[1][1], "Eating it all: ", "span text first, as Theme.layoutSpans reads it")
    eq(spans.spans[1][2], theme.colors.dim, "the span's tone as the palette's colour")
    eq(spans.spans[2][2], theme.colors.text, "no tone: the text colour")
    eq(spans.text, "Eating it all: +600 kcal", "the line's text is the words joined")
    eq(Sections.row({ spans = {} }), nil, "no words, no row")
    local explicit = Sections.row({ spans = { { text = "x", tone = RED } } })
    eq(explicit.spans[1][2], RED, "a colour given as a table is used as it is")
    local accent = Sections.row({ spans = { { text = "x", tone = "route" } } })
    eq(accent.spans[1][2].b, 0.9, "an accent id of the palette")
    local note = Sections.row({ note = "Weight stays steady.", tone = "good" })
    check(note.plain and note.text == "Weight stays steady." and note.valueTone == "good", "a note is a line of its own in one tone")
    local meter = Sections.row({ bar = { value = 0.25, tone = "warn", height = 4 } })
    eq(meter.meter.value, 0.25, "a bar alone")
    eq(meter.meter.height, 4, "with its own height")
    local seg = Sections.row({ segments = { { share = 0.5, tone = "accent" }, { share = 2 }, { share = -1, tone = "bad" }, 7 }, height = 100 })
    eq(#seg.meter.parts, 3, "a part that is not a table is left out")
    eq(seg.meter.parts[2].share, 1, "a share is held to 0..1")
    eq(seg.meter.parts[3].share, 0, "and not below it")
    eq(seg.meter.height, 20, "a bar is at most 20 high")
    local cells = Sections.row({ cells = { { text = "Carbs 40%", tone = "text", swatch = BLUE }, { text = "Fat" }, { swatch = RED } } })
    eq(#cells.cells, 2, "a cell without text is left out")
    eq(cells.cells[1].swatch, BLUE, "swatch")
    eq(Sections.row({ gap = 99 }).gap, 40, "a gap is at most 40")
    eq(Sections.row({ gap = -3 }).gap, 0, "and not below nothing")
    eq(Sections.row({ gap = "wide" }), nil, "a gap that is not a number is no row")
    eq(Sections.row("text"), nil, "a string is no row")
    eq(Sections.row({}), nil, "an empty table is no row")
end)

test("a section's result is a titled group, or bare rows; nothing to say is nothing", function()
    local group = Sections.group({ title = "Food", rows = { { label = "A", text = "1" }, "no", { note = "n" } } })
    eq(group.name, "Food", "the title")
    eq(#group.rows, 2, "only the rows")
    local bare = Sections.group({ { label = "A", text = "1" } }, "Fallback")
    eq(bare.name, "Fallback", "bare rows take the title the section was registered with")
    eq(Sections.group({ { label = "A", text = "1" } }).name, "", "no title at all: none")
    eq(Sections.group({ title = "T", rows = { "no" } }), nil, "rows that are not rows leave nothing")
    eq(Sections.group(nil), nil, "nil is nothing to say")
    eq(Sections.group("text"), nil, "text is nothing to say")
    local many = {}
    for i = 1, 100 do many[i] = { note = "line " .. i } end
    eq(#Sections.group(many).rows, Sections.MAX_ROWS, "a section is held to its row limit")
end)

test("sections come in order, a section registered again replaces itself, and the card is told when they change", function()
    local item = { name = "Apple" }
    local function names()
        local out = {}
        for _, group in ipairs(Sections.groups(item, f.players[0], {})) do out[#out + 1] = group.name end
        return table.concat(out, ",")
    end
    local v0 = Sections.version
    check(Tooltip.section("mod", "a", function() return { title = "A", { note = "a" } } end), "registered")
    Tooltip.section("mod", "b", function() return { title = "B", { note = "b" } } end, { order = 50 })
    Tooltip.section("mod", "c", function() return { title = "C", { note = "c" } } end)
    eq(names(), "B,A,C", "the lower order first, equals in the order registered")
    check(Sections.version > v0, "registering changes the version")
    Tooltip.section("mod", "a", function() return { title = "A2", { note = "a" } } end)
    eq(names(), "B,A2,C", "the same id replaces the section where it stood")
    local v1 = Sections.version
    check(Tooltip.removeSection("mod", "b"), "removed")
    eq(names(), "A2,C", "gone")
    check(Sections.version > v1, "removing changes the version")
    check(not Tooltip.removeSection("mod", "b"), "removing what is not there says so")
    check(not Tooltip.section("mod", "d", "not a function"), "a section is a function")
    eq(Sections.count(), 2, "only the two left")
end)

test("a section that fails is logged once and left out; the others still show", function()
    local item = { name = "Apple" }
    Log.module("mod") -- the module that registered it has a log of its own
    Tooltip.section("mod", "a", function() error("this section is broken") end)
    Tooltip.section("mod", "b", function() return { { note = "fine" } } end)
    for _ = 1, 3 do
        local groups = Sections.groups(item, f.players[0], {})
        eq(#groups, 1, "the other section is there")
        eq(groups[1].rows[1].text, "fine", "with its row")
    end
    local lines = Log.module("mod"):recent(100, "mod.tooltip.section.a")
    local faults = 0
    for _, line in ipairs(lines) do if line:find(" guard.fault ", 1, true) then faults = faults + 1 end end
    eq(faults, 1, "the same failure is logged once")
end)

test("a section says where its rows go, per item: on the card, below the tooltip, or in place of it", function()
    local item = { name = "Apple" }
    local ctx = { standalone = true }
    local mode = "card"
    Tooltip.section("mod", "a", function() return { mode = mode, { note = "a" } } end)
    Tooltip.section("mod", "b", function() return { { note = "b" } } end, { mode = "below" })
    Tooltip.section("mod", "c", function() return { mode = "replace", { note = "c" } } end, { mode = "below" })
    Tooltip.section("mod", "d", function() return { mode = "nonsense", { note = "d" } } end)
    local function counts(read) return #read.card .. "," .. #read.below .. "," .. #read.replace end
    local read = Sections.read(item, f.players[0], ctx)
    eq(counts(read), "2,1,1", "a and d on the card (an unknown mode is the card), b below by its registration, c replaces by its own result")
    mode = "below"
    f.now = f.now + 500
    eq(counts(Sections.read(item, f.players[0], ctx)), "1,2,1", "the result is asked per item: a now goes below")
    -- The read is kept for half a second for the same item and card state, and the card's choice does not change what is asked.
    f.now = f.now + 10
    check(Sections.read(item, f.players[0], ctx) == Sections.read(item, f.players[0], ctx), "kept")
end)

test("a switched-off module's sections are not asked, and what a card kept is out of date", function()
    local Hooks = require "SecondNature/Core/Runtime/Hooks"
    local asked = 0
    Tooltip.section("mod", "a", function() asked = asked + 1; return { { note = "a" } } end)
    local before = Sections.signature()
    eq(#Sections.groups({ name = "x" }, f.players[0], {}), 1, "asked while on")
    Hooks.off("mod")
    check(Sections.signature() ~= before, "the switch changes what a kept card must match")
    eq(#Sections.groups({ name = "x" }, f.players[0], {}), 0, "off: nothing")
    eq(asked, 1, "and the section was not asked")
    Hooks.enable("mod")
    eq(Sections.signature(), before, "on again: the same")
end)

test("a section gets the item, the character and what the card is made for", function()
    local seen
    Tooltip.section("mod", "a", function(item, character, ctx)
        seen = { item = item, character = character, ctx = ctx }
        return { { note = "x" } }
    end)
    local item = { class = "InventoryItem", name = "Apple" }
    local model = Card.model(item, 0, 2.5, true, nil)
    eq(seen.item, item, "the item")
    eq(seen.character, f.players[0], "the character of the player the card is for")
    eq(seen.ctx.playerIndex, 0, "the player's number")
    eq(seen.ctx.stackWeight, 2.5, "the stack under the pointer")
    eq(seen.ctx.standalone, true, "whether the card stands in for the tooltip")
    eq(seen.ctx.all, false, "whether Shift is held")
    eq(model.title, "Title of Apple", "an item the card has nothing to say about gets a card from the section, named as the card names it")
    eq(#model.groups, 1, "the section's group")
    eq(model.groups[1].rows[1].text, "x", "its row")
end)

test("sections go after the card's own groups and before what other mods drew; the card is made again when they change", function()
    f.base = function() return { title = "Apple", summary = {}, notes = {}, folded = 0, groups = { { name = "Eating", rows = { { label = "Hunger", text = "-16" } } } } } end
    Tooltip.section("mod", "a", function() return { title = "Mine", { label = "Mood", text = "+2" } } end)
    local item = { class = "InventoryItem", name = "Apple", getDisplayName = "Apple" }
    local lines = { lines = { { label = "Theirs", text = "7" } } }
    local model = Card.model(item, 0, nil, true, lines)
    local order = {}
    for _, group in ipairs(model.groups) do order[#order + 1] = group.name end
    eq(table.concat(order, ","), "Eating,Mine,From other mods", "the card's groups, the section, then other mods' lines")
    -- Within the half second the card is kept, but a new section is a change.
    local again = Card.model(item, 0, nil, true, lines)
    eq(again, model, "kept while nothing changes")
    Tooltip.section("mod", "b", function() return { title = "More", { label = "Calm", text = "+1" } } end)
    local changed = Card.model(item, 0, nil, true, lines)
    check(changed ~= model and #changed.groups == 4, "made again with the new section")
    -- An item no section and no stat has anything for gets no card.
    f.base = nil
    Tooltip.removeSection("mod", "a")
    Tooltip.removeSection("mod", "b")
    eq(Card.model({ class = "InventoryItem", name = "Rag" }, 0, nil, true, nil), nil, "nothing to say, no card")
end)

test("the rows of the food tooltip, as section data, are laid out and drawn as the food tooltip draws them", function()
    local hues = { carbs = BLUE, fat = GREEN, protein = RED }
    Tooltip.section("mod", "a", function()
        return { rows = {
            { spans = { { text = "Eating it all: ", tone = "dim" }, { text = "+600 kcal", tone = "good" } } },
            { note = "Weight stays steady.", tone = "dim" },
            { segments = { { share = 0.5, tone = hues.carbs }, { share = 0.25, tone = hues.fat }, { share = 0.25, tone = hues.protein } } },
            { cells = { { text = "Carbs 50 g", tone = "text", swatch = hues.carbs }, { text = "Fat 20 g", tone = "text", swatch = hues.fat } } },
            { bar = { value = 0.5, tone = RED, height = 4 } },
            { gap = 2 },
            { label = "Hunger", text = "-12", tone = "good" },
        } }
    end)
    local item = { class = "InventoryItem", name = "Apple" }
    local model, layout = Card.model(item, 0, nil, true, nil)
    eq(layout.inner, 204, "the card is 220 wide with 8 of padding either side")
    -- Heights (a line is 10): the words' line 10, the note 10, the segmented bar 6 + 4, the cells 10, the progress bar 4 + 4,
    -- the gap 2, a label row 10. The title takes one line.
    local units = layout.columns[1]
    local heights = {}
    for _, unit in ipairs(units) do heights[#heights + 1] = unit.height end
    eq(table.concat(heights, ","), "10,10,10,10,8,2,10", "unit heights, in order (no group name: no header line)")
    eq(layout.height, 8 * 2 + 10 + (10 + 10 + 10 + 10 + 8 + 2 + 10), "the card's height: padding, the title line and every unit")
    -- Drawn on a panel.
    local drawn = { rects = {}, texts = {} }
    local tip = { backgroundColor = { r = 0, g = 0, b = 0, a = 1 }, borderColor = { r = 1, g = 1, b = 1, a = 1 }, width = 0, height = 0 }
    function tip:getAbsoluteX() return 100 end
    function tip:getAbsoluteY() return 100 end
    function tip:drawRect(x, y, w, h, a, r, g, b) drawn.rects[#drawn.rects + 1] = { x = x, y = y, w = w, h = h, a = a, r = r, g = g, b = b } end
    function tip:drawRectBorder() end
    function tip:drawText(text, x, y, r, g, b) drawn.texts[#drawn.texts + 1] = { text = text, x = x, y = y, r = r, g = g, b = b } end
    function tip:drawTextRight() end
    local x, y = Card.draw(tip, model, layout)
    local left, top = x + 8, y + 8 + 10
    local function text(word) for _, t in ipairs(drawn.texts) do if t.text == word then return t end end end
    local function rect(wanted)
        for _, r in ipairs(drawn.rects) do if r.x == wanted.x and r.y == wanted.y and r.w == wanted.w and r.h == wanted.h then return r end end
    end
    -- The coloured words: one at a time, each in its colour, the second after the first and its space.
    local eating = text("Eating")
    check(eating and eating.x == left and eating.y == top and eating.g == 0.5, "the first word, dim, at the start of the line")
    local kcal = text("kcal")
    check(kcal and kcal.y == top and kcal.g == 1 and kcal.r == 0, "the last word on the same line, good")
    -- The note, one line under.
    local note = text("Weight stays steady.")
    check(note and note.y == top + 10 and note.x == left, "the note on its own line, flush left")
    -- The bar of shares: the track, then the parts side by side (204 * share, rounded), each in its colour.
    local barY = top + 20 + 2
    check(rect({ x = left, y = barY, w = 204, h = 6 }), "the track, 6 high")
    check(rect({ x = left, y = barY, w = 102, h = 6 }).b == 1, "half of it in the first colour")
    check(rect({ x = left + 102, y = barY, w = 51, h = 6 }).g == 1, "a quarter after it in the second")
    check(rect({ x = left + 153, y = barY, w = 51, h = 6 }).r == 1, "the last quarter in the third")
    -- The cells: a 6-pixel swatch at the line's middle, the word 10 after it; the next after 10 + the word + the line - 6.
    local cellY = top + 30
    check(rect({ x = left, y = cellY + 5 - 3, w = 6, h = 6 }).b == 1, "the first swatch")
    check(text("Carbs 50 g").x == left + 10, "its word")
    local next = left + 10 + 10 * 6 + 10 - 6
    check(rect({ x = next, y = cellY + 5 - 3, w = 6, h = 6 }).g == 1, "the second swatch after the first word")
    eq(text("Fat 20 g").x, next + 10, "its word")
    -- The progress bar: half of 204.
    local progressY = top + 40 + 2
    check(rect({ x = left, y = progressY, w = 102, h = 4 }).r == 1, "half filled, 4 high, in its colour")
    -- After the gap, the label row at its place.
    local hunger = text("Hunger")
    eq(hunger.y, top + 40 + 8 + 2, "the row after the bar and the gap")
end)

test("a card too tall for the screen deals the rows into columns without losing a section row", function()
    local rows = {}
    for i = 1, 40 do rows[i] = { note = "line " .. i } end
    Tooltip.section("mod", "a", function() return { title = "Long", rows = rows } end)
    local model = Card.model({ class = "InventoryItem", name = "Pile" }, 0, nil, true, nil)
    local layout = Card.layout(model, 200, 1000)
    local shown = 0
    for _, column in ipairs(layout.columns) do
        for _, unit in ipairs(column) do if unit.line then shown = shown + 1 end end
    end
    eq(shown + layout.hidden, 40, "every line is shown or counted as hidden")
    check(#layout.columns > 1, "in further columns")
end)

S.pass(passed .. " tooltip section cases")
