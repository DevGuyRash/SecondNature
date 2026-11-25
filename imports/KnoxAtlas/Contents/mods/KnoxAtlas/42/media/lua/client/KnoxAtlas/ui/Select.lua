-- What the player is looking at. The dock shows it and the map pins it.
local Search = require "KnoxAtlas/Search"
local World = require "KnoxAtlas/World"
local Names = require "KnoxAtlas/Names"
local Memory = require "KnoxAtlas/Memory"
local Roads = require "KnoxAtlas/Roads"
local Game = require "KnoxAtlas/Game"
local Util = require "KnoxAtlas/Util"
local Log = require "KnoxAtlas/Log"
local Snap = require "KnoxAtlas/Snap"
local Targets = require "KnoxAtlas/ui/Targets"
local Theme = require "KnoxAtlas/ui/Theme"
local Select = { current = nil, pins = {} }

local function accept(b) return Game.knownBuilding(b) end

local function build(sel)
    local x, y = Game.position()
    local pins = {}
    if sel.kind == "item" then
        sel.where = Search.where(sel.group, x, y, accept, 40)
        for i, row in ipairs(sel.where.seen) do
            if i > 60 then break end
            pins[#pins + 1] = { target = Targets.container(row.record), color = Theme.good, label = "x" .. tostring(row.count), seen = true }
        end
        for i, row in ipairs(sel.where.likely) do
            if i > 25 then break end
            pins[#pins + 1] = { target = Targets.building(row.building), color = Theme.accent, row = row }
        end
    elseif sel.kind == "rooms" then
        sel.list = World.withRooms(sel.rooms, x, y, nil, nil)
        sel.hidden = 0
        local shown = {}
        for _, row in ipairs(sel.list) do
            if accept(row.building) then shown[#shown + 1] = row else sel.hidden = sel.hidden + 1 end
        end
        sel.list = shown
        for i = 1, math.min(#shown, 60) do pins[#pins + 1] = { target = Targets.building(shown[i].building), color = Theme.accent } end
    elseif sel.kind == "target" and sel.target.kind ~= "stop" then
        pins[1] = { target = sel.target, color = Theme.accent }
    end
    Select.pins = pins
end

function Select.set(sel, why)
    Select.current = sel
    Select.pins = {}
    if sel then build(sel) end
    Log.step("selected", { why = why, kind = sel and sel.kind, title = sel and sel.title, pins = #Select.pins, hidden = sel and ((sel.where and sel.where.hidden) or sel.hidden),
        seen = sel and sel.where and #sel.where.seen, likely = sel and sel.where and sel.where.total })
    if Select.onChange then Select.onChange() end
end

function Select.item(group) Select.set({ kind = "item", title = group.name, group = group }, "item") end
function Select.rooms(title, rooms, icon) Select.set({ kind = "rooms", title = title, rooms = rooms, icon = icon }, "rooms") end
function Select.target(target) Select.set({ kind = "target", title = target.name, target = target }, "target") end
function Select.clear() if Select.current then Select.set(nil, "cleared") end end
function Select.refresh() if Select.current then Select.set(Select.current, "refreshed") end end

Snap.extra.selection = function()
    local s = Select.current
    return s and { kind = s.kind, title = s.title, pins = #Select.pins } or nil
end

return Select
