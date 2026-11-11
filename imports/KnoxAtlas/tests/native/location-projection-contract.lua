local Catalog=require "KnoxAtlas/Catalog"
local Data=require "KnoxAtlas/CatalogData"
local Links=require "KnoxAtlas/LocationLinks"
local Query=require "KnoxAtlas/Query"
local Json=require "KnoxAtlas/Json"
local function finish(job)
    for _=1,100000 do local state=job.step(17);assert(not state.error,state.error);if state.done then return assert(state.result) end end
    error("The compact projection consumer exceeded its bound")
end
local builder=Data.builder()
builder.add({id="one",from="item:a",to="room:one",kind="possible_source",enabled=false,
    claim={id="one:claim",sourceId="fixture",lineageId="fixture",evidence="possible_source",applicability="matched",conditions={label="one"}}})
builder.add({id="two",from="item:a",to="room:two",kind="possible_source",
    claim={id="two:claim",sourceId="fixture",lineageId="fixture",evidence="possible_source",applicability="matched",conditions={label="two"}}})
local data=Data.owned(builder.store)
assert(Data.scalar(data,1,"enabled")==false)
assert(type(Data.scalar(data,1,"missing"))=="nil" and type(Data.scalarValue(data,nil))=="nil","Absent scalar reads return one nil value")
local records={{id="item:a",kind="item",name="A"},{id="room:one",kind="room",name="One",point={x=10,y=20,z=0,mapId="fixture"}},
    {id="room:two",kind="room",name="Two",point={x=20,y=20,z=0,mapId="fixture"}}}
local function partition(version,filter)
    return {sourceId="fixture",signature=version,manifest={sourceClass="local",lineageId="fixture"},records=records,relations={},relationStores={data},relationFilter=filter}
end
local ast=assert(Query.parse('ANY(id = "item:a") WITHIN room'))
local function query(catalog,expected)
    local result=finish(Query.searchJob(catalog,ast,{},{deferDetails=true,basicRows=true}))
    assert(result.selectionComplete and result.total==#expected)
    local ids={};for _,row in ipairs(result.rows) do ids[row.id]=true end
    for _,id in ipairs(expected) do assert(ids[id],"The declared target remains a complete match") end
    return result
end
local base=finish(Catalog.buildJob({partition("one")}))
query(base,{"room:one","room:two"})
local segment=base.relationSources[1]
local meta=base.locationLinks.relations[segment]
local before=assert(Json.encode(meta))
local next=finish(Catalog.buildJob({partition("two")},base))
local nextSegment=next.relationSources[1]
assert(nextSegment~=segment and nextSegment.data==segment.data,"The new version creates a fresh descriptor over identical immutable facts")
assert(next.locationLinks.relations[nextSegment]==meta,"Previous-catalog reuse shares only the immutable metadata value")
assert(before==Json.encode(meta),"Rebuilding must not mutate published metadata")
query(next,{"room:one","room:two"});query(Catalog.project(base),{"room:one","room:two"})
local filtered=finish(Catalog.buildJob({partition("filtered",{regionsRestricted=true,owned={['item:a']=true,['room:one']=true,['room:two']=true},
    selected={['item:a']=true,['room:one']=true},domains={}})},next))
assert(filtered.locationLinks.relations[filtered.relationSources[1]]~=meta,"A changed filter cannot borrow incompatible metadata")
query(filtered,{"room:one"})
local constrained=Links.builder(next.idSource,nil,0,next.locationLinks)
assert(not constrained.segment(nextSegment) and constrained.finish()==nil,"Reused metadata still obeys constructor admission")
assert(before==Json.encode(meta),"Budget refusal leaves borrowed metadata immutable")
if type(probeWatch)=="function" and type(probeLive)=="function" then
    local baseline=probeLive()
    local function rebuild()
        local previous=finish(Catalog.buildJob({partition("retired-old")}))
        probeWatch(previous)
        return finish(Catalog.buildJob({partition("retired-new")},previous))
    end
    local current=rebuild()
    assert(probeLive()==baseline,"The new metadata cannot retain the obsolete catalog owner")
    query(current,{"room:one","room:two"})
end
return "PASS exact compact fields, missing scalars, held snapshots, immutable data reuse, changed filters, admission and owner retirement"
