local Catalog=require "KnoxAtlas/Catalog"
local Composition=require "KnoxAtlas/CatalogComposition"
local Query=require "KnoxAtlas/Query"
local Data=require "KnoxAtlas/CatalogData"
local Links=require "KnoxAtlas/LocationLinks"
local function finish(job)
    for _=1,200000 do local state=job.step(7);if state.done then assert(not state.error,state.error);return assert(state.result) end end
    error("The bounded link-index consumer did not finish")
end
local function record(id,kind,x,properties)
    return {id=id,kind=kind,name=id,properties=properties or {},point=x and {x=x,y=20,z=0,mapId="fixture"},
        claims={{id=id..":claim",sourceId="fixture",evidence=x and "placement" or "definition",applicability="matched"}}}
end
local function catalog(id,records,relations,manifest)
    return finish(Catalog.buildJob({{sourceId=id,signature=id,manifest=manifest or {sourceClass="local",lineageId=id},records=records,relations=relations or {}}}))
end
local function query(value,text,expected)
    local result=finish(Query.searchJob(value,assert(Query.parse(text)),{},{deferDetails=true,basicRows=true}))
    assert(result.selectionComplete,"The complete fixture must not become a truncated selection")
    assert(result.total==#expected,"Independent fixture membership cardinality")
    local actual={}
    for _,row in ipairs(result.rows) do actual[row.id]=true end
    for _,id in ipairs(expected) do assert(actual[id],"Expected fixture location "..id) end
    return result
end
local base=catalog("fixture",{record("item:a","item"),record("item:b","item"),record("item:c","item"),
    record("class:storage","location_class"),record("room:r","room",10),record("room:s","room",20)},
    {{id="a-class",from="item:a",to="class:storage",kind="possible_source"},
    {id="class-room",from="class:storage",to="room:r",kind="possible_source"},
    {id="reverse",from="room:r",to="item:b",kind="has_member",claim={evidence="placement",applicability="matched"}},
    {id="incompatible",from="item:c",to="room:s",kind="in_room",claim={evidence="placement",applicability="incompatible"}}})
query(base,'ANY(id = "item:a", id = "item:b") WITHIN room',{"room:r"})
query(base,'ALL(id = "item:a", id = "item:b") WITHIN room',{"room:r"})
query(base,'ANY(id = "item:c") WITHIN room',{})
local public=catalog("public",{record("item:m","item",nil,{roomId="room:r"}),record("room:r","room",10),record("room:s","room",20)})
local private=catalog("private",{record("item:m","item",nil,{roomId="room:s"})},{},
    {sourceClass="private",lineageId="private",fieldPrecedence={definition=4000}})
local composed=finish(Composition.job(private,public,{metadataMiB=96})).catalog
assert(composed)
query(composed,'ALL(id = "item:m") WITHIN room',{"room:s"})
local held=Catalog.project(composed)
local cleared=catalog("private-cleared",{},{},{sourceClass="private",lineageId="private-cleared"})
local restored=finish(Composition.job(cleared,public,{metadataMiB=96})).catalog
query(restored,'ALL(id = "item:m") WITHIN room',{"room:r"})
query(held,'ALL(id = "item:m") WITHIN room',{"room:s"})
local emptyPrivate=catalog("empty-private",{},{},{sourceClass="private",lineageId="empty-private"})
local emptyLayer=finish(Composition.job(emptyPrivate,base,{metadataMiB=96})).catalog
local constrained=finish(Query.searchJob(emptyLayer,assert(Query.parse("kind = room")),{},{maxCandidates=2,deferDetails=true,basicRows=true}))
assert(constrained.selectionComplete and constrained.total==2,"An empty private layer preserves the complete public kind index under the two-candidate budget")
local builder=Data.builder()
builder.add({name="Exact",enabled=false,nested={value=7}})
local store=builder.store
assert(Data.scalar(store,1,"name")=="Exact" and Data.scalar(store,1,"enabled")==false)
assert(Data.scalar(store,1,"nested")==nil and Data.scalar(store,1,"missing")==nil)
local parts,offsets={},{}
local bytes=0
for _,node in ipairs(store.nodes) do offsets[#offsets+1]=Data.ordinal(bytes);parts[#parts+1]=node;bytes=bytes+#node end
offsets[#offsets+1]=Data.ordinal(bytes)
store.nodeColumns={{first=1,last=#store.nodes,data=table.concat(parts),offsets=table.concat(offsets)}};store.nodes={}
assert(Data.scalar(store,1,"enabled")==false and Data.scalar(store,1,"name")=="Exact")
local limited=Links.builder(base.idSource,nil,0)
limited.segment(base.relationSources[1])
assert(limited.finish()==nil,"An unavailable index budget cannot publish a partial lookup")
print("PASS forward reverse and incompatible membership, property precedence, held snapshots, compact scalar fields and bounded index admission")
return "PASS immutable location link consumers"
