local Text = require "KnoxAtlas/Text"
local Json = require "KnoxAtlas/Json"
local Regex = require "KnoxAtlas/Regex"

assert(Text.nativeUtf16, "the installed game must expose UTF-16 code units")
local samples = {
    {text = "\195\169", code = 233, units = {233}, bytes = {195, 169}, escaped = '"\\u00e9"'},
    {text = "\228\184\173", code = 20013, units = {20013}, bytes = {228, 184, 173}, escaped = '"\\u4e2d"'},
    {text = "\240\144\144\128", code = 66560, units = {55297, 56320}, bytes = {240, 144, 144, 128}, escaped = '"\\ud801\\udc00"'},
}
local function equalUnits(text, units, label)
    assert(#text == #units, label .. " must preserve its unit count")
    for i = 1, #units do assert(text:byte(i) == units[i], label .. " must preserve unit " .. i) end
end

for _, sample in ipairs(samples) do
    equalUnits(sample.text, sample.units, "native literal")
    assert(Text.fromCodepoint(sample.code) == sample.text, "code point construction must preserve public text")
    local carrier, failure = Text.toBytes(sample.text)
    assert(carrier and not failure, "valid public text must encode to UTF-8")
    equalUnits(carrier, sample.bytes, "UTF-8 carrier")
    local restored, restoreFailure = Text.fromBytes(carrier)
    assert(restored == sample.text and not restoreFailure, "UTF-8 must restore native public text")
    assert(Text.toBytes(sample.text, #sample.bytes) == carrier, "UTF-8 byte limit must include exact boundaries")
    local limited, limitFailure = Text.toBytes(sample.text, #sample.bytes - 1)
    assert(not limited and limitFailure:find("byte limit", 1, true), "UTF-8 byte limit must count encoded bytes")
end

for _, code in ipairs({0, 127, 128, 2047, 2048, 55295, 57344, 65535, 65536, 1114111}) do
    local value = assert(Text.fromCodepoint(code))
    assert(Text.fromBytes(assert(Text.toBytes(value))) == value, "Unicode scalar boundaries must round trip")
end
for _, code in ipairs({-1, 0.5, 55296, 56319, 56320, 57343, 1114112, math.huge}) do
    local value, failure = Text.fromCodepoint(code)
    assert(not value and failure, "non-scalars must be rejected")
end
for _, value in ipairs({string.char(55297), string.char(56320), string.char(55297, 65), string.char(56320, 55297)}) do
    local carrier, failure = Text.toBytes(value)
    assert(not carrier and failure:find("UTF-16 surrogate", 1, true), "isolated UTF-16 surrogates must be rejected")
end
for _, bytes in ipairs({{128}, {192, 128}, {194}, {224, 159, 128}, {237, 160, 128},
    {240, 143, 191, 191}, {244, 144, 128, 128}, {245, 128, 128, 128}, {255}, {20013}}) do
    local value, failure = Text.fromBytes(string.char(unpack(bytes)))
    assert(not value and failure:find("invalid UTF-8", 1, true), "invalid UTF-8 carriers must be rejected")
end
local conversionYields = 0
local repeated = string.rep(samples[2].text, 257)
local repeatedBytes = assert(Text.toBytes(repeated, 771, function() conversionYields = conversionYields + 1 end))
assert(conversionYields > 0, "public-text encoding must yield when requested")
conversionYields = 0
assert(Text.fromBytes(repeatedBytes, 771, function() conversionYields = conversionYields + 1 end) == repeated,
    "yielded UTF-8 decoding must preserve all public text")
assert(conversionYields > 0, "UTF-8 decoding must yield when requested")
local boundarySamples = {
    {units=string.char(233), bytes=string.char(195,169)},
    {units=string.char(20013), bytes=string.char(228,184,173)},
    {units=string.char(55297,56320), bytes=string.char(240,144,144,128)},
    {units=string.char(56319,57343), bytes=string.char(244,143,191,191)},
}
for _, prefix in ipairs({0,8191,8192,8193,16383}) do
    local before, after = string.rep("a",prefix), string.rep("z",8193)
    for _, sample in ipairs(boundarySamples) do
        local input, expected = before..sample.units..after, before..sample.bytes..after
        local encoded, failure = Text.toBytes(input,#expected)
        assert(encoded==expected and not failure,"chunk boundaries must preserve independently specified UTF-8 bytes")
        assert(Text.toBytes(input,#expected-1)==nil,"chunk boundaries must enforce encoded byte limits")
    end
    for _, invalid in ipairs({string.char(55297),string.char(56320),string.char(55297,65)}) do
        local encoded,failure=Text.toBytes(before..invalid..after)
        assert(not encoded and failure:find("UTF-16 surrogate at unit "..(prefix+1),1,true),
            "chunk boundaries must preserve absolute surrogate failures")
    end
end
local sparse=string.rep("a",65535)..string.char(65533)..string.rep("z",65536)
local sparsePulses=0
local sparseBytes=assert(Text.toBytes(sparse,131074,function() sparsePulses=sparsePulses+1 end))
assert(sparseBytes==string.rep("a",65535)..string.char(239,191,189)..string.rep("z",65536),
    "sparse Unicode must preserve surrounding ASCII spans")
assert(sparsePulses<=128,"one non-ASCII scalar must not force scalar work through the entire sparse source")
local Scheduler=require "KnoxAtlas/Scheduler"
local resumed=0
local cancelled=Scheduler.job("text-cancellation",6,"sparse",function(pulse)
    local encoded=Text.toBytes(sparse,131074,function() resumed=resumed+1;pulse() end)
    return encoded
end)
assert(not cancelled.step(1).done,"long conversion must yield before completion")
local beforeCancel=resumed
cancelled.cancel()
local cancelledResult=cancelled.step(1000)
assert(cancelledResult.done and cancelledResult.error=="Cancelled" and resumed==beforeCancel,
    "cancelled conversion must not resume or publish bytes")
print("PASS native UTF-16 and strict UTF-8 conversion")

for _, sample in ipairs(samples) do
    local encoded, encodeFailure = Json.encode({name = sample.text, [sample.text] = sample.text})
    assert(encoded and not encodeFailure, "JSON must encode native Unicode names and keys")
    local restored, restoreFailure = Json.decode(encoded)
    assert(restored and restored.name == sample.text and restored[sample.text] == sample.text and not restoreFailure,
        "JSON must preserve native Unicode names and keys")
    local decoded, decodeFailure = Json.decode('"' .. sample.text .. '"')
    assert(decoded == sample.text and not decodeFailure, "literal JSON Unicode must return public text")
    local escaped, escapedFailure = Json.decode(sample.escaped)
    assert(escaped == sample.text and not escapedFailure, "escaped JSON Unicode must return public text")
    local literal = assert(Regex.compile("^" .. sample.text .. "$"))
    assert(Regex.match(literal, sample.text) == true, "regex Unicode literals must match public text")
    local one = assert(Regex.compile("^.$"))
    assert(Regex.match(one, sample.text) == false, "regex dot must consume one UTF-8 byte")
    local width = assert(Regex.compile("^.{" .. #sample.bytes .. "}$"))
    assert(Regex.match(width, sample.text) == true, "regex repetition must count UTF-8 bytes")
end
local utf8Escape = assert(Regex.compile("^\\xC3\\xA9$"))
assert(Regex.match(utf8Escape, samples[1].text) == true, "regex hexadecimal escapes must address UTF-8 bytes")
print("PASS native JSON public text and regex UTF-8 byte semantics")
return "PASS native text contract"
