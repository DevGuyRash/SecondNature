-- The diet goal as a need: Autopilot eats for calories though not hungry.
-- Expected numbers are worked by hand from the game's Nutrition rules:
--   gain line = 1000 + (kg - 80) * 40 (kg - 80 * 40 below 90 kg only with the slow-gain trait);
--   loss line = min(0, (kg - 70) * 30).
--   60 kg: gain line 200; 80 kg: loss line 0; 90 kg: loss line 0.
-- With the 200 cushion the trigger is line + 200 and a top-up aims 300 past it:
--   60 kg on More: trigger 400, so 100 calories asks for 400 + 300 - 100 = 600.
--   80 kg inside the healthy band on Auto: trigger 200, so 100 asks for 200 + 300 - 100 = 400.
SecondNatureContractHarnessOnly=true
if loadTest then loadTest("autopilot/contracts.lua") else assert(loadfile("tests/autopilot/contracts.lua"))() end
SecondNatureContractHarnessOnly=nil
local T,C,Q=SecondNatureTest,SecondNatureTest.controller,ISTimedActionQueue
local Options=require "SecondNature/Autopilot/Options"
local Needs=require "SecondNature/Autopilot/SurvivalNeeds"
local Diet=require "SecondNature/Autopilot/Diet"
local goal="auto"
Options.dietGoal=function() return goal end
Options.practiceCare=function() return false end

local function head(p) return Q.getTimedActionQueue(p).queue[1] end
local function step(p,ms) T.now=T.now+(ms or 250); C.update(p) end
local function steps(p,n) for _=1,n do step(p) end end
local function count(p,action)
    local seen=0; for _,name in ipairs(p.history) do if name==action then seen=seen+1 end end
    return seen
end
local function new(kg,calories)
    local p=T.playerNew()
    p.sitting,p.calories=true,calories
    p.values.HUNGER=0
    function p:getPrimaryHandItem() return nil end
    function p:getSecondaryHandItem() return nil end
    function p:getNutrition()
        return {getWeight=function() return kg end,getCalories=function() return p.calories end,
            getCarbohydrates=function() return 0 end,getLipids=function() return 0 end,getProteins=function() return 0 end}
    end
    return p
end
local function meal(p,count_)
    local items={}
    for i=1,count_ or 1 do items[i]=T.add(p.inventory,T.item("Food",{hunger=-.8,baseHunger=-.8,calories=320})) end
    return items
end
local function run(p) local ok,why=C.start(p,"recovery",false); assert(ok,why); steps(p,50) end
local function eaten(p)
    for _=1,60 do
        step(p)
        local a=head(p)
        if a and a.Type=="eat" then a:perform(); steps(p,20); return true end
        if a then a:perform() end
    end
    return false
end

-- The wanted calories, by hand.
assert(Diet.want(new(60,100))==600 and Diet.want(new(60,400))==0,"More below the band: 400 trigger, 600 asked at 100")
goal="more"
assert(Diet.want(new(80,100))==1000+200+300-100,"More at 80 kg: gain line 1000, asks 1400 at 100")
goal="auto"
assert(Diet.want(new(80,100))==400 and Diet.want(new(80,200))==0,"Auto in the band: 200 trigger")
assert(Diet.want(new(90,-3000))==0,"Auto above the band asks for nothing")
goal="fewer"; assert(Diet.want(new(60,-3000))==0,"Fewer calories never asks")
goal="protein"; assert(Diet.want(new(60,-3000))==0)
goal="auto"
local full=new(60,100); full.foodMoodle=3
assert(Needs.diet(full)==0,"Too full to eat more: the game's own rule")
print("PASS the diet need follows the game's calorie lines")

do -- Auto below the healthy band, not hungry: eats the one food that covers it, then stops.
    local p=new(60,100)
    local items=meal(p,2)
    assert(C.start(p,"recovery",false));
    assert(eaten(p),"Autopilot eats for the diet goal though HUNGER is 0")
    assert(count(p,"eat")==1 and p.calories==420,"One 320 kcal food: 100 + 320 = 420, past the 400 trigger")
    steps(p,60)
    assert(count(p,"eat")==1,"Past the trigger it stops, with food still at hand")
    C.stop(p)
end
print("PASS Auto below the healthy band eats for calories and stops")

do -- Inside the band on Auto it keeps out of the deficit; above the band and on Fewer it never eats.
    local p=new(80,100); meal(p)
    assert(C.start(p,"recovery",false)); assert(eaten(p)); assert(p.calories==420); C.stop(p)
    for _,case in ipairs({{"auto",90},{"fewer",60}}) do
        goal=case[1]
        local q=new(case[2],-1000); meal(q)
        run(q)
        assert(count(q,"eat")==0,case[1].." must not eat for the goal")
        C.stop(q)
    end
    goal="auto"
end
print("PASS healthy-band Auto avoids the deficit; Fewer and heavy Auto never eat extra")

do -- Too full: no meal.
    local p=new(60,100); p.foodMoodle=3; meal(p)
    run(p)
    assert(count(p,"eat")==0)
    C.stop(p)
end
print("PASS no meal when the game says the survivor cannot eat more")

do -- The calorie target is the optional diet meal's alone: ordinary hunger plans portions as before.
    local Consumables=require "SecondNature/Autopilot/Consumables"
    local Recovery=require "SecondNature/Autopilot/Recovery"
    local p=new(80,-2000); p.values.HUNGER=.16
    local description={hungerEffect=.8,thirstEffect=0,calories=320}
    local plan=Consumables.plan(p,description,"food")
    assert(math.abs(plan.fraction-.16/.8)<1e-9,"Hunger .16 of a .8 food: a fifth of it, as before")
    Consumables.dietFor=p
    local diet=Consumables.plan(p,description,"food")
    Consumables.dietFor=nil
    assert(diet.fraction==1,"The diet meal covers the 1200 kcal wanted with the whole 320 kcal food")
    -- A meal eaten only for the diet goal is optional work: a zombie in view stops it.
    local base={phase="eating",pending={{}}}
    assert(not Recovery.optionalWork(p,base),"A hunger meal is essential")
    base.dietEating=true
    assert(Recovery.optionalWork(p,base),"A diet-only meal is optional")
    print("PASS only the diet meal plans for calories, and it gives way to danger")
end

do -- Food marked as a favourite is never eaten for the goal.
    local p=new(60,100)
    local item=meal(p)[1]
    function item:isFavorite() return true end
    assert(C.start(p,"recovery",false))
    assert(not eaten(p) and count(p,"eat")==0,"A favourite is kept")
    C.stop(p)
    print("PASS favourite food is kept")
end
print("DIET NEED PASS")
