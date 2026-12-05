-- Fix generator: puts spare Electronics Scrap into damaged generators nearby, 5 Electrical XP a piece. A generator that was running
-- is switched off for it and back on after (see GeneratorWork.lua in the folder above).
local Chores = require "SecondNature/Autopilot/Chores"
local GeneratorWork = require "SecondNature/Autopilot/GeneratorWork"

local entry = Chores.entry{
    id = "generator", title = "Fix generators",
    color = {r = 0.92, g = 0.8, b = 0.36, a = 1}, icon = "Generator", iconStock = "Item_Generator",
    summary = "Repairs damaged generators nearby with spare Electronics Scrap, and switches back on any it had to switch off.",
    ready = function(n) return n .. (n == 1 and " damaged generator nearby" or " damaged generators nearby") end,
    nothing = "No damaged generator nearby",
    count = GeneratorWork.count,
    choose = GeneratorWork.choose, step = GeneratorWork.step, unitMs = 30000,
    tally = function(n) return "Put " .. n .. " Electronics Scrap into generators." end,
    capture = GeneratorWork.capture, restore = GeneratorWork.restore,
    liveState = GeneratorWork.liveState, differences = GeneratorWork.differences,
    phases = {generator = "Repairing a generator", ["generator-restore"] = "Switching the generator back on"},
}
-- A generator goes back on as soon as it is repaired, not at the end of the plan.
entry.restoreAfter = true
entry.exposure = "outdoor"
-- Its work walks the survivor to the generator: the Controller does not take that for the player walking off.
entry.walks = true
return entry
