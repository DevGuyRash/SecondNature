-- What the player is looking at. The dock shows it and the map pins it. Answers take a
-- few frames; sel.ready and sel.version say when they have arrived.
local Search = require "KnoxAtlas/Search"
local World = require "KnoxAtlas/World"
local Loot = require "KnoxAtlas/Loot"
local Items = require "KnoxAtlas/Items"
local Game = require "KnoxAtlas/Game"
local Work = require "KnoxAtlas/Work"
local Log = require "KnoxAtlas/Log"
local Snap = require "KnoxAtlas/Snap"
local Targets = require "KnoxAtlas/ui/Targets"
local Theme = require "KnoxAtlas/ui/Theme"
local Select = { current = nil, pins = {} }

local SHOWN = 60

local function pinsFor(sel)
    local pins = {}
    if sel.kind == "item" and sel.where then
        for i, row in ipairs(sel.where.seen) do
            if i > SHOWN then break end
            pins[#pins + 1] = { target = Targets.container(row.record), color = Theme.good, label = "x" .. tostring(row.count), seen = true }
        end
        for i, row in ipairs(sel.where.likely) do
            if i > 25 then break end
            pins[#pins + 1] = { target = Targets.building(row.building), color = Theme.accent, row = row }
        end
    elseif sel.kind == "rooms" and sel.list then
        for i = 1, #sel.list do pins[#pins + 1] = { target = Targets.building(sel.list[i].building), color = Theme.accent } end
    elseif sel.kind == "target" and sel.target.kind ~= "stop" then
        pins[1] = { target = sel.target, color = Theme.accent }
    end
    return pins
end

-- What a building could hold, a room type at a time.
local function contentsJob(b)
    local best, rooms, r, step, rows = {}, {}, 1, nil, nil
    for room in pairs(b.rooms) do rooms[#rooms + 1] = room end
    local out = {}
    return function()
        if not rooms[r] then
            for item, row in pairs(best) do out[#out + 1] = row end
            table.sort(out, function(a, c)
                if a.chance ~= c.chance then return a.chance > c.chance end
                return a.item < c.item
            end)
            return true
        end
        if not step then
            step, rows = Loot.inRoomJob(rooms[r], 40)
            return false
        end
        if step() then
            for _, row in ipairs(rows) do
                local known = best[row.item]
                -- Anywhere of the kind beats only particular fixtures.
                if Items.byType[row.item] and (not known or (known.special and not row.special) or (known.special == row.special and row.chance > known.chance)) then best[row.item] = row end
            end
            r, step = r + 1, nil
        end
        return false
    end, out
end

-- Works a selection out over the next frames. What was there before stays on show
-- until the new answer is ready.
local function build(sel, done)
    -- Asked again before it was answered, it still does what was wanted of the first.
    sel.after = done or sel.after
    local x, y = Game.position()
    local step, finish
    local accept = Game.discovered()
    if sel.kind == "item" then
        local job = Search.whereJob(sel.group, x, y, accept, 40)
        step, finish = job.step, function() sel.where = job.result end
    elseif sel.kind == "rooms" then
        local job = World.withRoomsJob(sel.rooms, x, y, SHOWN, accept)
        step, finish = job.step, function() sel.list, sel.total, sel.hidden = job.list, job.total, job.hidden end
    elseif sel.target.kind == "building" then
        local inner, out = contentsJob(sel.target.ref)
        step, finish = inner, function() sel.contents = out end
    end
    local function ready()
        if Select.current ~= sel then return end
        if finish then finish() end
        sel.ready, sel.failed = true, nil
        sel.version = (sel.version or 0) + 1
        Select.pins = pinsFor(sel)
        Log.step("selection ready", { title = sel.title, pins = #Select.pins, hidden = (sel.where and sel.where.hidden) or sel.hidden,
            seen = sel.where and #sel.where.seen, likely = sel.where and sel.where.total or sel.total })
        local after = sel.after
        sel.after = nil
        if after then after(sel) end
    end
    local function failed()
        if Select.current ~= sel then return end
        sel.after, sel.failed, sel.version = nil, true, (sel.version or 0) + 1
    end
    if step then Work.now("select", step, ready, failed) else
        Work.cancel("select")
        ready()
    end
end

-- `done(sel)` runs once the answer is there, if it is still wanted.
function Select.set(sel, why, done)
    Select.current = sel
    Select.pins = sel and pinsFor(sel) or {}
    Log.step("selected", { why = why, kind = sel and sel.kind, title = sel and sel.title })
    if sel then build(sel, done) else Work.cancel("select") end
    if Select.onChange then Select.onChange() end
end

function Select.item(group, done) Select.set({ kind = "item", title = group.name, group = group }, "item", done) end
function Select.rooms(title, rooms, icon, done) Select.set({ kind = "rooms", title = title, rooms = rooms, icon = icon }, "rooms", done) end
function Select.target(target) Select.set({ kind = "target", title = target.name, target = target }, "target") end
-- What a panel that has nothing to show yet says.
function Select.waitText(sel) return Theme.t(sel.failed and "searchFailed" or "working") end
function Select.clear() if Select.current then Select.set(nil, "cleared") end end
function Select.refresh() if Select.current then Select.set(Select.current, "refreshed") end end

Snap.extra.selection = function()
    local s = Select.current
    return s and { kind = s.kind, title = s.title, pins = #Select.pins } or nil
end

return Select
