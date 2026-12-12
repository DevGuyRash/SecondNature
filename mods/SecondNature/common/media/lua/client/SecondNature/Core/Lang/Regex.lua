-- Regular expressions that cannot hang. The pattern becomes a small machine and
-- every possible position in it is followed at once, so time grows with text length
-- times pattern length and never explodes. Sets of positions are remembered, so most
-- characters cost one table lookup. Matching ignores case. A pattern that would still
-- take long on one text, or a text too long to read within the same work, gives up on
-- it (matches returns nil) rather than take the time.
--
-- Supported: literals  .  [abc] [^a-z]  \d \w \s \D \W \S \t  \b  ^ $  ( ) (?: )  |
--            * + ? {m} {m,} {m,n} (each may be followed by ? for shortest, which
--            gives the same answer here)  and \ before any punctuation.
-- Not supported (reported, never guessed): look-around, back-references, a repeat of a
-- repeat such as a** or a*+ (other engines read the second as possessive; put the
-- first in brackets), and a brace that is not a repeat count such as {,3} (write \{).
-- Checked against Python's re module by tools/fuzz_regex.py.
--
-- `work` is all the work every test so far took, in the units of BUDGET (one position
-- followed, a character read, a new set of positions): what a caller charges for its tests
-- is the difference across them. A test also returns its own work after its answer.
local Sort = require "SecondNature/Core/Lang/Sort"
local Regex = { MAX_LENGTH = 120, MAX_PROGRAM = 400, MAX_WORK = 4000, BUDGET = 1500, work = 0 }

local function byteOf(c) return string.byte(c) end

local CLASS = {
    d = { { 48, 57 } },
    w = { { 48, 57 }, { 65, 90 }, { 97, 122 }, { 95, 95 } },
    s = { { 9, 13 }, { 32, 32 } },
}

local function inRanges(ranges, code)
    for i = 1, #ranges do
        if code >= ranges[i][1] and code <= ranges[i][2] then return true end
    end
    return false
end

-- A set is { ranges, outside = { ranges to be outside of }, invert }. Ranges keep the
-- case they were written in: [@-Z] holds @, the capitals and nothing between Z and a.
-- The text is lower case, so a letter is in the set when it or its capital is, the way
-- other engines ignore case; [^...] is applied after that.
local function rawHas(set, code)
    if inRanges(set.ranges, code) then return true end
    if set.outside then
        for i = 1, #set.outside do if not inRanges(set.outside[i], code) then return true end end
    end
    return false
end

local function setHas(set, code)
    local hit = rawHas(set, code) or (code >= 97 and code <= 122 and rawHas(set, code - 32))
    if set.invert then return not hit end
    return hit
end

local function fail(message) error("regex:" .. message, 0) end

-- Recursive descent into a tree.
local function parse(source)
    local at, n, depth = 1, #source, 0
    local alternatives

    local function peek() return at <= n and string.sub(source, at, at) or nil end

    local function escape()
        local c = string.sub(source, at + 1, at + 1)
        if c == "" then fail("ends with a backslash") end
        at = at + 2
        local class = CLASS[string.lower(c)]
        if class then
            if c == string.lower(c) then return { kind = "set", set = { ranges = class } } end
            return { kind = "set", set = { ranges = class, invert = true } }
        end
        if c == "b" then return { kind = "edge" } end
        if c == "t" then return { kind = "char", code = 9 } end
        if string.find(c, "%w") then fail("\\" .. c .. " is not supported") end
        return { kind = "char", code = byteOf(c) }
    end

    local function set()
        local out = { ranges = {} }
        at = at + 1
        if peek() == "^" then out.invert = true at = at + 1 end
        local first = true
        while true do
            local c = peek()
            if not c then fail("[ without ]") end
            if c == "]" and not first then at = at + 1 return { kind = "set", set = out } end
            first = false
            local code = nil
            if c == "\\" then
                local e = escape()
                if e.kind == "char" then code = e.code
                elseif e.kind == "set" then
                    if e.set.invert then
                        out.outside = out.outside or {}
                        out.outside[#out.outside + 1] = e.set.ranges
                    else
                        for i = 1, #e.set.ranges do out.ranges[#out.ranges + 1] = e.set.ranges[i] end
                    end
                    -- [\s-z]: a range from a class means nothing, and engines disagree
                    -- about whether the - is then a character or an error.
                    if peek() == "-" and string.sub(source, at + 1, at + 1) ~= "]" and at < n then fail("bad range") end
                else fail("\\b inside [ ]") end
            else
                code = byteOf(c)
                at = at + 1
            end
            if code then
                local last = code
                if peek() == "-" and string.sub(source, at + 1, at + 1) ~= "]" and at < n then
                    at = at + 1
                    local e = peek()
                    if e == "\\" then
                        local x = escape()
                        if x.kind ~= "char" then fail("bad range") end
                        last = x.code
                    else
                        last = byteOf(e)
                        at = at + 1
                    end
                    if last < code then fail("range backwards") end
                end
                out.ranges[#out.ranges + 1] = { code, last }
            end
        end
    end

    local function atom()
        local c = peek()
        if c == "(" then
            depth = depth + 1
            if depth > 20 then fail("too many brackets") end
            at = at + 1
            if peek() == "?" then
                if string.sub(source, at, at + 1) ~= "?:" then fail("(?...) is not supported") end
                at = at + 2
            end
            local inner = alternatives()
            if peek() ~= ")" then fail("( without )") end
            at = at + 1
            depth = depth - 1
            return inner
        elseif c == "[" then return set()
        elseif c == "\\" then return escape()
        elseif c == "." then at = at + 1 return { kind = "any" }
        elseif c == "^" then at = at + 1 return { kind = "start" }
        elseif c == "$" then at = at + 1 return { kind = "stop" }
        elseif c == "*" or c == "+" or c == "?" then fail(c .. " has nothing to repeat")
        -- Engines disagree about a brace that is not a count ({,3} is a count in Python,
        -- text in JavaScript, an error in Java), so it is not guessed.
        elseif c == "{" then fail("{ that is not a repeat count (write \\{ for a brace)") end
        at = at + 1
        return { kind = "char", code = byteOf(string.lower(c)) }
    end

    local function sequence()
        local parts = {}
        while true do
            local c = peek()
            if not c or c == "|" or c == ")" then break end
            local node = atom()
            local repeated = false
            while true do
                local q, lo, hi = peek(), nil, nil
                if q == "*" then lo, hi = 0, nil at = at + 1
                elseif q == "+" then lo, hi = 1, nil at = at + 1
                elseif q == "?" then lo, hi = 0, 1 at = at + 1
                elseif q == "{" then
                    local from, to, a, comma, b = string.find(source, "^{(%d+)(,?)(%d*)}", at)
                    if not from then break end
                    lo = tonumber(a)
                    if comma == "" then hi = lo elseif b ~= "" then hi = tonumber(b) end
                    if lo > 50 or (hi and (hi > 50 or hi < lo)) then fail("repeat count too large") end
                    at = to + 1
                else break end
                -- a** and a*+ mean different things in different engines (a*+ is
                -- possessive in Java and Python), so a repeat of a repeat needs brackets.
                if repeated then fail("a repeat cannot be repeated (put it in brackets)") end
                repeated = true
                if node.kind == "start" or node.kind == "stop" or node.kind == "edge" then fail("cannot repeat that") end
                if peek() == "?" then at = at + 1 end -- shortest or longest makes no difference here
                node = { kind = "repeat", node = node, lo = lo, hi = hi }
            end
            parts[#parts + 1] = node
        end
        return { kind = "sequence", parts = parts }
    end

    alternatives = function()
        local list = { sequence() }
        while peek() == "|" do
            at = at + 1
            list[#list + 1] = sequence()
        end
        if #list == 1 then return list[1] end
        return { kind = "either", list = list }
    end

    local tree = alternatives()
    if at <= n then fail(") without (") end
    return tree
end

-- Instructions: char, any, set, start, stop, edge, split (x, y), jump (x), match.
local function compile(tree)
    local program, work = {}, 0
    local function emit(op)
        if #program >= Regex.MAX_PROGRAM then fail("too complex") end
        program[#program + 1] = op
        return op, #program
    end
    local gen
    gen = function(node)
        -- Repeats inside repeats of nothing at all would never fill the program.
        work = work + 1
        if work > Regex.MAX_WORK then fail("too complex") end
        local kind = node.kind
        if kind == "char" then emit({ op = "char", code = node.code })
        elseif kind == "any" or kind == "start" or kind == "stop" or kind == "edge" then emit({ op = kind })
        elseif kind == "set" then
            local ranges = #node.set.ranges
            for i = 1, #(node.set.outside or {}) do ranges = ranges + #node.set.outside[i] end
            emit({ op = "set", set = node.set, cost = 1 + math.floor(ranges / 2) })
        elseif kind == "sequence" then for i = 1, #node.parts do gen(node.parts[i]) end
        elseif kind == "either" then
            local jumps = {}
            for i = 1, #node.list do
                if i < #node.list then
                    local split, at = emit({ op = "split" })
                    split.x = at + 1
                    gen(node.list[i])
                    jumps[#jumps + 1] = emit({ op = "jump" })
                    split.y = #program + 1
                else gen(node.list[i]) end
            end
            for i = 1, #jumps do jumps[i].x = #program + 1 end
        else
            for _ = 1, node.lo do gen(node.node) end
            if node.hi == nil then
                local split, at = emit({ op = "split" })
                split.x = at + 1
                gen(node.node)
                emit({ op = "jump", x = at })
                split.y = #program + 1
            else
                local splits = {}
                for _ = node.lo + 1, node.hi do
                    local split, at = emit({ op = "split" })
                    split.x = at + 1
                    splits[#splits + 1] = split
                    gen(node.node)
                end
                for i = 1, #splits do splits[i].y = #program + 1 end
            end
        end
    end
    gen(tree)
    emit({ op = "match" })
    return program
end

local function word(code)
    return code ~= nil and inRanges(CLASS.w, code)
end

-- Adds an instruction and everything reachable from it without reading a character.
-- `spend` counts the work; it is shared by everything done for one text.
local spend = { left = 0 }
local stack = {}
local function follow(program, list, mark, stamp, start, pos, text, length)
    spend.left = spend.left - 2
    for i = #stack, 1, -1 do stack[i] = nil end
    stack[1] = start
    while #stack > 0 do
        spend.left = spend.left - 1
        local pc = stack[#stack]
        stack[#stack] = nil
        if mark[pc] ~= stamp then
            mark[pc] = stamp
            local ins = program[pc]
            local op = ins.op
            if op == "jump" then stack[#stack + 1] = ins.x
            elseif op == "split" then
                stack[#stack + 1] = ins.y
                stack[#stack + 1] = ins.x
            elseif op == "start" then if pos == 1 then stack[#stack + 1] = pc + 1 end
            elseif op == "stop" then if pos == length + 1 then stack[#stack + 1] = pc + 1 end
            elseif op == "edge" then
                local before = pos > 1 and string.byte(text, pos - 1) or nil
                local after = pos <= length and string.byte(text, pos) or nil
                if word(before) ~= word(after) then stack[#stack + 1] = pc + 1 end
            elseif op == "match" then
                for i = #stack, 1, -1 do stack[i] = nil end
                return true
            else list[#list + 1] = pc end
        end
    end
    return false
end

-- Is there a match anywhere in `text`, which must already be lower case?
local function matches(self, text)
    local program, length = self.program, #text
    spend.left = Regex.BUDGET
    local current, mark = {}, {}
    for pos = 1, length + 1 do
        -- A match may begin at any position.
        if follow(program, current, mark, pos, 1, pos, text, length) then return true end
        if pos > length then break end
        local code, nextList = string.byte(text, pos), {}
        spend.left = spend.left - 1 -- every character costs a little, as in remembered
        if spend.left < 0 then return nil end
        for i = 1, #current do
            local pc = current[i]
            local ins = program[pc]
            local ok
            if ins.op == "char" then ok = ins.code == code
            elseif ins.op == "any" then ok = true
            else
                ok = setHas(ins.set, code)
                spend.left = spend.left - ins.cost
            end
            if ok and follow(program, nextList, mark, pos + 1, pc + 1, pos + 1, text, length) then return true end
        end
        current = nextList
    end
    return false
end

-- The same with remembered sets. A state is the set of instructions that could come
-- next; `match` means one way through is already complete.
local MAX_STATES = 300

local function settle(self, starts, first)
    local program, list, mark, stack, match = self.program, {}, {}, starts, false
    while #stack > 0 do
        local pc = stack[#stack]
        stack[#stack] = nil
        spend.left = spend.left - 1
        if not mark[pc] then
            mark[pc] = true
            local ins = program[pc]
            local op = ins.op
            if op == "jump" then stack[#stack + 1] = ins.x
            elseif op == "split" then
                stack[#stack + 1] = ins.y
                stack[#stack + 1] = ins.x
            elseif op == "start" then if first then stack[#stack + 1] = pc + 1 end
            elseif op == "match" then match = true
            else list[#list + 1] = pc end
        end
    end
    -- The engine's own sort: this runs inside the matcher's step budget, where a Lua merge sort costs far more than the one call; the
    -- program counters in a set are distinct whole numbers, so stability does not matter.
    table.sort(list)
    local key = table.concat(list, ",") .. (match and "!" or "")
    local state = self.states[key]
    if not state then
        if self.count >= MAX_STATES then self.states, self.count, self.begin = {}, 0, nil end
        state = { pcs = list, match = match, next = {} }
        -- A new set costs far more than following one already known.
        spend.left = spend.left - 30
        self.states[key] = state
        self.count = self.count + 1
    end
    return state
end

-- Whether the text may end here.
local function ends(self, state)
    if state.ends == nil then
        local list, mark = {}, {}
        state.ends = false
        for i = 1, #state.pcs do
            local pc = state.pcs[i]
            if self.program[pc].op == "stop" and follow(self.program, list, mark, 1, pc, 2, " ", 1) then state.ends = true end
        end
    end
    return state.ends
end

local function remembered(self, text)
    if text == "" then return matches(self, text) end
    local program = self.program
    spend.left = Regex.BUDGET
    local state = self.begin
    if not state then
        state = settle(self, { 1 }, true)
        self.begin = state
    end
    for pos = 1, #text do
        if state.match then return true end
        -- Every character costs a little, so a long text gives up too.
        spend.left = spend.left - 1
        if spend.left < 0 then return nil end
        local code = string.byte(text, pos)
        local after = state.next[code]
        if not after then
            local starts = { 1 } -- a match may begin at any position
            for i = 1, #state.pcs do
                local pc = state.pcs[i]
                local ins = program[pc]
                local op = ins.op
                if op == "set" then spend.left = spend.left - ins.cost end
                if (op == "char" and ins.code == code) or op == "any" or (op == "set" and setHas(ins.set, code)) then starts[#starts + 1] = pc + 1 end
            end
            after = settle(self, starts, false)
            state.next[code] = after
            if spend.left < 0 then return nil end
        end
        state = after
    end
    return state.match or ends(self, state)
end

-- A test, with its work added to Regex.work: the answer, then the work. A test that gave up
-- may have gone past BUDGET by the set it was working out; that is counted as done.
local function counted(test)
    return function(self, text)
        local hit = test(self, text)
        local used = Regex.BUDGET - spend.left
        Regex.work = Regex.work + used
        return hit, used
    end
end
local countedMatches, countedRemembered = counted(matches), counted(remembered)

-- Returns a compiled expression with :matches(lowerCaseText) (the answer, true, false or nil
-- when too slow to say, then the work it took), or nil and why not.
function Regex.compile(source)
    if source == "" then return nil, "empty" end
    if #source > Regex.MAX_LENGTH then return nil, "too long" end
    local ok, result = pcall(function() return compile(parse(source)) end)
    if not ok then
        local _, to = string.find(tostring(result), "regex:", 1, true)
        return nil, to and string.sub(tostring(result), to + 1) or tostring(result)
    end
    -- Word edges depend on the character before as well, which a set does not hold.
    local edges = false
    for i = 1, #result do if result[i].op == "edge" then edges = true end end
    return { program = result, matches = edges and countedMatches or countedRemembered, states = {}, count = 0, source = source }
end

return Regex
