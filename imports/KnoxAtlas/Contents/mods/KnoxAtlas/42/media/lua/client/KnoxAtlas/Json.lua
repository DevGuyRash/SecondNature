local JobBoundary=require "KnoxAtlas/JobBoundary"
local Text=require "KnoxAtlas/Text"
local Json = {}

Json.null = {}
local arrayMeta, objectMeta = {}, {}
local defaults = {maxBytes = 8388608, maxDepth = 48, maxNodes = 500000,
    maxString = 262144, maxContainer = 100000}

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

local function inert(meta)
    if getmetatable(meta) ~= nil then return false end
    for _ in pairs(meta) do return false end
    return true
end

function Json.isDataTable(value)
    if type(value) ~= "table" or value == Json.null then return false end
    local meta = getmetatable(value)
    if meta == nil then return true end
    if (meta ~= arrayMeta and meta ~= objectMeta) or not inert(meta) then return false end
    -- A foreign protected metatable can return an owned marker through __metatable.
    local ok = pcall(setmetatable, value, meta)
    return ok
end

local function mark(value, meta)
    value = value or {}
    if not inert(meta) or not Json.isDataTable(value) then JobBoundary.fail("JSON type markers require plain data tables", 0) end
    return setmetatable(value, meta)
end

function Json.array(value) return mark(value, arrayMeta) end
function Json.object(value) return mark(value, objectMeta) end

function Json.isArray(value)
    return type(value) == "table" and getmetatable(value) == arrayMeta and Json.isDataTable(value)
end

local function limitsFor(options)
    local limits = {}
    for key, value in pairs(defaults) do
        local n = options and options[key] or value
        if type(n) ~= "number" or n < 1 or n ~= math.floor(n) or n > value * 8 then
            JobBoundary.fail("invalid JSON limit " .. key, 0)
        end
        limits[key] = n
    end
    return limits
end

local function finite(n)
    return n == n and n ~= math.huge and n ~= -math.huge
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

local function utf8Length(text, at)
    local a, b, c, d = text:byte(at, at + 3)
    if a < 128 then return 1 end
    local function continuation(n) return n and n >= 128 and n <= 191 end
    if a >= 194 and a <= 223 and continuation(b) then return 2 end
    if a >= 224 and a <= 239 and continuation(b) and continuation(c)
        and (a ~= 224 or b >= 160) and (a ~= 237 or b <= 159) then return 3 end
    if a >= 240 and a <= 244 and continuation(b) and continuation(c) and continuation(d)
        and (a ~= 240 or b >= 144) and (a ~= 244 or b <= 143) then return 4 end
    JobBoundary.fail("invalid UTF-8 at byte " .. at, 0)
end

local function makeJob(key, signature, run)
    local cancelled, complete, result, failure = false, false, nil, nil
    local progress = 0
    local thread = JobBoundary.create(function()
        return run(function(p)
            progress = p or progress
            coroutine.yield()
        end)
    end)
    return {key = key, priority = 3, signature = signature,
        cancel = function() cancelled = true end,
        step = function(maxOps, budget)
            if cancelled then return {done = true, progress = progress, error = "cancelled"} end
            if not complete then
                local ops = math.max(1, math.min(100000, math.floor(tonumber(maxOps) or 128)))
                for _ = 1, ops do
                    local ok, value = JobBoundary.resume(thread)
                    if not ok then failure, complete = tostring(value), true; break end
                    if coroutine.status(thread) == "dead" then result, complete, progress = value, true, 1; break end
                    if budget and budget.clock() >= budget.deadline then break end
                end
            end
            return {done = complete, progress = progress, result = result, error = failure}
        end}
end

