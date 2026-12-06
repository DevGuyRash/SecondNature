-- The food forecast (plan 4.7): hours to trouble with known relief and the Mindfulness still running,
-- the severities, the messages, and that only severity 3 says "Before you go". Every expected number
-- is worked by hand from Lifestyle's own rules (Mindfulness.lua: hunger -0.004 x the rank's effect each
-- in-game minute from the second tier; doMindfulnessDuration; the duration table), not from the code:
--   rank 6, not Disciplined: effect 1.8, so -0.0072 a minute; a tier lasts 30 minutes.
--   Strong Mindfulness (0.45) with 25 on the counter: 26 minutes left, so 0.0072 x 26 = 0.1872.
--   Perfect Mindfulness (0.65) with 10 on the counter: 11 left, and 30 more of the tier below: 41 minutes,
--   0.0072 x 41 = 0.2952.
--   Disciplined at rank 6: effect 2.2, so -0.0088 a minute; a tier lasts 60 minutes: 26 x 0.0088 = 0.2288.
--   Rank 10: effect 3, so -0.012 a minute; a tier lasts 180 minutes, about six game hours over two tiers.
SecondNatureContractHarnessOnly=true
if loadTest then loadTest("autopilot/contracts.lua") else assert(loadfile("tests/autopilot/contracts.lua"))() end
SecondNatureContractHarnessOnly=nil
local T,C=SecondNatureTest,SecondNatureTest.controller
local Facts=require "SecondNature/Autopilot/WellnessFacts"
local Outlook=require "SecondNature/Autopilot/Outlook"
local Info=require "SecondNature/Autopilot/WellnessInfo"
local Nearby=require "SecondNature/Autopilot/Nearby"
local Recovery=require "SecondNature/Autopilot/Recovery"
local function near(a,b,tolerance) return math.abs(a-b)<=(tolerance or 1e-6) end
function getModInfoByID() return {getModVersion=function() return Facts.version end} end
SandboxVars.Text={DividerMeditationNew=true}
SandboxVars.Meditation={MindfulnessDuration=2}
local hours=100
getGameTime=function() return {getWorldAgeHours=function() return hours end,getMinutesPerDay=function() return 120 end,
    getNightsSurvived=function() return 1 end,getTimeOfDay=function() return 12 end} end
local function survivor(rank)
    local p=T.playerNew()
    p.meditation=rank or 0
    p.traits.disciplined=false      -- the game answers true or false, never nothing
    p.sitting=true
    function p:hasModData() return true end
    function p:getPrimaryHandItem() end
    function p:getSecondaryHandItem() end
    -- A bottle in hand: it is the food this is about.
    T.add(p.inventory,T.water({thirst=-.9}))
    -- Measured, not assumed: 0.02 of hunger an hour.
    p.values.HUNGER,p.values.THIRST=0,0
    for _=1,13 do Outlook.sample(p,T.now); hours=hours+.1; p.values.HUNGER,p.values.THIRST=p.values.HUNGER+.002,p.values.THIRST+.001 end
    p.values.THIRST=0
    return p
end
local function badge(p,value,minutes) p.data.LSMoodles.MindfulState.Value,p.data.MindfulnessMinutes=value,minutes end
local function food(read) for _,issue in ipairs(read.issues) do if issue.id=="food" then return issue end end end

-- ------------------------------------------------------------- what Mindfulness will still take off
do
    local p=survivor(6)
    local m=Info.mindfulnessHunger(p,0)
    assert(m and m.capable and m.relief==0 and m.minutes==0,"rank 6 can earn it again; nothing is running: named, not counted")
    badge(p,0.45,25); m=Info.mindfulnessHunger(p,0)
    assert(m.tier==2 and near(m.perMinute,0.0072) and m.minutes==26 and near(m.relief,0.1872),"strong Mindfulness: "..m.minutes.." "..m.relief)
    badge(p,0.65,10); m=Info.mindfulnessHunger(p,0)
    assert(m.tier==3 and m.minutes==41 and near(m.relief,0.2952),"perfect Mindfulness: its own minutes and the tier below's: "..m.minutes)
    badge(p,0.25,10); m=Info.mindfulnessHunger(p,0)
    assert(m.tier==0 and m.relief==0,"plain Mindfulness (0.2) takes no hunger off: the effect starts at 0.4")
    p.traits.disciplined=true; badge(p,0.45,25); m=Info.mindfulnessHunger(p,0)
    assert(near(m.perMinute,0.0088) and near(m.relief,0.2288),"Disciplined: 2.2 an effect, 60 minutes a tier: "..m.relief)
    p.traits.disciplined=false
    p.meditation=5; assert(Info.mindfulnessHunger(p,0)==nil,"below rank 6 it does not take hunger off")
    p.meditation=10; badge(p,0.65,180); m=Info.mindfulnessHunger(p,0)
    assert(near(m.perMinute,0.012) and m.minutes==181+180,"rank 10: about six game hours over the two tiers: "..m.minutes)
    SandboxVars.Meditation.EffectMultiplier=3; p.meditation=6; badge(p,0.45,25); m=Info.mindfulnessHunger(p,0)
    assert(near(m.perMinute,0.0144),"the sandbox's double effect: "..m.perMinute)
    SandboxVars.Meditation.EffectMultiplier=nil
    SandboxVars.Text.DividerMeditationNew=false; assert(Info.mindfulnessHunger(p,0)==nil); SandboxVars.Text.DividerMeditationNew=true
