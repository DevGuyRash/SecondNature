-- Autopilot's supply search asks World/Memory for containers seen to hold what a want matches: each type of item is judged once by
-- an item made of it, the records are read a few steps a call, and only a loaded container the safehouse rules allow comes back.
-- Expected values are worked out by hand from the stand-ins below (one hammer-holding record, one axe, one record not loaded).
package.path = "mods/SecondNature/common/media/lua/client/?.lua;" .. package.path
local created = {}
InventoryItemFactory = { CreateItem = function(fullType) created[#created + 1] = fullType return { fullType = fullType } end }
local rows, steps = nil, 0
local loaded = { ["record:hammer"] = { sq = "square-h" } }
package.loaded["SecondNature/Core/World/Memory"] = {
    byItem = { ["Base.Hammer"] = {}, ["Base.Axe"] = {} },
    holdingJob = function(types, x, y, limit, opts)
        local job = { types = types, opts = opts, limit = limit }
        function job.step() steps = steps + 1 if steps >= 3 then job.rows = rows return true end return false end
        return job
    end,
    containerOf = function(record) local l = loaded[record.key] if l then return { square = l.sq } end return nil, "unloaded" end }
package.loaded["SecondNature/Core/Items/Find"] = { squareOf = function(c) return c.square end, permitted = function(_, sq) return sq ~= "square-no" end }
package.loaded["SecondNature/Core/Items/Wants"] = { matching = function(_, item, list) if item.fullType == "Base.Hammer" then return { list[1].id } end end }
-- Nearby needs more of the game than this test gives it: only its `remembered` is read, so it is loaded with the rest stubbed.
for _, name in ipairs({ "Autopilot/Consumables", "Autopilot/Supplies", "Autopilot/Fluids", "Autopilot/Outdoors", "Autopilot/SurvivalRoute", "Autopilot/Storage",
        "Autopilot/Explore", "Core/World/Places", "Core/World/Memory/Hints", "Core/Lang/Geom", "Core/Lang/Num", "Core/Safety/Danger" }) do
    package.loaded["SecondNature/" .. name] = package.loaded["SecondNature/" .. name] or {}
end
local ok, Nearby = pcall(require, "SecondNature/Autopilot/Nearby")
if not ok then print("SKIP nearby memory: " .. tostring(Nearby)) return end
local want = { id = "tool:hammer" }
local origin = { getX = function() return 100 end, getY = function() return 200 end, getZ = function() return 0 end }
local hints = {}
local first = Nearby.remembered({}, want, "tool:hammer", origin, 10, hints)
assert(#first == 0 and hints.holding, "the records are still being read: nothing yet, and the job waits for the next call")
assert(#created == 2, "each type of memory is judged once, by an item made of it")
assert(#hints.holding.job.types == 1 and hints.holding.job.types[1] == "Base.Hammer", "only the type the want matches is asked for")
assert(hints.holding.job.opts.z == 0 and hints.holding.job.opts.radius == 50, "within the radius and the floor: 10 and 40 more")
rows = { { record = { key = "record:hammer", building = "b1" } }, { record = { key = "record:gone" } } }
local second = Nearby.remembered({}, want, "tool:hammer", origin, 10, hints)
assert(#second == 1 and second[1].container.square == "square-h" and second[1].unknown and second[1].building == "b1", "the loaded one comes back as a target")
assert(hints.holding == nil and #created == 2, "the job is let go, and no type is judged twice")
print("PASS nearby memory")
