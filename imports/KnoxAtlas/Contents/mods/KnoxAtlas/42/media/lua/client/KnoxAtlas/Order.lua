-- The order rules of a route, in one place: a stop that has to come after another, the
-- way back that is always last, locked stops that keep their places. Pure functions on a
-- list of stops { id, after?, back?, locked?, done? }; Route and Places both use them.
local Order = {}

-- What keeps an order from being right: a stop not yet reached before one it has to come
-- after. nil when the order is fine, else the stop and the one it needs first.
function Order.problem(stops)
    local at = {}
    for i, s in ipairs(stops) do at[s.id] = i end
    for i, s in ipairs(stops) do
        if s.after and not s.done then
            local j = at[s.after]
            if j and j > i and not stops[j].done then return s, stops[j] end
        end
    end
    return nil
end

-- Whether making stop `id` come after stop `after` closes a loop of rules.
function Order.wouldCycle(stops, id, after)
    local byId = {}
    for _, s in ipairs(stops) do byId[s.id] = s end
    local at, seen = after, {}
    while at and not seen[at] do
        if at == id then return true end
        seen[at] = true
        at = byId[at] and byId[at].after
    end
    return false
end

-- Whether a rule "id after `after`" can ever be kept: not after the way back, not a loop.
function Order.allowed(stops, id, after)
    for _, s in ipairs(stops) do if s.id == after and s.back then return false end end
    return not Order.wouldCycle(stops, id, after)
end

-- Whether a saved list of stops holds together: unique ids, rules that point at a stop
-- that is there and could be kept.
function Order.valid(stops)
    local ids = {}
    for _, s in ipairs(stops) do
        if ids[s.id] then return false end
        ids[s.id] = true
    end
    for _, s in ipairs(stops) do
        if s.after ~= nil then
            if not ids[s.after] then return false end
            if not Order.allowed(stops, s.id, s.after) then return false end
        end
    end
    return true
end

-- Puts each stop that comes before one it has to come after just after it, until the
-- rules hold, never moving a locked stop or anything across one. Returns how many moves
-- it took and whether the rules hold at the end.
function Order.repair(stops)
    local moves = 0
    for _ = 1, #stops * #stops do
        local bad, need = Order.problem(stops)
        if not bad then break end
        local i, j = nil, nil
        for k, s in ipairs(stops) do
            if s == bad then i = k end
            if s == need then j = k end
        end
        local crosses = bad.locked
        for k = i + 1, j do if stops[k].locked then crosses = true end end
        if crosses then return moves, false end
        table.remove(stops, i)
        table.insert(stops, j, bad) -- j moved down by one when bad left: just after need
        moves = moves + 1
    end
    return moves, Order.problem(stops) == nil
end

-- The way back means last, whatever else moved. Returns true when it was moved.
function Order.backLast(stops)
    for i, s in ipairs(stops) do
        if s.back and i ~= #stops then
            table.remove(stops, i)
            stops[#stops + 1] = s
            return true
        end
    end
    return false
end

return Order
