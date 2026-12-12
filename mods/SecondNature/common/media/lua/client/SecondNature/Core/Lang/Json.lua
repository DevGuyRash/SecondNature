local Num = require "SecondNature/Core/Lang/Num"
local Text = require "SecondNature/Core/Lang/Text"
local Sort = require "SecondNature/Core/Lang/Sort"
-- Minimal JSON for private save files and structured log lines.
-- Arrays are tables whose keys are exactly 1..n; everything else is an object.
local Json = {}

local ESC = { ['"'] = '\\"', ["\\"] = "\\\\", ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t" }

local function quote(s)
    s = string.gsub(s, '[%c"\\]', function(c)
        return ESC[c] or string.format("\\u%04x", string.byte(c))
    end)
    return '"' .. s .. '"'
end

local function number(n)
    if not Num.number(n) then return "null" end
    if n == math.floor(n) and n > -1e15 and n < 1e15 then
        return string.format("%d", n)
    end
    return Text.decimal(n, 8)
end

-- The keys of an object in the order they are written: by their text. Keys that are all strings (a map of items, the
-- usual) use the default comparison; others compare the text of each.
local function keyLess(a, b) return tostring(a) < tostring(b) end
local function sortKeys(keys, stepped)
    for i = 1, #keys do
        if type(keys[i]) ~= "string" then
            if stepped then return Sort.job(keys, keyLess) end
            return Sort.sort(keys, keyLess, nil)
        end
    end
    if stepped then return Sort.job(keys, Sort.lower) end
    return Sort.sort(keys, Sort.lower, nil)
end

local encode
local function array(t, out, n)
    out[#out + 1] = "["
    for i = 1, n do
        if i > 1 then out[#out + 1] = "," end
        encode(t[i], out)
    end
    out[#out + 1] = "]"
end

encode = function(v, out)
    local kind = type(v)
    if v == nil then out[#out + 1] = "null"
    elseif kind == "string" then out[#out + 1] = quote(v)
    elseif kind == "number" then out[#out + 1] = number(v)
    elseif kind == "boolean" then out[#out + 1] = v and "true" or "false"
    elseif kind == "table" then
        local n, total = #v, 0
        for _ in pairs(v) do total = total + 1 end
        if n > 0 and total == n then
            array(v, out, n)
            return
        end
        if total == 0 then out[#out + 1] = "{}" return end
        out[#out + 1] = "{"
        local keys = {}
        for k in pairs(v) do keys[#keys + 1] = k end
        sortKeys(keys, false)
        local first = true
        for i = 1, #keys do
            local k = keys[i]
            local value = v[k]
            if type(value) ~= "function" then
                if not first then out[#out + 1] = "," end
                first = false
                out[#out + 1] = quote(tostring(k))
                out[#out + 1] = ":"
                encode(value, out)
            end
        end
        out[#out + 1] = "}"
    else
        out[#out + 1] = quote(tostring(v))
    end
end

function Json.encode(v)
    local out = {}
    encode(v, out)
    return table.concat(out)
end

-- Json.encode in steps, for a value too big to encode inside one: `step(n)` does up to `n` more entries (an element of an array,
-- a key of an object, a value that is not a table; at least one) and returns true when it is all done, `text()` then gives
-- what Json.encode(v) gives, byte for byte. A table's keys are collected when opened; sorting then moves at most n keys per step. `over()`, when
-- given, is asked after each entry and ends the step when it says true (a step's own clock). The step's second result is how many
-- entries it did. The value is read as the steps come to it: encode a copy of anything that may change between steps.
function Json.encoder(v)
    local out, stack = {}, {}
    local pending, has = v, true
    local function open(value)
        if type(value) ~= "table" then
            encode(value, out)
            return
        end
        local n, total = #value, 0
        for _ in pairs(value) do total = total + 1 end
        if n > 0 and total == n then
            out[#out + 1] = "["
            stack[#stack + 1] = { t = value, n = n, i = 0 }
        elseif total == 0 then
            out[#out + 1] = "{}"
        else
            out[#out + 1] = "{"
            local keys = {}
            for k in pairs(value) do keys[#keys + 1] = k end
            stack[#stack + 1] = { t = value, keys = keys, n = #keys, i = 0, first = true, sort = sortKeys(keys, true) }
        end
    end
    local function step(units, over)
        local done = 0
        if has then
            has = false
            open(pending)
            pending = nil
            done = 1
        end
        while stack[1] and done < units do
            local f = stack[#stack]
            if f.sort then
                local sorted, moved = f.sort(units - done, over)
                done = done + moved
                if sorted then f.sort = nil end
            elseif f.i >= f.n then
                out[#out + 1] = f.keys and "}" or "]"
                stack[#stack] = nil
            elseif f.keys then
                f.i = f.i + 1
                local k = f.keys[f.i]
                local value = f.t[k]
                if type(value) ~= "function" then
                    if not f.first then out[#out + 1] = "," end
                    f.first = false
                    out[#out + 1] = quote(tostring(k))
                    out[#out + 1] = ":"
                    open(value)
                end
                done = done + 1
            else
                f.i = f.i + 1
                if f.i > 1 then out[#out + 1] = "," end
                open(f.t[f.i])
                done = done + 1
            end
            if over and over() then break end
        end
        return stack[1] == nil, done
    end
    return step, function() return table.concat(out) end
end

local function fail(at, what) return what .. " at " .. tostring(at) end

local function skip(s, i)
    local _, e = string.find(s, "^[ \n\r\t]*", i)
    return (e or i - 1) + 1
end

local UNESC = { b = "\b", f = "\f", n = "\n", r = "\r", t = "\t", ['"'] = '"', ["\\"] = "\\", ["/"] = "/" }

-- Read until the closing quote or one escape. Ordinary strings take one
-- substring and no table; only an escaped string needs to keep pieces.
local function readString(s, i, parts)
    local from = parts and parts.from or i + 1
    local c = string.find(s, '["\\]', from)
    if not c then return nil, i, fail(i, "unterminated string") end
    if string.sub(s, c, c) == '"' then
        if not parts then return string.sub(s, from, c - 1), c + 1 end
        parts[#parts + 1] = string.sub(s, from, c - 1)
        return table.concat(parts), c + 1
    end
    parts = parts or {}
    if c > from then parts[#parts + 1] = string.sub(s, from, c - 1) end
    local e = string.sub(s, c + 1, c + 1)
    if e == "u" then
        local code = tonumber(string.sub(s, c + 2, c + 5), 16)
        if not code then return nil, i, fail(c, "bad escape") end
        parts[#parts + 1] = code < 128 and string.char(code) or "?"
        parts.from = c + 6
    elseif UNESC[e] then
        parts[#parts + 1] = UNESC[e]
        parts.from = c + 2
    else
        return nil, i, fail(c, "bad escape")
    end
    return nil, i, nil, parts
end

local function scalar(s, i, c, parts)
    if c == '"' then return readString(s, i, parts) end
    if string.sub(s, i, i + 3) == "true" then return true, i + 4 end
    if string.sub(s, i, i + 4) == "false" then return false, i + 5 end
    if string.sub(s, i, i + 3) == "null" then return nil, i + 4 end
    local _, e = string.find(s, "^-?%d+%.?%d*[eE]?[+-]?%d*", i)
    local n = e and tonumber(string.sub(s, i, e))
    if not n then return nil, i, fail(i, "unexpected character") end
    return n, e + 1
end

-- One unit reads a value, key, escape or closing delimiter. The partial
-- tree stays private until the entire line passes. A frame with a key is
-- waiting for its value, including when a string spans several steps.
function Json.decoder(s)
    local stack, i, root, parts = {}, 1, nil, nil
    return function(units)
        if type(s) ~= "string" then return true, nil, "not a string" end
        for _ = 1, units do
            local parent = stack[#stack]
            local at = skip(s, i)
            local c = string.sub(s, at, at)
            if parent and not parent.key then
                if c == parent.close then
                    stack[#stack], i = nil, at + 1
                else
                    if parent.count > 0 and not parts then
                        if c ~= "," then return true, nil, fail(at, "expected , or " .. parent.close) end
                        i = at + 1
                    else
                        i = at
                    end
                    if parent.close == "}" then
                        i = skip(s, i)
                        if string.sub(s, i, i) ~= '"' then return true, nil, fail(i, "expected key") end
                        local problem
                        parent.key, i, problem, parts = readString(s, i, parts)
                        if problem then return true, nil, problem end
                        if not parts then
                            i = skip(s, i)
                            if string.sub(s, i, i) ~= ":" then return true, nil, fail(i, "expected :") end
                            i = i + 1
                        end
                    else
                        parent.key = parent.count + 1
                    end
                end
            else
                if #stack > 40 then return true, nil, fail(i, "too deep") end
                local value, problem
                if c == "{" or c == "[" then
                    value = {}
                    stack[#stack + 1] = { value = value, count = 0, close = c == "{" and "}" or "]" }
                    i = at + 1
                else
                    value, i, problem, parts = scalar(s, at, c, parts)
                    if problem then return true, nil, problem end
                end
                if not parts then
                    if parent then
                        parent.value[parent.key] = value
                        parent.key, parent.count = nil, parent.count + 1
                    else
                        root = value
                    end
                end
            end
            if not stack[1] and not parts then
                if skip(s, i) <= #s then return true, nil, fail(i, "trailing text") end
                return true, root
            end
        end
        return false
    end
end

-- Whether JSON text holds a null outside its strings. The decoder drops a null in a list (a Lua table cannot hold nil): a list
-- with one at the end reads shorter than it was written, one in the middle leaves a hole. A reader that needs every entry a
-- row declares asks this of the line first.
function Json.hasNull(s)
    local i = 1
    while true do
        local at = string.find(s, '["n]', i)
        if not at then return false end
        if string.sub(s, at, at) == '"' then
            -- Past the string, and the escapes in it.
            i = at + 1
            while true do
                local q = string.find(s, '["\\]', i)
                if not q then return false end
                if string.sub(s, q, q) == '"' then i = q + 1 break end
                i = q + 2
            end
        elseif string.sub(s, at, at + 3) == "null" then
            return true
        else
            i = at + 1
        end
    end
end

-- Returns value, or nil and a message.
function Json.decode(s)
    local step = Json.decoder(s)
    while true do
        local done, value, problem = step(256)
        if done then
            if problem then return nil, problem end
            return value
        end
    end
end

return Json
