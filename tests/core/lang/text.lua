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
S.eq(select("#", Text.escapeRich("x")), 1, "escapeRich returns one value")

-- hexKey, worked by hand: bytes of "A:1" are 0x41 0x3a 0x31, each as four hex digits.
S.eq(Text.hexKey("A:1"), "0041003a0031", "hexKey of A:1")
S.eq(Text.hexKey(""), "", "hexKey of nothing")
S.eq(Text.hexKey(12), "00310032", "hexKey of a number is its text")
-- 24 bytes fill a 96-digit folder with no trailing slash; the 25th starts the next folder.
local full = string.rep("a", 24)
S.eq(Text.hexKey(full), string.rep("0061", 24), "hexKey of exactly one folder")
S.eq(Text.hexKey(full .. "a"), string.rep("0061", 24) .. "/0061", "hexKey of a folder and one byte")
S.eq(Text.hexKey(full .. full), string.rep("0061", 24) .. "/" .. string.rep("0061", 24), "hexKey of two folders")
print("PASS core/lang/text")
