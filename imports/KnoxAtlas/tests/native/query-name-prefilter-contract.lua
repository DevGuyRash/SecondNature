local Catalog=require "KnoxAtlas/Catalog"
local Composition=require "KnoxAtlas/CatalogComposition"
local Query=require "KnoxAtlas/Query"
local Ids=require "KnoxAtlas/RecordIds"
local checked=0
local function finish(job)
    for _=1,100000 do
        local state=job.step(17)
        assert(not state.error,state.error)
        if state.done then return assert(state.result) end
    end
    error("The literal-name consumer exceeded its bounded update ceiling")
end
local unicode="\195\169clair"
local long=string.rep("L",1500)
local records={{id="item:001",kind="item",name="Alpha",aliases={"Renamed"}},
    {id="item:002",kind="item",name="Beta"},{id="item:003",kind="item",name="Alpha"},
    {id="item:004",kind="item",name='quoted "name"'},{id="item:005",kind="item",name=unicode},
    {id="item:006",kind="item",name="X\0Y"},{id="item:007",kind="item",name=long},
    {id="item:008",kind="item",name=""}}
local function build(id,values,options,grams)
    local previous=Catalog.limits.textGrams
    if grams then Catalog.limits.textGrams=grams end
    local job=Catalog.buildJob({{sourceId=id,signature=id,manifest={sourceClass=id=="private" and "private" or "local",lineageId=id,
        fieldPrecedence={labels=4000,definition=4000,placement=4000}},records=values,relations={}}},nil,options)
    Catalog.limits.textGrams=previous
    return finish(job)
end
local function search(catalog,text,expected,options)
    local result=finish(Query.searchJob(catalog,assert(Query.parse(text)),{},options or {deferDetails=true,basicRows=true,maxResults=2}))
    assert(result.selectionComplete and result.total==#expected,"Declared canonical names must yield a complete exact count for "..text)
    local ids=Query.ids(result)
    assert(ids.count==#expected)
    for index,id in ipairs(expected) do assert(Ids.at(ids,index)==id,"Declared source order differs at "..index.." for "..text) end
    checked=checked+1
    return result
end
local function name(value)return assert(Query.format({type="predicate",field="name",op="=",value={type="string",value=value}})) end
local public=build("public",records)
search(public,name("Alpha"),{"item:001","item:003"})
search(public,name("alpha"),{"item:001","item:003"})
search(public,name("Renamed"),{})
search(public,name('quoted "name"'),{"item:004"})
search(public,name(unicode),{"item:005"})
search(public,name("X\0Y"),{"item:006"})
search(public,name(long),{"item:007"})
search(public,name(""),{"item:008"})
search(public,'name = "Alpha" AND id = "item:003"',{"item:003"})
search(public,'name = "Alpha" AND NOT id = "item:003"',{"item:001"})
search(public,'name = "Alpha" OR id = "item:002"',{"item:001","item:002","item:003"})
search(public,'NOT name = "Alpha"',{"item:002","item:004","item:005","item:006","item:007","item:008"})
search(public,'name != "Alpha"',{"item:002","item:004","item:005","item:006","item:007","item:008"})
search(public,name("Alpha"),{"item:001","item:003"},{deferDetails=true,basicRows=true,aliases=false})
search(public,name("Alpha"),{"item:001"},{deferDetails=true,basicRows=true,includeEntity=function(entity)return entity.id~="item:003" end})
local overlay=build("private",{{id="item:001",kind="item",name="Renamed"},{id="item:999",kind="item",name="Alpha"}})
local composed=assert(finish(Composition.job(overlay,public,{metadataMiB=96})).catalog)
search(composed,name("Alpha"),{"item:003","item:999"})
local held=search(composed,name("Renamed"),{"item:001"})
search(composed,name("Renamed"),{"item:001"},{deferDetails=true,basicRows=true,aliases=false})
local removed=assert(finish(Composition.job(build("private",{}),public,{metadataMiB=96})).catalog)
search(removed,name("Alpha"),{"item:001","item:003"})
local page=finish(Query.context(held)._pageFactory(1,nil,true))
assert(#page.rows==1 and page.rows[1].name=="Renamed","A held page retains its immutable canonical name after the override is removed")
checked=checked+1
local capped=build("public",records,nil,4)
search(capped,name("Alpha"),{"item:001","item:003"})
search(capped,name(unicode),{"item:005"})
local shortIndex=build("public",records,{textBytes=128})
search(shortIndex,name(long),{"item:007"})
search(shortIndex,name("Alpha"),{"item:001","item:003"})
local job=Query.searchJob(public,assert(Query.parse(name("Alpha"))),{},{deferDetails=true,basicRows=true})
assert(not job.step(1).done)
job.cancel()
local canceled=job.step(17)
assert(canceled.done and canceled.result.canceled and not canceled.result.selectionComplete and canceled.result.partial,"Canceled initialization cannot advertise a complete result")
checked=checked+1
print("LITERAL_NAME_CONTRACT_CASES",checked)
return "PASS independent canonical names, quoted and Unicode names, embedded NUL, long fields, aliases, negative and OR queries, private precedence, visibility, held pages, index caps and cancellation"
