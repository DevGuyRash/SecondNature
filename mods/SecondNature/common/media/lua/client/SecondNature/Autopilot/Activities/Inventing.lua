-- The three workbench actions advance one Lifestyle skill.
local Workbench = require "SecondNature/Autopilot/Workbench"
local Progress = require "SecondNature/Autopilot/Progress"

return {
    id = "inventing", kind = "training", title = "Inventing", skills = {"Inventing"},
    icon = "Inventing", iconStock = "Item_LightBulb", color = {r = 0.72, g = 0.67, b = 0.41, a = 1},
    exposure = "still", unattended = true, walks = true,
    offer = Workbench.available, admit = Workbench.admit, ready = Workbench.ready,
    progress = Progress.inventing, need = Workbench.need,
    phases = {inventing = "Working at the invention workbench"},
    methods = {{id = "workbench", label = "Invent, research and produce", choose = Workbench.choose, step = Workbench.step}},
}
