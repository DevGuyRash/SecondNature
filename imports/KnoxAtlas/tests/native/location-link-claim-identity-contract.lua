local Catalog=require "KnoxAtlas/Catalog"
local Query=require "KnoxAtlas/Query"
local Data=require "KnoxAtlas/CatalogData"
local Links=require "KnoxAtlas/LocationLinks"
local function finish(job)
    for _=1,150000 do
        local state=job.step(79)
        assert(not state.error,state.error)
        if state.done then return assert(state.result) end
    end
    error("The shared claim identity consumer exceeded its bound")
end
local function claim(label,id)
    return {id=id,sourceId="declared-source",lineageId="declared-lineage",evidence="possible_source",
        applicability="matched",conditions={declaration=label,enabled=false}}
end
local function store(count,claims)
    local builder=Data.builder()
    for at=1,count do
        builder.add({id="path:"..at,from="item:a",to="room:a",kind="possible_source",claim=claims[(at-1)%#claims+1]})
    end
    return Data.owned(builder.store)
end
local records={{id="item:a",kind="item",name="A"},{id="room:a",kind="room",name="Room",point={x=37,y=51,z=0,mapId="declared-map"}}}
local function partition(id,signature,stores)
    return {sourceId=id,signature=signature,manifest={sourceClass="local",lineageId=id},records=records,relations={},relationStores=stores}
end
local seeded=assert(Query.parse('ANY(id = "item:a") WITHIN room'))
local unseeded=assert(Query.parse('ANY(kind = "item") WITHIN room'))
local checks=0
local expectedIds={explicit="shared:id",["false-id"]=false,["numeric-id"]=17}
local function expect(catalog,labels,ast)
    local result=finish(Query.searchJob(catalog,ast or seeded,{},{deferDetails=true,basicRows=true}))
    assert(result.selectionComplete and result.total==1 and result.rows[1].id=="room:a" and result.unknown==0 and not result.partial,
        "The declared complete graph must return its exact room without uncertainty")
    local evidence=result.rows[1].matchedBy[1].evidence
    assert(#evidence==#labels,"Evidence cardinality must equal the declared source claim identities")
    local remaining={}
    for _,label in ipairs(labels) do remaining[label]=(remaining[label] or 0)+1 end
    for _,entry in ipairs(evidence) do
        local label=entry.conditions and entry.conditions.declaration
        assert(remaining[label] and remaining[label]>0,"Every public claim must retain its declared conditions")
        remaining[label]=remaining[label]-1
        assert(entry.sourceId=="declared-source" and entry.lineageId=="declared-lineage" and entry.evidence=="possible_source")
        assert(entry.id==expectedIds[label],"Absent, false, numeric and explicit claim IDs must retain their original values")
        assert(entry.applicability=="matched" and entry.conditions.enabled==false,"False condition values must survive materialization")
        assert(entry._locationClaimTag==nil and entry.segment==nil and entry.position==nil and entry.reference==nil and entry.value==nil,
            "Private identity and reader references must never enter public claim DTOs")
    end
    checks=checks+1
    return result
end
local function both(catalog,labels)
    expect(catalog,labels,seeded)
    expect(catalog,labels,unseeded)
end
local function withoutIndex(catalog)
    local out={}
    for key,value in pairs(catalog) do out[key]=value end
    out.locationLinks=nil
    return out
end
for _,count in ipairs({255,256,300,1200}) do
    local catalog=finish(Catalog.buildJob({partition("one",tostring(count),{store(count,{claim("shared")})})}))
    both(catalog,{"shared"})
    both(withoutIndex(catalog),{"shared"})
end
local distinct=finish(Catalog.buildJob({partition("one","different-claims",{store(600,{claim("first"),claim("second")})})}))
both(distinct,{"first","second"})
both(withoutIndex(distinct),{"first","second"})
local first=store(300,{claim("identical")})
local second=store(300,{claim("identical")})
local owners=finish(Catalog.buildJob({partition("first","owner-one",{first}),partition("second","owner-two",{second})}))
both(owners,{"identical","identical"})
both(withoutIndex(owners),{"identical","identical"})
local aliases=finish(Catalog.buildJob({partition("alias-one","alias-one",{first}),partition("alias-two","alias-two",{first})}))
both(aliases,{"identical"})
both(withoutIndex(aliases),{"identical"})
local explicit=finish(Catalog.buildJob({partition("first","explicit-one",{store(300,{claim("explicit","shared:id")})}),
    partition("second","explicit-two",{store(300,{claim("explicit","shared:id")})})}))
both(explicit,{"explicit"})
both(withoutIndex(explicit),{"explicit"})
local legacy=finish(Catalog.buildJob({partition("one","legacy-ids",{store(600,{claim("false-id",false),claim("numeric-id",17)})})}))
both(legacy,{"false-id","numeric-id"})
both(withoutIndex(legacy),{"false-id","numeric-id"})
local old=finish(Catalog.buildJob({partition("one","old",{store(300,{claim("old")})})}))
local held=expect(old,{"old"})
local current=finish(Catalog.buildJob({partition("one","current",{store(300,{claim("current")})})},old))
both(current,{"current"})
both(Query.context(held)._catalog,{"old"})
local nextVersion=finish(Catalog.buildJob({partition("one","same-data",{current.relationSources[1].data})},current))
both(nextVersion,{"current"})
both(Query.context(held)._catalog,{"old"})
local empty=finish(Catalog.buildJob({partition("plain","plain",{})}))
local shared=claim("plain")
local plain=withoutIndex(empty)
plain.relationSources={{kind="plain",limit=300,records={}}}
for at=1,300 do plain.relationSources[1].records[at]={id="plain:"..at,from="item:a",to="room:a",kind="possible_source",claim=shared} end
both(plain,{"plain"})
plain=withoutIndex(empty)
plain.relationSources={{kind="plain",limit=2,records={
    {id="plain:one",from="item:a",to="room:a",kind="possible_source",claim=claim("plain-identical")},
    {id="plain:two",from="item:a",to="room:a",kind="possible_source",claim=claim("plain-identical")}}}}
both(plain,{"plain-identical","plain-identical"})
local joinedData=Data.builder()
local firstJoin,secondJoin=claim("first-join"),claim("second-join")
for at=1,100 do
    joinedData.add({id="first:"..at,from="item:a",to="container:a",kind="possible_source",claim=firstJoin})
    joinedData.add({id="second:"..at,from="container:a",to="room:a",kind="in_room",claim=secondJoin})
end
local joinedPartition=partition("joined","duplicate-join",{Data.owned(joinedData.store)})
joinedPartition.records={records[1],{id="container:a",kind="container",name="Container"},records[2]}
local joined=finish(Catalog.buildJob({joinedPartition}))
both(joined,{"first-join"})
both(withoutIndex(joined),{"first-join"})
local refused=Links.builder(current.idSource,nil,0,current.locationLinks)
assert(not refused.segment(current.relationSources[1]) and refused.finish()==nil)
both(withoutIndex(current),{"current"})
return "PASS "..checks.." native public claim identity checks across eviction, fallback, owners, aliases, legacy IDs, held selections, plain claims and duplicate multi-hop visits"
