-- Every item the running game defines, grouped by the name players see.
local Items = { ready = false, groups = {}, byName = {}, byType = {} }

function Items.builder(list)
    Items.ready, Items.groups, Items.byName, Items.byType = false, {}, {}, {}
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

function Items.name(fullType)
    local group = Items.byType[fullType]
    return group and group.name or fullType
end

function Items.categoryName(group)
    if not group.category then return nil end
    return getTextOrNull and getTextOrNull("IGUI_ItemCat_" .. group.category) or group.category
end

return Items