end
print("PASS the hunger Mindfulness will still take off, from Lifestyle's own numbers")

-- ------------------------------------------------------------------- severities and messages
do
    local p=survivor(0)
    p.values.HUNGER=.1
    local read=Outlook.read(p,"carried")
    local issue=food(read)
    assert(near(read.foodHours,30,.5) and issue.severity==2 and issue.text=="Hunger is fine for about 30 hours.",
        "(0.7 - 0.1) / 0.02 = 30 hours, serious only below 24: "..tostring(issue and issue.text))
    p.values.HUNGER=.3
    issue=food(Outlook.read(p,"carried"))
    assert(issue.severity==3 and issue.text=="No food it could use. Hunger is fine for about 20 hours.","(0.7 - 0.3) / 0.02 = 20: "..issue.text)
    p.values.HUNGER=.2
    issue=food(Outlook.read(p,"carried")); assert(issue.severity==2,"25 hours is not below 24")
    p.values.HUNGER=.25
    issue=food(Outlook.read(p,"carried")); assert(issue.severity==3,"22.5 hours is")
end
print("PASS no food: severity 2 with the forecast, severity 3 only below 24 game hours")

do
    local p=survivor(6)
    badge(p,0.45,25)           -- 0.1872 of hunger still to come off
    p.values.HUNGER=.1
    local read=Outlook.read(p,"carried")
    local issue=food(read)
    -- The game clamps hunger at zero and Lifestyle takes the relief off the current stat, so what hunger cannot take is
    -- lost. At 0.1, hunger falls 0.432 an hour (0.0072 x 60) against a drift of 0.02: net 0.412 an hour, gone after
    -- 0.2427 hours, and the badge runs 26 minutes (0.4333 hours), so it ends with hunger at 0. Then 0.7 / 0.02 = 35
    -- hours more: 35.4333 in all, against 30 without it. (Crediting all 0.1872 would say 39.36.)
    assert(near(read.foodHours,35.4333,.01) and near(read.mindfulHours,5.4333,.01),read.foodHours.." "..tostring(read.mindfulHours))
    assert(issue.severity==2 and issue.text=="Hunger is fine for about 30 hours; Meditation holds it off about 5 more, without calories.",issue.text)
    -- 0.3: 20 hours alone would be serious. Hunger is still 0.3 - 0.412 x 0.4333 = 0.1215 when the badge ends, so
    -- nothing was lost: 0.4333 + (0.7 - 0.1215) / 0.02 = 29.36 hours, which is not.
    p.values.HUNGER=.3
    read=Outlook.read(p,"carried"); issue=food(read)
    assert(issue.severity==2 and issue.text:find("about 20 hours; Meditation holds it off about 9 more",1,true),"the buffer counts: "..issue.text)
    -- Likewise 0.4333 + (0.7 - 0.2215) / 0.02 = 24.36 at 0.4, and 23.36 at 0.42.
    p.values.HUNGER=.4; assert(food(Outlook.read(p,"carried")).severity==2)
    p.values.HUNGER=.42; issue=food(Outlook.read(p,"carried"))
    assert(issue.severity==3 and issue.text:find("No food it could use. ",1,true)==1,"23.36 hours is below 24: "..issue.text)
    -- Rank 10: 0.012 a minute is 0.72 an hour, the badge holds for 361 minutes (6.0167 hours: 181 left at the top tier
    -- and 180 more at the next). Hunger at 0.1 is at 0 within minutes and stays there, so the badge is worth its
    -- length and no more: 6.0167 + 0.7 / 0.02 = 41.0167 hours, not the 246.6 that crediting 4.332 would say.
    local ten=survivor(10); ten.values.HUNGER=.1; badge(ten,0.65,180)
    read=Outlook.read(ten,"carried")
    assert(near(read.foodHours,41.0167,.01),tostring(read.foodHours))
    -- Not running, but earnable: named, never counted.
    badge(p,0,false); p.values.HUNGER=.1
    read=Outlook.read(p,"carried"); issue=food(read)
    assert(near(read.foodHours,30,.5) and issue.text=="Hunger is fine for about 30 hours; Meditation can hold it off again, without calories.",issue.text)
    p.values.HUNGER=.3; assert(food(Outlook.read(p,"carried")).severity==3,"what could be earned does not lift the severity")
