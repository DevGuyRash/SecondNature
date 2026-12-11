if package.path then package.path="mods/SecondNature/common/media/lua/client/?.lua;"..package.path end
if not loadUpstream and arg and arg[1] then
    function loadUpstream(name) return assert(loadfile(arg[1].."/lua/"..name))() end
end
local Zen = require "SecondNature/Autopilot/ZenMoodle"
local function noop() end
local supported = true
function getModInfoByID(id)
    assert(id == "LifestyleHobbies")
    return {getModVersion=function() return supported and "0.4.0.3" or "99" end}
end
local painted, rect, mx, my = {}, nil, 905, 707
local classes, widgets = {}, {}
UIFont={Small=1,Medium=2,Large=3}
LS_AMcache={mf_cached=true}
Events={OnPlayerDeath={Add=noop},OnCreatePlayer={Add=noop}}
Color={gray={getRedFloat=function() return 0 end,getGreenFloat=function() return 0 end,getBlueFloat=function() return 0 end}}
function getMouseX() return mx end
function getMouseY() return my end
local core={getScreenWidth=function() return 960 end,getScreenHeight=function() return 720 end,
    getOptionMoodleSize=function() return 1 end}
function core:getGoodHighlitedColor()
    local channel=function() return 0 end
    return {getR=channel,getG=channel,getB=channel}
