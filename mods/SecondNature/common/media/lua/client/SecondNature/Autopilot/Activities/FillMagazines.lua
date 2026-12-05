-- Fill every magazine: tops up each magazine the survivor carries from the loose rounds of its kind, one magazine at a time
-- with the game's own load action. A magazine or rounds that sit in a bag are brought out through the plan's loans, which put
-- them back (rounds by type and count, in bulk, not one transfer each). Magazines seated in a gun are not touched.
local Chores = require "SecondNature/Autopilot/Chores"
local Firearms = require "SecondNature/Autopilot/Firearms"
local Grid = require "SecondNature/Autopilot/Grid"
local Num = require "SecondNature/Core/Lang/Num"
local Safe = require "SecondNature/Core/Lang/Safe"
local Sort = require "SecondNature/Core/Lang/Sort"

-- The magazines with room and rounds of their kind to put in, the emptiest first, rounds shared out among them.
local function fillable(ctx)
    ctx.cache = ctx.cache or {}
    if ctx.cache.fillable then return ctx.cache.fillable, ctx.cache.survey end
    local s = Firearms.survey(ctx.player)
    -- The game's loader takes rounds from the main inventory by type, favourites included: a kind of round with a favourite
    -- among those in the main inventory is not loaded.
    local blocked = {}
    local inventory = ctx.player:getInventory()
    for _, entry in ipairs(Chores.carried(ctx.player).items) do
        if entry.holder == inventory and Grid.favorite(entry.item) then blocked[Safe.call(entry.item, "getFullType")] = true end
    end
    local mags = {}
    for _, mag in ipairs(s.mags) do
        if mag.max > 0 and mag.count < mag.max and not blocked[mag.key] then mags[#mags + 1] = mag end
    end
    Sort.sort(mags, function(a, b) return (a.max - a.count) > (b.max - b.count) end)
    local left, list = {}, {}
    for _, mag in ipairs(mags) do
        local rounds = left[mag.key]
        if rounds == nil then rounds = Firearms.roundsOf(s, mag.key).total end
        local add = math.min(mag.max - mag.count, rounds)
        left[mag.key] = rounds - add
        if add > 0 then list[#list + 1] = {mag = mag, add = add} end
    end
    ctx.cache.fillable, ctx.cache.survey = list, s
    return list, s
end

local function count(ctx) return #fillable(ctx) end

local function choose(ctx)
    local list, s = fillable(ctx)
    if #list == 0 then return nil, "No magazine with room and loose rounds for it" end
    local inventory = ctx.player:getInventory()
    local best = list[1]
    local mag = best.mag
    local rounds = Firearms.roundsOf(s, mag.key)
    -- One pool at a time: the loader takes the main inventory's rounds first, so rounds in the main inventory are used up
    -- before any are brought from a bag (and what is brought is then all that the loan has to give back).
    local add = rounds.main > 0 and math.min(best.add, rounds.main) or best.add
    local amount = mag.count + add
    local setup = {label = "Fill the " .. Firearms.typeName(mag.type) .. " (" .. mag.count .. " of " .. mag.max .. ")", mag = mag.item,
        key = mag.key, amount = amount, before = mag.count}
    setup.gather = rounds.main > 0 and {} or Firearms.bringRounds(s, inventory, mag.key, add)
    if not mag.inMain then
        setup.gather[#setup.gather + 1] = {item = mag.item, items = {mag.item}, count = 1, container = mag.holder, owned = true,
            want = "magazine:" .. mag.type}
    end
    return setup
end

local function step(ctx, setup)
    local player, mag = ctx.player, setup.mag
    local function loaded() return Num.of(Safe.call(mag, "getCurrentAmmoCount"), 0) end
    local unitMs = Firearms.seed("fill", ctx.level or 0, ctx.panic or 0).ms
    return {phase = "fill-magazines", message = setup.label .. ".", unitMs = unitMs,
        queue = function()
            if mag:getContainer() ~= player:getInventory() then ISInventoryPaneContextMenu.transferIfNeeded(player, mag) end
            ISTimedActionQueue.add(ISLoadBulletsInMagazine:new(player, mag, setup.amount))
        end,
        progress = loaded,
        units = function() return math.max(0, loaded() - setup.before) end,
        settled = function() return loaded() > setup.before, "the magazine stopped filling" end}
end

return Chores.entry{
    id = "fill-magazines", title = "Fill magazines",
    color = {r = 0.85, g = 0.60, b = 0.45, a = 1}, icon = "FillMagazines", iconStock = "Item_PistolAmmo",
    summary = "Tops up every magazine you carry from your loose rounds, then puts bags and shelves back as they were.",
    ready = function(n) return n .. (n == 1 and " magazine to fill" or " magazines to fill") end,
    nothing = "No magazine with room and loose rounds for it",
    count = count, choose = choose, step = step, unitMs = 15000,
    tally = function(n) return "Loaded " .. n .. (n == 1 and " round into magazines." or " rounds into magazines.") end,
    phases = {["fill-magazines"] = "Filling magazines"},
}
