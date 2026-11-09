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
