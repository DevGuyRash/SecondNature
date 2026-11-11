local JobBoundary=require "KnoxAtlas/JobBoundary"
local check=JobBoundary.check
local Scheduler=require "KnoxAtlas/Scheduler"
local Json=require "KnoxAtlas/Json"
local Checksum=require "KnoxAtlas/NativeRoadChecksum"
local Versions=require "KnoxAtlas/GeometryVersions"
local Codec={encoding="knoxatlas-native-road-columns-v1"}
local kinds={"numbers","strings","points","claims","claimLists","roads","nodes","edges","edgeLists","numberLists","segmentLists","roadLists","spatial","roadSpatial","nodeKeys","extraCuts","cutPatterns","earlierPairs","roadOrder"}
local metadataLimits={maxBytes=32768,maxDepth=16,maxNodes=16384,maxString=4096,maxContainer=4096}
function Codec.isPayload(value)
    return type(value)=="table" and value.schema==1 and value.format==Codec.encoding and value.wordBytes==3
end
function Codec.encodeJob(value,maximum)
    return Scheduler.job("encode-native-road-cache",5,Codec.encoding,function(pulse,budget)
        check(Codec.isPayload(value),"Unsupported native cache payload")
        local metadata={}
        for key,item in pairs(value) do if key~="sections" then metadata[key]=item end end
        metadata.sections={}
        local blockTotal=0
        for _,kind in ipairs(kinds) do
            local section=check(value.sections[kind],"Missing native cache section")
            local own={}
            for key,item in pairs(section) do if key~="blocks" then own[key]=item end end
            own.blockCount=#section.blocks;metadata.sections[kind]=own;pulse()
            blockTotal=blockTotal+own.blockCount;check(own.blockCount<=4096 and blockTotal<=16384,"Native cache block count exceeds its bound")
        end
        local job=Json.encodeJob(metadata,metadataLimits)
        local header
        while true do
            local state=job.step(64,budget())
            check(not state.error,state.error)
            if state.done then header=state.result;break end
            coroutine.yield()
        end
        check(#header<=32768 and not header:find("[\r\n]"),"Native cache metadata exceeds its frame")
        local chunks,parts,length,total={}, {},0,0
        local function flush()
            if length>0 then total=total+1;check(total<=(maximum or 8388608),"Native cache payload byte limit exceeded");chunks[#chunks+1]=table.concat(parts).."~";parts,length={},0 end
        end
        local function append(text)
            while #text>0 do
                local take=math.min(65535-length,#text)
                parts[#parts+1]=text:sub(1,take);length=length+take;total=total+take
                check(total<=(maximum or 8388608),"Native cache payload byte limit exceeded")
                text=text:sub(take+1)
                if length==65535 then flush() end
            end
        end
        local function framed(text,ascii)
            local parts={}
            for offset=1,#text,512 do
                local part=text:sub(offset,offset+511)
                if ascii then check(not part:find("[^ -~]"),"Native cache blocks must be bounded ASCII data") end
                parts[#parts+1]=part:gsub("~","~0"):gsub("\n","~1");pulse()
            end
            return table.concat(parts)
        end
        append(framed("KNOXATLAS NATIVE ROADS 1\n"..header.."\n"))
        for _,kind in ipairs(kinds) do
            local section=value.sections[kind]
            append(framed(kind.." "..#section.blocks.."\n"))
            for index,block in ipairs(section.blocks) do
                check(type(block)=="string" and #block<=32768,"Native cache blocks must be bounded ASCII data")
                append(framed(block,true));append(framed("\n"))
                pulse({phase="native_cache_encode",domain=kind,processed=index,total=#section.blocks,progress=index/math.max(1,#section.blocks)})
            end
        end
        append(framed("END\n"));flush()
        return chunks
    end)
end
function Codec.decodeJob(chunks,maximum)
    return Scheduler.job("decode-native-road-cache",4,Codec.encoding,function(pulse,budget)
        local total=0
        for _,chunk in ipairs(chunks) do check(type(chunk)=="string" and #chunk<=65536,"Invalid native cache segment");total=total+#chunk;pulse() end
        check(total<=(maximum or 8388608),"Native cache payload byte limit exceeded")
        local encoded={}
        for i,chunk in ipairs(chunks) do check(chunk:sub(-1)=="~","Native cache segment terminator missing");encoded[i]=chunk:sub(1,-2);pulse() end
        local chunkIndex,offset=1,1
        local decodedChunks={}
        local pending=""
        for _,chunk in ipairs(encoded) do
            for offset=1,#chunk,512 do
                local value=pending..chunk:sub(offset,offset+511)
                if value:sub(-1)=="~" then pending="~";value=value:sub(1,-2) else pending="" end
                check(not value:find("~[^01]"),"Invalid native cache escape")
                decodedChunks[#decodedChunks+1]=value:gsub("~1","\n"):gsub("~0","~")
                pulse()
            end
        end
        check(pending=="","Incomplete native cache escape")
        chunks=decodedChunks
        local function line()
            local parts,length={},0
            while chunkIndex<=#chunks do
                local chunk=chunks[chunkIndex]
                local ending=chunk:find("\n",offset,true)
                local own=chunk:sub(offset,ending and ending-1 or #chunk)
                length=length+#own;check(length<=32768,"Native cache line exceeds its bound")
                parts[#parts+1]=own
                if ending then
                    offset=ending+1
                    if offset>#chunk then chunkIndex=chunkIndex+1;offset=1 end
                    return table.concat(parts)
                end
                chunkIndex=chunkIndex+1;offset=1
            end
            check(length==0,"Native cache has an incomplete line")
        end
        check(line()=="KNOXATLAS NATIVE ROADS 1","Unsupported native cache frame")
        local header=check(line(),"Missing native cache metadata")
        local job=Json.decodeJob(header,metadataLimits)
        local value
        while true do
            local state=job.step(64,budget())
            check(not state.error,state.error)
            if state.done then value=state.result;break end
            coroutine.yield()
        end
        check(type(value)=="table" and value.format==Codec.encoding and type(value.schema)=="number","Invalid native cache metadata")
        if value.schema>1 or value.sourceAlgorithm and value.sourceAlgorithm~=Versions.source or value.graphAlgorithm and value.graphAlgorithm~=Versions.graph then return {value=value,readOnly=true} end
        check(Codec.isPayload(value) and type(value.sections)=="table","Unsupported native cache metadata")
        local blockTotal=0
        for _,kind in ipairs(kinds) do
            local section=check(value.sections[kind],"Missing native cache section")
            local count=section.blockCount
            check(type(count)=="number" and count%1==0 and count>=0 and count<=4096,"Invalid native cache block count")
            blockTotal=blockTotal+count;check(blockTotal<=16384,"Native cache total block count exceeds its bound")
            check(line()==kind.." "..count,"Native cache section order mismatch")
            section.blocks={};section.blockCount=nil
            for index=1,count do
                local block=check(line(),"Missing native cache block")
                for offset=1,#block,512 do check(not block:sub(offset,offset+511):find("[^ -~]"),"Native cache blocks must be ASCII data");pulse() end
                section.blocks[index]=block
                pulse({phase="native_cache_decode",domain=kind,processed=index,total=count,progress=index/math.max(1,count)})
            end
        end
        check(line()=="END" and line()==nil,"Native cache trailing data")
        return {value=value,readOnly=false}
    end)
end
function Codec.checksum(chunks,pulse)
    local checksum=Checksum.new(pulse)
    for _,chunk in ipairs(chunks) do checksum.add(chunk);if pulse then pulse() end end
    return checksum.finish()
end
function Codec.blockChecksum(text,pulse)return Checksum.new(pulse).block(text)end
Codec.kinds=kinds
return Codec
