local JobBoundary=require "KnoxAtlas/JobBoundary"
local Text=require "KnoxAtlas/Text"
local Regex = {}

Regex.semantics = {
    engine = "bounded Thompson NFA",
    encoding = "UTF-8 bytes, without Unicode normalization; dot, classes and repetition consume bytes",
    caseFolding = "ASCII A-Z only with i; other UTF-8 bytes compare exactly",
    flags = "i = ASCII ignore case, m = line anchors, s = dot includes newline",
    anchors = "^ and $ match absolute input boundaries unless m is set; word boundaries use ASCII letters, digits and underscore",
    supported = "literals, ., (...), (?:...), |, [...], [^...], ^, $, *, +, ?, {n}, {n,}, {n,m}, lazy suffix ?, \\d \\D \\w \\W \\s \\S \\b \\B \\n \\r \\t \\f \\v \\xHH and escaped punctuation",
    unsupported = "backreferences, lookaround, inline flags, named groups, Unicode properties and capture extraction",
    defaults = {maxPattern=1024, maxStates=2048, maxInput=16384, maxOps=2000000, maxRepeat=128, maxDepth=64}
}

local function fold(byte)
    if byte and byte >= 65 and byte <= 90 then return byte + 32 end
    return byte
end

local function word(byte)
    return byte and ((byte >= 65 and byte <= 90) or (byte >= 97 and byte <= 122)
        or (byte >= 48 and byte <= 57) or byte == 95) or false
end

local function limitsFor(input)
    if input~=nil and type(input)~="table" then return nil, "Regex limits must be a table" end
    local result = {}
    for key, default in pairs(Regex.semantics.defaults) do
        local value = input and input[key] or default
        if type(value) ~= "number" or value ~= value or value < 1 or value > default * 16 then
            return nil, "Invalid regex limit " .. key
        end
        result[key] = math.floor(value)
    end
    return result
end

local function classSet(letter)
    local set = {}
    local lower = string.lower(letter)
    for byte = 0, 255 do
        local yes = lower == "d" and byte >= 48 and byte <= 57
            or lower == "w" and word(byte)
            or lower == "s" and (byte == 32 or (byte >= 9 and byte <= 13))
        if letter ~= lower then yes = not yes end
        if yes then set[byte] = true end
    end
    return set
end

