-- Coloured text laid out the way the game's font draws it. The game measures
-- a string to the end of its last glyph, not to where the next one starts,
-- and kerns a comma into the letter before it: widths do not add up, so
-- this font measures like that on purpose.
package.path = "mods/SecondNature/common/media/lua/client/?.lua;" .. package.path
UIFont = {Small = 1}
local advance, last = 7, 5 -- every glyph advances 7; the last one is 5 wide
local function measure(text)
    if text == "" then return 0 end
    local width = (#text - 1) * advance + last
    -- A comma after a letter tucks in by 2.
    for _ in text:gmatch("%a,") do width = width - 2 end
    return width
end
function getTextManager()
    return {getFontHeight = function() return 16 end, MeasureStringX = function(_, _, text) return measure(text) end}
end
local Theme = require "SecondNature/Core/UI/Theme"
local Look = require "SecondNature/Autopilot/Look"
local c = Theme.colors

do
    -- Each word starts where the font's pen is after the text before it:
    -- "Health " advances 7 x 7 = 49, though it measures 47.
    local lines = Theme.wrapSpans({{"Health ", c.dim}, {"80%", c.good}}, 1000)
    assert(lines[1][1].text == "Health" and lines[1][1].x == 0)
    assert(lines[1][2].text == "80%" and lines[1][2].x == 49, lines[1][2].x)
    -- A comma in another colour is drawn with its word, where the font puts it.
    lines = Theme.wrapSpans({{"thirsty", c.warn}, {", peckish", c.dim}}, 1000)
    assert(lines[1][1].text == "thirsty," and lines[1][1].color == c.warn, lines[1][1].text)
    assert(lines[1][2].text == "peckish" and lines[1][2].x == measure("thirsty, peckish") - measure("peckish"))
end
print("PASS words sit where the font puts them, punctuation with its word")

do
    -- Wrapping keeps words whole; one wider than the line breaks between letters.
    local lines = Theme.wrapSpans({{"one two three", c.text}}, measure("one two"))
    assert(#lines == 2 and lines[1][2].text == "two" and lines[2][1].text == "three")
    lines = Theme.wrapSpans({{"Supercalifragilistic", c.warn}, {" ok", c.dim}}, measure("Supercal"))
    assert(#lines >= 3, #lines)
    for _, line in ipairs(lines) do
        for _, word in ipairs(line) do assert(word.x + measure(word.text) <= measure("Supercal"), "nothing runs past the line: " .. word.text) end
    end
    assert(lines[1][1].color == c.warn and lines[#lines][#lines[#lines]].text == "ok")
end
print("PASS long words break instead of running past the row")

do
    -- A layout is kept on its span list, per width: asked again, the same lines.
    local spans = {{"a b c", c.text}}
    assert(Theme.wrapSpans(spans, 100) == Theme.wrapSpans(spans, 100) and Theme.wrapSpans(spans, 100) ~= Theme.wrapSpans(spans, 20))
    assert(Theme.joinSpans({{"Health "}, {"80%"}, {"."}}) == "Health 80%.")
end
print("PASS layouts are kept with their spans")
do
    -- A notice naming where a bag lies: the place stands out, the rest keeps its colour.
    local Theme = require "SecondNature/Core/UI/Theme"
    local warn = Theme.colors.warn
    local spans = Look.placeSpans("Your bag is still on the floor at 7186, 8336. Placed items are not cleaned up.", warn)
    assert(#spans == 3 and spans[1][1] == "Your bag is still on the floor at " and spans[1][2] == warn)
    assert(spans[2][1] == "7186, 8336" and spans[2][2] == Theme.colors.text)
    assert(spans[3][1] == ". Placed items are not cleaned up." and spans[3][2] == warn)
    assert(Look.placeSpans("Nothing to place.", warn) == nil and Look.placeSpans(nil, warn) == nil)
end
print("PASS a notice's place is in the text colour")
print("Spans PASS")
