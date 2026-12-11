-- Pours one chosen vessel into the chosen others, in order. A vessel on a shelf
-- is fetched, used and put back; one standing on the ground is used in place.
local Flow = require "SecondNature/Logistics/Flow"
local Inventory = require "SecondNature/Logistics/PourInventory"
local Vessels = require "SecondNature/Logistics/Vessels"
local Log = require "SecondNature/Core/Runtime/Log"
local log = Log.module("logistics")
local Options = require "SecondNature/Logistics/Options"
local Pour = Flow.class()

-- How the pour menus choose and order vessels, from the player's settings.
function Pour.options()
    return { pourLootToLoot = Options.get("pourLootToLoot") == true,
        pourFillScope = Options.get("pourMainOnly") and "main-only" or Options.get("pourEquippedFirst") and "equipped-first" or "main-first",
        pourFillOrder = Options.get("pourMostRoomFirst") and "largest-first" or "smallest-first" }
end

function Pour.displayed(index, holder) return require("SecondNature/Logistics/PourStacks").displayedLoot(index, holder) end

local function slot(entry)
    local fetched = entry.scope == "loot" and not entry.groundSquare
    return { entry = entry, mix = entry.pourSignature or entry.amount > 0 and Inventory.mix(entry) or nil,
        loan = fetched and { id = entry.id, origin = entry.container } or nil }
end

local function describe(entry, player)
    return Log.describe.item(entry.item, player) .. " " .. tostring(entry.scope) .. " " .. Inventory.litres(entry.amount) .. "/"
        .. Inventory.litres(entry.capacity) .. "L " .. tostring(entry.relation)
end

function Pour.new(player, world, source, targets, trace)
    if #targets == 0 then return nil, "Choose at least one destination" end
    trace = trace or log:begin("pour", { ask = "Pour " .. tostring(source.label) }, player)
    local self = Flow.begin(Pour, player, trace, { world = world, source = slot(source), targets = {}, index = 1, action = "pour",
        name = "Pour Into", total = #targets })
    log:event("pour.start", { op = "pour", source = describe(source, player), targets = #targets, player = Log.describe.player(player) }, player)
    for index, entry in ipairs(targets) do
        self.targets[index] = slot(entry)
        if index <= 40 then log:detail("pour.target", { n = index, vessel = describe(entry, player) }, player) end
    end
    return self
end

-- The vessel now, still holding the liquid that was chosen.
function Pour:live(vessel)
    local live, why = Inventory.current(self.player, self.world, vessel.entry)
    if not live then return nil, why end
    -- An empty vessel someone has filled meanwhile would mix.
    local expected = vessel.mix or vessel ~= self.source and self.source.mix or nil
    if live.amount > 0 and expected and not vessel.done and not Inventory.sameLiquid(Inventory.mix(live) or {}, expected) then
        return nil, "The liquid changed"
    end
    return live
end

-- Ends the work, putting back what was fetched.
function Pour:unwind(reason, state)
    self.ending = self.ending or { reason = reason, state = state or "cancelled" }
end

function Pour:putBack(vessel)
    Vessels.giveBack(self, vessel.loan, function() end, function(why)
        vessel.loan.lost = true
        self:unwind(why)
    end)
end

function Pour:fetch(vessel, live)
    local item, loan = live.item, vessel.loan
    local protected, reason = self.world:protected(item)
    if protected or item:isFavorite() then return self:unwind("Protected: " .. tostring(reason or "Favorite")) end
    loan.item = item
    Vessels.fetch(self, loan, function() end, function(why) self:unwind(why) end)
end

local function out(self, vessel, live)
    local loan = vessel.loan
    if not loan or loan.lost or not loan.item then return false end
    if live then return live.scope ~= "loot" end
    return Vessels.held(self, loan)
end

function Pour:next()
    local target = self.targets[self.index]
    if target and (target.done or self.ending) and out(self, target) then return self:putBack(target) end
    if target and target.done then self.index, target = self.index + 1, self.targets[self.index + 1] end
    local source, problem = nil, nil
    if not self.ending then
        source, problem = self:live(self.source)
        if not source then self:unwind(problem)
        elseif not target then self:unwind("The pouring is done", "finished")
        elseif not Vessels.amount(source.amount, source.amount) then
            if self.count == 0 then self:unwind("There is no liquid left to pour from the source")
            else self:unwind("The pouring is done", "finished") end
        end
    end
    if not self.ending then
        local live, why = self:live(target)
        if not live then self:unwind(why)
        elseif self.source.loan and not out(self, self.source, source) then return self:fetch(self.source, source)
        elseif target.loan and not out(self, target, live) then return self:fetch(target, live)
        else
            return Vessels.pour(self, source.item, live.item, {
                done = function() self.count, target.done = self.count + 1, true end,
                failed = function(why) self:unwind(why) end })
        end
    end
    if out(self, self.source) then return self:putBack(self.source) end
    return self:finish(self.ending.state, self.ending.reason)
end

-- Where each fetched vessel was left, when it could not be put back.
function Pour:left()
    local names = {}
    local function add(vessel)
        if Vessels.held(self, vessel.loan) then names[#names + 1] = Inventory.vesselName(vessel.entry) end
    end
    add(self.source)
    for _, vessel in ipairs(self.targets) do add(vessel) end
    return #names > 0 and "In your inventory: " .. table.concat(names, ", ") or nil
end

function Pour:finish(state, reason)
    local left = self:left()
    if left then reason = tostring(reason) .. ". " .. left end
    return Flow.finish(self, state, reason)
end

function Pour:card()
    return { title = self.state == "finished" and "Pour complete" or "Pour stopped",
        detail = { self.count .. (self.count == 1 and " vessel" or " vessels"), string.format("%.2f L", self.liters) },
        note = self.count < self.total and self.reason or nil }
end

return Pour
