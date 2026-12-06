-- Read recipe magazines: reads each magazine the survivor carries that teaches a recipe they do not know yet, with the game's
-- own reading action. (Skill books are the Books engine's, read for the skills being trained.) A magazine from a bag is brought
-- out through the plan's loans and put back. One copy of each title is read: the game marks a title read, not a copy.
local Chores = require "SecondNature/Autopilot/Chores"
local Wants = require "SecondNature/Core/Items/Wants"
local Safe = require "SecondNature/Core/Lang/Safe"
-- Books requires the Registry, which is loading this file: asked for when first used.
local function Books() return require "SecondNature/Autopilot/Books" end

Wants.define{id = "magazine-read", label = "a recipe magazine", match = function(_, item) return instanceof(item, "Literature") end}

local function readList(player)
    local ok, list = pcall(function() return player:getAlreadyReadBook() end)
    return ok and list or nil
end

local function alreadyRead(player, fullType)
    local list = readList(player)
    return list ~= nil and Safe.call(list, "contains", fullType) == true
end

-- Whether a magazine still teaches something: a recipe magazine (not a skill book) whose title is not read and that has a recipe
-- the survivor does not know.
local function teaches(player, item)
    if not instanceof(item, "Literature") then return false end
    if SkillBook and SkillBook[Safe.call(item, "getSkillTrained")] then return false end
    local recipes = Safe.call(item, "getLearnedRecipes")
    if not recipes or Safe.call(recipes, "isEmpty") == true then return false end
    if alreadyRead(player, Safe.call(item, "getFullType")) then return false end
    for index = 0, recipes:size() - 1 do
        if Safe.call(player, "isRecipeActuallyKnown", recipes:get(index)) ~= true then return true end
    end
    return false
end

-- One copy of each title, in the order carried.
local function unread(ctx)
    ctx.cache = ctx.cache or {}
    if ctx.cache.unread then return ctx.cache.unread end
    local seen, list = {}, {}
    for _, entry in ipairs(Chores.carried(ctx.player).items) do
        local full = Safe.call(entry.item, "getFullType")
        if not seen[full] and teaches(ctx.player, entry.item) then
            seen[full] = true
            list[#list + 1] = entry
        end
    end
    ctx.cache.unread = list
    return list
end

local function count(ctx) return #unread(ctx) end

local function choose(ctx)
    local list = unread(ctx)
    if #list == 0 then return nil, "No recipe magazine you have not read" end
    local blocked = Books().blocked(ctx.player)
    if blocked then return nil, Books().blockedText[blocked] or "Cannot read now" end
    local picked, items = {}, {}
    for index = 1, math.min(isClient() and 1 or 5, #list) do
        picked[#picked + 1] = list[index]
        items[#items + 1] = list[index].item
    end
    local label = #picked == 1 and ("Read " .. Chores.name(items[1])) or ("Read " .. #picked .. " recipe magazines")
    return {label = label, items = items, gather = Chores.gather(ctx.player, picked, "magazine-read")}
end

local function step(ctx, setup)
    local player, items = ctx.player, setup.items
    local function read()
        local n = 0
        for _, item in ipairs(items) do if alreadyRead(player, Safe.call(item, "getFullType")) then n = n + 1 end end
        return n
    end
    return {phase = "read-magazines", message = setup.label .. ".", unitMs = 60000,
        queue = function()
            for _, item in ipairs(items) do
                if item:getContainer() ~= player:getInventory() then ISInventoryPaneContextMenu.transferIfNeeded(player, item) end
                ISTimedActionQueue.add(ISReadABook:new(player, item))
            end
        end,
        progress = read, units = read,
        settled = function() return read() > 0, "nothing was read" end}
end

return Chores.entry{
    id = "read-magazines", title = "Read recipe magazines",
    color = {r = 0.60, g = 0.76, b = 0.88, a = 1}, icon = "ReadMagazines", iconStock = "Item_Magazine",
    summary = "Reads the magazines you carry that teach a recipe you do not know, then puts them back.",
    ready = function(n) return n .. (n == 1 and " magazine to read" or " magazines to read") end,
    nothing = "No recipe magazine you have not read",
    count = count, choose = choose, step = step, unitMs = 60000,
    tally = function(n) return "Read " .. n .. (n == 1 and " magazine." or " magazines.") end,
    phases = {["read-magazines"] = "Reading recipe magazines"},
}
