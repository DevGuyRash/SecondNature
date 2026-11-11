local root=(arg and arg[0] and arg[0]:match("^(.*)/tests/domain/[^/]+$")) or "."
if package and package.path then
    package.path=root.."/Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;"..package.path
end

local Json=require "KnoxAtlas/Json"
local Data=require "KnoxAtlas/CatalogData"
local o=Data.ordinal

local function same(expected,actual)
    assert(type(actual)==type(expected),"decoded value type changed")
    if expected==Json.null then assert(actual==Json.null,"null marker changed");return end
    if type(expected)~="table" then assert(actual==expected,"decoded scalar changed");return end
    assert(Json.isArray(actual)==Json.isArray(expected),"array marker changed")
    for key,value in pairs(expected) do assert(actual[key]~=nil,"decoded key missing");same(value,actual[key]) end
    for key in pairs(actual) do assert(expected[key]~=nil,"decoded key added") end
end

local function reference(expected,actual)
    assert(actual==expected,"stored value changed")
    if type(probeSameReference)=="function" then
        assert(probeSameReference(expected,actual),"stored reference changed")
    end
end

for _,case in ipairs({{0,"AAAA"},{1,"AAAB"},{63,"AAA/"},{64,"AABA"},{16777215,"////"}}) do
    assert(o(case[1])==case[2] and Data.number(case[2])==case[1],"literal ordinal boundary changed")
end

local dense={scalars={},schemas={{"value"}},arraySchemas={false},nodes={},roots={},count=130}
for id=1,130 do
    dense.scalars[id]=id
    dense.nodes[id]=o(1)..o(id*2)
    local chunk=math.floor((id-1)/64)+1
    dense.roots[chunk]=(dense.roots[chunk] or "")..o(id*2+1)
