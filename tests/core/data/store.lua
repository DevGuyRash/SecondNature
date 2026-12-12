-- Data/Store against the game's file boundary (tests/core/support.lua doubles). Expected file contents are worked by hand
-- from the format in Store.lua's header comment; the checksum of "m1:r1:xd1;" (10e402fe) was computed with Python's
-- Adler-style sum, not with the Store.
local S = (loadTest and loadTest("core/support.lua")) or assert(loadfile("tests/core/support.lua"))()
local eq, check = S.eq, S.check
local game = S.game()

local function fresh()
    S.fresh "SecondNature/Core/Runtime/Clock"
    S.fresh "SecondNature/Core/Runtime/Log"
    S.fresh "SecondNature/Core/Runtime/Work"
    return S.fresh "SecondNature/Core/Data/Store"
end
local Store = fresh()
local Work = require "SecondNature/Core/Runtime/Work"
local ROOT = "SecondNature/"
local function file(path, which) return ROOT .. path .. "." .. which .. ".txt" end
local function revisionOf(path, which)
    local text = game.files[file(path, which)]
    return text and tonumber(text:match("^SN|1|(%d+)|"))
end
local function same(a, b)
    if type(a) ~= type(b) then return false end
    if type(a) ~= "table" then return a == b end
    for k, v in pairs(a) do if not same(v, b[k]) then return false end end
    for k in pairs(b) do if a[k] == nil then return false end end
    return true
end

-- The format, byte for byte: header, the body as Logistics wrote a value, the end marker.
check(Store.save("one", { x = 1 }), "a save works")
eq(game.files[file("one", "a")], "SN|1|1|1|10e402fe\nm1:r1:xd1;\n#end", "the first copy is a.txt, revision 1, with its checksum and end marker")
eq(game.files[file("one", "b")], nil, "no second copy yet")
local value, info = Store.load("one")
check(same(value, { x = 1 }), "the value comes back")
eq(info.revision, 1, "revision reported")

-- The tagged body is Logistics' value encoding: this text is what Logistics' own Store.encode made of the same table
-- (run once with the former code; text with unusual bytes is hex in it, with a width that depends on the interpreter, so none is used here), so Data/Legacy can read the old files through Store.tagged.
local logistics = "m5:r4:flagnr4:listm3:d1;d1;d2;d2;d3;r1:xr1:nd1.5;r4:namer3:a br6:nestedm1:r1:ky"
local old = Store.tagged.decode(logistics, "f00f1963")
check(same(old, { name = "a b", n = 1.5, list = { 1, 2, "x" }, flag = false, nested = { k = true } }), "a Logistics body is read")
eq(Store.tagged.encode(old), logistics, "and written the same, byte for byte")
eq(Store.tagged.checksum(logistics), "f00f1963", "with the same checksum")
check(not Store.tagged.decode(logistics, "00000000"), "a wrong checksum is refused")

-- Every kind of value survives, including text with line breaks, NUL and non-ASCII, and a list.
local rich = { name = "Zoe\n\0\1 tab\t", flag = true, off = false, third = 0.1, big = -123456789012345, list = { 1, 2, 3, "four" },
    nested = { deep = { deeper = { "x" } } }, [7] = "seven", ["é"] = "accent" }
