local Num = require "SecondNature/Core/Lang/Num"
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
    if not Num.finite(n, -math.huge, math.huge) then return "null" end
    if n == math.floor(n) and n > -1e15 and n < 1e15 then
        return string.format("%d", n)
    end
    return (string.gsub(string.gsub(string.format("%.8f", n), "0+$", ""), "%.$", ""))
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

local function fail(at, what) return { problem = what .. " at " .. tostring(at) } end

local function skip(s, i)
    local _, e = string.find(s, "^[ \n\r\t]*", i)
    return (e or i - 1) + 1
end

local UNESC = { b = "\b", f = "\f", n = "\n", r = "\r", t = "\t", ['"'] = '"', ["\\"] = "\\", ["/"] = "/" }

local function readString(s, i)
    local parts, from = {}, i + 1
    local at = from
    while true do
        local c = string.find(s, '["\\]', at)
        if not c then return nil, i, fail(i, "unterminated string") end
        if string.sub(s, c, c) == '"' then
            parts[#parts + 1] = string.sub(s, from, c - 1)
            return table.concat(parts), c + 1
        end
        parts[#parts + 1] = string.sub(s, from, c - 1)
        local e = string.sub(s, c + 1, c + 1)
        if e == "u" then
            local code = tonumber(string.sub(s, c + 2, c + 5), 16)
            if not code then return nil, i, fail(c, "bad escape") end
            parts[#parts + 1] = code < 128 and string.char(code) or "?"
            from = c + 6
        elseif UNESC[e] then
            parts[#parts + 1] = UNESC[e]
            from = c + 2
        else
            return nil, i, fail(c, "bad escape")
        end
        at = from
    end
end

local read
read = function(s, i, depth)
    if depth > 40 then return nil, i, fail(i, "too deep") end
    i = skip(s, i)
    local c = string.sub(s, i, i)
    if c == '"' then return readString(s, i) end
    if c == "{" or c == "[" then
        local object = c == "{"
        local close = object and "}" or "]"
        local out, n = {}, 0
        i = skip(s, i + 1)
        if string.sub(s, i, i) == close then return out, i + 1 end
        while true do
            local key, value, problem
            if object then
                i = skip(s, i)
                if string.sub(s, i, i) ~= '"' then return nil, i, fail(i, "expected key") end
                key, i, problem = readString(s, i)
                if problem then return nil, i, problem end
                i = skip(s, i)
                if string.sub(s, i, i) ~= ":" then return nil, i, fail(i, "expected :") end
                i = i + 1
            end
            value, i, problem = read(s, i, depth + 1)
            if problem then return nil, i, problem end
            if object then out[key] = value else n = n + 1 out[n] = value end
            i = skip(s, i)
            local d = string.sub(s, i, i)
            if d == close then return out, i + 1 end
            if d ~= "," then return nil, i, fail(i, "expected , or " .. close) end
            i = i + 1
        end
    end
    if string.sub(s, i, i + 3) == "true" then return true, i + 4 end
    if string.sub(s, i, i + 4) == "false" then return false, i + 5 end
    if string.sub(s, i, i + 3) == "null" then return nil, i + 4 end
    local _, e = string.find(s, "^-?%d+%.?%d*[eE]?[+-]?%d*", i)
    local n = e and tonumber(string.sub(s, i, e))
    if not n then return nil, i, fail(i, "unexpected character") end
    return n, e + 1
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
    if type(s) ~= "string" then return nil, "not a string" end
    local value, at, problem = read(s, 1, 0)
    if problem then return nil, problem.problem end
    if skip(s, at) <= #s then return nil, "trailing text at " .. tostring(at) end
    return value
end

return Json
