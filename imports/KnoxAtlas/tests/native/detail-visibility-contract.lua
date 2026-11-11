local Catalog=require "KnoxAtlas/Catalog"
local Candidates=require "KnoxAtlas/LocationCandidates"
local Query=require "KnoxAtlas/Query"
local function finish(job)
    for _=1,100000 do
        local state=job.step(11)
        assert(not state.error,state.error)
        if state.done then return assert(state.result) end
    end
    error("Explicit detail visibility request did not finish")
end
local function point(x) return {x=x,y=0,z=0,mapId="fixture"} end
local catalog=finish(Catalog.buildJob({{sourceId="fixture",signature="one",manifest={},records={
    {id="item:one",kind="item",name="Item"},{id="room:denied",kind="room",name="Old denied",point=point(1)},
    {id="room:allowed",kind="room",name="New allowed",point=point(2)},{id="room:unseen-denied",kind="room",name="New denied",point=point(3)}},relations={
    {id="link:old",from="item:one",to="room:denied",kind="possible_source"},
    {id="link:new",from="item:one",to="room:allowed",kind="possible_source"},
    {id="link:hidden",from="item:one",to="room:unseen-denied",kind="possible_source"}}}}))
local basic=finish(Query.searchJob(catalog,assert(Query.parse('id = "item:one"')),{},{deferDetails=true,basicRows=true,
    selectionIds={"item:one","room:denied"},includeEntity=function(entity) return entity.id~="room:denied" end}))
assert(basic.total==1 and basic.rows[1].detailsPending and basic.rows[1].locationsComplete==nil)
assert(basic.facets.map.partialReason=="joined_locations_not_prepared" and basic.facets.map.unpreparedCount==1)
local calls={}
local capture={visible="room:allowed"}
local watched=probeWatch and probeWatch(capture)
local function captured(value)
    return function(entity)
        calls[entity.id]=(calls[entity.id] or 0)+1
        return entity.id==value.visible
    end
end
local predicate=captured(capture)
local request={includeEntity=predicate,window={startedSessionMs=10,reveal="explored",mode="Explore"}}
local job=Query.context(basic)._pageFactory(nil,{"item:one"},false,request)
local details=finish(job)
assert(#details.rows==1 and Candidates.count(details.rows[1].locationCandidates)==1)
local row=details.rows[1]
assert(Candidates.at(row.locationCandidates,1).locationId=="room:allowed")
assert(calls["room:denied"]==nil and calls["item:one"]==nil,"Matching snapshot visibility is never resampled")
assert(calls["room:allowed"]==1 and calls["room:unseen-denied"]==1,"Unseen location visibility is captured once in the explicit request")
assert(row.visibilityBasis=="preparation_time" and row.matchVisibilityBasis=="matching_snapshot" and row.visibilityWindow.startedSessionMs==10)
assert(#row.matchedBy>0 and row.matchedBy[1].entityId=="item:one")
job,request,predicate,capture=nil,nil,nil,nil
if watched then assert(probeLive()==0,"Held query context and detail rows release the transient visibility capture") end
return "PASS old allowed and denied facts, explicit unseen visibility, preparation provenance and transient capture release"
