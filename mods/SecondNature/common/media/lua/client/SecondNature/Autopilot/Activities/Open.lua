-- Open: opens the ammunition boxes and cartons the survivor carries, so Reloading and the guns have loose rounds. The game's
-- own recipes, by their exact names; what they make lands in the main inventory.
local Chores = require "SecondNature/Autopilot/Chores"
local Safe = require "SecondNature/Core/Lang/Safe"

local boxRecipes = {"OpenBoxOfBullets50", "OpenBoxOfBullets20", "OpenBoxOfShotgunShells"}
local cartonRecipe = "OpenCarton12"

-- {full type -> recipe name} for what can be opened: the boxes the three ammo recipes take, and the cartons of those boxes
-- (the carton recipe also takes nails and screws; "Base.Bullets9mmCarton" holds "Base.Bullets9mmBox").
local function openable()
    local map, boxes = {}, {}
    for _, name in ipairs(boxRecipes) do
        for full in pairs(Chores.inputTypes(name)) do boxes[full] = true; map[full] = name end
    end
    for full in pairs(Chores.inputTypes(cartonRecipe)) do
        local box = full:gsub("Carton$", "Box")
        if box ~= full and boxes[box] then map[full] = cartonRecipe end
    end
    return map
end

local function candidates(ctx)
    local map, list, recipes, found = openable(), {}, {}, {}
    for _, entry in ipairs(Chores.carried(ctx.player).items) do
        -- A favourite box is the player's own: it is left shut. (The recipe would allow it.)
        if map[Safe.call(entry.item, "getFullType")] and not Chores.inUse(entry.item) then found[#found + 1] = entry.item end
    end
    -- Only boxes and cartons beyond the last five of their type are opened.
    for _, item in ipairs(Chores.surplus(ctx.player, found)) do
        local name = map[Safe.call(item, "getFullType")]
        recipes[name] = recipes[name] or Chores.recipe(name)
        if recipes[name] then list[#list + 1] = {recipe = recipes[name], anchor = item} end
    end
    return list
end

local function count(ctx) return #candidates(ctx) end

local function choose(ctx)
    local list = candidates(ctx)
    if #list == 0 then return nil, "No ammunition boxes to open" end
    local crafts = Chores.probe(ctx, list, Chores.batch(10))
    if #crafts == 0 then return nil, "The game would not open what is carried" end
    return {label = "Open " .. #crafts .. (#crafts == 1 and " box" or " boxes and cartons"), crafts = crafts}
end

return Chores.entry{
    id = "open", title = "Open ammo boxes",
    color = {r = 0.78, g = 0.70, b = 0.42, a = 1}, icon = "Open", iconStock = "Item_HandgunAmmoBox",
    summary = "Opens the ammunition boxes and cartons you carry into loose rounds, keeping the last five of each kind shut. Favourites stay shut.",
    ready = function(n) return n .. (n == 1 and " box or carton to open" or " boxes and cartons to open") end,
    nothing = "No ammunition boxes or cartons to open (the last five of a kind and favourites stay shut)",
    count = count, choose = choose, unitMs = 800,
    step = function(ctx, setup) return Chores.craftStep(ctx, setup, "open", 800) end,
    tally = function(n) return "Opened " .. n .. (n == 1 and " box or carton" or " boxes and cartons") .. "; what they held is in your main inventory." end,
    phases = {open = "Opening ammunition boxes"},
}
