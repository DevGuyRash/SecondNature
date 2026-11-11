local Catalog=require "KnoxAtlas/Catalog"
local Query=require "KnoxAtlas/Query"
local Ids=require "KnoxAtlas/RecordIds"
local function finish(job)
    for _=1,100000 do local state=job.step(17);assert(not state.error,state.error);if state.done then return assert(state.result) end end
    error("The declared path consumer exceeded its bound")
end
local records={{id="item:a",kind="item",name="A",properties={['tree.leaf']="direct",tree={leaf="nested"},falseFlag=false}},
    {id="item:b",kind="item",name="B",properties={tree="scalar"}},
    {id="item:c",kind="item",name="C",properties={tree={leaf="nested"}}},
    {id="item:d",kind="item",name="D",properties={['.tree.leaf.']="literal-edge"}}}
local catalog=finish(Catalog.buildJob({{sourceId="paths",signature="declared-paths",manifest={sourceClass="local",lineageId="paths"},records=records,relations={}}}))
local checked=0
local function expect(field,value,expected,operator)
    local ast={type="predicate",field=field,op=operator or "=",value={type="string",value=value}}
    if operator=="unknown" or operator=="known" then ast.value=nil end
    if type(value)=="boolean" then ast.value={type="boolean",value=value} end
    local text=assert(Query.format(ast))
    local result=finish(Query.searchJob(catalog,assert(Query.parse(text)),{},{deferDetails=true,basicRows=true,maxResults=2}))
    assert(result.selectionComplete and result.total==#expected,"The declared source path must have an exact match count for "..text)
    local ids=Query.ids(result)
    for index,id in ipairs(expected) do assert(Ids.at(ids,index)==id,"The declared source order must be preserved for "..text) end
    checked=checked+1
end
expect("tree.leaf","direct",{"item:a"})
expect("tree.leaf","nested",{"item:c"})
expect("tree..leaf","nested",{"item:a","item:c"})
expect(".tree.leaf.","nested",{"item:a","item:c"})
expect(".tree.leaf.","literal-edge",{"item:d"})
expect("tree.leaf",nil,{"item:b","item:d"},"unknown")
expect("tree..leaf",nil,{"item:a","item:c"},"known")
expect("falseFlag",false,{"item:a"})
print("DECLARED_PATH_CASES",checked)
do
local Query=require "KnoxAtlas/Query"
local RecordIds=require "KnoxAtlas/RecordIds"
local function finish(job)
    for _=1,10000 do
        local state=job.step(1000)
        assert(not state.error,state.error)
        if state.done then return state.result end
    end
    error("unfinished")
end
local Refs=require "KnoxAtlas/SelectionRefs"
local function holdSource()
    local witness={version="old-source",backing=string.rep("x",1048576)}
    probeWatch(witness)
    local sourceCatalog={signature="held-source",revision=1,idSource=RecordIds.array({"held:id"},{["held:id"]=1}),
        entitiesById={["held:id"]={id="held:id",name="Held",kind="item",claims={},properties={}}},_partitions={witness},coverage={complete=true}}
    local held=finish(Query.searchJob(sourceCatalog,assert(Query.parse("")),{},
        {deferDetails=true,basicRows=true,includeEntity=function()return true end}))
    local refs=Refs.new()
    Refs.append(refs,held.matchIds,held._context)
    return refs
end
local held=holdSource()
assert(probeLive()==1,"A selected query context retains its source version")
assert(Refs.remove(held,"held:id"))
assert(probeLive()==0,"Removing the selected query context releases its source version")
end
return "PASS literal property paths and actual held-query source version release"
