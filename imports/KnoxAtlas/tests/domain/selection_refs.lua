local root=(arg and arg[0] and arg[0]:match("^(.*)/tests/domain/[^/]+$")) or "."
if package and package.path then package.path=root.."/Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;"..package.path end
local Ids=require "KnoxAtlas/RecordIds"
local Refs=require "KnoxAtlas/SelectionRefs"
local source={count=100000,idAt=function(index) return index>=1 and index<=100000 and "place:"..index or nil end,
    indexOf=function(id)
        local value=type(id)=="string" and id:match("^place:(%d+)$")
        local index=value and tonumber(value)
        return index and index>=1 and index<=100000 and tostring(index)==value and index or nil
    end}
local base=Ids.source(source)
local builder=Ids.builder(base)
for index=1,source.count do builder.add(index) end
local ids=builder.finish()
local refs=Refs.new()
local context={version="first"}
Refs.append(refs,ids,context)
assert(refs.count==100000 and Refs.context(refs,"place:99999")==context)
for _,index in ipairs({1,24,25,50,3072,3073,99900,100000}) do assert(Refs.remove(refs,"place:"..index)) end
assert(refs.count==99992 and not Refs.contains(refs,"place:50"))
local removed={[1]=true,[24]=true,[25]=true,[50]=true,[3072]=true,[3073]=true,[99900]=true,[100000]=true}
local expected={}
for index=1,100000 do if not removed[index] then expected[#expected+1]="place:"..index end end
for _,offset in ipairs({0,20,23,24,3040,3060,99890,99900,99991}) do
    local batch=Refs.batch(refs,offset,100)
    assert(#batch==math.min(100,#expected-offset))
    for index,id in ipairs(batch) do assert(id==expected[offset+index],"Late selection pages preserve their rank after exclusions") end
end
local clone=Refs.clone(refs)
assert(Refs.remove(refs,"place:100"))
assert(Refs.contains(clone,"place:100") and not Refs.contains(refs,"place:100"),"Held selection snapshots own their exclusions")
local unordered=Ids.builder(base)
for _,index in ipairs({100000,1,50,49999,250,2}) do unordered.add(index) end
local sequence=unordered.finish()
for index,id in ipairs({"place:100000","place:1","place:50","place:49999","place:250","place:2"}) do assert(Ids.indexOf(sequence,id)==index) end
local mixed=Refs.new()
Refs.append(mixed,sequence,{version="second"})
assert(Refs.remove(mixed,"place:100000") and Refs.remove(mixed,"place:2"))
local batch=Refs.batch(mixed,1,3)
assert(table.concat(batch,",")=="place:50,place:49999,place:250")
local virtual=Ids.builder(base)
virtual.add(50);virtual.add(nil,"manual:A");virtual.add(2)
local virtualIds=virtual.finish()
assert(Ids.indexOf(virtualIds,"manual:A")==2)
local manual=Refs.new()
Refs.append(manual,virtualIds,{version="manual"})
assert(Refs.remove(manual,"manual:A"))
assert(table.concat(Refs.batch(manual,0,100),",")=="place:50,place:2")
print("PASS compact selection identity, late rank pages, sparse exclusions, held snapshots and arbitrary manual order")
local ordered=Refs.new()
local bulkContext,singleContext,nextContext={version="bulk"},{version="single"},{version="next"}
Refs.append(ordered,Ids.array({"a","b"}),bulkContext)
Refs.append(ordered,Ids.array({"a"}),singleContext)
Refs.append(ordered,Ids.array({"a"}),nextContext)
assert(Refs.context(ordered,"a")==bulkContext,"The earliest selected source owns overlapping membership")
assert(Refs.remove(ordered,"a") and Refs.context(ordered,"a")==singleContext)
local held=Refs.clone(ordered)
assert(Refs.remove(ordered,"a") and Refs.context(ordered,"a")==nextContext)
assert(Refs.context(held,"a")==singleContext,"Cloned singleton contexts remain independent of edits")
assert(Refs.remove(ordered,"a") and not Refs.contains(ordered,"a"))
assert(Refs.remove(ordered,"b") and ordered.count==0)
for index=1,500 do assert(not Refs.contains(ordered,"unselected:"..index)) end
assert(Refs.context(held,"a")==singleContext and Refs.context(held,"b")==bulkContext)
print("PASS mixed bulk and singleton source order, repeated removal, clone independence and500 absent markers")