end
print("PASS the Mindfulness buffer counts toward hours to trouble; the capability to earn it again is named, not counted")

do
    local p=survivor(0)
    p.values.HUNGER=.1
    -- Unexplored containers in range: worth knowing, not a danger.
    local scan={food={},water={},literature={},pain={},waterSources={},unknownTargets={},emptyTargets={}}
    local was=Nearby.scan
    Nearby.scan=function() return scan end
    for _=1,6 do scan.unknownTargets[#scan.unknownTargets+1]={} end
    local issue=food(Outlook.read(p,"walk"))
    assert(issue.severity==1 and issue.text=="No food known yet; 6 containers nearby are unexplored. It looks when hungry.",issue.text)
    scan.unknownTargets={{}}
    assert(food(Outlook.read(p,"walk")).text=="No food known yet; 1 container nearby is unexplored. It looks when hungry.")
    p.values.HUNGER=.4   -- 15 hours: still severity 1 while there is somewhere to look
    assert(food(Outlook.read(p,"walk")).severity==1,"somewhere left to look: not yet a danger")
    -- Nothing left to look into, and food seen but no use: the reason is named.
    scan.unknownTargets={}
    scan.unusable="Opening needs its native recipe's tools, such as a can opener."
    p.values.HUNGER=.1
    issue=food(Outlook.read(p,"walk"))
    assert(issue.severity==2 and issue.text=="Opening needs its native recipe's tools, such as a can opener. Hunger is fine for about 30 hours.",issue.text)
    -- Food known: none of this.
    scan.food={{description={hungerRelief=.5},item={},owned=false}}
    assert(food(Outlook.read(p,"walk"))==nil,"known food and plenty of it: nothing to say")
    Nearby.scan=was
end
print("PASS unexplored containers make it severity 1; seen but unusable food names why")

-- ------------------------------------------------------------------------- the farewell
do
    local function begin(p) assert(C.start(p,"recovery",false)) end
    local function alerted(p,text) for _,a in ipairs(p.alerts) do if a.detail:find(text,1,true) then return a.detail end end end
    local p=survivor(0); p.values.HUNGER=.1
    begin(p); C.setAway(p,true)
    for _=1,8 do T.now=T.now+250; C.update(p) end
    assert(not alerted(p,"Before you go"),"severity 2, thirty hours of hunger: not said at the door")
    C.stop(p)
    p=survivor(0); p.values.HUNGER=.3
    begin(p); C.setAway(p,true)
    for _=1,8 do T.now=T.now+250; C.update(p) end
    assert(alerted(p,"Before you go: No food it could use. Hunger is fine for about 20 hours."),"severity 3 is")
    -- The hunger-gated alert is unchanged: it needs the moodle.
    assert(not alerted(p,"Very hungry"))
    C.stop(p)
end
print("PASS the farewell alert fires only at severity 3")

-- The learned hunger rate does not decay while hunger sits at zero under a Mindfulness badge: those flat stretches are
-- not the survivor's own rate (counted as rises of nothing they would take 30% off it every hour).
do
    local p=survivor(10)
    assert(near(Outlook.rate(p,"food"),.02,1e-9))
    badge(p,0.65,180); p.values.HUNGER=0
    for _=1,12 do Outlook.sample(p,T.now); hours=hours+.5 end          -- six game hours at the floor, badge running
    Outlook.sample(p,T.now)
    assert(near(Outlook.rate(p,"food"),.02,1e-9),"badge running, hunger flat at zero: "..Outlook.rate(p,"food"))
    badge(p,0,false)
    for _=1,12 do Outlook.sample(p,T.now); hours=hours+.5 end          -- the badge over, still nothing to take off
    assert(near(Outlook.rate(p,"food"),.02,1e-9),"hunger at zero with no badge either: "..Outlook.rate(p,"food"))
    -- Real rises still teach it.
    for _=1,8 do p.values.HUNGER=p.values.HUNGER+.01; Outlook.sample(p,T.now); hours=hours+.5 end
    assert(near(Outlook.rate(p,"food"),.02,.003),"and a real rise of 0.02 an hour is the rate: "..Outlook.rate(p,"food"))
end
print("PASS the learned hunger rate does not decay while Mindfulness holds hunger at zero")
