-- Exploratory journeys in a running lab game (developer-only, never shipped).
-- Run through the lab's REPL:  tools/lab.py --root <lab> lua - < lab/explore.lua
-- Set EXPLORE_SEED and EXPLORE_STEPS as globals first to choose the journey; the same
-- seed gives the same actions. After every action it checks what must always hold and
-- that no hook faulted; on the first failure it returns the seed, the step and the
-- actions so far, which replay the failure.
local seed = EXPLORE_SEED or 1
local steps = EXPLORE_STEPS or 200
local Route = require "KnoxAtlas/Route"
local Roads = require "KnoxAtlas/Roads"
local Search = require "KnoxAtlas/Search"
local Places = require "KnoxAtlas/Places"
local Packs = require "KnoxAtlas/Packs"
local Journal = require "KnoxAtlas/Journal"
local Log = require "KnoxAtlas/Log"
local Game = require "KnoxAtlas/Game"

-- A small generator of its own, so a journey does not depend on the game's random state.
local state = seed
local function rand(n)
    state = (state * 1103515245 + 12345) % 2147483648
    return math.floor(state / 65536) % n + 1
end

local player = getPlayer()
local px, py = player:getX(), player:getY()
local words = { "axe", "nails", "kitchen", "gas", "lookout", "kind:item", "cat:tool", "kind:listed", "kind:source", "along<200", "-axe", "is:seen", "/^ham/", "ALL_OF(nails, hammer) WITHIN building", "pond | shed" }

local function point() return { name = "p" .. rand(999), x = math.floor(px + rand(400) - 200), y = math.floor(py + rand(400) - 200) } end
local function stop()
    local stops = Route.plan and Route.plan.stops or {}
    return stops[rand(math.max(#stops, 1))]
end

local actions = {
    { "search", function() Search.run(words[rand(#words)], px, py, 40, { known = Game.known, along = Route.along }) end },
    { "new route", function() Route.addMany({ point(), point(), point() }, true) end },
    { "add stop", function() if Route.exists() then Route.addStop(point(), ({ "next", "best", "last" })[rand(3)]) end end },
    { "remove stop", function() local s = stop() if s then Route.removeStop(s) end end },
    { "move stop", function() local s = stop() if s then Route.moveStop(s, rand(#Route.plan.stops)) end end },
    { "lock", function() local s = stop() if s and not s.back then Route.setRule(s, "locked", not s.locked) end end },
    { "after", function() local a, b = stop(), stop() if a and b and a ~= b then Route.setRule(a, "after", b.id) end end },
    { "optional", function() local s = stop() if s then Route.setRule(s, "optional", not s.optional) end end },
    { "approach", function() local s = stop() if s then Route.setRule(s, "approach", { x = s.x + 10, y = s.y }) end end },
    { "return", function() if Route.exists() then Route.setReturn(rand(2) == 1) end end },
    { "optimise", function() if Route.exists() then Route.optimise() end end },
    { "reverse", function() if Route.exists() then Route.reverse() end end },
    { "preview apply", function() if Route.exists() then Route.preview(Route.optimise, function(p) if p then Route.apply(p) end end) end end },
    { "area", function() if Route.exists() then local p = point() Route.addArea(p.x, p.y, 25 * rand(4), rand(2) == 1) end end },
    { "road", function()
        if Route.exists() and Roads.ready then
            local p = point()
            local edge = Roads.at(p.x, p.y, 60)
            if edge then Route.chooseRoad(edge, ({ "use", "prefer", "soft", "avoid" })[rand(4)]) end
        end
    end },
    { "undo", function() Route.undoLast() end },
    { "redo", function() Route.redoLast() end },
    { "done", function() local s = stop() if s then Route.setDone(s, not s.done, rand(2) == 1) end end },
    { "save route", function() if Route.exists() then Places.saveRoute("explore" .. rand(3), Route.export()) end end },
    { "load route", function() local r = Places.routes[rand(math.max(#Places.routes, 1))] if r then Route.load(r, rand(2) == 1 and { from = r.stops[1] and r.stops[1].id } or nil) end end },
    { "source", function() local id = Packs.list[rand(math.max(#Packs.list, 1))] if id then local step = Packs.setOn(id, rand(2) == 1) while not step() do end end end },
    { "remind", function() local p = point() Journal.remind(p.name, p.x, p.y, getGameTime():getWorldAgeHours() + rand(48)) end },
}

local function faults()
    local n = 0
    for _, f in pairs(Log.faults) do n = n + (f.n or 0) end
    return n
end

-- Every journey starts from no route, so one journey's end is not the next one's start.
Route.clear()
Route.undo, Route.redo = {}, {}
for k = 1, 3 do Places.removeRoute("explore" .. k) end
local done, before = {}, faults()
local flaggedTrip = nil
for i = 1, steps do
    local a = actions[rand(#actions)]
    done[#done + 1] = a[1]
    local ok, err = pcall(a[2])
    -- Calculations queued as jobs are finished here, so their results are checked too.
    local Work = require "KnoxAtlas/Work"
    for _ = 1, 2000 do if not (Route.busy or Work.busy("routePreview") or Work.busy("route")) then break end Work.tick(50, 50) end
    local problem = nil
    if not ok then problem = "error: " .. tostring(err) end
    if not problem and Route.plan then
        local bad, need = Route.orderProblem(Route.plan.stops)
        -- A loaded route whose rule could not be put right is flagged, not broken by us.
        if Route.lastRepairKept == false and a[1] == "load route" then flaggedTrip = Route.plan.trip end
        if bad and Route.plan.trip ~= flaggedTrip then problem = "order rule broken: " .. bad.name .. " before " .. need.name end
        local backs = 0
        for k, s in ipairs(Route.plan.stops) do
            if s.back then
                backs = backs + 1
                if k ~= #Route.plan.stops then problem = "the way back is not last" end
            end
        end
        if backs > 1 then problem = "two ways back" end
        if #Route.plan.stops > 101 then problem = "more stops than allowed" end
    end
    if not problem and faults() > before then problem = "a hook faulted (see the log)" end
    if problem then
        return string.format("FAIL seed=%d step=%d: %s\nactions: %s", seed, i, problem, table.concat(done, ", "))
    end
end
return string.format("ok seed=%d steps=%d stops=%d faults=%d", seed, steps, Route.plan and #Route.plan.stops or 0, faults() - before)
