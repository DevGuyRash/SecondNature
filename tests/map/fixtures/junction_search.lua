-- Frozen search from main 6bc83b6: default equivalence oracle.
local function searcher(from, to, opts)
    local out = {}
    local starts, ends = seedsFor(from, opts, "start"), seedsFor(to, opts, "end")
    if #starts == 0 or #ends == 0 then return function() return true end, out end
    local goal, gx, gy, slack = {}, to.x or to.node.x, to.y or to.node.y, 0
    for _, s in ipairs(ends) do
        if not goal[s.node.id] or s.cost < goal[s.node.id].cost then goal[s.node.id] = s end
        slack = math.max(slack, Geom.dist(s.node.x, s.node.y, gx, gy) - s.cost)
    end
    -- Every cost is at least a tile a tile, except on a road the player prefers, which
    -- costs half: the bound shrinks with it, or it would skip the preferred way.
    local floor = 1
    if opts.prefer then for _ in pairs(opts.prefer) do floor = 0.5 break end end
    local function bound(n) return math.max(0, Geom.dist(n.x, n.y, gx, gy) - slack) * floor end
    local best, came, heap, closed = {}, {}, {}, {}
    for _, s in ipairs(starts) do
        if not best[s.node.id] or s.cost < best[s.node.id] then
            best[s.node.id] = s.cost
            came[s.node.id] = { seed = s }
            heapPush(heap, s.cost + bound(s.node), s.node)
        end
    end
    local finish, finishCost = nil, nil
    -- Both ends on one stretch of road, with no junction in between.
    local direct = nil
    if from.hits and to.hits then
        for _, h1 in ipairs(from.hits) do
            for _, h2 in ipairs(to.hits) do
                -- Along the edge from one to the other, which way that is, and whether either
                -- end of a chosen part allows it.
                local way = h2.at >= h1.at and 1 or 2
                if h1.edge == h2.edge and (not h1.dir or h1.dir == way) and (not h2.dir or h2.dir == way) then
                    local c = edgeCost(h1.edge, opts)
                    if c then
                        local cost = (h1.d + h2.d) * OFFROAD + math.abs(h1.at - h2.at) * c / math.max(h1.edge.length, 0.01)
                        if not direct or cost < direct.cost then direct = { cost = cost, h1 = h1, h2 = h2 } end
                    end
                end
            end
        end
    end
    local function conclude()
        if direct and (not finishCost or direct.cost <= finishCost) then
            out.found = { cost = direct.cost, direct = direct }
        elseif finish then
            local back, n = {}, finish.node
            while came[n.id].edge do
                back[#back + 1] = came[n.id]
                n = came[n.id].from
            end
            local chain = {}
            for i = #back, 1, -1 do chain[#chain + 1] = { edge = back[i].edge, from = back[i].from } end
            out.found = { cost = finishCost, chain = chain, startSeed = came[n.id].seed, endSeed = finish }
        end
        return true
    end
    local function step()
        local before = samples
        for _ = 1, 12 do
            -- Reading how dangerous a road is costs more than the rest together.
            if samples - before > 8 then return false end
            if #heap == 0 then return conclude() end
            local top = heapPop(heap)
            local n = top[2]
            if finishCost and top[1] >= finishCost then return conclude() end
            if not closed[n.id] then
                closed[n.id] = true
                local g = goal[n.id]
                if g and (not finishCost or best[n.id] + g.cost < finishCost) then finish, finishCost = g, best[n.id] + g.cost end
                for _, e in ipairs(n.edges) do
                    local o = e.a == n and e.b or e.a
                    if not closed[o.id] then
                        local c = edgeCost(e, opts)
                        if c then
                            local cost = best[n.id] + c
                            if not best[o.id] or cost < best[o.id] then
                                best[o.id] = cost
                                came[o.id] = { edge = e, from = n }
                                heapPush(heap, cost + bound(o), o)
                            end
                        end
                    end
                end
            end
        end
        return false
    end
    return step, out
end
