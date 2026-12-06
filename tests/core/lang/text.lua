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
print("PASS core/lang/text")
