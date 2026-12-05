-- Every crafting recipe the running game defines, searchable even though a recipe is in no
-- place (PRD DAT-03). Read from the lists the crafting and building windows show:
-- ScriptManager:getAllCraftRecipes() and getAllBuildableRecipes() (CraftRecipe scripts).
-- For each: its translated name, category, mod, and what it makes and needs, as the item
-- IDs and names of every item an input accepts or an output can give (the cached lists
-- InputScript:getPossibleInputItems() and OutputScript:getPossibleResultItems() the
-- crafting window itself shows), and the names of fluids.
--
-- Built a bounded number of list entries a step: an input such as "any food" accepts
-- hundreds of items. IDs and names are kept as text ("|Base.Nails|Base.Screws|") and equal
-- lists are one string, so a few thousand recipes cost a few hundred kilobytes.
-- An input that accepts any item or any fluid is said so, and never listed.
local Work = require "SecondNature/Core/Runtime/Work"
local Recipes = { env = {}, ready = false, list = {}, byKey = {} }

-- How many list entries a step reads (two Java calls each).
Recipes.PER_STEP = 40

local function lower(s) return string.lower(tostring(s)) end

-- A list from the game (ArrayList, zero-based) as its size and a getter.
local function nth(list, i) return list:get(i) end

function Recipes.reset()
    Recipes.ready, Recipes.list, Recipes.byKey = false, {}, {}
end

-- `craft` and `build` behave like Java ArrayLists of CraftRecipe; `build` may be nil.
-- Returns a step function that is true when done.
-- Built aside: Recipes keeps the old list until the last step puts the finished one in its place.
function Recipes.builder(craft, build)
    local list, byKey = {}, {}
    local sources = { { list = craft, build = false }, { list = build, build = true } }
    local shared = {}
    local function intern(text)
        shared[text] = shared[text] or text
        return shared[text]
    end
    local s, i, cur = 1, 0, nil

    -- One input or output line: the list of things it can be, as { kind, list } or
    -- a plain name when it accepts anything.
    local function line(io, input)
        local kindOfResource = Recipes.env.resourceKind(io:getResourceType())
        local kind, got = nil, nil
        if kindOfResource == "item" then
            if input and io:isAcceptsAnyItem() then return nil, "any item" end
            kind, got = "item", input and io:getPossibleInputItems() or io:getPossibleResultItems()
        elseif kindOfResource == "fluid" then
            if input and io:isAcceptsAnyFluid() then return nil, "any fluid" end
            kind, got = "fluid", input and io:getPossibleInputFluids() or io:getPossibleResultFluids()
        end
        -- A list the game does not give is an empty one here (and the recipe stays).
        if not got then return nil, nil end
        return kind, got
    end

    local function finish()
        local script = cur.script
        local key = script:getName()
        local mod = script:getModID()
        local id = lower(mod) .. ":" .. lower(key)
        if not byKey[id] then
            local name = script:getTranslationName()
            local entry = { script = script, key = key, name = name, lower = lower(name), cat = script:getCategory(), mod = mod, build = cur.build,
                ins = intern("|" .. table.concat(cur.insIds, "|") .. "|"), outs = intern("|" .. table.concat(cur.outIds, "|") .. "|"),
                insNames = intern(lower(table.concat(cur.insNames, "|"))), outNames = intern(lower(table.concat(cur.outNames, "|"))) }
            list[#list + 1] = entry
            byKey[id] = entry
        end
        cur = nil
    end

    -- The step's own clock (Work.slice, made at the top of each step): units stop a step, and so does the time it has had.
    local over = function() return false end
    -- Reads up to `budget` entries of the current line, fewer when the step has had its time; true when the line is done.
    local function consume(budget)
        local list, n = cur.items, cur.items:size()
        local ids, names = cur.input and cur.insIds or cur.outIds, cur.input and cur.insNames or cur.outNames
        local seen = cur.input and cur.seenIn or cur.seenOut
        while budget > 0 do
            if cur.k >= n then return true end
            local thing = nth(list, cur.k)
            cur.k = cur.k + 1
            budget = budget - 1
            if cur.kind == "item" then
                local full = thing:getFullName()
                if not seen[full] then
                    seen[full] = true
                    ids[#ids + 1] = full
                    names[#names + 1] = thing:getDisplayName()
                end
            else
                local name = thing:getDisplayName()
                if not seen[name] then
                    seen[name] = true
                    names[#names + 1] = name
                end
            end
            if over() then break end
        end
        return cur.k >= n
    end

    return function()
        over = Work.slice(4)
        if not cur then
            local src = sources[s]
            if not src then
                Recipes.list, Recipes.byKey = list, byKey
                Recipes.ready = true
                return true
            end
            if not src.list or i >= src.list:size() then
                s, i = s + 1, 0
                return false
            end
            local script = nth(src.list, i)
            i = i + 1
            cur = { script = script, build = src.build, insIds = {}, insNames = {}, outIds = {}, outNames = {}, seenIn = {}, seenOut = {},
                input = true, at = 0, inputs = script:getInputs(), outputs = script:getOutputs() }
            return false
        end
        local budget = Recipes.PER_STEP
        while budget > 0 do
            if not cur.items then
                local lines = cur.input and cur.inputs or cur.outputs
                if cur.at >= lines:size() then
                    if cur.input then cur.input, cur.at = false, 0
                    else finish() return false end
                else
                    local io = nth(lines, cur.at)
                    cur.at = cur.at + 1
                    local kind, got = line(io, cur.input)
                    if kind then cur.kind, cur.items, cur.k = kind, got, 0
                    elseif got then
                        local names = cur.input and cur.insNames or cur.outNames
                        names[#names + 1] = got
                    end
                end
                budget = budget - 1
            else
                local before = cur.k
                local done = consume(budget)
                budget = budget - math.max(cur.k - before, 1)
                if done then cur.items = nil end
            end
            if over() then break end
        end
        return false
    end
end

-- The category of a recipe as it is shown: the game's own name for it, lower case, or the category where it has none.
function Recipes.categoryLabel(entry)
    local label = getTextOrNull and getTextOrNull("IGUI_CraftCategory_" .. (entry.cat or ""))
    return label and string.lower(label) or string.lower(entry.cat or "")
end

-- The plain version for tests.
function Recipes.load(craft, build)
    local step = Recipes.builder(craft, build)
    while not step() do end
end

return Recipes
