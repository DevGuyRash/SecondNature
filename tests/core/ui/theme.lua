-- UI/Theme: the palette, size and contrast switching, the bounded text caches, fit and wrap, spans, translated text and
-- icons. Expected values are worked by hand or come from the modules' own tables (the Map module's high contrast, the
-- WCAG contrast ratio), never from the code under test.
local S = loadTest and loadTest("core/support.lua") or dofile("tests/core/support.lua")
local D = S.load("core/ui/doubles.lua")
local check, eq = S.check, S.eq
local Theme = S.fresh "SecondNature/Core/UI/Theme"

local function near(a, b, message) check(math.abs(a - b) < 1e-6, (message or "values differ") .. ": " .. a .. " vs " .. b) end

-- The palette -------------------------------------------------------------------------------------------------------------
for _, name in ipairs({ "window", "raised", "hover", "pick", "line", "border", "text", "dim", "faint", "accent", "good", "warn", "bad", "info" }) do
    local c = Theme.colors[name]
    check(c and type(c.r) == "number" and type(c.g) == "number" and type(c.b) == "number" and type(c.a) == "number", name .. " is a colour")
end
check(Theme.accent("tier") and Theme.accent("route"), "the two accents whose meaning belongs to no one module")
check(Theme.colors.tier == nil and Theme.colors.route == nil, "module-specific colours are not in the shared set")
check(Theme.levels.error == Theme.colors.bad and Theme.levels.noise == Theme.colors.dim, "levels use the palette's own tables")
eq(Theme.activity.attack.rank, 6, "Defense's activity ranks: attack is the loudest")
eq(Theme.activity.idle.shape, "mark", "Defense's idle is a mark")
-- A module registers its own colour once, and again in place.
local job = Theme.setAccent("carpentry", { r = 0.76, g = 0.56, b = 0.34, a = 1 })
eq(Theme.accent("carpentry"), job, "registered accent is found")
local same = Theme.setAccent("carpentry", { r = 0.1, g = 0.2, b = 0.3 })
eq(same, job, "registering again changes the colour in place")
near(job.g, 0.2, "new value")
eq(Theme.setAccent(5, {}), nil, "a bad id is refused, not thrown")

-- WCAG relative luminance and contrast ratio, from the specification.
local function luminance(c)
    local function lin(v) return v <= 0.03928 and v / 12.92 or ((v + 0.055) / 1.055) ^ 2.4 end
    return 0.2126 * lin(c.r) + 0.7152 * lin(c.g) + 0.0722 * lin(c.b)
end
local function ratio(a, b)
    local la, lb = luminance(a), luminance(b)
    if la < lb then la, lb = lb, la end
    return (la + 0.05) / (lb + 0.05)
end
Theme.apply("normal", "normal")
for _, name in ipairs({ "text", "dim", "faint", "accent", "good", "warn", "bad", "info" }) do
    check(ratio(Theme.colors[name], Theme.colors.window) >= 4.5, "normal contrast: " .. name .. " is readable on the window (" .. ratio(Theme.colors[name], Theme.colors.window) .. ")")
end
local text = Theme.colors.text
Theme.apply("normal", "high")
eq(Theme.colors.text, text, "contrast changes colours in place: a panel holding one sees it")
near(text.r, 1, "high contrast text is white (the Map module's high palette)")
near(Theme.colors.window.a, 0.99, "high contrast window is near opaque")
for _, name in ipairs({ "text", "dim", "faint", "accent", "good", "warn", "bad", "info" }) do
    check(ratio(Theme.colors[name], Theme.colors.window) >= 7, "high contrast: " .. name .. " reaches 7:1 on the window (" .. ratio(Theme.colors[name], Theme.colors.window) .. ")")
end
check(luminance(Theme.accent("tier")) > 0 and ratio(Theme.accent("tier"), Theme.colors.window) >= 7, "high contrast lifts the tier accent too")
eq(Theme.contrast(), "high", "the setting is readable")
Theme.apply("normal", "bogus")
eq(Theme.contrast(), "normal", "anything but high is normal")
near(text.r, 0.92, "back to normal in place")

