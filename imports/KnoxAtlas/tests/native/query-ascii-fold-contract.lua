local Query=require "KnoxAtlas/Query"
local Ids=require "KnoxAtlas/RecordIds"
local Text=require "KnoxAtlas/Text"
local checked=0
local function search(source,target,expected)
    local catalog={signature="ascii-specification",revision=1,idSource=Ids.array({"case:item"},{["case:item"]=1}),
        entitiesById={["case:item"]={id="case:item",kind="item",name=source,claims={},properties={}}},coverage={complete=true}}
    local ast={type="predicate",field="name",op="=",value={type="string",value=target}}
    local job=Query.searchJob(catalog,ast,{},{deferDetails=true,basicRows=true})
    for _=1,10000 do
        local state=job.step(1000)
        assert(not state.error,state.error)
        if state.done then
            assert(state.result.selectionComplete and state.result.total==expected,"ASCII-only name comparison must preserve its independently declared result")
            checked=checked+1
            return
        end
    end
    error("The ASCII specification consumer exceeded its bound")
end
local upper,lower="ABCDEFGHIJKLMNOPQRSTUVWXYZ","abcdefghijklmnopqrstuvwxyz"
for code=0,255 do
    local source=assert(Text.fromCodepoint(code))
    local at=upper:find(source,1,true)
    local expected=at and lower:sub(at,at) or source
    search(source,expected,1)
    local reverse=lower:find(source,1,true)
    if reverse then search(source,upper:sub(reverse,reverse),1) end
end
for _,code in ipairs({256,304,305,937,1040,12354,65535,65536,128512,1114111}) do
    local value=assert(Text.fromCodepoint(code))
    search(value,value,1)
    search("Alpha "..value.." Z","alpha "..value.." z",1)
end
search(assert(Text.fromCodepoint(201)),assert(Text.fromCodepoint(233)),0)
search(assert(Text.fromCodepoint(304)),"i",0)
search("I","i",1)
search("I",assert(Text.fromCodepoint(305)),0)
search("A\0Z","a\0z",1)
search(string.rep("A",1500),string.rep("a",1500),1)
print("ASCII_NAME_SPECIFICATION_CASES",checked)
local Refs=require "KnoxAtlas/SelectionRefs"
local function sourceLifetime(expression)
local function finish(job)
    for _=1,10000 do local state=job.step(1000);assert(not state.error,state.error);if state.done then return assert(state.result) end end
    error("The exact held-source discriminator exceeded its bound")
end
local function holdSource()
    local witness={version="old-source",backing=string.rep("x",1048576)}
    probeWatch(witness)
    local catalog={signature="held-source",revision=1,idSource=Ids.array({"held:id"},{["held:id"]=1}),
        entitiesById={["held:id"]={id="held:id",name="Needle label",kind="item",claims={},properties={}}},_partitions={witness},coverage={complete=true}}
    local result=finish(Query.searchJob(catalog,assert(Query.parse(expression)),{},
        {deferDetails=true,basicRows=true,includeEntity=function()return true end}))
    assert(result.selectionComplete and result.total==1 and result.rows[1].id=="held:id","The independently declared name/ID must match exactly one source row")
    local refs=Refs.new()
    Refs.append(refs,result.matchIds,result._context)
    return refs
end
local refs=holdSource()
assert(probeLive()==1,"The selected query must retain its immutable source backing")
assert(Refs.remove(refs,"held:id"))
local live=probeLive()
print("HELD_QUERY_SOURCE_AFTER_REMOVE",live)
assert(live==0,"Removing the selected query must release its source backing")
end
for _,expression in ipairs({"",'name = "Needle label"','name = "NEEDLE LABEL"','"Needle label"','id = "held:id"'}) do sourceLifetime(expression) end
return "PASS ASCII-only folding, exact Unicode and selected name/phrase/ID source lifetime"
