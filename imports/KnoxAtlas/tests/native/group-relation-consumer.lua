local Catalog=require "KnoxAtlas/Catalog"
local Native=require "KnoxAtlas/NativeLocations"
local Query=require "KnoxAtlas/Query"
local Json=require "KnoxAtlas/Json"
local function finish(job)
    for _=1,100000 do local state=job.step(7);assert(not state.error,state.error);if state.done then return assert(state.result) end end
    error("The group relation consumer exceeded its native update ceiling")
end
local geometry=Native.builder("helper","helper",nil,4)
geometry.beginBuilding("building:helper:1",10,20,10,10)
geometry.addRoom("room:helper:1","kitchen",20,40,0,1)
geometry.addRoom("room:helper:2","kitchen",22,42,1,1)
geometry.addRoom("room:helper:3","office",24,44,0,1)
geometry.endBuilding({"kitchen","office"})
local spec=Catalog.recordSource(geometry.finish("native-helper"))
local native={sourceId="local_game",signature="native-helper",manifest={sourceClass="local",lineageId="helper"},recordSource=spec,records={},relations={}}
local nativeConditions={selector="room_type",roomType="kitchen",containerPresence="unverified",eligibility="unverified"}
local explicitConditions={selector="room_type",roomType="office",requiredMod="FixtureMod"}
local nativeGroup={from="class:native",roomType="kitchen",count=2,prefix="native:",overrides={[2]="native:override"},
    domain="locations",conditions=nativeConditions,applicability="matched"}
local explicitGroup={from="class:explicit",roomType="office",targets={"room:manual"},count=1,prefix="explicit:",
    domain="locations",conditions=explicitConditions,applicability="unknown",certainty="fixture_certainty"}
local groups=Catalog.relationGroups({version=1,count=3,nativeSourceId="local_game",nativeSignature="native-helper",
    byFrom={["class:native"]={1},["class:explicit"]={2}},groups={nativeGroup,explicitGroup}})
local partition={sourceId="fixture-groups",signature="groups",manifest={sourceClass="local",lineageId="fixture-lineage"},relationGroups=groups,
    records={{id="class:native",kind="location_class",name="Kitchen selector"},{id="class:explicit",kind="location_class",name="Office selector"},
        {id="item:a",kind="item",name="A"},{id="room:manual",kind="room",name="Office",point={x=10,y=20,z=0,mapId="helper"}}},
    relations={{id="a-native",from="item:a",to="class:native",kind="possible_source"}}}
local expected={
    {id="native:1",from="class:native",to="room:helper:1",kind="possible_source",domain="locations",conditions=nativeConditions,
        claim={id="native:1:claim",sourceId="fixture-groups",lineageId="fixture-lineage",evidence="possible_source",certainty="class_match_not_container_presence",applicability="matched",conditions=nativeConditions}},
    {id="native:override",from="class:native",to="room:helper:2",kind="possible_source",domain="locations",conditions=nativeConditions,
        claim={id="native:override:claim",sourceId="fixture-groups",lineageId="fixture-lineage",evidence="possible_source",certainty="class_match_not_container_presence",applicability="matched",conditions=nativeConditions}},
    {id="explicit:1",from="class:explicit",to="room:manual",kind="possible_source",domain="locations",conditions=explicitConditions,
        claim={id="explicit:1:claim",sourceId="fixture-groups",lineageId="fixture-lineage",evidence="possible_source",certainty="fixture_certainty",applicability="unknown",conditions=explicitConditions}}}
local read=Catalog.sourceRelations(partition,nil,native)
local actual={}
while true do local relation=read();if not relation then break end;if relation.kind=="possible_source" and relation.from~="item:a" then actual[#actual+1]=relation end end
assert(#actual==3,"Two raw kitchen rooms and one declared explicit target establish exactly three relations")
for index,value in ipairs(expected) do assert(Json.encode(actual[index])==Json.encode(value),"Public relation fields must preserve the declared source contract") end
local segment={sourceId="fixture-groups",lineageId="fixture-lineage"}
for index=1,2 do
    local relation=Catalog.groupRelation(segment,nativeGroup,index,spec.nativeLocations)
    assert(Json.encode(relation)==Json.encode(expected[index]))
    assert(relation.conditions==nativeConditions and relation.claim.conditions==nativeConditions,"Pure materialization shares immutable conditions")
end
assert(Catalog.groupRelation(segment,explicitGroup,2,nil)==nil,"An absent explicit target has no relation")
assert(Catalog.groupRelation(segment,nativeGroup,3,spec.nativeLocations)==nil,"An absent raw native kitchen position has no relation")
local catalog=finish(Catalog.buildJob({native,partition}))
local result=finish(Query.searchJob(catalog,assert(Query.parse('ANY(id = "item:a") WITHIN room')),{},{deferDetails=true,basicRows=true}))
assert(result.selectionComplete and result.total==2,"The public native query preserves both declared kitchen members")
local ids={}
for _,row in ipairs(result.rows) do ids[row.id]=true end
assert(ids["room:helper:1"] and ids["room:helper:2"])
return "PASS public native group relation fields, overrides, explicit targets, absent targets and complete query members"