-- Size: a font step up for the text; metrics are read from the game, again after a change.
Theme.apply("normal", "normal")
D.font(7, 16)
local m = Theme.metrics()
eq(m.small, UIFont.Small, "normal text is the Small font")
eq(m.smallH, 16, "its height is read from the game")
eq(m.medium, UIFont.Medium, "titles")
local version = Theme.version
Theme.apply("large", "normal")
check(Theme.version > version, "a change is visible to anything keyed on the version")
local big = Theme.metrics()
eq(big.small, UIFont.Medium, "large text is the next font up")
eq(big.smallH, 20, "Medium is four pixels taller than Small in the stand-in, as in the game's sizes")
eq(big.medium, UIFont.Large, "titles step up too")
eq(big.large, UIFont.Massive, "headlines step up too")
check(big.pad >= m.pad and big.row > m.row, "spacing follows the font")
eq(Theme.size(), "large", "readable")
eq(Theme.metrics(), big, "metrics are kept until the next change")
Theme.apply("normal", "normal")

-- Text: measures are kept, bounded ---------------------------------------------------------------------------------------------
Theme.forget()
D.measures = 0
eq(Theme.width("hello"), 35, "five characters at seven pixels")
eq(Theme.width("hello"), 35, "and again")
eq(D.measures, 1, "the second ask was kept: one call into the game")
eq(Theme.width("hello", UIFont.Medium), 40, "another font measures again (eight pixels a character)")
eq(Theme.width(nil), 0, "no text is no width, not an error")
for i = 1, Theme.KEPT_MAX + 50 do
    Theme.width("text " .. i)
    local w, f, wr = Theme.kept()
    check(w <= Theme.KEPT_MAX and f <= Theme.KEPT_MAX and wr <= Theme.KEPT_MAX, "measures stay bounded at " .. i .. ": " .. w)
end
eq(Theme.width("text 7"), 42, "after the store was let go and refilled the answers are still right")
for i = 1, Theme.KEPT_MAX + 50 do
    Theme.fit("a long sentence to cut " .. i, 40 + i % 7)
    Theme.wrap("a long sentence to cut " .. i, 40 + i % 7)
    local _, f, wr = Theme.kept()
    check(f <= Theme.KEPT_MAX and wr <= Theme.KEPT_MAX, "cuts and wraps stay bounded at " .. i)
end
Theme.forget()
local w, f, wr = Theme.kept()
eq(w + f + wr, 0, "forget lets everything go")

