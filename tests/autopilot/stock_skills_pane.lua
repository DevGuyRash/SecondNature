-- Unmodified pinned B42 pane AND native skill-bar code; only game/UI boundaries doubled.
SecondNatureSkillsHarnessOnly=true
local H=loadTest and loadTest("autopilot/skills_pane.lua") or assert(loadfile("tests/autopilot/skills_pane.lua"))()
SecondNatureSkillsHarnessOnly=nil
local function stock(path)
 if loadUpstream then return loadUpstream(path)end
 return assert(loadfile(assert(arg[1],"Pass game media root").."/lua/"..path))()
end
stock("client/XpSystem/ISUI/ISSkillProgressBar.lua")
stock("client/XpSystem/ISUI/ISCharacterInfo.lua")
H.run()
