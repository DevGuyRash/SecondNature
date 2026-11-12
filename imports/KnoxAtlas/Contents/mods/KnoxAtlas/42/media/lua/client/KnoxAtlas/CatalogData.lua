local Json=require "KnoxAtlas/Json"
local JobBoundary=require "KnoxAtlas/JobBoundary"
local Data={}
local ownedTag={}
local alphabet="ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local digits={}
for index=1,#alphabet do digits[alphabet:byte(index)]=index-1 end

function Data.owned(value)
    value._ownedCatalogData=ownedTag
    return value
end

function Data.isOwned(value)
    return type(value)=="table" and value._ownedCatalogData==ownedTag
end

function Data.sameRecordStorage(current,prior,pulse)
    if type(current)~="table" or type(prior)~="table" or getmetatable(current)~=nil or getmetatable(prior)~=nil
        or type(current.data)~="table" or type(prior.data)~="table" or getmetatable(current.data)~=nil or getmetatable(prior.data)~=nil
        or not Data.isOwned(current.data) or not Data.isOwned(prior.data) then return false end
    local forward,reverse,pending={},{},{}
    local function step() if pulse then pulse() end end
    local function same(a,b)
        local kind=type(a)
        if kind~=type(b) then return false end
        if kind=="string" then
            if #a~=#b then return false end
            for first=1,#a,1024 do
                local last=math.min(first+1023,#a)
                if a:sub(first,last)~=b:sub(first,last) then return false end
                step()
            end
            return true
        end
        if kind=="number" then return a==b and a==a and math.abs(a)<math.huge and (a~=0 or 1/a==1/b) end
        if kind=="nil" or kind=="boolean" then return a==b end
        if kind~="table" then return false end
        if a==Json.null or b==Json.null or a==ownedTag or b==ownedTag then return a==b end
        if forward[a] or reverse[b] then return forward[a]==b and reverse[b]==a end
        if not Json.isDataTable(a) or not Json.isDataTable(b) or getmetatable(a)~=getmetatable(b) then return false end
        forward[a],reverse[b]=b,a
        pending[#pending+1]={a,b}
        return true
    end
    local function key(value)
        local kind=type(value)
        return (kind=="string" or kind=="number") and same(value,value)
    end
    if not same(current,prior) then return false end
    while #pending>0 do
        local pair=pending[#pending];pending[#pending]=nil
        local a,b=pair[1],pair[2]
        for name,value in pairs(a) do
            if not key(name) or b[name]==nil or not same(value,b[name]) then return false end
            step()
        end
        for name in pairs(b) do
            if not key(name) or a[name]==nil then return false end
            step()
        end
        step()
    end
    return true
end

function Data.ordinal(value)
    if value<0 or value>=16777216 or value%1~=0 then JobBoundary.fail("Compact catalog ordinal exceeds its supported range") end
    local a=math.floor(value/262144)%64+1
    local b=math.floor(value/4096)%64+1
    local c=math.floor(value/64)%64+1
    local d=value%64+1
    return alphabet:sub(a,a)..alphabet:sub(b,b)..alphabet:sub(c,c)..alphabet:sub(d,d)
end

function Data.number(value,offset)
    local a,b,c,d=value:byte(offset or 1,(offset or 1)+3)
    a,b,c,d=digits[a],digits[b],digits[c],digits[d]
    if a==nil or b==nil or c==nil or d==nil then JobBoundary.fail("Invalid compact catalog ordinal") end
    return ((a*64+b)*64+c)*64+d
end

function Data.builder(pulse)
    local store={version=1,scalars={},schemas={},arraySchemas={},nodes={},roots={},from={},to={},domains={},byFrom={},count=0}
    local scalarIds,schemaIds,nodeIds,tableIds={},{},{},{}
    local function step() if pulse then pulse() end end
    local encode
    encode=function(value)
        if type(value)~="table" or value==Json.null then
            local id=scalarIds[value]
            if not id then id=#store.scalars+1;store.scalars[id]=value;scalarIds[value]=id end
            return id*2
        end
        if tableIds[value] then return tableIds[value] end
        local keys={}
        for key in pairs(value) do keys[#keys+1]=key;step() end
        local width,scratch=1,{}
        local function less(a,b)
            if type(a)==type(b) then return a<b end
            return type(a)<type(b)
        end
        while width<#keys do
            for first=1,#keys,width*2 do
                local a,b=first,first+width
                local aEnd,bEnd=math.min(first+width-1,#keys),math.min(first+width*2-1,#keys)
                for target=first,bEnd do
                    if a<=aEnd and (b>bEnd or less(keys[a],keys[b])) then scratch[target]=keys[a];a=a+1
                    else scratch[target]=keys[b];b=b+1 end
                    step()
                end
            end
            keys,scratch,width=scratch,keys,width*2
        end
        local array=Json.isArray(value)
        local shape={array and "a" or "o"}
        for _,key in ipairs(keys) do shape[#shape+1]=Data.ordinal(encode(key));step() end
        local signature=table.concat(shape)
        local sid=schemaIds[signature]
        if not sid then
            sid=#store.schemas+1;store.schemas[sid]=keys;store.arraySchemas[sid]=array;schemaIds[signature]=sid
        end
        local parts={Data.ordinal(sid)}
        for _,key in ipairs(keys) do parts[#parts+1]=Data.ordinal(encode(value[key]));step() end
        local packed=table.concat(parts)
        local id=nodeIds[packed]
        if not id then id=#store.nodes+1;store.nodes[id]=packed;nodeIds[packed]=id end
        local reference=id*2+1
        tableIds[value]=reference
        return reference
    end
    return {store=store,add=function(value)
        tableIds={}
        local reference=encode(value)
        local chunk=math.floor(store.count/64)+1
        store.roots[chunk]=(store.roots[chunk] or "")..Data.ordinal(reference)
        store.count=store.count+1
        if value.from and value.to then
            store.from[chunk]=(store.from[chunk] or "")..Data.ordinal(encode(value.from))
            store.to[chunk]=(store.to[chunk] or "")..Data.ordinal(encode(value.to))
            store.domains[chunk]=(store.domains[chunk] or "")..Data.ordinal(value.domain and encode(value.domain) or 0)
            local list=store.byFrom[value.from]
            if not list then list={};store.byFrom[value.from]=list end
            local last=#list
            if last==0 or #list[last]>=256 then list[last+1]=Data.ordinal(store.count)
            else list[last]=list[last]..Data.ordinal(store.count) end
        end
        step()
        return store.count
    end}
end

function Data.root(store,index)
    if index<1 or index>store.count then return nil end
    local chunk=store.roots[math.floor((index-1)/64)+1]
    return Data.number(chunk,((index-1)%64)*4+1)
end

function Data.freezeRecordNodes(store,pulse)
    local columns,nodes={},{},{}
    local parts,offsets,first,bytes={}, {Data.ordinal(0)},1,0
    local function flush(last)
        if #parts==0 then return end
        columns[#columns+1]={first=first,last=last,data=table.concat(parts),offsets=table.concat(offsets)}
        parts,offsets,bytes={},{Data.ordinal(0)},0
        if pulse then pulse() end
    end
    for id,node in ipairs(store.nodes) do
        if #node>65536 then
            flush(id-1)
            nodes[id]=node
        else
            if #parts>=64 or bytes+#node>65536 then flush(id-1) end
            if #parts==0 then first=id end
            parts[#parts+1]=node;bytes=bytes+#node;offsets[#offsets+1]=Data.ordinal(bytes)
        end
        if pulse then pulse() end
    end
    flush(#store.nodes)
    store.nodes,store.nodeColumns=nodes,columns
    return store
end

local function nodeData(store,id,pulse)
    local columns=store.nodeColumns
    if columns then
        local low,high=1,#columns
        while low<=high do
            local middle=math.floor((low+high)/2)
            if columns[middle].last<id then low=middle+1 else high=middle-1 end
            if pulse then pulse() end
        end
        local column=columns[low]
        if column and id>=column.first and id<=column.last then
            local offset=(id-column.first)*4+1
            return column.data,Data.number(column.offsets,offset)+1,Data.number(column.offsets,offset+4)
        end
    end
    return store.nodes[id],1
end

function Data.endpoint(store,index,field)
    local chunk=store[field][math.floor((index-1)/64)+1]
    local reference=Data.number(chunk,((index-1)%64)*4+1)
    return store.scalars[reference/2]
end

function Data.field(store,reference,field,pulse)
    if not reference or reference%2==0 then return nil end
    local id=(reference-1)/2
    local node,first=nodeData(store,id,pulse)
    if type(node)~="string" then JobBoundary.fail("Invalid compact catalog node") end
    local keys=store.schemas[Data.number(node,first)]
    if type(keys)~="table" then JobBoundary.fail("Invalid compact catalog schema") end
    for at,key in ipairs(keys) do
        if key==field then
            return Data.number(node,first+at*4)
        end
        if pulse then pulse() end
    end
end

function Data.scalarValue(store,reference)
    if reference and reference%2==0 then return store.scalars[reference/2] end
    return nil
end

function Data.scalar(store,index,field,pulse)
    return Data.scalarValue(store,Data.field(store,Data.root(store,index),field,pulse))
end

function Data.reader(store,maximum,pulse)
    local cache,count={},0
    local function decode(reference,depth)
        if reference%2==0 then return store.scalars[reference/2] end
        local id=(reference-1)/2
        if cache[id] then return cache[id] end
        if depth>24 then JobBoundary.fail("Compact catalog nesting exceeds its supported range") end
        local node,first,last=nodeData(store,id,pulse)
        if type(node)~="string" then JobBoundary.fail("Invalid compact catalog node") end
        local schema=Data.number(node,first)
        local keys=store.schemas[schema]
        if type(keys)~="table" or (last or #node)-first+1~=(#keys+1)*4 then JobBoundary.fail("Invalid compact catalog schema") end
        local out=store.arraySchemas[schema] and Json.array() or {}
        for index,key in ipairs(keys) do
            out[key]=decode(Data.number(node,first+index*4),depth+1)
            if pulse then pulse() end
        end
        if count>=(maximum or 256) then cache,count={},0 end
        cache[id]=out;count=count+1
        return out
    end
    return function(index)
        local reference=Data.root(store,index)
        if reference then
            local value=decode(reference,1)
            return value
        end
    end
end

return Data
