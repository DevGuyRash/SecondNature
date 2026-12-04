-- Chained training: what one activity makes is another's input, so a plan that runs the first can train the second from
-- what it made. Nothing is listed as pairs: an edge joins a producer to every consumer that takes something it makes, by full
-- type or by tag, and the crafting skills read both from the game's own recipes (CraftKit).
--
--   Chain.edges(producers, consumers) -> {{from, to, via}}
--       producers {id, makes = {{type, tags = {name = true}}}}, consumers {id, takes = {{types = {...}, tags = {...}}}}
--   Chain.riders(ids) -> {{id, producer}}: the crafting skills not in the plan that could use what the plan's crafts make
--
-- A rider runs only in a gap (when nothing in the plan can run), from what its producer made during the plan and from what
-- the surplus rule allows; it never fetches more of the material, so a chain cannot eat stock.
local CraftKit = require "AutoMindful/CraftKit"

local Chain = {}

-- Every way a producer feeds a consumer: through a full type, or through a tag the made item has.
function Chain.edges(producers, consumers)
    local edges = {}
    for _, producer in ipairs(producers) do
        for _, consumer in ipairs(consumers) do
            if consumer.id ~= producer.id then
                local via
                for _, made in ipairs(producer.makes or {}) do
                    for _, take in ipairs(consumer.takes or {}) do
                        for _, kind in ipairs(take.types or {}) do
                            if kind == made.type then via = via or kind end
                        end
                        for _, tag in ipairs(take.tags or {}) do
                            if made.tags and made.tags[tag] then via = via or tag end
                        end
                    end
                end
                if via then edges[#edges + 1] = {from = producer.id, to = consumer.id, via = via} end
            end
        end
    end
    return edges
end

-- What a crafting skill's recipes make and take (the recipes that pay it XP and need no workbench).
local function side(perk)
    local makes, takes, seen = {}, {}, {}
    for _, rec in ipairs(CraftKit.catalog().list) do
        if (rec.perks[perk] or 0) > 0 and rec.free and not rec.skip then
            for _, output in ipairs(rec.outputs) do
                if not seen[output.type] then seen[output.type] = true; makes[#makes + 1] = {type = output.type} end
            end
            for _, slot in ipairs(rec.slots) do
                if not slot.keep then takes[#takes + 1] = {types = slot.types} end
            end
        end
    end
    return makes, takes
end

Chain.limit = 4

function Chain.riders(ids)
    local inPlan, producers, consumers, order = {}, {}, {}, {}
    for _, id in ipairs(ids) do inPlan[id] = true end
    for id in pairs(CraftKit.perks) do order[#order + 1] = id end
    table.sort(order)
    for _, id in ipairs(order) do
        local makes, takes = side(CraftKit.perks[id])
        if inPlan[id] then producers[#producers + 1] = {id = id, makes = makes}
        else consumers[#consumers + 1] = {id = id, takes = takes} end
    end
    local riders, taken = {}, {}
    for _, edge in ipairs(Chain.edges(producers, consumers)) do
        if not taken[edge.to] and #riders < Chain.limit then
            taken[edge.to] = true
            riders[#riders + 1] = {id = edge.to, producer = edge.from}
        end
    end
    return riders
end

return Chain
