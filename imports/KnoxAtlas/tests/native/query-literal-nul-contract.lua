local Catalog=require "KnoxAtlas/Catalog"
local Query=require "KnoxAtlas/Query"
local Text=require "KnoxAtlas/Text"
local checked=0
local function finish(job)
    for _=1,100000 do
        local state=job.step(17)
        assert(not state.error,state.error)
        if state.done then return assert(state.result) end
    end
    error("The literal NUL consumer exceeded its bound")
end
local values={"Needle label","\0Needle","Needle\0","Nee\0dle","\0","\0\0","A\0Z",
    assert(Text.fromCodepoint(233)),assert(Text.fromCodepoint(128512)),
    "A"..assert(Text.fromCodepoint(304)).."Z"}
local records={}
for index,value in ipairs(values) do records[index]={id="item:nul:"..index,kind="item",name=value} end
local catalog=finish(Catalog.buildJob({{sourceId="nul",signature="literal-nul-independent",
    manifest={sourceClass="local",lineageId="nul"},records=records,relations={}}},nil,{textBytes=2048}))
assert(catalog.postings.text.encoding=="blocks-v1" and catalog.postings.text.gramBlocks and catalog.postings.text.complete)
local cases={{"Needle label",1},{"\0Needle",2},{"Needle\0",3},{"Nee\0dle",4},{"\0",5},{"\0\0",6},
    {"a\0z",7},{values[8],8},{values[9],9},{"a"..assert(Text.fromCodepoint(304)).."z",10},
    {"Needle",0},{"\0Missing",0},{"Missing\0",0},{"",0},{"\0\0\0",0},{"aiz",0}}
for _,case in ipairs(cases) do
    local ast={type="predicate",field="name",op="=",value={type="string",value=case[1]}}
    local result=finish(Query.searchJob(catalog,ast,{},{deferDetails=true,basicRows=true}))
    local expected=case[2]==0 and 0 or 1
    assert(result.selectionComplete and result.total==expected,"Literal NUL names must preserve the independently declared exact cardinality")
    if expected==1 then assert(result.rows[1].id=="item:nul:"..case[2]) end
    checked=checked+1
end
for _,case in ipairs({{"",nil},{"No NUL",nil},{"\0",1},{"\0A",1},{"A\0",2},{"A\0B",2},{"\0\0",1},
    {string.char(55297).."\0",2},{"\0"..string.char(56320),1},{string.char(55297),nil},{values[8],nil},{values[9].."\0",3}}) do
    local first,last=case[1]:find("\0",1,true)
    assert(first==case[2] and last==case[2],"Native plain NUL search must return the independently counted unit position")
    checked=checked+1
end
for _,value in ipairs({string.char(55297),string.char(56320),"A"..string.char(55297).."\0"}) do
    local bytes,failure=Text.toBytes(value)
    assert(not bytes and failure:find("UTF-16 surrogate",1,true),"Malformed public text must remain rejected before index lookup")
    checked=checked+1
end
print("LITERAL_NUL_CONTRACT_CASES",checked)
return "PASS exact index-backed NUL names, start and end boundaries, absent NUL, Unicode and malformed native units"