function Json.decodeJob(text, options)
    return makeJob("json-decode", "json:" .. tostring(type(text) == "string" and #text or 0), function(yield)
        local limits = limitsFor(options)
        if type(text) ~= "string" then JobBoundary.fail("JSON input must be text", 0) end
        local bytes,conversionError=Text.toBytes(text,limits.maxBytes,yield)
        if not bytes then JobBoundary.fail(conversionError) end
        text=bytes
        local size, at, nodes, ticks = #text, 1, 0, 0
        if size > limits.maxBytes then JobBoundary.fail("JSON byte limit exceeded", 0) end
        local function work(n)
            ticks = ticks + (n or 1)
            if ticks >= 128 then ticks = 0; yield(at / math.max(1, size)) end
        end
        local function fail(message) JobBoundary.fail(message .. " at byte " .. at, 0) end
        local function space()
            while at <= size do
                local b = text:byte(at)
                if b ~= 32 and b ~= 9 and b ~= 10 and b ~= 13 then break end
                at = at + 1; work()
            end
        end
        local escapes = {['"'] = '"', ['\\'] = '\\', ['/'] = '/', b = '\b', f = '\f', n = '\n', r = '\r', t = '\t'}
        local function hex()
            local part = text:sub(at, at + 3)
            if #part ~= 4 or not part:match("^%x%x%x%x$") then fail("invalid Unicode escape") end
            at = at + 4
            return tonumber(part, 16)
        end
        local scanText, scanFirst, scanLast = "", 1, 0
        local function str()
            at = at + 1
            local start = at
            while at <= size do
                if at < scanFirst or at > scanLast then
                    scanFirst = at
                    scanLast = math.min(size, at + math.min(8192, limits.maxString + 1) - 1)
                    scanText = text:sub(scanFirst, scanLast)
                end
                local quote = scanText:find('"', at - scanFirst + 1, true)
                local last = quote and scanFirst + quote - 2 or scanLast
                local part = text:sub(at, last)
                if part:find("[^%z\1-\127]") or part:find("[%z\1-\31\\]") then break end
                if last - start + 1 > limits.maxString then
                    at = start + limits.maxString + 1
                    fail("JSON string limit exceeded")
                end
                local width = last - at + 1
                at = last + 1
                if quote then
                    local result = text:sub(start, at - 1)
                    at = at + 1
                    work(width + 1)
                    return result
                end
                work(width)
            end
            at = start
            local append, finish = buffer()
            local count = 0
            while at <= size do
                local b = text:byte(at)
                if b == 34 then
                    at=at+1
                    local value,failure=Text.fromBytes(finish(),limits.maxString,yield)
                    if not value then fail(failure) end
                    return value
                end
                local part
                if b == 92 then
                    at = at + 1
                    local escape = text:sub(at, at)
                    at = at + 1
                    if escape == "u" then
                        local code = hex()
                        if code >= 55296 and code <= 56319 then
                            if text:sub(at, at + 1) ~= "\\u" then fail("missing low surrogate") end
                            at = at + 2
                            local low = hex()
                            if low < 56320 or low > 57343 then fail("invalid low surrogate") end
                            code = 65536 + (code - 55296) * 1024 + low - 56320
                        elseif code >= 56320 and code <= 57343 then fail("unexpected low surrogate") end
                        part = utf8(code)
                    else
                        part = escapes[escape]
                        if not part then fail("invalid string escape") end
                    end
                elseif b < 32 then fail("unescaped string control")
                else
                    local width = utf8Length(text, at)
                    part = text:sub(at, at + width - 1)
                    at = at + width
                end
                count = count + #part
                if count > limits.maxString then fail("JSON string limit exceeded") end
                append(part)
                work()
            end
            fail("unterminated string")
        end
        local function number()
            local start = at
            if text:sub(at, at) == "-" then at = at + 1 end
            local digit = text:sub(at, at)
            if digit == "0" then
                at = at + 1
                if text:sub(at, at):match("%d") then fail("leading zero") end
            elseif digit:match("[1-9]") then
                repeat at = at + 1; work() until not text:sub(at, at):match("%d")
            else fail("invalid number") end
            if text:sub(at, at) == "." then
                at = at + 1
                if not text:sub(at, at):match("%d") then fail("missing fractional digit") end
                repeat at = at + 1; work() until not text:sub(at, at):match("%d")
            end
            if text:sub(at, at):match("[eE]") then
                at = at + 1
                if text:sub(at, at):match("[+-]") then at = at + 1 end
                if not text:sub(at, at):match("%d") then fail("missing exponent digit") end
                repeat at = at + 1; work() until not text:sub(at, at):match("%d")
            end
            if at - start > 128 then fail("number token too long") end
            local n = tonumber(text:sub(start, at - 1))
            if not n or not finite(n) then fail("number outside finite range") end
            return n
        end
        local value
        value = function(depth)
            if depth > limits.maxDepth then fail("JSON depth limit exceeded") end
            nodes = nodes + 1
            if nodes > limits.maxNodes then fail("JSON node limit exceeded") end
            work(32); space()
            local c = text:sub(at, at)
            if c == '"' then return str() end
            if c == "{" or c == "[" then
                local object = c == "{"
                local out = object and Json.object() or Json.array()
                local closing, count = object and "}" or "]", 0
                at = at + 1; space()
                if text:sub(at, at) == closing then at = at + 1; return out end
                while true do
                    count = count + 1
                    if count > limits.maxContainer then fail("JSON container limit exceeded") end
                    local key = count
                    if object then
                        if text:sub(at, at) ~= '"' then fail("expected object key") end
                        key = str()
                        if out[key] ~= nil then fail("duplicate object key") end
                        space()
                        if text:sub(at, at) ~= ":" then fail("expected colon") end
                        at = at + 1
                    end
                    out[key] = value(depth + 1); space()
                    c = text:sub(at, at); at = at + 1
                    if c == closing then return out end
                    if c ~= "," then fail("expected comma or closing delimiter") end
                    space()
                end
            end
            for literal, parsed in pairs({["true"] = true, ["false"] = false, ["null"] = Json.null}) do
                if text:sub(at, at + #literal - 1) == literal then at = at + #literal; return parsed end
            end
            if c == "-" or c:match("%d") then return number() end
            fail("expected JSON value")
        end
        local out = value(1)
        space()
        if at <= size then fail("trailing JSON input") end
        return out
    end)
end

function Json.encodeJob(value, options)
    return makeJob("json-encode", "json-encode", function(yield)
        local limits, seen, bytes, nodes, ticks = limitsFor(options), {}, 0, 0, 0
        local write, finish = buffer()
        local function work(n)
            ticks = ticks + (n or 1)
            if ticks >= 128 then ticks = 0; yield() end
        end
        local function append(text)
            bytes = bytes + #text
            if bytes > limits.maxBytes then JobBoundary.fail("JSON byte limit exceeded", 0) end
            write(text)
        end
        local escapes = {[34] = '\\"', [92] = '\\\\', [8] = '\\b', [12] = '\\f', [10] = '\\n', [13] = '\\r', [9] = '\\t'}
        local function str(text)
            local bytes,failure=Text.toBytes(text,limits.maxString,yield)
            if not bytes then JobBoundary.fail(failure) end
            text=bytes
            append('"')
            local at,start=1,1
            while at <= #text do
                local b = text:byte(at)
                local escape = escapes[b]
                if b >= 32 and b < 128 and not escape then
                    local last = math.min(at + 8191, #text)
                    local part = at == 1 and last == #text and text or text:sub(at, last)
                    local special = part:find('[%z\1-\31"\\]')
                    local high = part:find("[^%z\1-\127]")
                    local width = math.min(special or #part + 1, high or #part + 1) - 1
                    at = at + width
                    work(width)
                else
                    if b < 32 or escape then
                        if at>start then append(text:sub(start,at-1)) end
                        append(escape or string.format("\\u%04x", b))
                        at=at+1; start=at
                    else
                        if at>start then append(text:sub(start,at-1)) end
                        local width=utf8Length(text,at)
                        local code=b%(2^(8-width-1))
                        for i=1,width-1 do code=code*64+text:byte(at+i)%64 end
                        if code<65536 then append(string.format("\\u%04x",code))
                        else
                            code=code-65536
                            append(string.format("\\u%04x\\u%04x",55296+math.floor(code/1024),56320+code%1024))
                        end
                        at=at+width; start=at
                    end
                    work()
                end
            end
            if start<=#text then append(text:sub(start)) end
            append('"')
        end
        local encode
        encode = function(item, depth)
            if depth > limits.maxDepth then JobBoundary.fail("JSON depth limit exceeded", 0) end
            nodes = nodes + 1
            if nodes > limits.maxNodes then JobBoundary.fail("JSON node limit exceeded", 0) end
            work()
            local kind = type(item)
            if item == Json.null then append("null")
            elseif kind == "boolean" then append(item and "true" or "false")
            elseif kind == "number" then
                if not finite(item) then JobBoundary.fail("non-finite JSON number", 0) end
                local text = item == 0 and "0" or string.format("%.17g", item)
                if not text:match("^[%d%.eE%+%-]+$") then JobBoundary.fail("non-JSON numeric locale", 0) end
                append(text)
            elseif kind == "string" then str(item)
            elseif kind == "table" then
                if not Json.isDataTable(item) then JobBoundary.fail("metatables are not JSON data", 0) end
                if seen[item] then JobBoundary.fail("cyclic JSON data", 0) end
                seen[item] = true
                local keys, count, maxIndex, numeric = {}, 0, 0, true
                for key in pairs(item) do
                    count = count + 1
                    if count > limits.maxContainer then JobBoundary.fail("JSON container limit exceeded", 0) end
                    if type(key) ~= "number" or key < 1 or key ~= math.floor(key) then numeric = false
                    else maxIndex = math.max(maxIndex, key) end
                    keys[#keys + 1] = key; work()
                end
                local meta = getmetatable(item)
                local isArray = meta == arrayMeta or (meta ~= objectMeta and count > 0 and numeric)
                if isArray then
                    if not numeric or maxIndex ~= count then JobBoundary.fail("sparse or mixed JSON array", 0) end
                    append("[")
                    for i = 1, count do
                        if i > 1 then append(",") end
                        encode(item[i], depth + 1)
                    end
                    append("]")
                else
                    for _, key in ipairs(keys) do
                        if type(key) ~= "string" then JobBoundary.fail("JSON object keys must be strings", 0) end
                    end
                    local width, scratch = 1, {}
                    while width < #keys do
                        for first = 1, #keys, width * 2 do
                            local a, b = first, first + width
                            local aEnd, bEnd = math.min(first + width - 1, #keys), math.min(first + width * 2 - 1, #keys)
                            for target = first, bEnd do
                                if a <= aEnd and (b > bEnd or keys[a] < keys[b]) then scratch[target] = keys[a]; a = a + 1
                                else scratch[target] = keys[b]; b = b + 1 end
                                work()
                            end
                        end
                        keys, scratch, width = scratch, keys, width * 2
                    end
                    append("{")
                    for i, key in ipairs(keys) do
                        if i > 1 then append(",") end
                        str(key); append(":"); encode(item[key], depth + 1)
                    end
                    append("}")
                end
                seen[item] = nil
            else JobBoundary.fail("unsupported JSON type " .. kind, 0) end
        end
        encode(value, 1)
        return finish()
    end)
end

local function finish(job)
    while true do
        local status = job.step(4096)
        if status.done then return status.result, status.error end
    end
end

function Json.decode(text, options) return finish(Json.decodeJob(text, options)) end
function Json.encode(value, options) return finish(Json.encodeJob(value, options)) end

function Json.checksum(text, yield)
    local bytes,failure=Text.toBytes(text,nil,yield)
    if not bytes then return nil,failure end
    text=bytes
    local a, b = 1, 0
    for i = 1, #text do
        a = (a + text:byte(i)) % 65521
        b = (b + a) % 65521
        if yield and i % 4096 == 0 then yield() end
    end
    return string.format("%08x", b * 65536 + a)
end

return Json
