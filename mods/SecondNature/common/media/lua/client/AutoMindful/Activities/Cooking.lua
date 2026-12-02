-- Cooking practice: an Autopilot idle step (Kitchen.practice), not a job to start.
return {
    id = "cooking", kind = "training", title = "Cooking practice", skills = {"Cooking"}, idle = true,
    practising = function(status)
        local Options = require "AutoMindful/Options"
        return status.mode == "recovery" and Options.cookMeals() and Options.cookTraining() ~= "off"
    end,
}
