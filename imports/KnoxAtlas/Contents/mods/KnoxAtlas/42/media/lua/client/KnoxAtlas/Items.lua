-- Every item the running game defines, grouped by the name players see.
local Items = { ready = false, groups = {}, byName = {}, byType = {}, blocks = {} }

-- Names are also kept joined, a couple of hundred to a block, so that a search can
-- use the engine's own substring search over a block instead of trying each name.
Items.BLOCK = 200

function Items.builder(list)
    Items.ready, Items.groups, Items.byName, Items.byType, Items.blocks = false, {}, {}, {}, {}
    local i, n = 0, list:size()
    return function()
        if i >= n then
            Items.ready = true
            return true
        end
        local script = list:get(i)
        i = i + 1
        if not script:getObsolete() and not script:isHidden() then
            local name, full = script:getDisplayName(), script:getFullName()
            if name and name ~= "" then
                local group = Items.byName[name]
                if not group then
                    group = { name = name, lower = string.lower(name), types = {}, script = script, category = script:getDisplayCategory() }
                    Items.byName[name] = group
                    Items.groups[#Items.groups + 1] = group
                end
                group.types[#group.types + 1] = full
                Items.byType[full] = group
            end
        end
        return false
    end
end

-- Block b = { text = "\nname\tids\n...", starts = { position of each entry }, first = index }.
-- An entry holds the name and the item IDs, so either can be looked for.
function Items.block(b)
    local first = (b - 1) * Items.BLOCK + 1
    if first > #Items.groups then return nil end
    local block = Items.blocks[b]
    if block then return block end
    local names, starts, at = {}, {}, 2
    for i = first, math.min(first + Items.BLOCK - 1, #Items.groups) do
        local group = Items.groups[i]
        local name = group.lower .. "\t" .. string.lower(table.concat(group.types, " "))
        names[#names + 1] = name
        starts[#starts + 1] = at
        at = at + #name + 1
    end
    block = { text = "\n" .. table.concat(names, "\n") .. "\n", starts = starts, first = first, count = #names }
    Items.blocks[b] = block
    return block
end

function Items.name(fullType)
    local group = Items.byType[fullType]
    return group and group.name or fullType
end

function Items.categoryName(group)
    if not group.category then return nil end
    return getTextOrNull and getTextOrNull("IGUI_ItemCat_" .. group.category) or group.category
end

return Items
