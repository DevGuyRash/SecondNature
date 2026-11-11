local Catalog=require "KnoxAtlas/Catalog"
local Query=require "KnoxAtlas/Query"
local function finish(job)
    for _=1,100000 do
        local state=job.step(7)
        assert(not state.error,state.error)
        if state.done then return assert(state.result) end
    end
    error("The bounded native group workflow did not finish")
end
local builder=Catalog.recordBuilder("fixture","fixture")
for index=1,260 do builder.add({id="item:"..index,kind="item",name="Item "..index,claims={{sourceId="fixture",evidence="definition",applicability="matched"}}}) end
local source=builder.finish("definitions")
local point={x=10,y=20,z=0,mapId="fixture"}
local catalog=finish(Catalog.buildJob({{sourceId="fixture",signature="one",manifest={lineageId="fixture"},recordSource=source,
    records={{id="room:one",kind="room",name="Kitchen",point=point}},relations={{id="source:one",from="item:1",to="room:one",kind="possible_source"}}}}))
local ast=assert(Query.parse('ALL(id = "item:1") WITHIN room'))
local result=finish(Query.searchJob(catalog,ast,{},{}))
assert(result.total==1 and result.rows[1].id=="room:one" and result.selectionComplete)
local basic=finish(Query.searchJob(catalog,ast,{},{deferDetails=true,basicRows=true,maxResults=10}))
assert(basic.total==1 and basic.rows[1].detailsPending==true and basic.rows[1].locationsComplete==nil)
assert(basic.rows[1].point.x==10 and #basic.rows[1].matchedBy>0)
local details=finish(Query.context(basic)._pageFactory(nil,{"room:one"}))
assert(#details.rows==1 and not details.rows[1].detailsPending and details.rows[1].locationsComplete==true)
assert(details.rows[1].point.x==10 and #details.rows[1].matchedBy>0)
return "PASS native yielding packed-definition group membership and explicit basic-to-rich detail flow"