end
function getCore() return core end
Registries={MOODLE_TYPE={values=function() return {size=function() return 0 end} end}}
SandboxVars={Debug={}, Text={DividerMeditationNew=true}, Meditation={EffectMultiplier=2, HealFactor=2}}
CharacterTrait={DISCIPLINED="disciplined",SMOKER="smoker"}
Perks={Meditation="meditation",Fitness="fitness",Nimble="nimble"}
local rank, disciplined, smoker = 6, false, false
function getTextManager()
    return {getFontHeight=function() return 13 end, MeasureStringX=function(_,_,s) return 6*#s end}
end
ISUIElement={}
function ISUIElement:derive(name)
    local cls=setmetatable({Type=name}, {__index=self})
    classes[#classes+1]=cls
    return cls
end
function ISUIElement:new() return {} end
function ISUIElement:isMouseOver() return false end
function ISUIElement:addToUIManager()
    local widget=self
    widgets[#widgets+1]={getTable=function() return widget end}
end
function ISUIElement:drawTextureScaled() end
function ISUIElement:setX() end
function ISUIElement:setY() end
function ISUIElement:setWidth() end
function ISUIElement:setHeight() end
function getTexture() end
function ZombRand() return 0 end
function getText(key)
    if key == "Original Mindfulness Title" then return key end
    if key:find("MindfulState",1,true) and not key:find("desc",1,true) then
        return "Original Mindfulness Title"
    end
    if key == "Moodles_zen_Good_desc" or key:lower():find("desc") then
        return "A clear mind and a centered chi will help you improve your body faster. Namaste!"
    end
    return "Zen"
end
function ISUIElement:getX() return 900 end
function ISUIElement:getY() return 700 end
function ISUIElement:getWidth() return 32 end
function ISUIElement:getHeight() return 32 end
function ISUIElement:drawRect(x,y,w,h) rect={x=x,y=y,w=w,h=h} end
function ISUIElement:drawTextRight(s) painted[#painted+1]=s end
function getPlayerScreenTop() return 0 end
local md={LSMoodles={Zen={Value=.2,Level=0,Alignment="Good",Icon=3,Tiers=1},MindfulState={Value=.2,Level=0,Alignment="Good",Icon=3,Tiers=2},Other={Value=.8,Level=0,Alignment="Good",Icon=3,Tiers=1}},LSZenActive={squats=.4,press=.6}}
local p={getModData=function() return md end,getMoodles=function() return {} end,
    hasModData=function() return true end,getPerkLevel=function(_,perk) return perk=="meditation" and rank or 6 end,
    hasTrait=function(_,trait) if trait=="disciplined" then return disciplined end return smoker end}
function getPlayer() return p end
UIManager={getUI=function()
    return {size=function() return #widgets end,get=function(_,i) return widgets[i+1] end}
end}
FitnessExercises={exercisesType={squats={xpMod=.7},press={xpMod=.9}}}
if loadUpstream then
    loadUpstream("client/LSMoodleManager.lua")
else
    LSMoodleManager={newType=function(player,name)
        local cls=ISUIElement:derive("ISMoodles")
        function cls:updateLSMoodles() end
        function cls:render()
            self:mouseOverMoodle(name, name=="MindfulState" and "Original Mindfulness Title" or "Zen", getText("desc"))
        end
        function cls:level()
            local value=player:getModData().LSMoodles[name].Value
            if value >= .7 then return 4 elseif value >= .5 then return 3 elseif value >= .3 then return 2 elseif value >= .15 then return 1 end
            return 0
        end
        function cls:mouseOverMoodle(_,title,description)
            self:drawTextRight(title)
            self:drawTextRight(description)
        end
        return setmetatable({}, {__index=cls})
    end}
    function LSMoodleManager.createType(player,name) LSMoodleManager.newType(player,name):addToUIManager() end
end
local postDraw
Events.OnPostUIDraw={
    Add=function(f) assert(not postDraw); postDraw=f end,
    Remove=function(f) if postDraw==f then postDraw=nil end end,
}
local factory = LSMoodleManager.newType
LSMoodleManager.createType(p,"Other")
LSMoodleManager.createType(p,"Zen")
LSMoodleManager.createType(p,"MindfulState")
local hudMindful = widgets[#widgets]:getTable()
local hudZen = widgets[#widgets-1]:getTable()
local hudOther = widgets[#widgets-2]:getTable()
painted={}
hudZen:render()
assert(painted[1]=="Zen", "Control: registered before Second Nature, displaying the upstream hover")
-- Exercise the real entry hook with UIManager's pending AddUI not yet visible.
local uiList = UIManager.getUI
UIManager.getUI=function() return nil end
Zen.onPlayerReady()
assert(postDraw)
UIManager.getUI=uiList
local clock = 1000
getTimestampMs = function() return clock end
postDraw()
assert(postDraw, "It keeps looking: a server can load Second Nature after Lifestyle made its moodles")
painted={}
hudZen:render()
assert(painted[1]=="Zen I", "Second Nature must update a Zen widget already registered before its client UI runs")
assert(table.concat(painted, " "):find("Meditation XP: +10%", 1, true))
painted={}
hudOther:render()
assert(painted[1]=="Zen", "Non-Zen hover behavior is unchanged")
-- A late server load: the widget exists, nothing calls onPlayerReady, and the
-- UI list is not ready when the file runs. The load-time watch still adopts it,
-- and loading the file again neither double-wraps nor leaves two scans.
do
    local orphan = factory(p, "Zen")
    widgets[#widgets + 1] = {getTable=function() return orphan end}
    local list = UIManager.getUI
    UIManager.getUI = function() return nil end
    package.loaded["SecondNature/Autopilot/ZenMoodle"] = nil
    local again = require "SecondNature/Autopilot/ZenMoodle"
    again.install(); again.watch()
    UIManager.getUI = list
    clock = clock + 5000; postDraw()
    painted = {}; orphan:render(); assert(painted[1] == "Zen I", "Adopted without onPlayerReady")
    local hover = orphan.mouseOverMoodle
    package.loaded["SecondNature/Autopilot/ZenMoodle"] = nil
    local third = require "SecondNature/Autopilot/ZenMoodle"
    third.install(); third.watch()
    clock = clock + 5000; postDraw()
    assert(orphan.mouseOverMoodle == hover, "A reload does not wrap again")
    painted = {}; orphan:render(); assert(#painted > 0 and painted[1] == "Zen I")
    table.remove(widgets)
end
-- A Zen widget made without the wrapper, as after a late load or a death,
-- gets the hover at the next look, and no widget is wrapped twice.
local late = factory(p, "Zen")
widgets[#widgets + 1] = {getTable=function() return late end}
local wrappedHud = hudZen.mouseOverMoodle
clock = clock + 500; postDraw()
painted={}; late:render(); assert(painted[1]=="Zen", "Not every frame")
clock = clock + 2000; postDraw()
painted={}; late:render(); assert(painted[1]=="Zen I", "Adopted at the next look")
assert(hudZen.mouseOverMoodle == wrappedHud, "Never wrapped twice")
table.remove(widgets)
LSMoodleManager.newType=factory -- Simulate another native client load replacing the factory on the same manager.
Zen.install()
assert(LSMoodleManager.newType~=factory, "Reloaded factory must not be blocked by an old installation marker")
local wrapped=LSMoodleManager.newType
Zen.install()
assert(wrapped == LSMoodleManager.newType)
LSMoodleManager.createType(p,"Other") -- enables upstream renderer
local otherClass=classes[#classes]
local other=LSMoodleManager.newType(p,"Other")
assert(other.mouseOverMoodle == classes[#classes].mouseOverMoodle and otherClass)
md.LSMoodles.Zen.Level=0 -- earlier real renders updated the native HUD state
local icon=LSMoodleManager.newType(p,"Zen")
assert(icon.mouseOverMoodle ~= classes[#classes].mouseOverMoodle)
local desc="A clear mind and a centered chi will help you improve your body faster. Namaste!"
local function render()
    painted,rect={},nil
    icon:mouseOverMoodle("Zen","Zen",desc)
    return table.concat(painted," ")
end
for i, marker in ipairs({"I","II","III","IV"}) do
    md.LSMoodles.Zen.Value=({.2,.31,.51,.71})[i]
    local out=render()
    assert(painted[1] == "Zen "..marker)
    assert(out:find(desc,1,true))
    assert(out:find(string.format("Meditation XP: +%d%% (x%.1f)", 110*i-100, 1.1*i),1,true))
    assert(out:find("Yoga pose XP factor: +"..math.ceil(i/2),1,true))
    assert(out:find("- Workout XP setting: +0.30",1,true))
    assert(rect and rect.y+700+rect.h<=720 and rect.x+900>=0)
end
local function mindfulRender(value)
    md.LSMoodles.MindfulState.Value=value
    painted,rect={},nil
    hudMindful:render()
    assert(painted[1]=="Original Mindfulness Title")
    return table.concat(painted," ")
end
local out=mindfulRender(.39)
assert(out:find("Per in-game minute",1,true))
assert(out:find("Stress: -9 percentage points",1,true) and not out:find("Hunger",1,true))
assert(not out:find("Nicotine",1,true))
smoker=true
out=mindfulRender(.4)
assert(out:find("Hunger: -0.72 percentage points",1,true) and not out:find("Health",1,true))
assert(out:find("Nicotine withdrawal: -9 percentage points",1,true))
rank, disciplined = 10, true
SandboxVars.Meditation.EffectMultiplier=3
SandboxVars.Meditation.HealFactor=3
out=mindfulRender(.6)
assert(out:find("Health: +18 points shared across damaged body parts",1,true))
assert(out:find("Panic: -35 points",1,true))
assert(not render():find("Meditation XP",1,true) and table.concat(painted," "):find("Yoga pose XP",1,true))
SandboxVars.Text.DividerMeditationNew=false
assert(not mindfulRender(.6):find("Panic",1,true))
SandboxVars.Text.DividerMeditationNew=true
rank=6
assert(md.LSMoodles.Zen.Level == 0 and md.LSMoodles.Zen.Value == .71)
FitnessExercises.exercisesType.press.xpMod=1.2
assert(not render():find("Workout",1,true),"Unequal exercise deltas must not be attributed to Zen")
supported=false
assert(painted and not render():find("XP",1,true) and painted[1]=="Zen IV")
assert(not mindfulRender(.6):find("Panic",1,true))
mx,my=0,0
assert(render()=="" and not rect)
mx,my=905,707
md.LSMoodles.Zen.Value=0
assert(render()=="" and not rect)
print(loadUpstream and "PASS actual Lifestyle Zen render, late UI adoption, factory replacement and all hover tiers with UI doubles"
    or "PASS Zen tiers, original description, distinct effects, and hover with portable doubles")
