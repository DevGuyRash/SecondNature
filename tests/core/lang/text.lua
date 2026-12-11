local S = loadTest and loadTest("core/support.lua") or dofile("tests/core/support.lua")
local Text = require "SecondNature/Core/Lang/Text"

S.eq(Text.trim("  a b \t\n"), "a b", "trim")
S.eq(Text.trim(""), "", "trim empty")
S.eq(Text.trim("   "), "", "trim blank")
S.eq(select("#", Text.trim(" x ")), 1, "trim returns one value")

S.same(Text.split("a,b,,c", ","), {"a", "b", "", "c"}, "split keeps empty pieces")
S.same(Text.split("a.b", "."), {"a", "b"}, "split is plain, not a pattern")
S.same(Text.split("a--b--", "--"), {"a", "b", ""}, "split by two characters")
S.same(Text.split("abc", ","), {"abc"}, "split without the separator")
S.same(Text.split("", ","), {""}, "split of nothing")
S.same(Text.split("abc", ""), {"abc"}, "an empty separator does not loop")

S.check(Text.startsWith("foobar", "foo"), "startsWith")
S.check(not Text.startsWith("fo", "foo"), "startsWith longer prefix")
S.check(Text.startsWith("x", ""), "startsWith empty")

-- ISRichTextPanel treats <...> as a command, decodes &lt; and &gt; (not &amp;) and breaks lines on <LINE>.
S.eq(Text.escapeRich("a <b> c"), "a &lt;b&gt; c", "escapeRich angle brackets")
S.eq(Text.escapeRich("one\ntwo"), "one <LINE> two", "escapeRich newline")
S.eq(Text.escapeRich("one\r\ntwo"), "one <LINE> two", "escapeRich drops carriage returns")
S.eq(Text.escapeRich("Tom & Jerry"), "Tom & Jerry", "escapeRich leaves & alone")
S.eq(Text.escapeRich(nil), "", "escapeRich nil")
S.eq(Text.escapeRich(12), "12", "escapeRich number")
S.eq(Text.escapeRich(false), "", "escapeRich false is empty")
S.eq(select("#", Text.escapeRich("x")), 1, "escapeRich returns one value")

S.eq(Text.capital("west point"), "West point", "capital")
S.eq(Text.capital(""), "", "capital of nothing")

S.eq(Text.lower("Mixed Case"), "mixed case", "lower")
S.eq(Text.lower(nil), "nil", "lower of nil is text")
S.eq(Text.lower(12), "12", "lower of a number")
-- Decimals: the places asked for, without the zeros they leave (worked out by hand).
S.eq(Text.decimal(1.5), "1.5", "1.50 is 1.5")
S.eq(Text.decimal(2), "2", "2.00 is 2")
S.eq(Text.decimal(100), "100", "100.00 keeps its own zeros")
S.eq(Text.decimal(0.125, 1), "0.1", "one place")
S.eq(Text.decimal(10.5, 0), "10", "no places: no point to strip (%.0f of 10.5 is 10, half to even)")
S.eq(Text.decimal(-0.004), "-0", "a small negative keeps its sign")
S.eq(Text.decimal(1.23456789, 4), "1.2346", "four places")
S.eq(Text.decimal(0.5, 10), "0.5", "ten places of a half")
print("PASS core/lang/text")
