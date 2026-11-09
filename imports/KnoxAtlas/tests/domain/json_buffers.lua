local root = (arg and arg[0] and arg[0]:match("^(.*)/tests/domain/[^/]+$")) or "."
if package and package.path then
    package.path = root .. "/Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;" .. package.path
end

local Json = require "KnoxAtlas/Json"
local Text = require "KnoxAtlas/Text"

local function finish(job)
    for _ = 1, 100000 do
        local status = job.step(256)
        if status.done then return status.result, status.error end
    end
    error("JSON buffer fixture exceeded its operation bound")
end

local function largeRecords()
    local value = "0123456789abcdef"
    local keys = "abcdefghijkl"
    local row, rows = {}, Json.array()
    for i = #keys, 1, -1 do row[keys:sub(i, i)] = value end
    for i = 1, 32768 do rows[i] = row end
    local options = {maxBytes = 16777216}
    local encoded, failure = finish(Json.encodeJob(rows, options))
    assert(encoded and not failure, "many small fields above 8 MiB must encode")
    assert(#encoded == 9109505, "32,768 rows of twelve 22-byte fields must occupy 9,109,505 JSON bytes")
    assert(Json.checksum(encoded) == "b54e0a18", "large canonical JSON must match the independently calculated Adler-32")
    local expectedRow = '{"a":"0123456789abcdef","b":"0123456789abcdef","c":"0123456789abcdef","d":"0123456789abcdef","e":"0123456789abcdef","f":"0123456789abcdef","g":"0123456789abcdef","h":"0123456789abcdef","i":"0123456789abcdef","j":"0123456789abcdef","k":"0123456789abcdef","l":"0123456789abcdef"}'
    assert(encoded:sub(1, 278) == "[" .. expectedRow and encoded:sub(-278) == expectedRow .. "]",
        "the first and last records must preserve exact sorted JSON bytes")
    local decoded, decodeFailure = finish(Json.decodeJob(encoded, options))
    assert(decoded and not decodeFailure and Json.isArray(decoded) and #decoded == 32768,
        "large canonical JSON must decode every record and retain its array type")
    for i = 1, #decoded do
        local count = 0
        for key, item in pairs(decoded[i]) do
            assert(keys:find(key, 1, true) and #key == 1 and item == value,
                "every decoded field must preserve its independently specified key and value")
            count = count + 1
        end
        assert(count == 12, "every decoded record must contain exactly twelve fields")
    end
    print("PASS JSON many small fields bytes=9109505 records=32768 checksum=b54e0a18")
end
largeRecords()

local function largeText()
    local ascii = string.rep("a", 2097152)
    local byteYields, textYields = 0, 0
    local bytes = assert(Text.toBytes(ascii, #ascii, function() byteYields = byteYields + 1 end))
    assert(bytes == ascii and #bytes == 2097152, "2 MiB ASCII conversion must preserve exact bytes")
    assert(Json.checksum(bytes) == "e8c6b5e1", "2 MiB ASCII must match the independent Adler-32")
    assert(Text.fromBytes(bytes, #bytes, function() textYields = textYields + 1 end) == ascii,
        "2 MiB ASCII bytes must restore the original text")
    assert(byteYields > 0 and textYields > 0, "large text conversion must retain cooperative checkpoints")
    local options = {maxBytes = #ascii + 2, maxString = #ascii}
    local encoded, failure = finish(Json.encodeJob(ascii, options))
    assert(encoded == '"' .. ascii .. '"' and not failure, "a 2 MiB ASCII string must encode at its exact limits")
    local decoded, decodeFailure = finish(Json.decodeJob(encoded, options))
    assert(decoded == ascii and not decodeFailure, "a 2 MiB ASCII string must decode at its exact limits")
    local limited, limitFailure = finish(Json.encodeJob(ascii, {maxString = #ascii, maxBytes = #ascii + 1}))
    assert(not limited and limitFailure:find("JSON byte limit", 1, true), "the final quote must count toward the byte cap")
    local tooLong, stringFailure = finish(Json.encodeJob(ascii, {maxString = #ascii - 1, maxBytes = #ascii + 2}))
    assert(not tooLong and stringFailure:find("limit", 1, true), "the text byte cap must reject one excess ASCII byte")
    print("PASS JSON and text exact 2 MiB ASCII boundaries checksum=e8c6b5e1")
end
largeText()

local function mixedText()
    local e = assert(Text.fromCodepoint(233))
    local supplementary = assert(Text.fromCodepoint(66560))
    local source = string.rep("a", 8193) .. string.rep(e .. supplementary, 2049) .. string.rep("z", 8193)
    local carrier = string.rep("a", 8193) .. string.rep(string.char(195, 169, 240, 144, 144, 128), 2049)
        .. string.rep("z", 8193)
    assert(Text.toBytes(source, #carrier) == carrier, "mixed Unicode must preserve exact UTF-8 bytes across buffer boundaries")
    assert(Text.fromBytes(carrier, #carrier) == source, "mixed UTF-8 must restore every scalar across buffer boundaries")
    local encoded = assert(Json.encode(source, {maxString = #carrier}))
    local expected = '"' .. string.rep("a", 8193) .. string.rep("\\u00e9\\ud801\\udc00", 2049)
        .. string.rep("z", 8193) .. '"'
    assert(encoded == expected, "mixed text must retain exact ASCII JSON and surrogate escapes")
    assert(Json.decode(expected, {maxString = #carrier}) == source, "mixed JSON escapes must restore public Unicode text")
    local malformed = carrier .. string.char(237, 160, 128)
    local invalid, failure = Text.fromBytes(malformed)
    assert(not invalid and failure:find("invalid UTF-8", 1, true), "buffered conversion must reject a late UTF-8 surrogate")
    if Text.nativeUtf16 then
        local invalidNative, nativeFailure = Text.toBytes(source .. string.char(55296))
        assert(not invalidNative and nativeFailure:find("UTF-16 surrogate", 1, true),
            "buffered conversion must reject a late unmatched UTF-16 surrogate")
    end
    print("PASS buffered strict Unicode and ASCII JSON carrier bytes")
end
mixedText()

local function terminalJobs()
    local values = Json.array()
    for i = 1, 1100 do values[i] = i end
    local job = Json.encodeJob(values)
    local status = job.step(1)
    assert(not status.done, "buffered encoding must yield before completing large containers")
    job.cancel()
    local cancelled = job.step(4096)
    assert(cancelled.done and cancelled.error == "cancelled" and cancelled.result == nil,
        "cancellation must discard incomplete buffered output")
    local limited, failure = finish(Json.encodeJob(values, {maxNodes = 1100}))
    assert(not limited and failure:find("JSON node limit", 1, true), "buffer flushes must preserve the node cap")
    local deadlineChecks = 0
    local bounded = Json.encodeJob(values)
    local boundedStatus = bounded.step(100000, {deadline = 0, clock = function()
        deadlineChecks = deadlineChecks + 1
        return 1
    end})
    assert(not boundedStatus.done and deadlineChecks == 1,
        "an elapsed deadline must stop after the first cooperative checkpoint")
    assert(finish(bounded) == assert(Json.encode(values)), "a deadline slice must preserve eventual exact output")
    assert(Json.encode({healthy = Json.null}) == '{"healthy":null}', "cancelled and limited jobs must leave later jobs usable")
    print("PASS buffered JSON cancellation, limits, and optional deadline slices")
end
terminalJobs()
return "PASS JSON and text buffer contract"
