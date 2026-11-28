-- Every item the running game defines, grouped by the name players see.
local Log = require "KnoxAtlas/Log"
local Items = { ready = false, groups = {}, byName = {}, byType = {}, blocks = {}, tagError = nil }

-- Names are also kept joined, a couple of hundred to a block, so that a search can
-- use the engine's own substring search over a block instead of trying each name.
Items.BLOCK = 200

-- The item tags the game gives a script (Item:getTags(), a set of ItemTag; its toArray is
-- read the way the game's own Lua reads InventoryItem:getTags()), as words another name
-- for the item can be searched by: "base:BallPeenHammer" is "ball peen hammer" (the game
-- registers them in camel case, as ItemTag.BALL_PEEN_HAMMER's "BallPeenHammer"). Nil when
-- the game would not give them, which is said once in the log and kept in Items.tagError.
local function tagWords(script, st)
    local ok, out = pcall(function()
        local words = {}
        for _, tag in ipairs(script:getTags():toArray()) do
            -- "base:BallPeenHammer" (a registry name, namespace first) as "ball peen hammer".
            local word = string.match(tostring(tag), "([^:]*)$")
            word = word and string.lower((string.gsub(string.gsub(word, "(%l)(%u)", "%1 %2"), "_", " ")))
            if word and word ~= "" then words[#words + 1] = word end
        end
        return words
    end)
    if not ok then
        if not st.tagError then
            st.tagError = tostring(out)
            Log.warn("items", { what = "item tags not readable; no aliases", why = st.tagError })
        end
        return nil
    end
    return out
end

-- "|a|b|" with every word once, joining what `old` already holds (items of one name share
-- a group); equal texts are one string.
local function joinTags(old, words, shared)
    local text = old or "|"
    for _, w in ipairs(words) do
        if not string.find(text, "|" .. w .. "|", 1, true) then text = text .. w .. "|" end
    end
    if text == "|" then return nil end
    shared[text] = shared[text] or text
    return shared[text]
end

-- Built aside: Items (what a search reads) keeps the old index until the last step puts the
-- finished one in its place.
function Items.builder(list)
    local groups, byName, byType = {}, {}, {}
    local st = { tagError = nil }
    local shared = {}
    local i, n = 0, list:size()
    return function()
        if i >= n then
            Items.groups, Items.byName, Items.byType, Items.blocks, Items.tagError = groups, byName, byType, {}, st.tagError
            Items.ready = true
            return true
        end
        local script = list:get(i)
        i = i + 1
        if not script:getObsolete() and not script:isHidden() then
            local name, full = script:getDisplayName(), script:getFullName()
            if name and name ~= "" then
                local group = byName[name]
                if not group then
                    group = { name = name, lower = string.lower(name), types = {}, script = script, category = script:getDisplayCategory() }
                    byName[name] = group
                    groups[#groups + 1] = group
                end
                group.types[#group.types + 1] = full
                byType[full] = group
                local words = tagWords(script, st)
                if words then group.tags = joinTags(group.tags, words, shared) end
            end
        end
        return false
    end
end

-- Block b = { text = "\nname\tids\ttags\n...", starts = { position of each entry }, first = index }.
-- An entry holds the name, the item IDs and the tags, so any of them can be looked for.
function Items.block(b)
    local first = (b - 1) * Items.BLOCK + 1
    if first > #Items.groups then return nil end
    local block = Items.blocks[b]
    if block then return block end
    local names, starts, at = {}, {}, 2
    for i = first, math.min(first + Items.BLOCK - 1, #Items.groups) do
        local group = Items.groups[i]
        local name = group.lower .. "\t" .. string.lower(table.concat(group.types, " ")) .. "\t" .. (group.tags or "")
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
