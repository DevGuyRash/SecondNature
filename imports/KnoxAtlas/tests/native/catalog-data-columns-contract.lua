local Json=require "KnoxAtlas/Json"
local Data=require "KnoxAtlas/CatalogData"
local o=Data.ordinal
local nodes={o(1)..o(2)..o(5),o(2),o(3)..o(4)..o(6)..o(8),o(1)..o(7)..o(3)}
local function store()
    return {scalars={false,true,"",0},schemas={{"a","b"},{},{1,2,3}},arraySchemas={false,false,true},
        nodes=nodes,roots={o(3)..o(5)..o(7)..o(9)..o(2)..o(4)..o(6)..o(8)},count=8}
end
local normal=store()
local packed=store()
packed.nodes={}
packed.nodeColumns={{first=1,last=2,data=nodes[1]..nodes[2],offsets=o(0)..o(12)..o(16)},
    {first=3,last=2,data="",offsets=o(0)},
    {first=3,last=4,data=nodes[3]..nodes[4],offsets=o(0)..o(16)..o(28)}}
local expected={{a=false,b={}},{},Json.array({true,"",0}),{a=Json.array({true,"",0}),b={a=false,b={}}},false,true,"",0}
local function same(a,b)
    assert(type(a)==type(b),"type changed")
    if type(a)~="table" then assert(a==b,"scalar changed");return end
    assert(Json.isArray(a)==Json.isArray(b),"array marker changed")
    for k,v in pairs(a) do assert(b[k]~=nil,"key removed");same(v,b[k]) end
    for k in pairs(b) do assert(a[k]~=nil,"key added") end
end
local oldSub=string.sub
string.sub=function() error("node reads must not need substrings") end
assert(_G["next"]==nil,"this contract requires the native environment without next")
for _,maximum in ipairs({0,1,2,256}) do
    local readNormal=Data.reader(normal,maximum)
    local readPacked=Data.reader(packed,maximum)
    for _,index in ipairs({1,2,3,4,5,6,7,8,4,3,2,1,8,7,6,5}) do
        same(expected[index],readPacked(index))
        same(readNormal(index),readPacked(index))
    end
    assert(readPacked(0)==nil and readPacked(9)==nil,"out of range root changed")
end
local cached=Data.reader(packed,256)
assert(cached(4)==cached(4),"reader cache identity changed")
assert(cached(4).a==cached(3),"nested node aliasing changed")
assert(cached(4).b==cached(1),"shared node aliasing changed")
assert(packed.nodes[1]==nil and packed.nodeColumns[1].data==nodes[1]..nodes[2],"read mutated store")
string.sub=oldSub
assert(Data.number("x////AAAA",2)==16777215 and Data.number("x////AAAA",6)==0,"offset ordinal bounds changed")
print("PASS native packed/legacy scalar=false,true,empty,zero; variable nodes 4,12,16 bytes; column boundaries/empty column; array markers; cache 0/1/2/256; alias identity; no substring/next; immutable reads")
return "PASS focused immutable packet CatalogData"
