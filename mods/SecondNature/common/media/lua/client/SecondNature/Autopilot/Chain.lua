-- Chained training: what one activity made in this plan is another's input, so the plan can train the second from it. Nothing is
-- listed as pairs: the rider skills are found from the items the plan actually made (plan.made, by type, and plan.madeBy, which
-- activity made them) and the catalogue's index of which recipes use up each kind (CraftKit.catalog().takers).
--
--   Chain.riders(plan) -> {{id, producer}}: the crafting skills outside the plan that have a recipe using up something the plan made
--
-- A rider runs only in a gap (when nothing in the plan can run), from what its producer made and nothing else, and it never
-- fetches, so a chain cannot eat stock.
local CraftKit = require "SecondNature/Autopilot/CraftKit"

local Chain = {}

Chain.limit = 4

function Chain.riders(plan)
    local inPlan, kinds, ids = {}, {}, {}
    for _, entry in ipairs(plan.entries or {}) do inPlan[entry.id] = true end
    for kind, count in pairs(plan.made or {}) do if count > 0 then kinds[#kinds + 1] = kind end end
    if #kinds == 0 then return {} end
    for id in pairs(CraftKit.perks) do ids[#ids + 1] = id end
    table.sort(kinds)
    table.sort(ids)
    local kit = CraftKit.readyCatalog()
    if not kit then return {} end
    local takers = kit.takers
    local found, seen = {}, {}
    for _, kind in ipairs(kinds) do
        for _, rec in ipairs(takers[kind] or {}) do
            for _, id in ipairs(ids) do
                if not inPlan[id] and not seen[id] and #found < Chain.limit and (rec.perks[CraftKit.perks[id]] or 0) > 0 then
                    seen[id] = true
                    found[#found + 1] = {id = id, producer = plan.madeBy and plan.madeBy[kind]}
                end
            end
        end
    end
    return found
end

return Chain
