-- Data/Store on the game's real file API (getFileWriter, getFileReader) in an isolated cache folder, with the real Work
-- and Log. Run by tools/NativeStoreCheck.java, which provides the real file functions, getTimestampMs, nativeBytes(name)
-- and nativeForget(module).
local function check(condition, message) if not condition then error(message, 2) end end
local function eq(actual, expected, message)
    if actual ~= expected then error(message .. ": expected " .. tostring(expected) .. ", got " .. tostring(actual), 2) end
end
local function lines(name)
    local reader = getFileReader(name, false)
    if reader == nil then return nil end
    local out = {}
    while true do
        local line = reader:readLine()
        if line == nil then break end
        out[#out + 1] = tostring(line)
    end
    reader:close()
    return out
end
local function put(name, text)
    local writer = getFileWriter(name, true, false)
    check(writer ~= nil, "cannot open " .. name)
    writer:write(text)
    writer:close()
end
local function fresh()
    package.loaded["SecondNature/Core/Data/Store"] = nil
    nativeForget("SecondNature/Core/Data/Store")
    return require "SecondNature/Core/Data/Store"
end
local function same(a, b)
    if type(a) ~= type(b) then return false end
    if type(a) ~= "table" then return a == b end
    for k, v in pairs(a) do if not same(v, b[k]) then return false end end
    for k in pairs(b) do if a[k] == nil then return false end end
    return true
end
local function file(path, which) return "SecondNature/" .. path .. "." .. which .. ".txt" end

local Store = fresh()
local Work = require "SecondNature/Core/Runtime/Work"

-- Two copies, written and read back through the game's own writer and reader.
local unicode = "Médicaments 医療 🧰"
local value = { text = unicode, line = "a\nb\r\n\0c", n = 0.1, list = { 1, 2, 3 }, flag = true, [4] = "four" }
check(Store.save("native/one", value), "first save")
check(nativeBytes(file("native/one", "a")) > 0, "copy a exists")
eq(nativeBytes(file("native/one", "b")), -1, "no copy b yet")
check(Store.save("native/one", { n = 2 }), "second save")
check(nativeBytes(file("native/one", "b")) > 0, "copy b exists after the second save")
local a = lines(file("native/one", "a"))
eq(a[1], "SN|1|1|1|" .. a[1]:match("|(%x+)$"), "copy a's header: revision 1")
eq(a[#a], "#end", "and its end marker")
local b = lines(file("native/one", "b"))
check(b[1]:find("^SN|1|2|1|%x%x%x%x%x%x%x%x$"), "copy b's header: revision 2, a checksum: " .. b[1])
Store = fresh()
eq(Store.load("native/one").n, 2, "a new session reads the newest copy")
Store.save("native/one", value)
Store = fresh()
local got, info = Store.load("native/one")
check(same(got, value), "text with non-ASCII characters, line breaks and NUL survives the real writer and reader")
eq(info.revision, 3, "revision 3 in copy a")

-- A damaged newest copy: the older one is used.
local text = table.concat(lines(file("native/one", "a")), "\n")
put(file("native/one", "a"), text:sub(1, #text - 15))
Store = fresh()
got, info = Store.load("native/one")
eq(got.n, 2, "the older whole copy is used")
check(info.recovered and info.damaged, "and flagged")
check(Store.save("native/one", { n = 5 }), "saving over the damaged copy")
eq(nativeBytes("SecondNature/native/one.damaged.txt"), -1, "nothing set aside while the other copy was whole")
eq(Store.load("native/one").n, 5, "the new value")

-- Neither copy usable: set aside, then written.
put(file("native/two", "a"), "garbage one\nmore")
put(file("native/two", "b"), "SN|1|4|1|00000000\nm0:\n#end")
Store = fresh()
got, info = Store.load("native/two")
check(got == nil and info.damaged, "damaged, no value")
check(Store.save("native/two", { ok = true }), "a save goes on")
local kept = lines("SecondNature/native/two.damaged.txt")
eq(table.concat(kept, "|"), "garbage one|more|SN|1|4|1|00000000|m0:|#end", "both copies are kept before being written over")
eq(lines(file("native/two", "a"))[1]:match("^SN|1|(%d+)|"), "5", "revision continues from the highest seen")

-- Rows, written and read a few lines a step; the copy is incomplete while it is written.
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
for i = 1, 25 do rows[i] = { id = i, text = "row " .. i .. " " .. unicode } end
local step, out = Store.saveJob("native/rows", rows, codec)
local steps, partial = 0, false
while not step() do
    steps = steps + 1
    local seen = lines(file("native/rows", "a"))
    if seen and seen[#seen] ~= "#end" then partial = true end
    check(steps < 100, "the save ends")
end
check(out.ok, "row save ok: " .. tostring(out.error))
check(steps >= 6, "several steps: " .. steps)
check(partial, "the real file lacks its end marker while it is written")
eq(#lines(file("native/rows", "a")), 27, "header, 25 rows, end marker")
step, out = Store.loadJob("native/rows", codec)
steps = 0
while not step() do steps = steps + 1 end
check(steps >= 3, "read over several steps: " .. steps)
check(same(out.value, rows), "all rows back, in order")
-- A job given up half way leaves the earlier copy.
step, out = Store.saveJob("native/rows", { { id = 1, text = "x" } }, codec)
local guard = 0
while nativeBytes(file("native/rows", "b")) < 0 and guard < 20 do step() guard = guard + 1 end
out.stop()
Store = fresh()
got, info = Store.load("native/rows", codec)
eq(#got, 25, "the earlier 25 rows are the data")
check(info.recovered, "the half written copy is reported")
-- Through Work, in the background.
local finished
Store.queueSave("native/bg", { n = 1 }, nil, function(o) finished = o end)
Work.tick(0, 4)
check(finished and finished.ok, "queued save done")
eq(Store.load("native/bg").n, 1, "and on disk")

-- A newer format is left alone.
put(file("native/future", "a"), "SN|2|5|1|-\nfrom the future\n#end")
local before = nativeBytes(file("native/future", "a"))
Store = fresh()
got, info = Store.load("native/future")
check(got == nil and info.readOnly and info.format == 2, "read-only, format 2")
local ok, why = Store.save("native/future", { n = 1 })
eq(ok, nil, "no save")
check(why:find("newer version", 1, true), why)
eq(nativeBytes(file("native/future", "a")), before, "the file is untouched")
eq(nativeBytes(file("native/future", "b")), -1, "and no second copy was made")
Store = fresh()
check(not Store.save("native/future", { n = 1 }), "a save that had not loaded first refuses too")
eq(nativeBytes(file("native/future", "a")), before, "still untouched")

-- The game refuses names it does not allow.
check(not Store.save("native/../escape", { n = 1 }), "a path that leaves the folder is refused")
check(not Store.save("native/odd name", { n = 1 }), "a name with a space is refused")

-- A corrupt newest copy is kept even though the older one is whole.
Store = fresh()
Store.save("native/corrupt", { n = 1 })
Store.save("native/corrupt", { n = 2 })
local newest = table.concat(lines(file("native/corrupt", "b")), "\n")
put(file("native/corrupt", "b"), (newest:gsub("d2;", "d3;")))
Store = fresh()
got, info = Store.load("native/corrupt")
check(got.n == 1 and info.corrupt, "the older copy is used and the damage is called corruption")
local corruptText = table.concat(lines(file("native/corrupt", "b")), "\n")
check(Store.save("native/corrupt", { n = 5 }), "saving over it")
eq(table.concat(lines("SecondNature/native/corrupt.damaged.txt"), "\n"), corruptText, "the corrupt copy was kept whole first")

-- Neither row copy whole: the rows of the longer one are used, and both copies are kept.
put(file("native/salvage", "a"), "SN|1|6|4|-\n1=one\n2=two\nnot a row\n4=four")
put(file("native/salvage", "b"), "SN|1|5|4|-\n1=one")
Store = fresh()
got, info = Store.load("native/salvage", codec)
check(#got == 3 and info.salvaged, "three rows from the longer copy")
check(Store.save("native/salvage", got, codec), "saved")
check(nativeBytes("SecondNature/native/salvage.damaged.txt") > 0, "both damaged copies were kept")

-- A sliced read-back (the clock moves on every look) ends in success and does not append twice.
Store = fresh()
Store.chunk = 40
local ticks = 0
local realNow = getTimestampMs
getTimestampMs = function() ticks = ticks + 1 return ticks end
local many = {}
for i = 1, 200 do many[i] = { id = i, text = "r" .. i } end
step, out = Store.saveJob("native/yield", many, codec)
local calls = 0
while not step() do calls = calls + 1 check(calls < 5000, "ends") end
getTimestampMs = realNow
check(out.ok, "sliced comparison ok: " .. tostring(out.error))
eq(#lines(file("native/yield", "a")), 202, "nothing appended twice")

-- A path over 256 characters: the game's writer makes every parent folder, and a new session reads the value back.
local longPath = "native/world/" .. string.rep("a", 96) .. "/" .. string.rep("b", 96) .. "/" .. string.rep("c", 96)
check(#file(longPath, "a") > 256, "the fixture exceeds a 256-character total path")
check(Store.save(longPath, { labels = { "native:Food", "native:Tool" } }), "a long path saves")
Store = fresh()
eq(Store.load(longPath).labels[2], "native:Tool", "and reopens in a new session")
