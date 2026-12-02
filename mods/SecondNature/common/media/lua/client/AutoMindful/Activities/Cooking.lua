-- Cooking practice: an Autopilot idle step. Until R2's runner wraps it, Autopilot
-- still calls Kitchen.practice directly, so there is no run to declare here.
return {
    id = "cooking", kind = "training", title = "Cooking practice", skills = {"Cooking"}, idle = true,
    practising = function(status)
        local Options = require "AutoMindful/Options"
        return status.mode == "recovery" and Options.cookMeals() and Options.cookTraining() ~= "off"
    end,
}
