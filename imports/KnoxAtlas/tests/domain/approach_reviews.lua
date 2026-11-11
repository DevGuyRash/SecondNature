local root=(arg and arg[0] or ""):match("^(.*)/tests/domain/approach_reviews.lua$") or "."
if package and package.path then package.path=root.."/Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;"..package.path end
local Routing=require "KnoxAtlas/Routing"
local Json=require "KnoxAtlas/Json"
local function finish(job)
    for _=1,100000 do local state=job.step(32);if state.done then assert(not state.error,state.error);return state.result end end
    error("approach review consumer did not finish")
end
local function p(x,y,z) return {x=x,y=y or 0,z=z or 0,mapId="map"} end
local graph=finish(Routing.graphJob({{id="outside-road",points={p(0),p(100)},width=10}},{}))
local function calculate(plan) return finish(Routing.calculateJob(graph,plan,{})) end
local function needsReview(plan)
    local result=calculate(plan)
    assert(result.feasible==false,"Legacy native interior approaches must require explicit review")
    assert(result.conflicts[1].code=="approach_required" and result.conflicts[1].stopId==plan.stops[1].id)
end
for _,kind in ipairs({"room","building"}) do
    local plan=assert(Routing.newPlan({{targetId=kind..":01234567:901",target=p(60,12,kind=="room" and 2 or 0),approach=p(55)}},
        {mode="fixed",point=p(0)},{alternativeCount=0,maxSnapDistance=1}))
    assert(plan.stops[1].approachRequired==nil and plan.stops[1].approachReviewed==nil)
    assert(Routing.validatePlan(plan),"legacy route schemas must stay readable")
    needsReview(plan)
    plan=assert(Routing.edit(plan,{type="updateStop",stopId=plan.stops[1].id,changes={label="Only a label edit"}}))
    needsReview(plan)
    assert(plan.stops[1].approach.x==55 and plan.stops[1].target.y==12,"legacy coordinates must remain available for explicit review")
    plan=assert(Routing.edit(plan,{type="updateStop",stopId=plan.stops[1].id,changes={approach=p(55)}}))
    assert(plan.stops[1].approachReviewed==true)
    local result=calculate(plan)
    assert(result.feasible and math.abs(result.distanceTiles-55)<0.000001,"explicit review routes to the independently known 55-tile approach")
    local restored=assert(Json.decode(assert(Json.encode(plan))))
    assert(Routing.validatePlan(restored) and restored.stops[1].approachReviewed==true and calculate(restored).feasible,
        "saved or imported reviewed intent must not need review again")
    restored=assert(Routing.edit(restored,{type="updateStop",stopId=restored.stops[1].id,changes={target=p(65,12)}}))
    assert(restored.stops[1].approachReviewed==nil and restored.stops[1].approach.x==55)
    needsReview(restored)
end
local outdoor=assert(Routing.newPlan({{targetId="waypoint:authored-outdoors",target=p(60)}},{mode="fixed",point=p(0)},
    {alternativeCount=0,maxSnapDistance=1}))
assert(calculate(outdoor).feasible,"an authored outdoor waypoint must remain usable without interior metadata")
print("APPROACH_REVIEW_OK legacy coordinates, explicit review, persistence, changed target, authored outdoor waypoint")
