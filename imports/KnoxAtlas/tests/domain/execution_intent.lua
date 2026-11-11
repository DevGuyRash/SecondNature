local root=(arg and arg[0] and arg[0]:match("^(.*)/tests/domain/[^/]+$")) or "."
if package and package.path then package.path=root.."/Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;"..package.path end
local Navigation=require "KnoxAtlas/Navigation"
local Routing=require "KnoxAtlas/Routing"
local Json=require "KnoxAtlas/Json"
local Tables=require "KnoxAtlas/Tables"
local function equal(actual,expected) assert(actual==expected,"Expected "..tostring(expected)..", got "..tostring(actual)) end
local function copy(value)
    if type(value)~="table" then return value end
    local out={}; for key,item in pairs(value) do out[key]=copy(item) end; return out
end
local function run(job)
    for _=1,10000 do local state=job.step(128); if state.done then assert(not state.error,state.error); return state.result end end
    error("Fixture exceeded its work limit")
end
local function point(x,map) return {x=x,y=0,z=0,mapId=map or "map"} end
local scope={id="world",maps="map",rules="rules"}
local graph=run(Routing.graphJob({{id="main",mapSignature="map",width=10,points={point(0),point(100)}}},{}))
local function fixture()
    local plan=assert(Routing.newPlan({{point=point(20)},{point=point(80)}},{mode="current"},{objective="shortest"},scope))
    for i,row in ipairs({{from="origin",to=plan.stops[1].id,a=5,b=10},{from=plan.stops[1].id,to=plan.stops[2].id,a=40,b=50}}) do
        plan=assert(Routing.edit(plan,{type="addRoad",road={id="road-"..i,mode="must",direction="forward",fromStopId=row.from,toStopId=row.to,
            anchor={mapSignature="map",entry=point(row.a),exit=point(row.b)}}}))
    end
    local calculation=run(Routing.calculateJob(graph,plan,{position=point(0)}))
    assert(calculation.feasible)
    local execution=assert(Navigation.start(plan,calculation,scope,"new"))
    return plan,execution
end

local plan,execution=fixture()
execution.reached[plan.stops[1].id]={kind="arrival",gameHours=10}
execution.skipped[plan.stops[2].id]={explicit=true}
execution.roadProgress["road-1"]={satisfied=true,progress=1}
execution.roadProgress["road-2"]={satisfied=false,progress=0.7,direction="forward",lastS=47}
execution.activeSeconds=123; execution.startedGameHours=10
execution.matchNetwork={derived=function() error("Derived graph is not data") end}
execution.routeIndex=execution.matchNetwork
local persisted=Navigation.serialize(execution)
assert(Json.encode(persisted)); equal(persisted.matchNetwork,nil); equal(persisted.routeIndex,nil)
equal(persisted.roadProgress["road-1"].satisfied,true); equal(persisted.roadProgress["road-2"].progress,0)
equal(persisted.roadProgress["road-2"].direction,nil); equal(persisted.activeSeconds,123)
persisted.reached[plan.stops[1].id].gameHours=20; equal(execution.reached[plan.stops[1].id].gameHours,10)
print("PASS durable execution contains intent and verified progress without graph caches or partial traversal continuity")

plan,execution=fixture()
for _,stop in ipairs(plan.stops) do execution.reached[stop.id]={kind="arrival"}; execution.objectives[stop.id]={confirmed=true,gameHours=10} end
execution.roadProgress["road-1"]={satisfied=true,progress=1}; execution.roadProgress["road-2"]={satisfied=true,progress=1}
local edited=assert(Routing.edit(plan,{type="updateStop",stopId=plan.stops[2].id,changes={target=point(90)}}))
edited=assert(Routing.edit(edited,{type="updateRoad",roadId="road-2",changes={anchor={mapSignature="map",entry=point(40),exit=point(55)}}}))
local reconciled,summary=Navigation.reconcile(execution,edited,scope)
assert(reconciled); equal(reconciled.id,execution.id); equal(reconciled.status,"paused")
assert(reconciled.reached[plan.stops[1].id]); equal(reconciled.reached[plan.stops[2].id],nil)
equal(reconciled.roadProgress["road-1"].satisfied,true); equal(reconciled.roadProgress["road-2"],nil)
equal(summary.archivedObjectives,1); equal(reconciled.objectiveHistory[1].intent.target.x,80)
equal(reconciled.objectiveHistory[1].completion.confirmed,true); equal(reconciled.objectives[plan.stops[2].id],nil)
assert(execution.reached[plan.stops[2].id]); equal(execution.roadProgress["road-2"].satisfied,true)
assert(Navigation.compatible(reconciled,edited,scope))
print("PASS explicit reconciliation preserves only unchanged stop and road intent and archives old objective completion")

local renamed=assert(Routing.edit(plan,{type="updateStop",stopId=plan.stops[1].id,changes={label="A clearer name",durationSeconds=30}}))
local renamedTrip=assert(Navigation.reconcile(execution,renamed,scope))
assert(renamedTrip.reached[plan.stops[1].id]); assert(renamedTrip.objectives[plan.stops[1].id]); equal(renamedTrip.roadProgress["road-1"].satisfied,true)
local newObjective=assert(Routing.edit(renamed,{type="updateStop",stopId=plan.stops[1].id,changes={note="Perform a different objective"}}))
local objectiveTrip,objectiveSummary=Navigation.reconcile(execution,newObjective,scope)
assert(objectiveTrip.reached[plan.stops[1].id]); equal(objectiveTrip.roadProgress["road-1"].satisfied,true)
equal(objectiveTrip.objectives[plan.stops[1].id],nil); equal(objectiveSummary.archivedObjectives,1)
print("PASS presentation edits retain completed visits while changed objective notes archive completion separately")

local legacy=Navigation.serialize(execution); legacy.intent=nil
local reviewed,legacySummary=Navigation.reconcile(legacy,edited,scope)
assert(reviewed); equal(legacySummary.missingIntent,true); equal(Tables.any(reviewed.reached),false); equal(Tables.any(reviewed.roadProgress),false)
equal(#reviewed.objectiveHistory,2)
legacy.intent={maps="map",rules="rules",stops=7}
local partial,partialSummary=Navigation.reconcile(legacy,edited,scope)
assert(partial); equal(partialSummary.missingIntent,true); equal(Tables.any(partial.reached),false); equal(Tables.any(partial.roadProgress),false)
equal(#partial.objectiveHistory,2)
equal(Navigation.reconcile(execution,edited,{id="world",maps="map",rules="changed"}),nil)
equal(Navigation.reconcile(execution,edited,{id="other-world",maps="map",rules="rules"}),nil)
print("PASS missing or partial old metadata resets ambiguous progress and changed world or rules cannot revive it")

local anchor=copy(plan.roads[1]); anchor.anchor.entry.mapId="other-map"; anchor.anchor.exit.mapId="other-map"
local bound=Routing.bindChoices(graph,{anchor})
equal(bound[1].binding,"needs_review"); equal(bound[1].bound,nil)
print("PASS matching XY and map-signature metadata cannot rebind anchors from a different explicit coordinate frame")
return "PASS execution intent contracts"