-- Fit ---------------------------------------------------------------------------------------------------------------------------
eq(Theme.fit("short", 100), "short", "text that fits is returned as it is")
eq(Theme.fit("a rather long title", 70), "a rathe...", "cut to the width: nine characters of text plus the dots would be 84; seven of ten fit")
eq(Theme.fit("anything", 20), "", "not even the dots fit: nothing is drawn")
eq(Theme.fit("anything", 21), "...", "exactly the dots")
eq(Theme.fit(nil, 50), "", "no text")
eq(Theme.fit(12345, 21), "...", "numbers are text")
local _, keptBefore = Theme.kept()
eq(Theme.fit("abc", 0 / 0), "", "a width that is not a number draws nothing and does not throw")
local _, keptAfter = Theme.kept()
eq(keptAfter, keptBefore, "and is not kept")
eq(Theme.fit("a\n b", 100), "a\n b", "text is cut, not rewritten")
-- A character is never cut in two: what is kept is a start of the text made of whole characters (the plain-Lua lane
-- sees é as two bytes, the game's Lua as one unit, so the check is the property, not one string).
do
    local e = "\195\169"
    local text = "a" .. e .. e .. "xxxxxxxx"
    local cut = Theme.fit(text, 7 * 7)
    check(cut:sub(-3) == "...", "cut with dots: " .. cut)
    local kept, prefix, whole = cut:sub(1, -4), "", { [""] = true }
    local characters = { "a", e, e, "x", "x", "x", "x", "x", "x", "x", "x" }
    for _, ch in ipairs(characters) do prefix = prefix .. ch; whole[prefix] = true end
    check(whole[kept], "the cut falls between characters, not inside one")
    check(#kept >= 3 and Theme.width(cut) <= 7 * 7, "and keeps what fits")
end

-- Wrap --------------------------------------------------------------------------------------------------------------------------
local function lines(text, width, font) return Theme.wrap(text, width, font) end
local got = lines("one two three four", 7 * 10)
eq(#got, 2, "two lines")
eq(got[1], "one two", "words stay whole") eq(got[2], "three four", "second line")
eq(#lines("", 100), 0, "no text is no lines")
eq(table.concat(lines("a\n\nb", 100), "|"), "a||b", "paragraphs keep their breaks, a blank line stays")
eq(table.concat(lines("a\n", 100), "|"), "a", "a trailing break is not a line")
-- A word wider than the line is broken between characters, losing nothing.
got = lines("short averyveryverylongaddress end", 7 * 8)
local joined = table.concat(got, "")
eq(joined, "shortaveryveryverylongaddressend", "no character lost across the breaks")
for _, l in ipairs(got) do check(Theme.width(l) <= 7 * 8, "every line fits: '" .. l .. "'") end
eq(Theme.wrap("same", 50), Theme.wrap("same", 50), "the answer is shared")
-- At the narrowest width every character still gets a line.
got = lines("abc", 1)
eq(#got, 3, "a width of one pixel gives one character a line")
-- Clamped to a number of lines, the last ends in dots.
got = Theme.lines("one two three four five six seven eight", 7 * 9, nil, 2)
eq(#got, 2, "clamped") eq(got[1], "one two", "first") check(got[2]:sub(-3) == "..." and Theme.width(got[2]) <= 7 * 9, "last one ends in dots and fits: " .. got[2])
eq(#Theme.lines("one two", 7 * 20, nil, 2), 1, "text that fits is not changed")

-- Text never leaves its box at the game's font sizes, normal and large -----------------------------------------------------------------
for _, size in ipairs({ { 5, 13 }, { 7, 16 }, { 10, 22 }, { 14, 30 } }) do
    for _, mode in ipairs({ "normal", "large" }) do
        D.font(size[1], size[2])
        Theme.forget()
        Theme.apply(mode, "normal")
        local font = Theme.metrics().small
        for _, width in ipairs({ 30, 77, 140, 333 }) do
            for _, t in ipairs({ "Carpentry and other things", "supercalifragilisticexpialidocious_address_12345", "x", "two  words", "kcal, 2,200 and more" }) do
                check(Theme.width(Theme.fit(t, width, font), font) <= width, "fit at " .. size[2] .. " " .. mode .. " width " .. width .. ": " .. t)
                for _, l in ipairs(Theme.wrap(t, width, font)) do
                    check(Theme.width(l, font) <= width or width < Theme.width("x", font), "wrap at " .. size[2] .. " " .. mode .. " width " .. width .. ": " .. l)
                end
            end
        end
    end
end
D.font(7, 16)
Theme.forget()
Theme.apply("normal", "normal")
S.pass("theme: palette, contrast, size, bounded caches, fit and wrap at every font size")

-- Spans ---------------------------------------------------------------------------------------------------------------------------
-- "in 8d" in two colours measures as the text "in 8d" (five characters): spans do not add gaps.
eq(Theme.spansWidth({ { "in " }, { "8d" } }), 5 * 7, "spans measure as the joined text")
local function flat(layout, charW)
    local out = {}
    for _, line in ipairs(layout) do
        local text, at = "", 0
        for _, word in ipairs(line) do
            text = text .. string.rep(" ", (word.x - at) / charW) .. word.text
            at = word.x + #word.text * charW
        end
        out[#out + 1] = text
    end
    return table.concat(out, "|")
end
eq(flat(Theme.wrapSpans({ { "abc de" }, { "." } }, 6 * 7), 7), "abc|de.", "a word and its full stop wrap together")
eq(flat(Theme.wrapSpans({ { "2,200 kcal" }, { "," }, { " ok" } }, 100 * 7), 7), "2,200 kcal, ok", "punctuation sticks to the word before it")
local spans = { { "alpha beta gamma delta" } }
eq(Theme.wrapSpans(spans, 11 * 7), Theme.wrapSpans(spans, 11 * 7), "a layout is kept on its span list")
eq(Theme.joinSpans({ { "a" }, { "b" }, { 3 } }), "ab3", "joined text")
-- A word wider than a line is broken in the spans too, and each line stays inside.
for _, line in ipairs(Theme.wrapSpans({ { "averyveryverylongaddress" } }, 6 * 7)) do
    local last = line[#line]
    check(last.x + #last.text * 7 <= 6 * 7, "broken span lines fit: " .. last.text)
end
local c = { r = 1, g = 0.5, b = 0 }
eq(Theme.rich({ { { "hot", c } } }), " <RGB:1.00,0.50,0.00> hot", "a span carries its colour tag, as ISRichTextPanel reads it")
local rich = Theme.rich({ "plain", false, { { "a ", c }, { "b" } } })
check(rich:find("<LINE>", 1, true), "lines are joined with <LINE>")
check(rich:find("<SPACE>", 1, true), "a space at a colour change is kept")
check(rich:find("^ <RGB:0%.92,0%.92,0%.90> plain"), "a plain line is in the text colour")
local joinedRich = Theme.rich({ { { "heat", c }, { ", timer" } } })
check(joinedRich:find("heat, <SPACE> ", 1, true) and not joinedRich:find("heat <SPACE>", 1, true), "opening punctuation joins the span before it: " .. joinedRich)

-- Translated text -----------------------------------------------------------------------------------------------------------------
D.texts.UI_SecondNature_hello = "Hello %1, you have %2"
local originalLookup = getTextOrNull
getTextOrNull = function(key, first, second)
    eq(first, "Ann", "the presence probe formats the text too")
    eq(second, 3)
    return D.texts[key]
end
eq(Theme.t("hello", "Ann", 3), "Hello Ann, you have 3", "UI_SecondNature_<id> with the game's arguments")
getTextOrNull = originalLookup
eq(Theme.t("menuWorking"), "Working...", "the core's own strings have an English default until a translation file exists")
D.texts.UI_SecondNature_menuWorking = "Moment..."
eq(Theme.t("menuWorking"), "Moment...", "a translation wins over the default")
eq(Theme.t("nope"), "UI_SecondNature_nope", "an id with neither is the key, as the game shows a missing one")

-- Icons -------------------------------------------------------------------------------------------------------------------------
D.files["media/ui/SecondNature/Foo.png"] = true
D.missing["media/ui/Perks/Foo.png"], D.missing["media/ui/Perks/Bar.png"] = true, true
eq(Theme.icon("Foo").name, "media/ui/SecondNature/Foo.png", "shipped art first")
eq(Theme.icon("Bar"), nil, "nothing found is nil, not an error")
Theme.setStock("Bar", "FavoriteStar")
eq(Theme.icon("Bar").name, "FavoriteStar", "else the stock fallback the module that ships the art named")
local real = getTexture
local asked = {}
function getTexture(name) asked[#asked + 1] = name; return real(name) end
D.missing["media/ui/Perks/Baz.png"] = true
eq(Theme.icon("Baz"), nil, "an unmounted file gives nothing")
for _, name in ipairs(asked) do check(name ~= "media/ui/SecondNature/Baz.png", "an unmounted path never reaches the engine's texture miss cache") end
function getTexture(name) return { getName = function() return "EngineErrorTexture" end } end
eq(Theme.game("Item_Pan"), nil, "the engine's error texture is a miss")
getTexture = real
eq(Theme.game("Item_Pan").name, "Item_Pan", "a texture the game ships, by its own name")
eq(Theme.icon(nil), nil, "no name, no icon")

-- Time left as colour ---------------------------------------------------------------------------------------------------------------
local green, red = Theme.timeLeft(1), Theme.timeLeft(0)
near(green.g, 0.82, "full is green") near(red.r, 0.62, "empty is dark red")
near(Theme.timeLeft(0.125).r, 0.76, "halfway between the first two stops: (0.62 + 0.90) / 2")
near(Theme.timeLeft(-5).r, 0.62, "below empty is empty") near(Theme.timeLeft("x").r, 0.62, "not a number is empty")
S.pass("theme: spans, rich text, translation, icons, time colours")

-- A name with no art is asked of the engine once, not every frame (a row asks for its icon each time it draws).
do
    local real2 = getTexture
    local asked2, fileAsks = 0, 0
    function getTexture(name) asked2 = asked2 + 1; return real2(name) end
    local realExists = fileExists
    function fileExists(path) fileAsks = fileAsks + 1; return realExists(path) end
    D.missing["media/ui/Perks/Nothing.png"] = true
    for _ = 1, 50 do eq(Theme.icon("Nothing"), nil, "no art") end
    check(asked2 <= 2 and fileAsks <= 1, "50 frames of a missing icon cost " .. asked2 .. " texture lookups and " .. fileAsks .. " file checks")
    D.files["media/ui/SecondNature/Later.png"] = true
    eq(Theme.icon("Later").name, "media/ui/SecondNature/Later.png", "found art is kept")
    local before = asked2
    for _ = 1, 50 do Theme.icon("Later") end
    eq(asked2, before, "and not asked for again")
    Theme.forget()
    Theme.icon("Nothing")
    check(asked2 > before, "forget lets the kept icons go")
    getTexture, fileExists = real2, realExists
end

-- A character of its own in the game's Lua stays one: the degree sign is UTF-16 unit 176 there (and two bytes in plain Lua),
-- so "A" and the sign are two characters and a one-character width puts them on two lines in both.
do
    local deg = "\194\176"
    D.font(7, 16); Theme.forget()
    local lines2 = Theme.wrap("A" .. deg, 7)
    eq(#lines2, 2, "one character to a line")
    eq(lines2[1], "A", "the first") eq(lines2[2], deg, "and the sign whole")
    local parts = Theme.pieces("A" .. deg .. "B", 7, Theme.metrics().small)
    eq(#parts, 3, "pieces of a word never join a sign to its letter")
    -- A cut falls after a whole character too.
    eq(Theme.fit("A" .. deg .. "BBBBBBBB", 7 * 4), "A...", "a cut before the sign is clean: room for one character and the dots")
end

-- Span layouts kept on a list are bounded.
do
    local spans2 = { { "alpha beta gamma delta epsilon" } }
    for w = 40, 400, 20 do Theme.wrapSpans(spans2, w) end
    local n = 0
    for k in pairs(spans2.__layout) do if k ~= "count" then n = n + 1 end end
    check(n <= 4, "a list dragged through many widths keeps a few layouts, not one per width: " .. n)
    local again = Theme.wrapSpans(spans2, 400)
    eq(Theme.wrapSpans(spans2, 400), again, "the latest is still kept")
end
-- Textures: a name, and a still-loading texture is usable unless the caller needs it ready.
do
    local loading = {getName = function() return "icon.png" end, isReady = function() return false end}
    eq(Theme.textureName(loading), "icon.png", "a texture's name")
    eq(Theme.textureName(nil), nil, "no texture has no name")
    eq(Theme.usable(loading), true, "loading is usable")
    eq(Theme.usable(loading, true), false, "loading is not ready")
    eq(Theme.usable({getName = function() return "EngineErrorTexture" end}), false, "the engine's error texture is not usable")
end
S.pass("theme: icon misses kept, UTF-16 characters, bounded span layouts")
