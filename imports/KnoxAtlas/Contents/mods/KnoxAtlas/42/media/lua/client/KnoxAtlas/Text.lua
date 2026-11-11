local Text = {}
local native, probe = pcall(string.char, 256)
Text.nativeUtf16 = native and #probe == 1 and probe:byte() == 256

local function buffer()
    local chunks, pieces, bytes = {}, {}, 0
    local function flush()
        if #pieces == 0 then return end
        chunks[#chunks + 1] = table.concat(pieces)
        pieces, bytes = {}, 0
    end
    return function(text)
        if #text >= 8192 then
            flush()
            chunks[#chunks + 1] = text
        else
            pieces[#pieces + 1], bytes = text, bytes + #text
            if bytes >= 8192 or #pieces >= 1024 then flush() end
        end
    end, function()
        flush()
        return table.concat(chunks)
    end
end

local function scalar(code)
    return type(code) == "number" and code == math.floor(code) and code >= 0 and code <= 1114111
        and (code < 55296 or code > 57343)
end

local function utf8(code)
    if code < 128 then return string.char(code) end
    if code < 2048 then return string.char(192 + math.floor(code / 64), 128 + code % 64) end
    if code < 65536 then
        return string.char(224 + math.floor(code / 4096), 128 + math.floor(code / 64) % 64, 128 + code % 64)
    end
    return string.char(240 + math.floor(code / 262144), 128 + math.floor(code / 4096) % 64,
        128 + math.floor(code / 64) % 64, 128 + code % 64)
end

function Text.fromCodepoint(code)
    if not scalar(code) then return nil, "invalid Unicode code point" end
    if not Text.nativeUtf16 then return utf8(code) end
    if code < 65536 then return string.char(code) end
    code = code - 65536
    return string.char(55296 + math.floor(code / 1024), 56320 + code % 1024)
end

local function utf8At(text, at)
    local a, b, c, d = text:byte(at, at + 3)
    local function continuation(value) return value and value >= 128 and value <= 191 end
    if a and a < 128 then return a, 1 end
    if a and a >= 194 and a <= 223 and continuation(b) then
        return (a - 192) * 64 + b - 128, 2
    end
    if a and a >= 224 and a <= 239 and continuation(b) and continuation(c)
        and (a ~= 224 or b >= 160) and (a ~= 237 or b <= 159) then
        return (a - 224) * 4096 + (b - 128) * 64 + c - 128, 3
    end
    if a and a >= 240 and a <= 244 and continuation(b) and continuation(c) and continuation(d)
        and (a ~= 240 or b >= 144) and (a ~= 244 or b <= 143) then
        return (a - 240) * 262144 + (b - 128) * 4096 + (c - 128) * 64 + d - 128, 4
    end
    return nil, "invalid UTF-8 at byte " .. at
end

local function utf16At(text, at)
    local code = text:byte(at)
    if code >= 55296 and code <= 56319 then
        local low = text:byte(at + 1)
        if not low or low < 56320 or low > 57343 then
            return nil, "invalid UTF-16 surrogate at unit " .. at
        end
        return 65536 + (code - 55296) * 1024 + low - 56320, 2
    end
    if code >= 56320 and code <= 57343 then
        return nil, "invalid UTF-16 surrogate at unit " .. at
    end
    return code, 1
end

function Text.characters(text)
    assert(type(text) == "string", "display text must be a string")
    local at = 1
    local decode = Text.nativeUtf16 and utf16At or utf8At
    return function()
        if at > #text then return nil end
        local first = at
        local code, width = decode(text, at)
        local part
        if code then part = text:sub(at, at + width - 1)
        else code, width, part = 65533, 1, Text.fromCodepoint(65533) end
        at = at + width
        return part, code, first, at - 1
    end
end

local function check(text, maxBytes)
    if type(text) ~= "string" then return nil, "text must be a string" end
    if maxBytes ~= nil and (type(maxBytes) ~= "number" or maxBytes ~= math.floor(maxBytes)
        or maxBytes < 0 or maxBytes == math.huge) then return nil, "invalid text byte limit" end
    if maxBytes and #text > maxBytes then return nil, "text byte limit exceeded" end
    return true
end

local function ascii(text, yield)
    for first = 1, #text, 8192 do
        local last = math.min(first + 8191, #text)
        if text:sub(first, last):find("[^%z\1-\127]") then return false end
        if yield and last - first + 1 >= 128 then yield(last, #text) end
    end
    return true
end

local function fromBytes(text, maxBytes, yield, convert)
    local valid, failure = check(text, maxBytes)
    if not valid then return nil, failure end
    if ascii(text, yield) then return text end
    local append, finish
    local at, start, ticks = 1, 1, 0
    while at <= #text do
        local code, width = utf8At(text, at)
        if not code then return nil, width end
        if convert and code >= 128 then
            if not append then append, finish = buffer() end
            if at > start then append(text:sub(start, at - 1)) end
            append(Text.fromCodepoint(code))
            start = at + width
        elseif append and at - start >= 8192 then
            append(text:sub(start, at - 1))
            start = at
        end
        at, ticks = at + width, ticks + width
        if yield and ticks >= 128 then ticks = 0; yield(at - 1, #text) end
    end
    if not append then return text end
    if start <= #text then append(text:sub(start)) end
    return finish()
end

function Text.fromBytes(text, maxBytes, yield)
    return fromBytes(text, maxBytes, yield, Text.nativeUtf16)
end

local function classifyAscii(text)
    return not text:find("[^%z\1-\127]")
end

function Text.toBytes(text, maxBytes, yield)
    if not Text.nativeUtf16 then return fromBytes(text, maxBytes, yield, false) end
    local valid, failure = check(text, maxBytes)
    if not valid then return nil, failure end
    local append, finish
    local at, start, bytes, ticks = 1, 1, 0, 0
    while at <= #text do
        local last = math.min(at + 8191, #text)
        local ok, isAscii = coroutine.resume(coroutine.create(classifyAscii), text:sub(at, last))
        if not ok then error(isAscii, 0) end
        if isAscii then
            local width = last - at + 1
            bytes, at, ticks = bytes + width, last + 1, ticks + width
            if maxBytes and bytes > maxBytes then return nil, "text byte limit exceeded" end
            if append then append(text:sub(start, at - 1)); start = at end
            if yield and ticks >= 128 then ticks = 0; yield(at - 1, #text) end
        else
            while at <= last do
                local code, width = utf16At(text, at)
                if not code then return nil, width end
                if code < 128 then
                    bytes = bytes + 1
                else
                    if not append then append, finish = buffer() end
                    if at > start then append(text:sub(start, at - 1)) end
                    local part = utf8(code)
                    bytes = bytes + #part
                    append(part)
                    start = at + width
                end
                if maxBytes and bytes > maxBytes then return nil, "text byte limit exceeded" end
                at, ticks = at + width, ticks + width
                if yield and ticks >= 128 then ticks = 0; yield(at - 1, #text) end
            end
        end
    end
    if not append then return text end
    if start <= #text then append(text:sub(start)) end
    return finish()
end

return Text
