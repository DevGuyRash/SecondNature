-- Autopilot: looks after the survivor; practice runs in its idle time.
local Theme = require "AutoMindful/Theme"

return {
    id = "recovery", kind = "job", title = "Autopilot",
    color = Theme.colors.recovery, icon = "Endurance", iconStock = "Moodle_Icon_Endurance",
    -- The row lists the needs showing now, which the Jobs module reads from the moodles.
    describe = function(player, status) return require("AutoMindful/Jobs").recoveryRow(player, status) end,
}
