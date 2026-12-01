-- Developer-only, never shipped. The memory's tidy (Memory.tidyJob) run step by step in the running game, where pairs is
-- Kahlua's, with the player's changes made between its steps, as tests/spec/tidy_defects.lua does in plain Lua:
--   the limit raised after 15 have gone (none more may go), a control left alone (exactly the excess goes), and a vehicle
--   claimed after the vehicles were listed (it stays, and so does the one other allowed).
-- Synthetic containers and vehicles are put far from where the lab plays, the limits set for the case and put back, and
-- everything made is let go again at the end. It changes the memory of the world: run it only in a lab world.
--   tools/lab.py --root DIR lua - --timeout 600 < lab/tidycheck.lua
local Memory = require "KnoxAtlas/Memory"
local limit, others = Memory.LIMIT, Memory.OTHERS
local out = {}
local made = {}
local function crates(n, tag)
    for i = 1, n do
        local c = { key = "tidy" .. tag .. i, x = 2000 + (i % 40) * 300 + 5, y = 2000 + math.floor(i / 40) * 300 + 5, z = 0, type = "crate",
            building = "tidy" .. tag, room = "kitchen", rid = "tidy-r" .. tag .. i, items = { ["Base.Nails"] = 1 }, count = 1, at = -100000 + i * 24, looted = false }
        Memory.observe(c, true)
        made[#made + 1] = c
    end
end
local function run(job, between)
    local n = 0
    repeat n = n + 1 if between then between(n) end until job() or n > 100000
end
local function letGo()
    for _, c in ipairs(made) do local r = Memory.find(c.key, c.x, c.y) if r then Memory.forget(r) end end
    made = {}
end

-- The synthetic containers are dated long before the world began (hour -100,000 on), so they are older than anything the lab
-- looked into: with the limit at (what is remembered) - 100 the tidy lets go of the 100 oldest, all of them synthetic, and
-- which went is checked by name (the first 100 made are the oldest).
local function which()
    local gone, firstKept = 0, nil
    for i, c in ipairs(made) do
        if Memory.find(c.key, c.x, c.y) then firstKept = firstKept or i else gone = gone + 1 end
    end
    return gone, firstKept
end
crates(300, "a")
local before = Memory.total
Memory.LIMIT = before - 100
run(Memory.tidyJob())
local gone, firstKept = which()
out[#out + 1] = string.format("control: %d over the limit, %d went, of the synthetic %d, the oldest kept is number %s (101 if the oldest went)", 100, before - Memory.total, gone, tostring(firstKept))
letGo()

crates(300, "b")
before = Memory.total
Memory.LIMIT = before - 100
local drop = Memory.TIDY_DROP
Memory.TIDY_DROP = 1
run(Memory.tidyJob(), function() if Memory.total <= before - 15 then Memory.LIMIT = limit end end)
Memory.TIDY_DROP = drop
gone, firstKept = which()
out[#out + 1] = string.format("limit raised after 15 went: %d went, the oldest kept is number %s (16 if the oldest went)", before - Memory.total, tostring(firstKept))
Memory.LIMIT = limit
letGo()

-- Vehicles: two synthetic ones not the player's, seen long ago; the allowance set to one fewer than those not the player's.
local function strangers() local n = 0 for _, v in pairs(Memory.vehicles) do if not v.own then n = n + 1 end end return n end
local function vehicle(key, at, own) return { key = key, x = 2100, y = 2100, z = 0, script = "Base.CarNormal", at = at, own = own } end
Memory.rememberVehicle(vehicle("tidyold", 1)) Memory.rememberVehicle(vehicle("tidynew", 2))
Memory.OTHERS = strangers() - 1
local saveLimit = Memory.LIMIT
Memory.LIMIT = Memory.total + 1000
run(Memory.tidyJob(), function(n) if n == 2 then Memory.rememberVehicle(vehicle("tidyold", 3, true)) end end)
out[#out + 1] = string.format("vehicle claimed after the list: claimed one %s (own %s), the other %s",
    Memory.vehicles["tidyold"] and "kept" or "GONE", tostring(Memory.vehicles["tidyold"] and Memory.vehicles["tidyold"].own), Memory.vehicles["tidynew"] and "kept" or "GONE")
Memory.forgetVehicle("tidyold") Memory.forgetVehicle("tidynew")
Memory.LIMIT, Memory.OTHERS = saveLimit, others
out[#out + 1] = string.format("limits put back: %s, %s", tostring(Memory.LIMIT == limit), tostring(Memory.OTHERS == others))
return table.concat(out, "\n")
