-- The Autopilot module's reload guards and cross-module handles (UI, Controller, the windows and panes).
-- They live in one table on the mod's single global, so a Lua reload finds what the last load left behind.
SecondNature = SecondNature or {}
SecondNature.autopilot = SecondNature.autopilot or {}
return SecondNature.autopilot
