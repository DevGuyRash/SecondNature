-- The threat levels, in one place for Assess (which works them out) and Threat (which hands them out).
local Level = {}

Level.CALM, Level.AWARE, Level.THREAT, Level.DANGER, Level.CRITICAL = 0, 1, 2, 3, 4
Level.NAME = { [0] = "calm", "aware", "threat", "danger", "critical" }

return Level