function Regex.compile(pattern, flags, suppliedLimits)
    if type(pattern) ~= "string" then return nil, "Regex pattern must be text" end
    if flags == nil then flags = "" end
    if type(flags) ~= "string" then return nil, "Regex flags must be text" end
    local limits, limitError = limitsFor(suppliedLimits)
    if not limits then return nil, limitError end
    local sourcePattern=pattern
    local bytes,conversionError=Text.toBytes(pattern,limits.maxPattern)
    if not bytes then return nil,conversionError end
    pattern=bytes
    if #pattern > limits.maxPattern then return nil, "Regex pattern exceeds the byte limit" end
    local options = {}
    for i = 1, #flags do
        local flag = flags:sub(i, i)
        if flag ~= "i" and flag ~= "m" and flag ~= "s" then return nil, "Unsupported regex flag '" .. flag .. "'; use i, m or s" end
        if options[flag] then return nil, "Duplicate regex flag '" .. flag .. "'" end
        options[flag] = true
    end
    local position, depth = 1, 0
    local function fail(message)
        JobBoundary.fail(message .. " at byte " .. position)
    end
    local function peek() return pattern:sub(position, position) end
    local function escape(inClass)
        position = position + 1
        local value = peek()
        if value == "" then fail("Unfinished escape") end
        position = position + 1
        if value >= "1" and value <= "9" then fail("Backreferences are unsupported; use repeated literals or an alternation") end
        if value == "d" or value == "D" or value == "w" or value == "W" or value == "s" or value == "S" then
            return {type="class", set=classSet(value)}
        end
        if value == "b" then
            if inClass then return {type="byte", byte=8} end
            return {type="assert", kind="word"}
        end
        if value == "B" and not inClass then return {type="assert", kind="notword"} end
        local simple = {n=10, r=13, t=9, f=12, v=11, ["0"]=0}
        if simple[value] then return {type="byte", byte=simple[value]} end
        if value == "x" then
            local hex = pattern:sub(position, position + 1)
            if #hex ~= 2 or not hex:match("^[%da-fA-F][%da-fA-F]$") then fail("Expected two hexadecimal digits after \\x") end
            position = position + 2
            return {type="byte", byte=tonumber(hex, 16)}
        end
        if value:match("^[A-Za-z]$") then fail("Unsupported escape \\" .. value .. "; Unicode properties and special assertions are unsupported") end
        return {type="byte", byte=value:byte()}
    end
    local function characterClass()
        position = position + 1
        local negate = false
        if peek() == "^" then negate = true; position = position + 1 end
        local set, entries = {}, 0
        local function element()
            if peek() == "\\" then return escape(true) end
            local byte = pattern:byte(position)
            if not byte then fail("Unclosed character class") end
            position = position + 1
            return {type="byte", byte=byte}
        end
        while peek() ~= "]" or entries == 0 do
            if peek() == "" then fail("Unclosed character class") end
            local first = element()
            if peek() == "-" and pattern:sub(position + 1, position + 1) ~= "]" then
                position = position + 1
                local last = element()
                if first.type ~= "byte" or last.type ~= "byte" then fail("Character-class ranges require literal byte endpoints") end
                if first.byte > last.byte then fail("Reversed character-class range") end
                for byte = first.byte, last.byte do set[byte] = true end
            elseif first.type == "class" then
                for byte in pairs(first.set) do set[byte] = true end
            else
                set[first.byte] = true
            end
            entries = entries + 1
        end
        position = position + 1
        return {type="class", set=set, negate=negate}
    end
    local expression
    local function atom()
        local value = peek()
        if value == "(" then
            depth = depth + 1
            if depth > limits.maxDepth then fail("Regex group nesting exceeds the limit") end
            position = position + 1
            if peek() == "?" then
                if pattern:sub(position, position + 1) == "?:" then position = position + 2
                else fail("Lookaround, lookbehind, named groups and inline flags are unsupported; use a normal or (?:...) group") end
            end
            local node = expression()
            if peek() ~= ")" then fail("Unclosed group") end
            position = position + 1
            depth = depth - 1
            return node
        elseif value == "[" then return characterClass()
        elseif value == "\\" then return escape(false)
        elseif value == "." then position = position + 1; return {type="any"}
        elseif value == "^" then position = position + 1; return {type="assert", kind="start"}
        elseif value == "$" then position = position + 1; return {type="assert", kind="end"}
        elseif value == "*" or value == "+" or value == "?" or value == "{" then fail("Repetition has no preceding expression")
        elseif value == "}" or value == "]" then fail("Unescaped closing delimiter")
        end
        position = position + 1
        return {type="byte", byte=value:byte()}
    end
    local function repeated()
        local node = atom()
        local value = peek()
        local minimum, maximum
        if value == "*" then minimum, maximum = 0, false; position = position + 1
        elseif value == "+" then minimum, maximum = 1, false; position = position + 1
        elseif value == "?" then minimum, maximum = 0, 1; position = position + 1
        elseif value == "{" then
            position = position + 1
            local function integer()
                local start = position
                while peek():match("^%d$") do position = position + 1 end
                if start == position then fail("Expected a repetition count") end
                local number = tonumber(pattern:sub(start, position - 1))
                if not number or number > limits.maxRepeat then fail("Repetition count exceeds the limit") end
                return number
            end
            minimum = integer()
            maximum = minimum
            if peek() == "," then
                position = position + 1
                if peek() == "}" then maximum = false else maximum = integer() end
            end
            if peek() ~= "}" then fail("Unclosed repetition") end
            position = position + 1
            if maximum and maximum < minimum then fail("Repetition maximum is below its minimum") end
        end
        if minimum then
            node = {type="repeat", child=node, minimum=minimum, maximum=maximum}
            if peek() == "?" then position = position + 1 end
            value = peek()
            if value == "*" or value == "+" or value == "?" or value == "{" then fail("Repeated repetition operators are unsupported") end
        end
        return node
    end
    local function sequence()
        local nodes = {}
        while peek() ~= "" and peek() ~= ")" and peek() ~= "|" do nodes[#nodes + 1] = repeated() end
        return {type="sequence", children=nodes}
    end
    expression = function()
        local nodes = {sequence()}
        while peek() == "|" do position = position + 1; nodes[#nodes + 1] = sequence() end
        if #nodes == 1 then return nodes[1] end
        return {type="alternate", children=nodes}
    end
    local parser = JobBoundary.create(expression)
    local ok, ast = JobBoundary.resume(parser)
    if not ok then return nil, coroutine.status(parser) == "suspended" and ast or "Could not parse regex" end
    if position <= #pattern then return nil, "Unexpected ')' at byte " .. position end
    local states = {}
    local function emit(state)
        if #states >= limits.maxStates then fail("Compiled regex exceeds the state limit") end
        states[#states + 1] = state
        return #states
    end
    local function patch(outputs, target)
        for i = 1, #outputs do states[outputs[i][1]][outputs[i][2]] = target end
    end
    local function join(left, right)
        for i = 1, #right do left[#left + 1] = right[i] end
        return left
    end
    local compile
    local function concatenate(left, right)
        if not left then return right end
        patch(left.outputs, right.start)
        return {start=left.start, outputs=right.outputs}
    end
    compile = function(node)
        if node.type == "sequence" then
            local result
            for i = 1, #node.children do result = concatenate(result, compile(node.children[i])) end
            if result then return result end
            local index = emit({op="epsilon"})
            return {start=index, outputs={{index, "out"}}}
        elseif node.type == "alternate" then
            local result = compile(node.children[1])
            for i = 2, #node.children do
                local right = compile(node.children[i])
                result = {start=emit({op="split", out=result.start, out1=right.start}), outputs=join(result.outputs, right.outputs)}
            end
            return result
        elseif node.type == "repeat" then
            local result
            for _ = 1, node.minimum do result = concatenate(result, compile(node.child)) end
            if node.maximum == false then
                local child = compile(node.child)
                local split = emit({op="split", out=child.start})
                patch(child.outputs, split)
                result = concatenate(result, {start=split, outputs={{split, "out1"}}})
            else
                for _ = node.minimum + 1, node.maximum do
                    local child = compile(node.child)
                    local split = emit({op="split", out=child.start})
                    result = concatenate(result, {start=split, outputs=join(child.outputs, {{split, "out1"}})})
                end
            end
            if result then return result end
            return compile({type="sequence", children={}})
        end
        local state = {op=node.type, byte=node.byte, kind=node.kind}
        if node.type == "class" then
            state.set = {}
            for byte = 0, 255 do
                local yes = node.set[byte] or false
                if options.i and ((byte >= 65 and byte <= 90) or (byte >= 97 and byte <= 122)) then
                    yes = yes or node.set[fold(byte)] or node.set[fold(byte) - 32] or false
                end
                if node.negate then yes = not yes end
                if yes then state.set[byte] = true end
            end
        end
        if node.type == "byte" and options.i then state.byte = fold(state.byte) end
        local index = emit(state)
        return {start=index, outputs={{index, "out"}}}
    end
    local compiler = JobBoundary.create(function() return compile(ast) end)
    local built, fragment = JobBoundary.resume(compiler)
    if not built then return nil, coroutine.status(compiler) == "suspended" and fragment or "Could not compile regex" end
    if #states >= limits.maxStates then return nil, "Compiled regex exceeds the state limit" end
    local accept = emit({op="match"})
    patch(fragment.outputs, accept)
    return {pattern=sourcePattern, flags=flags, states=states, start=fragment.start, options=options, limits=limits}
end

function Regex.newMatcher(program, text)
    if type(program) ~= "table" or type(program.states) ~= "table" or not program.start then return nil, "Expected a compiled regex" end
    if type(text) ~= "string" then return nil, "Regex input must be text" end
    if #text > program.limits.maxInput then return nil, "Regex input exceeds the byte limit; refine or increase the input limit" end
    local operations, done, result, failure, canceled = 0, false, nil, nil, false
    local worker = JobBoundary.create(function()
        local bytes,conversionError=Text.toBytes(text,program.limits.maxInput,function() coroutine.yield() end)
        if not bytes then JobBoundary.fail(conversionError) end
        text=bytes
        local seeds = {program.start}
        for position = 1, #text + 1 do
            local seen, active = {}, {}
            while #seeds > 0 do
                local index = table.remove(seeds)
                coroutine.yield()
                if not seen[index] then
                    seen[index] = true
                    local state = program.states[index]
                    if state.op == "match" then return true
                    elseif state.op == "split" then
                        seeds[#seeds + 1] = state.out
                        seeds[#seeds + 1] = state.out1
                    elseif state.op == "epsilon" then seeds[#seeds + 1] = state.out
                    elseif state.op == "assert" then
                        local yes = false
                        if state.kind == "start" then yes = position == 1 or program.options.m and text:byte(position - 1) == 10
                        elseif state.kind == "end" then yes = position == #text + 1 or program.options.m and text:byte(position) == 10
                        elseif state.kind == "word" then yes = word(text:byte(position - 1)) ~= word(text:byte(position))
                        elseif state.kind == "notword" then yes = word(text:byte(position - 1)) == word(text:byte(position)) end
                        if yes then seeds[#seeds + 1] = state.out end
                    else active[#active + 1] = index end
                end
            end
            if position <= #text then
                local byte = text:byte(position)
                for i = 1, #active do
                    coroutine.yield()
                    local state = program.states[active[i]]
                    if state.op == "byte" and (program.options.i and fold(byte) or byte) == state.byte
                        or state.op == "class" and state.set[byte]
                        or state.op == "any" and (program.options.s or byte ~= 10) then
                        seeds[#seeds + 1] = state.out
                    end
                end
                seeds[#seeds + 1] = program.start
            end
        end
        return false
    end)
    local matcher = {}
    function matcher.step(maxOps)
        if canceled and not done then done, failure = true, "Regex match canceled" end
        local budget = tonumber(maxOps) or 1024
        if budget~=budget or budget<0 then budget=0 end
        budget=math.floor(math.min(budget,65536))
        while not done and budget > 0 do
            if operations >= program.limits.maxOps then done, failure = true, "Regex operation limit exceeded; refine the pattern or continue with a larger limit"; break end
            operations, budget = operations + 1, budget - 1
            local ok, value = JobBoundary.resume(worker)
            if not ok then done, failure = true, "Regex evaluation failed"
            elseif coroutine.status(worker) == "dead" then done, result = true, value end
        end
        return {done=done, result=result, error=failure, operations=operations}
    end
    function matcher.cancel() canceled = true end
    return matcher
end

function Regex.match(program, text, maxOps)
    local matcher, err = Regex.newMatcher(program, text)
    if not matcher then return nil, err end
    local remaining=tonumber(maxOps) or program.limits.maxOps
    if remaining~=remaining or remaining<0 then remaining=0 end
    remaining=math.min(remaining,program.limits.maxOps)
    local previous=0
    while remaining>0 do
        local update=matcher.step(remaining)
        if update.done then return update.result,update.error end
        local used=update.operations-previous
        previous=update.operations
        if used==0 then break end
        remaining=remaining-used
    end
    return nil, "Regex operation budget exhausted; use newMatcher to continue"
end

return Regex
