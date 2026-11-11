local JobBoundary=require "KnoxAtlas/JobBoundary"
local check=JobBoundary.check
local Versions=require "KnoxAtlas/GeometryVersions"
local Writer={}
local alphabet='ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/'
local function word(value)
    check(type(value)=='number' and value%1==0 and value>=0 and value<262144,'Native cache ordinal exceeds its bound')
    local a=math.floor(value/4096)%64+1;local b=math.floor(value/64)%64+1;local c=value%64+1
    return alphabet:sub(a,a)..alphabet:sub(b,b)..alphabet:sub(c,c)
end
local function fields(values)
    local result={};for i,value in ipairs(values) do result[i]=word(value) end;return table.concat(result)
end
local function numberText(value)
    if value==0 then return 1/value<0 and '-0.0' or '0' end
    local text=tostring(value)
    if tonumber(text)~=value then text=string.format('%.17g',value) end
    check(tonumber(text)==value,'Native cache number formatting must round-trip exactly')
    return text
end
local function variable(rows,pulse)
    local section={count=#rows,width=0,starts={},blocks={}}
    local first=1
    while first<=#rows do
        local count,size=0,0
        while first+count<=#rows and count<64 do
            local nextSize=size+#rows[first+count]
            if count>0 and nextSize+(count+2)*3>32768 then break end
            size=nextSize;count=count+1
        end
        local header,body,offset={},{},0
        for i=0,count-1 do header[#header+1]=word(offset);body[#body+1]=rows[first+i];offset=offset+#rows[first+i] end
        header[#header+1]=word(offset)
        section.starts[#section.starts+1]=first;section.blocks[#section.blocks+1]=table.concat(header)..table.concat(body)
        first=first+count
        if pulse then pulse() end
    end
    return section
end
local function fixed(rows,width,pulse)
    local section={count=#rows,width=width,blocks={}}
    for first=1,#rows,64 do local own={};for i=first,math.min(#rows,first+63) do check(#rows[i]==width);own[#own+1]=rows[i] end;section.blocks[#section.blocks+1]=table.concat(own);if pulse then pulse() end end
    return section
end
function Writer.new(source,record,pulse)
    local checkpoint=pulse or function()end
    pulse=function(...)return checkpoint(...)end
    local function sort(values,less)
        less=less or function(a,b)return a<b end
        local width,scratch=1,{}
        while width<#values do
            for first=1,#values,width*2 do
                local a,b=first,first+width;local ae,be=math.min(first+width-1,#values),math.min(first+width*2-1,#values)
                for index=first,be do
                    if a<=ae and (b>be or less(values[a],values[b])) then scratch[index]=values[a];a=a+1 else scratch[index]=values[b];b=b+1 end
                    pulse()
                end
            end
            for index=1,#values do values[index]=scratch[index];pulse() end
            width=width*2
        end
    end
    local rows={numbers={},strings={},points={},claims={},claimLists={},roads={},nodes={},edges={},edgeLists={},numberLists={},segmentLists={},roadLists={},spatial={},roadSpatial={},nodeKeys={},extraCuts={},cutPatterns={},earlierPairs={},roadOrder={}}
    local numberIds,stringIds,pointIds,claimIds,listIds={},{},{},{},{}
    local pointKeys={}
    local function number(value)
        check(type(value)=='number' and value==value and math.abs(value)<math.huge,'Native cache numbers must be finite')
        local key=value==0 and 1/value<0 and 'negative-zero' or value
        local id=numberIds[key]
        if not id then id=#rows.numbers+1;check(id<262144,'Native cache numeric capacity exceeded');numberIds[key]=id;rows.numbers[id]=numberText(value) end
        return id
    end
    local function text(value)
        if value==nil then return 0 end
        check(type(value)=='string' and #value<=4096,'Native cache string exceeds its bound')
        local id=stringIds[value]
        if not id then
            id=#rows.strings+1;stringIds[value]=id
            local bytes=check(require('KnoxAtlas/Text').toBytes(value,#value*3))
            local encoded={}
            for i=1,#bytes do local byte=bytes:byte(i);encoded[i]=byte>=32 and byte<127 and byte~=37 and string.char(byte) or string.format('%%%02X',byte) end
            rows.strings[id]=table.concat(encoded)
        end
        return id
    end
    local function point(value,key)
        local x,y,z=number(value.x),number(value.y),number(value.z)
        local level=pointIds[z];if not level then level={};pointIds[z]=level end
        local xy=x*262144+y
        local id=level[xy]
        if not id then
            id=#rows.points+1;level[xy]=id;pointKeys[id]=key or false
            rows.points[id]=fields({x,y,z,text(key)})
        elseif key and not pointKeys[id] then
            pointKeys[id]=key;rows.points[id]=fields({x,y,z,text(key)})
        end
        return id
    end
    local function list(kind,values)
        local packed=fields(values);local ids=listIds[kind];if not ids then ids={};listIds[kind]=ids end
        local id=ids[packed];if not id then id=#rows[kind]+1;ids[packed]=id;rows[kind][id]=packed end
        return id
    end
    local roadIndex={};for i,road in ipairs(source.roads) do roadIndex[road.id]=i end
    local claimReferences={}
    for i,raw in ipairs(source.roads) do
        check(#raw.points==2 and raw.sourceId=='local_game' and raw.mapSignature==source.mapSignature,'Only normalized native two-point roads can be cached')
        local p=raw.properties;local claims={}
        for _,claim in ipairs(p.provenance or {}) do
            local packed=fields({text(claim.zoneId),text(claim.shape),text(claim.nativeName),text(claim.originalName),number(claim.z)})
            local id=claimIds[packed];if not id then id=#rows.claims+1;claimIds[packed]=id;rows.claims[id]=packed end
            claims[#claims+1]=id
        end
        claimReferences[i]=list('claimLists',claims)
        pulse()
    end
    local function encodeSourceRoad(i,graphRoad,splitRecord)
        local raw=source.roads[i];local p=raw.properties
        local first,count=0,0
        if graphRoad then
            if graphRoad.nativeEdgeCount~=nil then first=graphRoad.nativeEdgeFirst or 0;count=graphRoad.nativeEdgeCount
            else first=tonumber(graphRoad.edges[1]:sub(2));count=#graphRoad.edges end
        end
        local length=graphRoad and graphRoad.length or math.sqrt((raw.points[2].x-raw.points[1].x)^2+(raw.points[2].y-raw.points[1].y)^2)
        local splits={};for _,value in ipairs(splitRecord and splitRecord.splits or {0,1}) do splits[#splits+1]=number(value) end
        local a={x=raw.points[1].x,y=raw.points[1].y,z=raw.z,mapId=source.mapSignature}
        local b={x=a.x+(raw.points[2].x-a.x),y=a.y+(raw.points[2].y-a.y),z=raw.z,mapId=source.mapSignature}
        local function key(p)return string.format('%.6f,%.6f,%s,%s',p.x,p.y,tostring(p.z),source.mapSignature)end
        rows.roads[i]=fields({text(raw.id),point(raw.points[1]),point(raw.points[2]),number(raw.z),text(p.connector),text(p.nativeZoneId),text(p.nativeShape),text(p.nativeName),p.nativeCorridorWidth and number(p.nativeCorridorWidth) or 0,claimReferences[i],text(raw.name),first,count,number(length),list('numberLists',splits),point(a,key(a)),point(b,key(b))})
    end
    local writer={setPulse=function(value)checkpoint=value end,rows=rows,number=number,text=text,point=point,list=list,fields=fields,roadIndex=roadIndex}
    function writer.replaceSource(value)source=value end
    function writer.beginGraph()
        for _,kind in ipairs({'nodes','edges','edgeLists','segmentLists','spatial','nodeKeys','extraCuts','cutPatterns','earlierPairs'}) do rows[kind]={};listIds[kind]=nil end
    end
    function writer.sourceColumns()
        for i in ipairs(source.roads) do encodeSourceRoad(i,nil,nil);pulse() end
        local keys={};for key in pairs(source.spatial.cells) do keys[#keys+1]=key;pulse() end;sort(keys)
        for _,key in ipairs(keys) do local ids={};for _,id in ipairs(source.spatial.cells[key].ids) do ids[#ids+1]=roadIndex[id] end;rows.roadSpatial[#rows.roadSpatial+1]=fields({text(key),list('roadLists',ids)});pulse() end
        local order={};for i in ipairs(source.roads) do order[i]=i end;sort(order,function(a,b)return source.roads[a].id<source.roads[b].id end)
        for i,id in ipairs(order) do rows.roadOrder[i]=word(id) end
        number(0);number(1)
        local sections={}
        local widths={points=12,claims=15,roads=51,nodes=9,edges=24,spatial=6,roadSpatial=6,nodeKeys=6,extraCuts=9,cutPatterns=12,roadOrder=3}
        for _,key in ipairs({'numbers','strings','points','claims','claimLists','roads','nodes','edges','edgeLists','numberLists','segmentLists','roadLists','spatial','roadSpatial','nodeKeys','extraCuts','cutPatterns','earlierPairs','roadOrder'}) do
            sections[key]=widths[key] and fixed(rows[key],widths[key],pulse) or variable(rows[key],pulse)
        end
        return {schema=1,wordBytes=3,format='knoxatlas-native-road-columns-v1',sourceAlgorithm=Versions.source,graphAlgorithm=Versions.graph,source=record,sourceSignature=source.signature,unlabelledSuffix=source.unlabelledSuffix,mapSignature=source.mapSignature,
            sourceCoverage=source.coverage,graphCoverage={grade='known_levels_only',drivability='street geometry is not certified drivable coverage'},cellSize=128,roadSpatialCellSize=source.spatial.cellSize,roadSpatialEntries=source.spatial.entries,
            commonProperties={clearanceConfidence='unknown',coverage='native_nav_corridor',directionConfidence='unknown',dynamicObstructions='unknown',level='explicit_native_metadata',physicalGrade='unverified',sourceResolution='native_registry_only',vehicleSuitability='unknown',widthConfidence='unknown'},
            zeroNumber=number(0),oneNumber=number(1),sections=sections}
    end
    local candidateRows={}
    function writer.pair(a,b,t,u,t2,u2,allowed,makeSplit)
        local slots={}
        for index,entry in ipairs({{t,b},{u,a},{t2,b},{u2,a}}) do
            local value=entry[1]
            if not allowed or value==nil then slots[index]=0 elseif value==0 then slots[index]=1 elseif value==1 then slots[index]=2
            else
                local p,position,key=makeSplit(entry[2],value)
                local packed=fields({number(value),point(p,key),number(position)})
                local ids=listIds.extraCuts;if not ids then ids={};listIds.extraCuts=ids end
                local id=ids[packed];if not id then id=#rows.extraCuts+1;ids[packed]=id;rows.extraCuts[id]=packed end
                slots[index]=id+2
            end
        end
        local pattern=0
        if slots[1]~=0 or slots[2]~=0 or slots[3]~=0 or slots[4]~=0 then pattern=list('cutPatterns',slots) end
        candidateRows[b]=(candidateRows[b] or '')..word(a)..word(pattern)
    end
    function writer.split(segment,t,p,position,key)
        point(p,key)
    end
    function writer.edge(index,from,to,roadId,s0,s1,a,b)
        rows.edges[index]=fields({tonumber(from:sub(2)),tonumber(to:sub(2)),roadIndex[roadId],point(a),point(b),number(s0),number(s1),number(math.sqrt((b.x-a.x)^2+(b.y-a.y)^2))})
    end
    function writer.finish(graph,pairsObserved,splitObserved)
        check(type(source.signature)=='string' and #source.signature==16 and type(source.mapSignature)=='string',"Native source signature is required for cache encoding")
        pulse({phase='native_cache_encode_roads',processed=0,total=#source.roads})
        local keyByNode={};for key,id in pairs(graph.nodeKeys) do keyByNode[id]=key end
        local splitBySegment={}
        for _,item in ipairs(splitObserved or {}) do
            point(item.point,item.key)
            local own=splitBySegment[item.segment];if not own then own={};splitBySegment[item.segment]=own end
            own[item.t]=item
        end
        for i,raw in ipairs(graph.roads) do encodeSourceRoad(i,raw,graph.segments[i]);pulse() end
        pulse({phase='native_cache_encode_nodes',processed=0,total=#graph.nodeIds})
        for i,id in ipairs(graph.nodeIds) do
            local raw=graph.nodes[id];local out,inside={},{}
            for _,edge in ipairs(raw.out) do out[#out+1]=tonumber(edge:sub(2)) end
            for _,edge in ipairs(raw.incoming) do inside[#inside+1]=tonumber(edge:sub(2)) end
            rows.nodes[i]=fields({raw.pointRef or point(raw.point,keyByNode[id]),list('edgeLists',out),list('edgeLists',inside)});pulse()
        end
        pulse({phase='native_cache_encode_edges',processed=0,total=#graph.edgeIds})
        if #rows.edges==0 then
            for i,id in ipairs(graph.edgeIds) do
                local raw=graph.edges[id]
                rows.edges[i]=fields({tonumber(raw.from:sub(2)),tonumber(raw.to:sub(2)),roadIndex[raw.roadId],point(raw.a,keyByNode[raw.from]),point(raw.b,keyByNode[raw.to]),number(raw.s0),number(raw.s1),number(raw.distance)});pulse()
            end
        end
        pulse({phase='native_cache_encode_indexes',processed=0,total=#source.roads})
        local function sortedKeys(values)local result={};for key in pairs(values) do result[#result+1]=key;pulse() end;sort(result);return result end
        for _,key in ipairs(sortedKeys(graph.spatial)) do rows.spatial[#rows.spatial+1]=fields({text(key),list('segmentLists',graph.spatial[key])});pulse() end
        for _,key in ipairs(sortedKeys(source.spatial.cells)) do local values={};for _,id in ipairs(source.spatial.cells[key].ids) do values[#values+1]=roadIndex[id] end;rows.roadSpatial[#rows.roadSpatial+1]=fields({text(key),list('roadLists',values)});pulse() end
        for _,key in ipairs(sortedKeys(graph.nodeKeys)) do rows.nodeKeys[#rows.nodeKeys+1]=fields({text(key),tonumber(graph.nodeKeys[key]:sub(2))});pulse() end
        for i=1,#source.roads do rows.earlierPairs[i]={} end
        for _,pair in ipairs(pairsObserved or {}) do
            local slots={}
            for field,info in ipairs({{'t',pair.b},{'u',pair.a},{'t2',pair.b},{'u2',pair.a}}) do
                local value=pair[info[1]]
                if not pair.allowed or value==nil then slots[field]=0 elseif value==0 then slots[field]=1 elseif value==1 then slots[field]=2
                else
                    local segment=graph.segments[info[2]];local a,b=segment.a,segment.b
                    local p={x=a.x+(b.x-a.x)*value,y=a.y+(b.y-a.y)*value,z=a.z,mapId=source.mapSignature}
                    local key=string.format('%.6f,%.6f,%s,%s',p.x,p.y,tostring(p.z),source.mapSignature)
                    local packed=fields({number(value),point(p,key),number(segment.s0+(segment.s1-segment.s0)*value)})
                    local ids=listIds.extraCuts;if not ids then ids={};listIds.extraCuts=ids end
                    local id=ids[packed];if not id then id=#rows.extraCuts+1;ids[packed]=id;rows.extraCuts[id]=packed end
                    slots[field]=id+2
                end
            end
            local pattern=0
            if slots[1]~=0 or slots[2]~=0 or slots[3]~=0 or slots[4]~=0 then pattern=list('cutPatterns',slots) end
            local own=rows.earlierPairs[pair.b];own[#own+1]=word(pair.a)..word(pattern);pulse()
        end
        for i,value in ipairs(rows.earlierPairs) do rows.earlierPairs[i]=candidateRows[i] or table.concat(value) end
        local order={};for i in ipairs(source.roads) do order[i]=i end;sort(order,function(a,b)return source.roads[a].id<source.roads[b].id end)
        for i,value in ipairs(order) do rows.roadOrder[i]=word(value) end
        local function multiply(a,b,modulus)
            return ((a*(b%65536))%modulus+((a*math.floor(b/65536))%modulus)*65536)%modulus
        end
        local function power(base,exponent,modulus)
            local value=1
            while exponent>0 do if exponent%2==1 then value=multiply(value,base,modulus) end;base=multiply(base,base,modulus);exponent=math.floor(exponent/2);pulse() end
            return value
        end
        local length=math.max(0,#source.roads-1)
        for _,raw in ipairs(source.roads) do
            length=length+#raw.id+1+#tostring(raw.name)+1
            local claims=raw.properties.provenance or {}
            for _,claim in ipairs(claims) do length=length+#claim.zoneId+1+#tostring(claim.nativeName)+1+#tostring(claim.originalName);pulse() end
            length=length+math.max(0,#claims-1)
        end
        local fullSuffix={length=length,power1=power(33,length,4294967296),power2=power(65599,length,2147483647)}
        local first,second=5381,7
        local prefix=source.mapSignature..'|'
        for i=1,#prefix do first=(first*33+prefix:byte(i))%4294967296;second=(second*65599+prefix:byte(i))%2147483647 end
        local function hexadecimal(text)
            local value=0
            for i=1,#text do local byte=text:byte(i);local digit=byte>=48 and byte<=57 and byte-48 or byte>=97 and byte<=102 and byte-87;check(digit,"Invalid native signature digit");value=value*16+digit end
            return value
        end
        fullSuffix.tail1=(hexadecimal(source.signature:sub(1,8))-multiply(first,fullSuffix.power1,4294967296))%4294967296
        fullSuffix.tail2=(hexadecimal(source.signature:sub(9,16))-multiply(second,fullSuffix.power2,2147483647))%2147483647
        if fullSuffix.tail1<0 then fullSuffix.tail1=fullSuffix.tail1+4294967296 end
        if fullSuffix.tail2<0 then fullSuffix.tail2=fullSuffix.tail2+2147483647 end
        local unlabelledSuffix=source.unlabelledSuffix
        number(0);number(1)
        pulse({phase='native_cache_encode_pages',processed=0,total=19})
        local sections={}
        local widths={points=12,claims=15,roads=51,nodes=9,edges=24,spatial=6,roadSpatial=6,nodeKeys=6,extraCuts=9,cutPatterns=12,roadOrder=3}
        for kind,values in pairs(rows) do sections[kind]=widths[kind] and fixed(values,widths[kind],pulse) or variable(values,pulse);pulse() end
        local sourceRecord={}
        for _,key in ipairs({'schema','format','rawSignature','navSignature','build','maps','nav','rectangles','polygons','polylines','unsupported','streets','datasets','pointValues'}) do sourceRecord[key]=record[key] end
        local result={schema=1,wordBytes=3,format='knoxatlas-native-road-columns-v1',sourceAlgorithm=Versions.source,graphAlgorithm=Versions.graph,source=sourceRecord,sourceSignature=source.signature,mapSignature=source.mapSignature,
            sourceCoverage=source.coverage,graphCoverage=graph.coverage,cellSize=graph.cellSize,roadSpatialCellSize=source.spatial.cellSize,roadSpatialEntries=source.spatial.entries,
            commonProperties={clearanceConfidence='unknown',coverage='native_nav_corridor',directionConfidence='unknown',dynamicObstructions='unknown',level='explicit_native_metadata',physicalGrade='unverified',sourceResolution='native_registry_only',vehicleSuitability='unknown',widthConfidence='unknown'},
            zeroNumber=number(0),oneNumber=number(1),sections=sections,sourceSuffix=fullSuffix,unlabelledSuffix=unlabelledSuffix,provenance={noncommercial=true,origin='active_native_registry',distribution='local_only',adapter='native-road-columns-v1'}}
        return result
    end
    return writer
end
return Writer