end
local scalars,schemas,arrays,roots=dense.scalars,dense.schemas,dense.arraySchemas,dense.roots
local pulses=0
assert(Data.freezeRecordNodes(dense,function() pulses=pulses+1 end)==dense,"freeze replaced the store")
reference(scalars,dense.scalars);reference(schemas,dense.schemas)
reference(arrays,dense.arraySchemas);reference(roots,dense.roots)
assert(#dense.nodeColumns==3,"130 small nodes must fit three pages of at most 64 nodes")
for index,bounds in ipairs({{1,64},{65,128},{129,130}}) do
    local column=dense.nodeColumns[index]
    assert(column.first==bounds[1] and column.last==bounds[2],"page changed node ordinals")
    assert(#column.data<=65536 and column.last-column.first+1<=64,"page exceeds its declared bounds")
end
assert(pulses>=130,"freeze must offer cancellation while visiting nodes")
local read=Data.reader(dense)
for id=1,130 do
    same({value=id},read(id))
    assert(Data.scalar(dense,id,"value")==id,"direct scalar lookup changed")
    assert(dense.nodes[id]==nil,"packed nodes retained legacy entries")
end
assert(read(0)==nil and read(131)==nil,"out of range root changed")
assert(Data.field(dense,3,"missing")==nil and Data.field(dense,2,"value")==nil,"missing or scalar field changed")
print("PASS freeze preserves 130 literal records, node ordinals, non-node storage, and page bounds")

local exact=o(1)..string.rep(o(2),16383)
local oversized=o(2)..string.rep(o(2),16384)
local small=o(3)..o(2)
local boundary={scalars={false},schemas={{},{},{"a"}},arraySchemas={true,true,false},
    nodes={exact,small,oversized,small},roots={o(3)..o(5)..o(7)..o(9)},count=4}
for index=1,16383 do boundary.schemas[1][index]=index end
for index=1,16384 do boundary.schemas[2][index]=index end
Data.freezeRecordNodes(boundary)
assert(#boundary.nodeColumns==3,"byte boundary and oversized gap changed page count")
local first,middle,last=boundary.nodeColumns[1],boundary.nodeColumns[2],boundary.nodeColumns[3]
assert(first.first==1 and first.last==1 and #first.data==65536,"exact byte boundary must pack")
assert(middle.first==2 and middle.last==2 and last.first==4 and last.last==4,"fallback gap changed ordinals")
reference(oversized,boundary.nodes[3])
assert(boundary.nodes[1]==nil and boundary.nodes[2]==nil and boundary.nodes[4]==nil,"small nodes were not packed")
local boundaryRead=Data.reader(boundary)
local exactArray,largeArray=boundaryRead(1),boundaryRead(3)
assert(Json.isArray(exactArray) and #exactArray==16383 and exactArray[1]==false and exactArray[16383]==false,"exact boundary array changed")
assert(Json.isArray(largeArray) and #largeArray==16384 and largeArray[1]==false and largeArray[16384]==false,"oversized fallback array changed")
same({a=false},boundaryRead(2));same({a=false},boundaryRead(4))
assert(Data.field(boundary,7,16384)==2 and Data.field(boundary,9,"a")==2,"lookup across an oversized gap changed")
print("PASS exact 65536-unit nodes pack and 65540-unit nodes retain their original fallback ordinal")

local unicode="Café 😀 漢字"
local scalarStore={scalars={unicode,false,"",0,Json.null},schemas={{1,2,3,4,5}},arraySchemas={true},
    nodes={o(1)..o(2)..o(4)..o(6)..o(8)..o(10)},roots={o(3)..o(2)..o(4)..o(6)..o(8)..o(10)},count=6}
Data.freezeRecordNodes(scalarStore)
local scalarRead=Data.reader(scalarStore)
local values=scalarRead(1)
assert(Json.isArray(values),"frozen scalar array lost its marker")
for index,value in ipairs(scalarStore.scalars) do
    reference(value,values[index]);reference(value,scalarRead(index+1))
end
local nested={flag=false,empty="",zero=0,null=Json.null,text=unicode,array=Json.array({false,"",0,Json.null})}
local codec=Data.builder()
codec.add({a=nested,b=nested})
Data.freezeRecordNodes(codec.store)
local alias=Data.reader(codec.store)(1)
assert(alias.a==alias.b,"freeze changed nested alias identity")
same(nested,alias.a)
local scalarOnly={scalars={false},schemas={},arraySchemas={},nodes={},roots={o(2)},count=1}
Data.freezeRecordNodes(scalarOnly)
assert(Data.reader(scalarOnly)(1)==false and Data.field(scalarOnly,2,"a")==nil,"scalar-only store changed")
local precedence={scalars={false,true},schemas={{"a"}},arraySchemas={false},nodes={o(1)..o(2)},
    nodeColumns={{first=1,last=1,data=o(1)..o(4),offsets=o(0)..o(8)}},roots={o(3)},count=1}
assert(Data.field(precedence,3,"a")==4 and Data.reader(precedence)(1).a==true,"existing column must precede a legacy entry")
print("PASS frozen Unicode, zero, false, empty string, null, arrays, aliases, and scalar roots")

for _,stop in ipairs({1,65}) do
    local original={scalars={false},schemas={{"a"}},arraySchemas={false},nodes={},roots={o(3)},count=1}
    for id=1,66 do original.nodes[id]=o(1)..o(2) end
    local originalNodes=original.nodes
    local held=Data.reader(original)
    local visited=0
    local ok,failure=pcall(Data.freezeRecordNodes,original,function()
        visited=visited+1
        assert(original.nodes==originalNodes and original.nodeColumns==nil,"partial freeze escaped through a pulse")
        if visited==stop then error("fixture freeze interruption") end
    end)
    assert(not ok and tostring(failure):find("fixture freeze interruption",1,true),"interruption did not reach the caller")
    assert(original.nodes==originalNodes and original.nodeColumns==nil,"failed freeze published partial storage")
    for id=1,66 do assert(original.nodes[id]==o(1)..o(2),"failed freeze changed a source node") end
    same({a=false},held(1));same({a=false},Data.reader(original)(1))
end
print("PASS interruptions during node visits and page flush preserve the source and held reader")

local columns={}
for index=1,4096 do
    columns[index]={first=index*2,last=index*2,data=o(1)..o(2),offsets=o(0)..o(8)}
end
local many={scalars={false,true},schemas={{"a"}},arraySchemas={false},nodes={[4095]=o(1)..o(4)},nodeColumns=columns,
    roots={o(5)..o(8191)..o(8193)..o(16385)},count=4}
for index,expected in ipairs({false,true,false,false}) do
    local lookupPulses=0
    local function pulse() lookupPulses=lookupPulses+1 end
    assert(Data.scalar(many,index,"a",pulse)==expected,"bounded direct lookup returned a wrong value")
    assert(lookupPulses>0 and lookupPulses<=16,"direct lookup must pulse within 16 checkpoints across 4096 columns")
    lookupPulses=0
    same({a=expected},Data.reader(many,0,pulse)(index))
    assert(lookupPulses>0 and lookupPulses<=16,"reader lookup must pulse within 16 checkpoints across 4096 columns")
end
print("PASS 4096-column first, middle, last, and fallback lookups stay within 16 checkpoints")
return "PASS node-column freeze value, publication, and bounded lookup contracts"
