-- One stable sort. The game's table.sort is an unstable quicksort that goes quadratic on ordered input, and each
-- interpreter (Kahlua, LuaJIT) orders equals its own way; a bottom-up merge sort keeps equals in the order they came in
-- and compares the same pairs everywhere. Pure Lua.
local Sort = {}

-- Moves a step makes when it is not told how many (a Kahlua move costs 5 to 10 times a plain Lua one).
Sort.STEP = 100

local function lower(a, b) return a < b end

-- The plain comparison, for a caller that sorts by < and says so (a parameter left out can read as a stale value in Kahlua).
Sort.lower = lower

-- A step function that sorts `list` in place a few moves at a time. step(units, over) does up to `units` moves
-- (Sort.STEP by default), stopping early when the optional over() says the frame's time is up, and returns
-- `finished, done`: whether the list is sorted, and how many moves this step made. Merges ping-pong between the list
-- and one scratch array, so a list is valid only once the job has finished: a job whose `less` throws, or that is
-- abandoned, leaves the list half merged.
function Sort.job(list, less)
    if type(less) ~= "function" then less = lower end
    local count = #list
    local src, dst = list, {}
    local width, lo = 1, 1
    local a, b, mid, hi, to
    local copyAt
    local finished = count < 2
    return function(units, over)
        local done, budget = 0, units or Sort.STEP
        while not finished and done < budget do
            if copyAt then
                list[copyAt] = src[copyAt]
                copyAt, done = copyAt + 1, done + 1
                if copyAt > count then finished = true end
            elseif lo > count then
                src, dst = dst, src
                width, lo = width * 2, 1
                if width >= count then
                    if src == list then finished = true else copyAt = 1 end
                end
            elseif not a then
                mid, hi = math.min(lo + width, count + 1), math.min(lo + 2 * width, count + 1)
                a, b, to = lo, mid, lo
            else
                -- The right element goes first only when it is strictly less: equals keep their order.
                if a < mid and (b >= hi or not less(src[b], src[a])) then
                    dst[to], a = src[a], a + 1
                else
                    dst[to], b = src[b], b + 1
                end
                to, done = to + 1, done + 1
                if to >= hi then lo, a = hi, nil end
            end
            if done > 0 and type(over) == "function" and over() then break end
        end
        return finished, done
    end
end

-- Sort in place and return the list. `less` defaults to <. `pause`, if given, is called between moves so a planner
-- running in slices can give the frame back.
function Sort.sort(list, less, pause)
    local step = Sort.job(list, less)
    if type(pause) ~= "function" then
        step(math.huge)
        return list
    end
    while not step(1) do pause() end
    return list
end

-- Sort by keys computed once per value. key(value) gives up to three values, compared in turn; with no key the
-- values are their own key.
function Sort.sortBy(list, key)
    local tagged = {}
    for i = 1, #list do
        local a, b, c
        if key then a, b, c = key(list[i]) else a = list[i] end
        tagged[i] = { value = list[i], a = a, b = b, c = c }
    end
    Sort.sort(tagged, function(x, y)
        if x.a ~= y.a then return x.a < y.a end
        if x.b ~= y.b then return x.b < y.b end
        return x.c ~= y.c and x.c < y.c
    end)
    for i = 1, #tagged do list[i] = tagged[i].value end
    return list
end

return Sort