check(Store.save("rich", rich), "rich save")
value = Store.load("rich")
check(same(value, rich), "a value with every kind of content round-trips")
local text = game.files[file("rich", "a")]
check(not text:find("[^\n -~]"), "the file holds printable ASCII only")
eq(#game.lines(file("rich", "a")), 3, "header, one body line, end marker")

-- Every key Autopilot's old codec accepted: zero, negative, fractional and boolean keys come back.
local keyed = { [0] = "zero", [-1] = "minus one", [0.5] = "half", [1] = "one", [2] = "two", [true] = "yes", [false] = "no", word = "w", [1e15] = "big" }
check(Store.save("keys", keyed), "odd keys save")
check(same(Store.load("keys"), keyed), "and come back")
eq(game.files[file("keys", "a")]:match("\n(.-)\n"), (game.files[file("keys", "a")]:match("\n(.-)\n")), "")
local again = {}
for k, v in pairs(keyed) do again[k] = v end
Store.save("keys2", again)
eq(game.files[file("keys2", "a")]:match("\n(.-)\n"), game.files[file("keys", "a")]:match("\n(.-)\n"), "the same table is encoded the same way: key order is fixed")

-- Two copies, each save to the one that is not the newest.
Store = fresh()
Store.save("two", { n = 1 })
eq(revisionOf("two", "a"), 1, "save 1: a rev 1")
eq(game.files[file("two", "b")], nil, "save 1: no b")
Store.save("two", { n = 2 })
eq(revisionOf("two", "a"), 1, "save 2: a still rev 1")
eq(revisionOf("two", "b"), 2, "save 2: b rev 2")
Store.save("two", { n = 3 })
eq(revisionOf("two", "a"), 3, "save 3: a rev 3")
eq(revisionOf("two", "b"), 2, "save 3: b still rev 2")
value, info = Store.load("two")
eq(value.n, 3, "the newest copy is read")
-- A new session (a fresh Store, nothing remembered) reads the same.
Store = fresh()
value, info = Store.load("two")
eq(value.n, 3, "a new session reads the newest copy")
eq(info.revision, 3, "with its revision")
-- And its next save continues the numbering into the older copy.
Store.save("two", { n = 4 })
eq(revisionOf("two", "b"), 4, "a new session's save goes over the older copy with revision 4")

-- The same value again writes nothing.
Store = fresh()
Store.load("two")
local opens = game.opens
check(Store.save("two", { n = 4 }), "the same value")
eq(game.opens, opens, "an unchanged value is not written")

-- Nothing is remembered between saves: every save reads both copies (two reads), looks at their first lines again just
-- before writing (two more) and reads the new copy back (one).
Store = fresh()
local reads = 0
local realReader = getFileReader
getFileReader = function(name, create) reads = reads + 1 return realReader(name, create) end
Store.save("cache", { n = 1 })
eq(reads, 5, "a first save: both copies, both first lines again, the read-back")
reads = 0
Store.save("cache", { n = 2 })
eq(reads, 5, "a save after a save reads everything again")
getFileReader = realReader
-- A file changed behind the Store's back is seen as it is: here the newest copy is replaced by a newer version's.
game.files[file("cache", "b")] = "SN|2|9|1|-\nfuture\n#end"
ok, why = Store.save("cache", { n = 3 })
eq(ok, nil, "a save after a save does not trust what it wrote last time over a newer copy")
eq(game.files[file("cache", "b")], "SN|2|9|1|-\nfuture\n#end", "and leaves it alone")

-- A copy that changes between the read and the write (another job) makes the save read again: both revisions survive.
Store = fresh()
Store.save("race", { n = 1 })
local opened, nested = 0, false
getFileReader = function(name, create)
    opened = opened + 1
    -- reads of a and b are opens 1 and 2; open 3 is the look at the first lines before the write
    if opened == 3 and not nested then
        nested = true
        check(Store.save("race", { n = 2 }), "the other job's save")
    end
    return realReader(name, create)
end
check(Store.save("race", { n = 3 }), "the slower job's save")
getFileReader = realReader
eq(revisionOf("race", "a"), 3, "the slower job went over the older copy, not over the other job's")
eq(revisionOf("race", "b"), 2, "and the other job's copy is still there")
eq(Store.load("race").n, 3, "the last save is the value")

-- A damaged newest copy: the older whole copy is used, flagged, and the next save writes over the damaged one.
Store = fresh()
Store.save("dmg", { n = 1 })
Store.save("dmg", { n = 2 })
Store.save("dmg", { n = 3 })
local good = game.files[file("dmg", "a")]
game.files[file("dmg", "a")] = good:sub(1, #good - 20)
Store = fresh()
value, info = Store.load("dmg")
eq(value.n, 2, "the older whole copy is used")
check(info.recovered and info.damaged, "and it says so")
check(Store.save("dmg", { n = 5 }), "saving again")
eq(revisionOf("dmg", "a"), 4, "the damaged copy (revision 3 in its header) is written over with revision 4: above everything seen")
eq(game.files[ROOT .. "dmg.damaged.txt"], nil, "an interrupted write is not set aside when the other copy was whole")
value, info = Store.load("dmg")
eq(value.n, 5, "the new value is the newest")
check(not info.recovered, "and nothing is damaged now")

-- A checksum that does not match is damage too, even when the line count and end marker are right.
Store = fresh()
Store.save("sum", { n = 1 })
Store.save("sum", { n = 2 })
game.files[file("sum", "b")] = game.files[file("sum", "b")]:gsub("d2;", "d3;")
value, info = Store.load("sum")
eq(value.n, 1, "a body that no longer matches its checksum is not used")
check(info.recovered and info.corrupt, "it is corruption, not a torn write")
local corrupt = game.files[file("sum", "b")]
Store.save("sum", { n = 9 })
eq(table.concat(game.lines(ROOT .. "sum.damaged.txt"), "\n"), corrupt, "a corrupt copy is kept even though the other copy was whole, before it is written over")
-- A torn write is not corruption: it is written over without being kept (see "dmg" above), and info.corrupt is not set.
Store = fresh()
game.files[file("torn", "a")] = "SN|1|4|1|10e402fe\nm1:r1:xd1;"
game.files[file("torn", "b")] = "SN|1|3|1|10e402fe\nm1:r1:xd1;\n#end"
value, info = Store.load("torn")
check(value and info.recovered and not info.corrupt, "a torn newest copy is recovered, not corrupt")
-- A copy with a valid header and end marker but the wrong line count is corruption too.
game.files[file("count", "a")] = "SN|1|4|2|-\nonly one\n#end"
game.files[file("count", "b")] = "SN|1|3|1|10e402fe\nm1:r1:xd1;\n#end"
Store = fresh()
value, info = Store.load("count")
check(value and info.corrupt, "a wrong line count is corruption")

-- Neither copy usable: both are set aside, before anything is written over them, then a new copy begins.
Store = fresh()
game.files[file("bad", "a")] = "this is not a copy\nsecond line"
game.files[file("bad", "b")] = "SN|1|7|1|deadbeef\nm0:\n#end"
value, info = Store.load("bad")
eq(value, nil, "no value")
check(info.damaged and not info.missing, "damaged, not missing")
check(Store.save("bad", { ok = true }), "a save goes on")
eq(table.concat(game.lines(ROOT .. "bad.damaged.txt"), "|"), "this is not a copy|second line|SN|1|7|1|deadbeef|m0:|#end", "both copies' lines are kept, in a then b order, and the kept file ends with the marker")
eq(revisionOf("bad", "a"), 8, "revision continues from the highest seen, even in a damaged copy")
value = Store.load("bad")
check(value and value.ok, "and the new copy loads")
-- Different damage later goes to the next numbered file; the same damage is not kept twice.
game.files[file("bad", "a")] = "junk again"
game.files[file("bad", "b")] = "junk b"
Store = fresh()
Store.save("bad", { ok = 2 })
eq(table.concat(game.lines(ROOT .. "bad.damaged2.txt"), "|"), "junk again|junk b|#end", "the second damage goes to damaged2")
game.files[file("bad", "a")] = "junk again"
game.files[file("bad", "b")] = "junk b"
Store = fresh()
Store.save("bad", { ok = 3 })
eq(game.files[ROOT .. "bad.damaged3.txt"], nil, "the same damage is not kept twice")

-- When the damaged copies cannot all be kept, nothing is written over the file.
Store = fresh()
Store.damagedCopies = 2
game.files[file("full", "a")] = "x1"
Store.save("full", { n = 1 })          -- keeps "x1" (damaged.txt), writes a
game.files[file("full", "a")] = "x2"
game.files[file("full", "b")] = nil
Store = fresh()
Store.damagedCopies = 2
Store.save("full", { n = 2 })          -- keeps "x2" (damaged2.txt)
game.files[file("full", "a")] = "x3"
game.files[file("full", "b")] = nil
Store = fresh()
Store.damagedCopies = 2
local ok, why = Store.save("full", { n = 3 })
eq(ok, nil, "the third damage cannot be kept")
check(why:find("cannot be kept", 1, true), "and says why: " .. tostring(why))
eq(game.files[file("full", "a")], "x3", "the damaged copy is left as it is")
ok = Store.save("full", { n = 4 })
eq(ok, nil, "the file stays blocked")
check(Store.blocked.full, "recorded as blocked")

-- A newer version's copy is never written over.
Store = fresh()
game.files[file("new", "a")] = "SN|2|5|1|-\nsomething new\n#end"
value, info = Store.load("new")
eq(value, nil, "nothing readable")
check(info.readOnly and info.format == 2, "read-only, format 2")
ok, why = Store.save("new", { n = 1 })
eq(ok, nil, "no save")
check(why:find("newer version", 1, true), why)
eq(game.files[file("new", "a")], "SN|2|5|1|-\nsomething new\n#end", "untouched")
eq(game.files[file("new", "b")], nil, "and no other copy written")
-- Even when an older copy exists: it is read, and still nothing is written.
Store = fresh()
Store.save("mixed", { n = 1 })
game.files[file("mixed", "b")] = "SN|3|9|1|-\nx\n#end"
Store = fresh()
value, info = Store.load("mixed")
eq(value.n, 1, "the older copy is read")
check(info.readOnly, "flagged read-only")
eq(Store.save("mixed", { n = 2 }), nil, "no save")
-- A save with nothing loaded first finds the newer copy itself.
Store = fresh()
ok, why = Store.save("mixed", { n = 2 })
eq(ok, nil, "a save that had not loaded first refuses too")
eq(game.files[file("mixed", "b")], "SN|3|9|1|-\nx\n#end", "newer copy untouched")

-- Read-back: a writer that is silent (a full disk) is caught, and the good copy stays the newest.
Store = fresh()
Store.save("disk", { n = 1 })
game.silent = true
ok, why = Store.save("disk", { n = 2 })
game.silent = false
eq(ok, nil, "a write that did not reach the disk fails")
check(why:find("Read-back", 1, true), why)
value = Store.load("disk")
eq(value.n, 1, "the earlier copy is still the value")
check(Store.save("disk", { n = 3 }), "and the next save works")
eq(Store.load("disk").n, 3, "n = 3")
game.refuse = true
ok, why = Store.save("disk", { n = 4 })
game.refuse = false
eq(ok, nil, "a writer that cannot open fails")
eq(Store.load("disk").n, 3, "still 3")

-- Limits and what cannot be saved: nothing is written.
Store = fresh()
local deep = {}
local at = deep
for _ = 1, 70 do at.next = {} at = at.next end
ok, why = Store.save("lim", deep)
eq(ok, nil, "too deep")
check(why:find("nested too deeply", 1, true), why)
local cyc = {}
cyc.me = cyc
ok, why = Store.save("lim", cyc)
check(not ok and why:find("cycle", 1, true), "a cycle")
check(not Store.save("lim", { f = function() end }), "a function")
check(not Store.save("lim", { n = 0 / 0 }), "NaN")
check(not Store.save("lim", { n = math.huge }), "infinity")
check(not Store.save("lim", { [{}] = 1 }), "a table key")
check(not Store.save("lim", { [math.huge] = 1 }), "an infinite key")
check(not Store.save("lim", { [print] = 1 }), "a function key")
check(not Store.save("lim", "text"), "not a table")
eq(game.files[file("lim", "a")], nil, "none of these wrote anything")
Store.limits.bytes = 60
ok, why = Store.save("lim", { text = string.rep("x", 100) })
check(not ok and why:find("limit", 1, true), "past the byte limit")
Store.limits.bytes = 8 * 1024 * 1024
Store.limits.entries = 5
ok, why = Store.save("lim", { 1, 2, 3, 4, 5, 6 })
check(not ok and why:find("too many entries", 1, true), "past the entry limit")
eq(Store.limits.depth, 64, "depth limit is 64")
eq(Store.limits.entries, 5, "")
Store.limits.entries = 200000
eq(game.files[file("lim", "a")], nil, "still nothing written")
-- A table of depth exactly 64 is allowed; 65 is not.
local d64 = {}
at = d64
for _ = 1, 63 do at.n = {} at = at.n end
check(Store.save("lim64", d64), "depth 64 is accepted")
check(same(Store.load("lim64"), d64), "and comes back")

-- Paths.
for _, bad in ipairs({ "", "../x", "a/../b", "/abs", "a//b", "a/", "has space", "back\\slash", "tab\t" }) do
    local o, w = Store.save(bad, { x = 1 })
    check(o == nil and w == "Invalid local storage path", "refused path: " .. bad)
    local v, i = Store.load(bad)
    check(v == nil and i.error == "Invalid local storage path", "refused path on load: " .. bad)
end
check(not Store.save(5, { x = 1 }), "a number is not a path")
check(Store.save("folder/sub-dir/file_1.v2", { x = 1 }), "folders, hyphen, underscore and dots are fine")
check(game.files[ROOT .. "folder/sub-dir/file_1.v2.a.txt"], "written under the root")

-- A missing file is not an error.
value, info = Store.load("never")
eq(value, nil, "nothing")
check(info.missing and not info.damaged and not info.error, "missing")

-- Rows: a codec with encodeRow / decodeRow, written and read a few lines a step.
local codec = {
    encodeRow = function(row) return row.id .. "=" .. row.text end,
    decodeRow = function(line)
        local id, text = line:match("^(%d+)=(.*)$")
        if not id then return nil end
        return { id = tonumber(id), text = text }
    end,
}
Store = fresh()
Store.chunk = 10
local rows = {}
for i = 1, 25 do rows[i] = { id = i, text = "row " .. i .. " é" } end
local step, out = Store.saveJob("rows", rows, codec)
local steps, sawPartial = 0, false
while not step() do
    steps = steps + 1
    local a = game.files[file("rows", "a")]
    if a and a:sub(-4) ~= "#end" then sawPartial = true end
    check(steps < 100, "the save ends")
end
check(out.ok, "the row save succeeded: " .. tostring(out.error))
check(steps >= 6, "25 rows are written over several steps, not one: " .. steps)
check(sawPartial, "the copy is incomplete while it is being written")
eq(#game.lines(file("rows", "a")), 27, "header, 25 rows, end marker")
eq(game.lines(file("rows", "a"))[1], "SN|1|1|25|-", "rows carry no checksum, only the count")
eq(game.lines(file("rows", "a"))[2], "1=row 1 é", "rows are written as encoded")
eq(game.lines(file("rows", "a"))[27], "#end", "end marker last")
step, out = Store.loadJob("rows", codec)
steps = 0
while not step() do steps = steps + 1 end
check(steps >= 3, "and read over several steps: " .. steps)
eq(#out.value, 25, "25 rows back")
check(same(out.value, rows), "equal to what was saved, in order")
eq(out.info.revision, 1, "revision")

-- A save given up half way leaves the copy before it as the newest.
step, out = Store.saveJob("rows", { { id = 1, text = "changed" } }, codec)
local guard = 0
while not (game.files[file("rows", "b")]) and guard < 20 do step() guard = guard + 1 end
out.stop()
Store = fresh()
local back, binfo = Store.load("rows", codec)
eq(#back, 25, "the earlier 25 rows are still the data")
check(binfo.recovered, "the half written copy is reported")
-- ...and the next save writes over it.
check(Store.save("rows", { { id = 9, text = "new" } }, codec), "saving again")
eq(Store.load("rows", codec)[1].id, 9, "the new rows are the data")
eq(game.files[ROOT .. "rows.damaged.txt"], nil, "no set-aside for a half written copy")

-- A row the codec does not accept is counted, left out, and kept in a damaged file when the next save replaces it.
Store = fresh()
game.files[file("odd", "a")] = "SN|1|1|3|-\n1=one\nnot a row\n3=three\n#end"
back, binfo = Store.load("odd", codec)
eq(#back, 2, "two rows read")
eq(back[2].id, 3, "in order")
eq(binfo.bad, 1, "one bad row counted")
check(binfo.damaged, "damaged")
eq(game.files[ROOT .. "odd.damaged.txt"], nil, "nothing is written by a load")
Store.save("odd", back, codec)
eq(table.concat(game.lines(ROOT .. "odd.damaged.txt"), "|"), "not a row|#end", "the bad row is kept before it is lost")
eq(table.concat(game.lines(file("odd", "b")), "|"), "SN|1|2|2|-|1=one|3=three|#end", "the new copy has the good rows")
-- An empty list of rows is a file too.
check(Store.save("empty", {}, codec), "no rows")
back, binfo = Store.load("empty", codec)
check(back and #back == 0 and not binfo.missing, "an empty file is not a missing one")
-- A row that cannot be encoded fails the whole save before anything is written.
ok, why = Store.save("badrow", { { id = 1, text = "a\nb" } }, codec)
check(not ok and why:find("Row 1", 1, true), "a row with a line break: " .. tostring(why))
ok, why = Store.save("badrow", { { id = 1, text = "#end" }, { id = 2, text = "x" } }, { encodeRow = function(r) return r.text end, decodeRow = function(l) return l end })
check(not ok, "a row that is the end marker")
eq(game.files[file("badrow", "a")], nil, "nothing written")
check(not Store.save("badrow", { 1 }, {}), "an unknown codec")

-- In the background through Work: nothing before a tick, the last save for a path wins, done is told.
Store = fresh()
Work = require "SecondNature/Core/Runtime/Work"
local finished = {}
Store.queueSave("bg", { n = 1 }, nil, function(o) finished[#finished + 1] = "first:" .. tostring(o.ok) .. (o.cancelled and ":cancelled" or "") end)
Store.queueSave("bg", { n = 2 }, nil, function(o) finished[#finished + 1] = "second:" .. tostring(o.ok) end)
eq(game.files[file("bg", "a")], nil, "nothing is written before a tick")
check(Work.busy("store:save:bg"), "the job is waiting in Work")
Work.tick(0, 4)
eq(table.concat(finished, ","), "first:false:cancelled,second:true", "the replaced save is told it was cancelled; only the later save ran")
eq(Store.load("bg").n, 2, "its value is on disk")
eq(revisionOf("bg", "a"), 1, "one write")
local got
Store.queueLoad("bg", nil, function(o) got = o end)
Work.tick(0, 4)
eq(got.value.n, 2, "queueLoad gives the value to done")
-- Cancelling a queued save while it writes closes its file and keeps the old copy.
Store.chunk = 1
local big = {}
for i = 1, 30 do big[i] = { id = i, text = "t" } end
local cancelledTold
Store.queueSave("bgrows", big, codec, function(o) cancelledTold = o end)
Work.tick(0, 0)    -- the first step runs, whatever the budget
Work.cancel("store:save:bgrows")
check(not Work.busy("store:save:bgrows"), "cancelled")
check(cancelledTold and cancelledTold.cancelled and not cancelledTold.ok, "a cancelled job still tells its caller")
eq(Store.load("bgrows", codec), nil, "no complete copy exists")

-- A row save that yields during its read-back comparison finishes cleanly: the reader is not reopened, nothing is
-- appended twice. (The clock moves a millisecond on every look, so every slice check says "time is up".)
Store = fresh()
Store.chunk = 40
local ticks = 0
local realNow = getTimestampMs
getTimestampMs = function() ticks = ticks + 1 return ticks end
local many = {}
for i = 1, 200 do many[i] = { id = i, text = "r" .. i } end
step, out = Store.saveJob("yield", many, codec)
local calls = 0
while not step() do calls = calls + 1 check(calls < 5000, "ends") end
getTimestampMs = realNow
check(out.ok, "a sliced read-back comparison ends in success: " .. tostring(out.error))
eq(#game.lines(file("yield", "a")), 202, "header, 200 rows, end marker: nothing appended twice")
check(same(Store.load("yield", codec), many), "all rows are the data")

-- No row copy whole: the rows of the longer copy that decode are used, and both copies are kept before being replaced.
Store = fresh()
game.files[file("salv", "a")] = "SN|1|6|4|-\n1=one\n2=two\nnot a row\n4=four"
game.files[file("salv", "b")] = "SN|1|5|4|-\n1=one"
back, binfo = Store.load("salv", codec)
eq(#back, 3, "three rows decode from the longer copy")
check(binfo.salvaged and binfo.recovered and binfo.corrupt, "flagged salvaged")
check(Store.save("salv", back, codec), "saving the salvaged rows")
local keptLines = table.concat(game.lines(ROOT .. "salv.damaged.txt"), "|")
check(keptLines:find("not a row", 1, true) and keptLines:find("SN|1|5|4|-|1=one", 1, true), "both copies were kept whole first: " .. keptLines)
eq(revisionOf("salv", "b"), 7, "the new copy is above every revision seen")
eq(#Store.load("salv", codec), 3, "and the rows are the data")

-- A damaged copy too large to keep whole is never written over.
Store = fresh()
Store.limits.entries = 3
game.files[file("big", "a")] = "junk 1\njunk 2\njunk 3\njunk 4\njunk 5\njunk 6\njunk 7\njunk 8\njunk 9"
ok, why = Store.save("big", { { id = 1, text = "x" } }, codec)
Store.limits.entries = 200000
eq(ok, nil, "no save")
check(why:find("too large to keep", 1, true), why)
eq(game.files[file("big", "a")]:sub(1, 6), "junk 1", "the damaged copy is untouched")
eq(game.files[ROOT .. "big.damaged.txt"], nil, "and no partial archive was made")
check(Store.blocked.big, "the file is blocked")

-- A copy that cannot be read at all stops a save and a load gives no value: it might be the newest.
Store = fresh()
Store.save("flaky", { n = 1 })
Store.save("flaky", { n = 2 })
local before = { game.files[file("flaky", "a")], game.files[file("flaky", "b")] }
getFileReader = function(name, create)
    if name == file("flaky", "b") then error("disk hiccup") end
    return realReader(name, create)
end
value, info = Store.load("flaky")
eq(value, nil, "no value when a copy cannot be read")
check(info.error and info.error:find("hiccup", 1, true), "with the reason")
ok, why = Store.save("flaky", { n = 3 })
eq(ok, nil, "no save either")
check(why:find("hiccup", 1, true), "and it says why it did not: " .. tostring(why))
getFileReader = realReader
eq(game.files[file("flaky", "a")], before[1], "copy a untouched")
eq(game.files[file("flaky", "b")], before[2], "copy b untouched")
check(Store.save("flaky", { n = 3 }), "once the disk reads again the save works")
eq(Store.load("flaky").n, 3, "n = 3")

-- Large rows and their validators can both span steps. A damaged tail must
-- reject the entire row, and the next line must start with an empty decoder.
do
    local files = require("SecondNature/Core/Data/Rows").at("history")
    local key = "shared/history/series"
    local row = '{"values":[' .. string.rep('{"n":1},', 999) .. '{"n":2}]}'
    local broken = row:sub(1, -2) .. "!"
    game.files[file(key, "a")] = "SN|1|1|4|-\n" .. row .. "\n" .. broken .. '\n{"reject":true}\n{"n":3}\n#end'
    local seen, validations = 0, 0
    local function accept(r)
        seen = seen + 1
        if r.reject then return function() error("bad record") end end
        if not r.values then return r end
        return function()
            validations = validations + 1
            if validations == 1 then return false end
            return true, r
        end
    end
    local read, result = files.loadJob("shared/series", accept)
    local cost, peak, count = 0, 0, 0
    local measure = debug and debug.sethook
    if measure then debug.sethook(function() cost = cost + 1 end, "", 1) end
    repeat
        cost = 0
        local done = read()
        peak = math.max(peak, cost)
        count = count + 1
    until done or count > 1000
    if measure then debug.sethook() end
    check(count <= 1000, "large rows finish")
    check(peak <= 8000, "reading a single row stalled a step: " .. peak)
    eq(seen, 3, "only structurally complete records reach validation")
    eq(validations, 2, "resume the validation without restarting it")
    eq(result.info.bad, 2, "broken JSON and failed validation are both retained as damaged")
    eq(#result.rows, 2, "only good records are published")
    eq(#result.rows[1].values, 1000, "every member survives")
    eq(result.rows[1].values[1000].n, 2, "the last member")
    eq(result.rows[2].n, 3, "resume with the next record")
end

S.pass("core/data/store")
