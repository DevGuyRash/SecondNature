local JobBoundary=require "KnoxAtlas/JobBoundary"
local check=JobBoundary.check
local Text=require 'KnoxAtlas/Text'
local Versions=require 'KnoxAtlas/GeometryVersions'
local Data={}
local viewKey={}
local ownerKey={}
local alphabet='ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/'
local digits={};for i=1,#alphabet do digits[alphabet:byte(i)]=i-1 end
local widths={numbers=0,strings=0,points=12,claims=15,claimLists=0,roads=51,nodes=9,edges=24,edgeLists=0,numberLists=0,segmentLists=0,roadLists=0,spatial=6,roadSpatial=6,nodeKeys=6,extraCuts=9,cutPatterns=12,earlierPairs=0,roadOrder=3}
local function directory(store,pulse)
 check(type(store)=='table' and store.schema==1 and store.wordBytes==3 and store.format=='knoxatlas-native-road-columns-v1','Unsupported road columns')
 check(store.sourceAlgorithm==Versions.source and store.graphAlgorithm==Versions.graph,'Unsupported native geometry algorithm')
 check(type(store.mapSignature)=='string' and #store.mapSignature<=128 and type(store.sections)=='table','Invalid native cache directory')
 local pages,bytes=0,0
 for kind,width in pairs(widths) do
  local section=store.sections[kind]
  check(type(section)=='table' and type(section.count)=='number' and section.count%1==0 and section.count>=0 and section.count<=262143 and section.width==width and type(section.blocks)=='table','Invalid native cache section directory')
  check(#section.blocks<=4096,'Native cache page capacity exceeded')
  if width>0 then check(#section.blocks==math.ceil(section.count/64),'Invalid native cache fixed page count')
  else check(type(section.starts)=='table' and #section.starts==#section.blocks,'Invalid native cache variable page count') end
  for page,block in ipairs(section.blocks) do
   check(type(block)=='string' and #block<=32768,'Native cache page byte capacity exceeded')
   bytes=bytes+#block;check(bytes<=8388608,'Native cache byte capacity exceeded')
   if page%64==0 then pulse() end
  end
  pages=pages+#section.blocks
 end
 check(pages<=16384 and store.sections.roads.count<=100000 and store.sections.edges.count<=250000,'Native cache capacity exceeded')
end
local function ordinal(value,offset)
 local a,b,c=value:byte(offset,offset+2);a,b,c=digits[a],digits[b],digits[c];check(a and b and c,'Invalid ordinal')
 return (a*64+b)*64+c
end
local function memo(maximum)
 local values,count={},0
 return function(index,create)
  if values[index]~=nil then return values[index] end
  local value=create(index);if count>=maximum then values,count={},0 end
  values[index]=value;count=count+1;return value
 end,function()values,count={},0 end
end
function Data.scalars(store,scope)
 scope=scope or {}
 local pulse=scope.pulse or function()end
 directory(store,pulse)
 local mapSignature=scope.mapSignature or store.mapSignature
 local sections=store.sections
 local function variable(kind,id)
  local section=check(sections[kind]);check(id>=1 and id<=section.count and id%1==0,'Invalid variable index')
  local page=math.floor((id-1)/64)+1
  if not section.starts[page] or section.starts[page]>id or section.starts[page+1] and section.starts[page+1]<=id then
   local low,high=1,#section.starts
   while low<high do local middle=math.floor((low+high+1)/2);if section.starts[middle]<=id then low=middle else high=middle-1 end end;page=low
  end
  local first=section.starts[page];local count=(section.starts[page+1] or section.count+1)-first
  local block=section.blocks[page];local own=id-first;local header=(count+1)*3
  local from,to=ordinal(block,own*3+1),ordinal(block,own*3+4);check(from<=to and to<=#block-header,'Invalid slice')
  return block:sub(header+from+1,header+to)
 end
 local function column(kind,id,field)
  local section=sections[kind]
  check(section and id>=1 and id<=section.count and id%1==0 and field>=1 and field<=section.width/3 and field%1==0,'Invalid native scalar column')
  return ordinal(section.blocks[math.floor((id-1)/64)+1],((id-1)%64)*section.width+(field-1)*3+1)
 end
 local numberMemo,clearNumbers=memo(scope.numberCache or 2048);local stringMemo,clearStrings=memo(1024);local pointMemo,clearPoints=memo(1024)
 local function number(id)return numberMemo(id,function(index)local raw=variable('numbers',index);local v=raw=='-0' or raw=='-0.0';v=v and -0.0 or tonumber(raw);check(v and v==v and math.abs(v)<math.huge,'Invalid number');return v end)end
 local function text(id)
  if id==0 then return nil end
  return stringMemo(id,function(index)local value=variable('strings',index);if value:find('%%') then value=value:gsub('%%(%x%x)',function(hex)
   local function digit(byte)return byte<=57 and byte-48 or byte<=70 and byte-55 or byte-87 end
   return string.char(digit(hex:byte(1))*16+digit(hex:byte(2)))
  end);value=check(Text.fromBytes(value)) end;return value end)
 end
 local function point(id)return pointMemo(id,function(index)return {x=number(column('points',index,1)),y=number(column('points',index,2)),z=number(column('points',index,3)),mapId=mapSignature}end)end
 return {storage=store,column=column,variable=variable,number=number,text=text,point=point,ordinal=ordinal,clear=function()clearNumbers();clearStrings();clearPoints()end}
end
function Data.open(store,scope)
 scope=scope or {}
 local nativeKey,nativeBinding=scope.nativeKey,scope.nativeBinding
 local function token(key)if key==nativeKey then return nativeBinding end end
 local pulse=scope.pulse or function()end
 local scalar=Data.scalars(store,scope)
 local sections=store.sections
 local labelsVerified=scope.labelsVerified~=false
 local mapSignature=scope.mapSignature or store.mapSignature
 local registeredZones=scope.registeredZones
 local column,variable,number,text,point=scalar.column,scalar.variable,scalar.number,scalar.text,scalar.point
 local roadMemo,clearRoads=memo(128);local nodeMemo,clearNodes=memo(128);local edgeMemo,clearEdges=memo(128);local segmentMemo,clearSegments=memo(512)
 local roadIds,nodeIds,edgeIds={},{},{}
 for i=1,sections.roads.count do roadIds[i]=text(column('roads',i,1));pulse() end
 for i=1,sections.nodes.count do nodeIds[i]='n'..i;pulse() end
 for i=1,sections.edges.count do edgeIds[i]='e'..i;pulse() end
 local function list(kind,id,values,decode)
  local packed=variable(kind,id);check(#packed%3==0,'Invalid list');local result={}
  for offset=1,#packed,3 do local own=ordinal(packed,offset);result[#result+1]=values and values[own] or decode and decode(own) or own end
  return result
 end
 local function provenance(id)
  local result={};local packed=variable('claimLists',id)
  for offset=1,#packed,3 do local own=ordinal(packed,offset);result[#result+1]={zoneId=text(column('claims',own,1)),shape=text(column('claims',own,2)),nativeName=text(column('claims',own,3)),originalName=text(column('claims',own,4)),z=number(column('claims',own,5))} end
  return result
 end
 local function road(index)
  return roadMemo(index,function(id)
   local points={point(column('roads',id,2)),point(column('roads',id,3))};local p={}
   for key,value in pairs(store.commonProperties) do p[key]=value end
   p.connector=text(column('roads',id,5));p.nativeZoneId=text(column('roads',id,6));p.nativeShape=text(column('roads',id,7));p.nativeName=text(column('roads',id,8))
   local width=column('roads',id,9);if width~=0 then p.nativeCorridorWidth=number(width) end
   p.provenance=provenance(column('roads',id,10));local name=labelsVerified and text(column('roads',id,11)) or nil;if name then p.nameEvidence='unique_parallel_native_street_footprint' end
   local ownEdges={};local first,count=column('roads',id,12),column('roads',id,13)
   for edge=first,first+count-1 do ownEdges[#ownEdges+1]=edgeIds[edge] end
   local length=number(column('roads',id,14))
   return {id=roadIds[id],points=points,geometry=points,z=number(column('roads',id,4)),sourceId='local_game',mapSignature=mapSignature,name=name,label=name,properties=p,edges=ownEdges,cumulative={0,length},length=length}
  end)
 end
 local function edge(index)
  return edgeMemo(index,function(id)
   local own=road(column('edges',id,3));local s0,s1=number(column('edges',id,6)),number(column('edges',id,7))
   return {id=edgeIds[id],from=nodeIds[column('edges',id,1)],to=nodeIds[column('edges',id,2)],roadId=own.id,sourceId='local_game',mapSignature=mapSignature,a=point(column('edges',id,4)),b=point(column('edges',id,5)),s0=s0,s1=s1,distance=number(column('edges',id,8)),forward=s1>s0,name=own.name,properties=own.properties}
  end)
 end
 local function node(index)return nodeMemo(index,function(id)return {id=nodeIds[id],point=point(column('nodes',id,1)),out=list('edgeLists',column('nodes',id,2),edgeIds),incoming=list('edgeLists',column('nodes',id,3),edgeIds)}end)end
 local function segment(index)return segmentMemo(index,function(id)local own=road(id);return {id=id,index=1,roadId=own.id,a=own.points[1],b=own.points[2],z=own.z,s0=0,s1=own.length,splits=list('numberLists',column('roads',id,15),nil,number)}end)end
 local function findRoad(id)
  if type(id)~='string' then return nil end
  local low,high=1,#roadIds
  while low<=high do local middle=math.floor((low+high)/2);local own=column('roadOrder',middle,1);if roadIds[own]==id then return own elseif roadIds[own]<id then low=middle+1 else high=middle-1 end end
 end
 local roadMeta={__index=function(value,key)
  local id=value[1]
  if key=='id' then return roadIds[id] elseif key=='name' or key=='label' then return labelsVerified and text(column('roads',id,11)) or nil elseif key=='sourceId' then return 'local_game' elseif key=='mapSignature' then return mapSignature elseif key=='z' then return number(column('roads',id,4)) elseif key=='points' or key=='geometry' then return {point(column('roads',id,2)),point(column('roads',id,3))} elseif key=='width' then return nil end
  return road(id)[key]
 end}
 local roadViews,segmentViews={},{};local geometryMemo,clearGeometry=memo(512)
 local segmentMeta={__index=function(value,key)
  local id=value[1]
  if key=='splits' then return list('numberLists',column('roads',id,15),nil,number) end
  local own=geometryMemo(id,function(index)return {id=index,index=1,roadId=roadIds[index],a=point(column('roads',index,2)),b=point(column('roads',index,3)),z=number(column('roads',index,4)),s0=0,s1=number(column('roads',index,14))}end)
  return own[key]
 end}
 for i=1,#roadIds do roadViews[i]=setmetatable({i},roadMeta);segmentViews[i]=setmetatable({i},segmentMeta);pulse() end
 local function indexed(prefix,ids,decode)
  return setmetatable({},{__index=function(_,id)if type(id)~='string' or id:sub(1,1)~=prefix then return nil end;local index=tonumber(id:sub(2));if not index or index%1~=0 or ids[index]~=id then return nil end;return decode(index)end})
 end
 local function spatial(kind,listKind,values,wrap)
  return setmetatable({},{__index=function(_,key)
   if type(key)~='string' then return nil end
   local low,high=1,sections[kind].count
   while low<=high do local middle=math.floor((low+high)/2);local own=text(column(kind,middle,1));if own==key then local result=list(listKind,column(kind,middle,2),values);return wrap and {ids=result} or result elseif own<key then low=middle+1 else high=middle-1 end end
  end})
 end
 local function keyText(id)
  local key=text(id)
  if mapSignature~=store.mapSignature then
   local suffix=','..store.mapSignature;check(key:sub(-#suffix)==suffix,'Invalid coordinate frame')
   key=key:sub(1,#key-#store.mapSignature)..mapSignature
  end
  return key
 end
 local nodes=indexed('n',nodeIds,node);local edges=indexed('e',edgeIds,edge)
 local roadsById=setmetatable({},{__index=function(_,id)local index=findRoad(id);return index and road(index)end})
 local nodeKeys=setmetatable({},{__index=function(_,key)
  local low,high=1,sections.nodeKeys.count
  while low<=high do local middle=math.floor((low+high)/2);local own=keyText(column('nodeKeys',middle,1));if own==key then return nodeIds[column('nodeKeys',middle,2)] elseif own<key then low=middle+1 else high=middle-1 end end
 end})
 roadMeta[viewKey]=function(value)return road(value[1])end
 segmentMeta[viewKey]=function(value)return segment(value[1])end
 local reader={storage=store,column=column,variable=variable,number=number,text=text,point=point,road=road,node=node,edge=edge,segment=segment,list=list,roadIds=roadIds,nodeIds=nodeIds,edgeIds=edgeIds,roadViews=roadViews,segmentViews=segmentViews,findRoad=findRoad,keyText=keyText}
 function reader.registeredZones(count)registeredZones=count end
 roadMeta[ownerKey]=function(value)if getmetatable(value)==roadMeta then return reader,value[1],'road',token end end
 segmentMeta[ownerKey]=function(value)if getmetatable(value)==segmentMeta then return reader,value[1],'segment',token end end
 function reader.source()
  local coverage={};for key,value in pairs(store.sourceCoverage) do coverage[key]=value end
  if registeredZones then coverage.registeredZones=registeredZones end
  if not labelsVerified then coverage.namedStreets=0;coverage.namedStreetState='pending_current_native_street_verification' end
  return {roads=roadViews,roadsById=roadsById,signature=Data.sourceSignature(store,mapSignature,labelsVerified),geometrySignature=Data.sourceSignature(store,mapSignature,false),mapSignature=mapSignature,coverage=coverage,labelsVerified=labelsVerified,sourceState=labelsVerified and 'verified_native_source' or 'verified_nav_labels_pending',spatial={cellSize=store.roadSpatialCellSize,entries=store.roadSpatialEntries,cells=spatial('roadSpatial','roadLists',roadIds,true)}}end
 function reader.recordSource(signature)
  local records=memo(128)
  return {count=#roadIds,signature=signature,storage=store,idAt=function(index)return roadIds[index]end,indexOf=findRoad,
   has=function(id)return findRoad(id)~=nil end,
   resolve=function(id)
    local index=findRoad(id);if not index then return nil end
    return records(index,function(own)
     local value=roadIds[own]
     return {id=value,kind='road',name=labelsVerified and text(column('roads',own,11)) or nil,properties={category='road'},
      claims={{id='street:'..value,sourceId='local_streets',lineageId=mapSignature,evidence='placement',applicability='matched',certainty='native_road_metadata'}}}
    end)
   end}
 end
 function reader.graph()return {nodes=nodes,nodeIds=nodeIds,nodeKeys=nodeKeys,edges=edges,edgeIds=edgeIds,roads=roadViews,roadsById=roadsById,segments=segmentViews,spatial=spatial('spatial','segmentLists'),cellSize=store.cellSize,coverage=store.graphCoverage,warnings={}}end
 function reader.project(selected,settings,pulse)
  pulse=pulse or function()end
  local chosen,segmentIds,indices={},{},{}
  local previous=0
  for i,value in ipairs(selected) do
   local index=type(value)=='table' and getmetatable(value)==roadMeta and value[1] or findRoad(value.id)
   check(index and index>previous and not chosen[index],"Cached membership must preserve the exact native source sequence")
   chosen[index]=true;segmentIds[index]=i;indices[i]=index;previous=index;pulse()
  end
  local maximum=math.min(250000,settings.maxSegments or 250000)
  check(#indices<=maximum,"Road segment limit exceeded")
  local coverage={roads=#indices,segments=#indices,nodes=0,directedEdges=0,grade=settings.inferCrossings and 'includes_inference' or 'known_levels_only',drivability='street geometry is not certified drivable coverage',unknownCrossings=0,indexedCandidatePairs=0,indexedCellVisits=0}
  local warnings={}
  if settings.inferCrossings then warnings[1]='Crossing connectivity includes opt-in geometric inference. Grade is unverified.' end
  if #indices==#roadIds then
   check(store.graphCoverage.indexedCandidatePairs<=(settings.maxIntersectionCandidates or 3000000) and store.graphCoverage.indexedCellVisits<=(settings.maxSpatialCells or 2000000),"Cached graph exceeds requested limits")
   local graph=reader.graph();local own={};for key,value in pairs(store.graphCoverage) do own[key]=value end
   own.grade=coverage.grade;graph.coverage=own;graph.warnings=warnings
   return graph,{eligible=true,edges=#edgeIds,highway=#edgeIds,surface=#edgeIds}
  end
  local cuts,splitRows,firstEdge,edgeCounts={},{},{},{}
  for _,index in ipairs(indices) do cuts[index]={1,2} end
  for _,index in ipairs(indices) do
   local packed=variable('earlierPairs',index)
   check(#packed%6==0,"Invalid cached candidate row")
   for offset=1,#packed,6 do
    local other,pattern=ordinal(packed,offset),ordinal(packed,offset+3)
    if chosen[other] then
     coverage.indexedCandidatePairs=coverage.indexedCandidatePairs+1
     check(coverage.indexedCandidatePairs<=(settings.maxIntersectionCandidates or 3000000),"Indexed intersection candidate limit exceeded")
     if pattern~=0 then
      for field=1,4 do
       local token=column('cutPatterns',pattern,field)
       if token~=0 then local target=field==1 or field==3;local list=cuts[target and index or other];list[#list+1]=token end
      end
     end
    end
    pulse()
   end
  end
  local function parameter(token)
   if token==1 then return 0 elseif token==2 then return 1 end
   return number(column('extraCuts',token-2,1))
  end
  local function pointReference(index,token)
   return token==1 and column('roads',index,16) or token==2 and column('roads',index,17) or column('extraCuts',token-2,2)
  end
  local function positionReference(index,token)
   return token==1 and store.zeroNumber or token==2 and column('roads',index,14) or column('extraCuts',token-2,3)
  end
  local function parameterReference(token)
   return token==1 and store.zeroNumber or token==2 and store.oneNumber or column('extraCuts',token-2,1)
  end
  local function word(value)
   check(value>=0 and value<262144 and value%1==0,"Projected cache ordinal exceeds its bound")
   local a=math.floor(value/4096)%64+1;local b=math.floor(value/64)%64+1;local c=value%64+1
   return alphabet:sub(a,a)..alphabet:sub(b,b)..alphabet:sub(c,c)
  end
  local projectedNodes,projectedNodeIds,projectedKeys,projectedEdgeIds={},{},{},{}
  local edgeBlocks,edgeRows={},{}
  local function appendEdge(from,to,index,a,b,s0,s1)
   if math.abs(number(s1)-number(s0))<0.000001 then return end
   local count=#projectedEdgeIds+1;local id=edgeIds[count] or 'e'..count
   projectedEdgeIds[count]=id
   edgeRows[#edgeRows+1]=word(from)..word(to)..word(index)..word(a)..word(b)..word(s0)..word(s1)
   if #edgeRows==64 then edgeBlocks[#edgeBlocks+1]=table.concat(edgeRows);edgeRows={} end
   projectedNodes[projectedNodeIds[from]].out[#projectedNodes[projectedNodeIds[from]].out+1]=id
   projectedNodes[projectedNodeIds[to]].incoming[#projectedNodes[projectedNodeIds[to]].incoming+1]=id
  end
  for segmentIndex,index in ipairs(indices) do
   local raw=cuts[index];table.sort(raw,function(a,b)return parameter(a)<parameter(b)end)
   local packed={};for _,token in ipairs(raw) do packed[#packed+1]=word(parameterReference(token));pulse() end
   splitRows[segmentIndex]=table.concat(packed)
   local unique,last={},nil
   for _,token in ipairs(raw) do local t=parameter(token);if last==nil or math.abs(t-last)>0.000001 then unique[#unique+1]=token;last=t end;pulse() end
   firstEdge[index]=#projectedEdgeIds+1
   local priorNode,priorPoint,priorPosition
   for _,token in ipairs(unique) do
    local pointIndex=pointReference(index,token);local current=point(pointIndex);local key=keyText(column('points',pointIndex,4))
    local nodeId=projectedKeys[key]
    if not nodeId then
     local count=#projectedNodeIds+1;nodeId=nodeIds[count] or 'n'..count
     projectedNodeIds[count]=nodeId;projectedKeys[key]=nodeId
     projectedNodes[nodeId]={id=nodeId,point=current,out={},incoming={}}
    end
    local nodeIndex=tonumber(nodeId:sub(2));local position=positionReference(index,token)
    if priorNode then appendEdge(priorNode,nodeIndex,index,priorPoint,pointIndex,priorPosition,position);appendEdge(nodeIndex,priorNode,index,pointIndex,priorPoint,position,priorPosition) end
    priorNode,priorPoint,priorPosition=nodeIndex,pointIndex,position;pulse()
   end
   edgeCounts[index]=#projectedEdgeIds-firstEdge[index]+1
   cuts[index]=nil
   local a,b=point(column('roads',index,2)),point(column('roads',index,3))
   coverage.indexedCellVisits=coverage.indexedCellVisits+(math.floor(math.max(a.x,b.x)/store.cellSize)-math.floor(math.min(a.x,b.x)/store.cellSize)+1)*(math.floor(math.max(a.y,b.y)/store.cellSize)-math.floor(math.min(a.y,b.y)/store.cellSize)+1)
   check(coverage.indexedCellVisits<=(settings.maxSpatialCells or 2000000),"Spatial cell work limit exceeded")
   pulse({phase='native_cached_projection',processed=segmentIndex,total=#indices,progress=segmentIndex/math.max(1,#indices)})
  end
  if #edgeRows>0 then edgeBlocks[#edgeBlocks+1]=table.concat(edgeRows) end
  local projectedEdgeMemo=memo(128);local projectedRoadMemo=memo(128)
  local function projectedRoad(index)
   return projectedRoadMemo(index,function(own)
    local original=road(own);local value={};for key,item in pairs(original) do value[key]=item end
    value.edges={};for i=firstEdge[own],firstEdge[own]+edgeCounts[own]-1 do value.edges[#value.edges+1]=projectedEdgeIds[i] end
    return value
   end)
  end
  local projectedEdges=setmetatable({},{__index=function(_,id)
   if type(id)~='string' or id:sub(1,1)~='e' then return nil end
   local index=tonumber(id:sub(2));if not index or projectedEdgeIds[index]~=id then return nil end
   return projectedEdgeMemo(index,function(own)
    local block=edgeBlocks[math.floor((own-1)/64)+1];local offset=((own-1)%64)*21+1
    local from,to,roadIndex=ordinal(block,offset),ordinal(block,offset+3),ordinal(block,offset+6)
    local a,b=point(ordinal(block,offset+9)),point(ordinal(block,offset+12));local s0,s1=number(ordinal(block,offset+15)),number(ordinal(block,offset+18));local source=road(roadIndex)
    return {id=id,from=projectedNodeIds[from],to=projectedNodeIds[to],roadId=source.id,sourceId='local_game',mapSignature=mapSignature,a=a,b=b,s0=s0,s1=s1,distance=math.sqrt((b.x-a.x)^2+(b.y-a.y)^2),forward=s1>s0,name=source.name,properties=source.properties}
   end)
  end})
  local projectedRoads,projectedSegments={},{}
  local roadProjectionMeta={__index=function(value,key)return projectedRoad(value[1])[key]end}
  local segmentProjectionMeta={__index=function(value,key)
   local i=value[1];local index=indices[i]
   if key=='id' then return i elseif key=='splits' then local result={};local packed=splitRows[i];for offset=1,#packed,3 do result[#result+1]=number(ordinal(packed,offset)) end;return result end
   return segment(index)[key]
  end}
  for i,index in ipairs(indices) do projectedRoads[i]=setmetatable({index},roadProjectionMeta);projectedSegments[i]=setmetatable({i},segmentProjectionMeta) end
  roadProjectionMeta[viewKey]=function(value)return projectedRoad(value[1])end
  roadProjectionMeta[ownerKey]=function(value)if getmetatable(value)==roadProjectionMeta then return reader,value[1],'projectedRoad',token end end
  segmentProjectionMeta[viewKey]=function(value)local own={};for key,item in pairs(segment(indices[value[1]])) do own[key]=item end;own.id=value[1];own.splits=projectedSegments[value[1]].splits;return own end
  local projectedById=setmetatable({},{__index=function(_,id)local index=findRoad(id);return index and chosen[index] and projectedRoad(index) or nil end})
  local projectedSpatialMemo=memo(128)
  local baseSpatial=spatial('spatial','segmentLists')
  local projectedSpatial=setmetatable({},{__index=function(_,key)
   return projectedSpatialMemo(key,function(own)
    local result={};for _,index in ipairs(baseSpatial[own] or {}) do if segmentIds[index] then result[#result+1]=segmentIds[index] end end
    return #result>0 and result or false
   end) or nil
  end})
  coverage.nodes=#projectedNodeIds;coverage.directedEdges=#projectedEdgeIds
  return {nodes=projectedNodes,nodeIds=projectedNodeIds,nodeKeys=projectedKeys,edges=projectedEdges,edgeIds=projectedEdgeIds,roads=projectedRoads,roadsById=projectedById,segments=projectedSegments,spatial=projectedSpatial,cellSize=store.cellSize,coverage=coverage,warnings=warnings},
   {eligible=true,edges=#projectedEdgeIds,highway=#projectedEdgeIds,surface=#projectedEdgeIds}
 end
 function reader.validate(pulse)
  pulse=pulse or function()end
  local function integer(value,minimum,maximum)return type(value)=="number" and value%1==0 and value>=minimum and value<=maximum end
  local function reference(value,maximum)check(integer(value,1,maximum),"Native cache reference outside bounds");return value end
  local common={clearanceConfidence='unknown',coverage='native_nav_corridor',directionConfidence='unknown',dynamicObstructions='unknown',level='explicit_native_metadata',physicalGrade='unverified',sourceResolution='native_registry_only',vehicleSuitability='unknown',widthConfidence='unknown'}
  local fields=0
  for key,value in pairs(store.commonProperties or {}) do check(common[key]==value,"Invalid native property template");fields=fields+1 end
  check(fields==9 and store.cellSize==128 and store.roadSpatialCellSize==1024,"Unsupported native cache template")
  check(store.sourceCoverage.state=='partial' and store.sourceCoverage.source=='active_native_nav_registry' and store.sourceCoverage.mapOverrides=='native_registry_only_unverified',"Native cache cannot certify physical coverage")
  check(store.graphCoverage.grade=='known_levels_only' and store.graphCoverage.drivability=='street geometry is not certified drivable coverage',"Native cached grade is unverified")
  local total=0
  for kind,width in pairs(widths) do
   local section=check(sections[kind],"Missing native cache section")
   check(integer(section.count,0,262143) and section.width==width and type(section.blocks)=="table","Invalid native cache section")
   if width>0 then
    check(#section.blocks==math.ceil(section.count/64),"Invalid fixed section pages")
    for page,block in ipairs(section.blocks) do
     local rows=math.min(64,section.count-(page-1)*64)
     check(type(block)=="string" and #block==rows*width and not block:find("[^A-Za-z0-9+/]"),"Invalid fixed section bytes")
     total=total+#block;pulse()
    end
   else
    check(type(section.starts)=="table" and #section.starts==#section.blocks,"Invalid variable section pages")
    if section.count>0 then check(section.starts[1]==1,"Invalid first variable row") end
    for page,block in ipairs(section.blocks) do
     local first=section.starts[page];local rows=(section.starts[page+1] or section.count+1)-first
     check(integer(first,1,section.count) and rows>=1 and rows<=64 and type(block)=="string" and #block<=32768 and #block>=(rows+1)*3,"Invalid variable page")
     local previous=0
     for row=0,rows do local offset=ordinal(block,row*3+1);check(offset>=previous and offset<=#block-(rows+1)*3,"Invalid variable offsets");previous=offset end
     check(previous==#block-(rows+1)*3,"Invalid variable tail")
     total=total+#block;pulse()
    end
   end
  end
  check(total<=8388608 and sections.roads.count>0 and sections.nodes.count>0 and sections.edges.count>0,"Native cache capacity exceeded")
  check(sections.roads.count<=100000 and sections.edges.count<=250000 and sections.nodeKeys.count==sections.nodes.count,"Native cache topology bounds exceeded")
  local checked={}
  for _,kind in ipairs({'points','claims','roads','nodes','edges','spatial','roadSpatial','nodeKeys','extraCuts','cutPatterns','roadOrder'}) do
   local section=sections[kind];local rows={};checked[kind]=rows
   for index=1,section.count do
    local block=section.blocks[math.floor((index-1)/64)+1];local offset=((index-1)%64)*section.width+1;local row={}
    for field=1,section.width/3 do row[field]=ordinal(block,offset+(field-1)*3) end
    rows[index]=row;pulse()
   end
  end
  local function column(kind,index,field)local row=checked[kind][index];check(row,"Native cache row outside bounds");return row[field]end
  local values={}
  for i=1,sections.numbers.count do values[i]=number(i);pulse() end
  local points={}
  for i=1,sections.points.count do
   local x=values[reference(column('points',i,1),#values)];local y=values[reference(column('points',i,2),#values)];local z=values[reference(column('points',i,3),#values)]
   check(math.abs(x)<=10000000 and math.abs(y)<=10000000 and integer(z,-32,64),"Native cache point outside bounds")
   local key=column('points',i,4);check(key==0 or integer(key,1,sections.strings.count),"Invalid native point key")
   points[i]={x,y,z,key};pulse()
  end
  for i=1,sections.claims.count do
   local zone=text(reference(column('claims',i,1),sections.strings.count));local shape=text(reference(column('claims',i,2),sections.strings.count))
   check(zone:match("^zone:%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x$") and (shape=='rectangle' or shape=='polygon' or shape=='polyline'),"Invalid native claim")
   reference(column('claims',i,3),sections.strings.count);reference(column('claims',i,4),sections.strings.count)
   check(integer(values[reference(column('claims',i,5),#values)],-32,64),"Invalid native claim floor");pulse()
  end
  local nextEdge=1
  for i,id in ipairs(roadIds) do
   check(type(id)=='string' and id:match("^nav:%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x$"),"Invalid native road ID")
   local a=points[reference(column('roads',i,2),#points)];local b=points[reference(column('roads',i,3),#points)]
   local z=values[reference(column('roads',i,4),#values)]
   check(a[3]==z and b[3]==z,"Native cached road floor mismatch")
   local role=text(reference(column('roads',i,5),sections.strings.count));check(role=='cell_spoke' or role=='overlap_portal' or role=='native_centerline',"Invalid native connector")
   local nativeShape=text(reference(column('roads',i,7),sections.strings.count));check(nativeShape=='rectangle' or nativeShape=='polygon' or nativeShape=='polyline' or nativeShape=='multiple',"Invalid native shape")
   for _,field in ipairs({6,8,11}) do local own=column('roads',i,field);check(own==0 or integer(own,1,sections.strings.count),"Invalid native road text reference") end
   local width=column('roads',i,9);check(width==0 or values[reference(width,#values)]>0,"Invalid native corridor metadata width")
   reference(column('roads',i,15),sections.numberLists.count);reference(column('roads',i,16),#points);reference(column('roads',i,17),#points)
   local first,count=column('roads',i,12),column('roads',i,13)
   check(first==nextEdge and count>=1 and first+count-1<=#edgeIds,"Invalid native road edge range");nextEdge=first+count
   local length=values[reference(column('roads',i,14),#values)]
   check(length>0 and math.abs(length-math.sqrt((b[1]-a[1])^2+(b[2]-a[2])^2))<=0.000001,"Invalid native road length")
   local claims=list('claimLists',reference(column('roads',i,10),sections.claimLists.count));check(#claims>=1 and #claims<=64,"Invalid native road lineage")
   for _,claim in ipairs(claims) do reference(claim,sections.claims.count) end
   pulse()
  end
  check(nextEdge==#edgeIds+1,"Incomplete native road ranges")
  local outCount,inCount=0,0
  for i=1,#nodeIds do
   local pointIndex=reference(column('nodes',i,1),#points);check(points[pointIndex][4]~=0,"Native cached node has no canonical key")
   for field=2,3 do
    local ids=list('edgeLists',reference(column('nodes',i,field),sections.edgeLists.count));local previous=0
    for _,edgeIndex in ipairs(ids) do
     check(edgeIndex>previous and edgeIndex<=#edgeIds and column('edges',edgeIndex,field==2 and 1 or 2)==i,"Invalid native adjacency")
     previous=edgeIndex
    end
    if field==2 then outCount=outCount+#ids else inCount=inCount+#ids end
   end
   pulse()
  end
  check(outCount==#edgeIds and inCount==#edgeIds,"Incomplete native adjacency")
  for i=1,#edgeIds do
   local from=reference(column('edges',i,1),#nodeIds);local to=reference(column('edges',i,2),#nodeIds);local roadIndex=reference(column('edges',i,3),#roadIds)
   local a=points[reference(column('edges',i,4),#points)];local b=points[reference(column('edges',i,5),#points)]
   local na=points[column('nodes',from,1)];local nb=points[column('nodes',to,1)]
   check(a[3]==na[3] and b[3]==nb[3] and math.abs(a[1]-na[1])<=0.000001 and math.abs(a[2]-na[2])<=0.000001 and math.abs(b[1]-nb[1])<=0.000001 and math.abs(b[2]-nb[2])<=0.000001,"Native edge endpoints do not match nodes")
   local s0=values[reference(column('edges',i,6),#values)];local s1=values[reference(column('edges',i,7),#values)];local distance=values[reference(column('edges',i,8),#values)]
   local length=values[column('roads',roadIndex,14)]
   local first,count=column('roads',roadIndex,12),column('roads',roadIndex,13)
   check(i>=first and i<first+count and distance>0 and s0>=-0.000001 and s1>=-0.000001 and s0<=length+0.000001 and s1<=length+0.000001,"Invalid native edge interval")
   check(math.abs(s1-s0)>=0.000001 and math.abs(math.abs(s1-s0)-distance)<=0.000001,"Native edge interval does not match its distance")
   local ra=points[column('roads',roadIndex,2)];local rb=points[column('roads',roadIndex,3)]
   check(a[3]==ra[3] and b[3]==rb[3] and math.abs(a[1]-(ra[1]+(rb[1]-ra[1])*s0/length))<=0.000001 and math.abs(a[2]-(ra[2]+(rb[2]-ra[2])*s0/length))<=0.000001
    and math.abs(b[1]-(ra[1]+(rb[1]-ra[1])*s1/length))<=0.000001 and math.abs(b[2]-(ra[2]+(rb[2]-ra[2])*s1/length))<=0.000001,"Native edge endpoints do not match the road interval")
   check(math.abs(distance-math.sqrt((b[1]-a[1])^2+(b[2]-a[2])^2))<=0.000001,"Invalid native edge distance")
   pulse({phase='native_cache_validate_edges',processed=i,total=#edgeIds,progress=i/#edgeIds})
  end
  local visits=0;local previousKey
  for i=1,sections.spatial.count do
   local key=text(column('spatial',i,1));check(type(key)=='string' and (not previousKey or previousKey<key),"Invalid native spatial ordering");previousKey=key
   local x,y=key:match('^(%-?%d+),(%-?%d+)$');x,y=tonumber(x),tonumber(y);check(x and y,"Invalid native cell key")
   local ids=list('segmentLists',reference(column('spatial',i,2),sections.segmentLists.count));local previous=0
   for _,id in ipairs(ids) do
    check(id>previous and id<=#roadIds,"Invalid native spatial member");previous=id
    local a=points[column('roads',id,2)];local b=points[column('roads',id,3)]
    check(x>=math.floor(math.min(a[1],b[1])/store.cellSize) and x<=math.floor(math.max(a[1],b[1])/store.cellSize) and y>=math.floor(math.min(a[2],b[2])/store.cellSize) and y<=math.floor(math.max(a[2],b[2])/store.cellSize),"Native spatial member outside its cell")
    visits=visits+1
   end
   pulse()
  end
  local expectedVisits=0
  for i=1,#roadIds do local a=points[column('roads',i,2)];local b=points[column('roads',i,3)];expectedVisits=expectedVisits+(math.floor(math.max(a[1],b[1])/store.cellSize)-math.floor(math.min(a[1],b[1])/store.cellSize)+1)*(math.floor(math.max(a[2],b[2])/store.cellSize)-math.floor(math.min(a[2],b[2])/store.cellSize)+1);pulse() end
  check(visits==expectedVisits and visits==store.graphCoverage.indexedCellVisits,"Incomplete native spatial index")
  return {eligible=true,edges=#edgeIds,highway=#edgeIds,surface=#edgeIds}
 end
 function reader.clear()scalar.clear();clearRoads();clearNodes();clearEdges();clearSegments();clearGeometry()end
 function reader.unwrap(value)if type(value)=='table' and getmetatable(value)==roadMeta then return road(value[1]) end;return value end
 function reader.exportGraph()
  local result={nodes={},nodeIds=nodeIds,nodeKeys={},edges={},edgeIds=edgeIds,roads={},roadsById={},segments={},spatial={},cellSize=store.cellSize,coverage=store.graphCoverage,warnings={}}
  for i,id in ipairs(nodeIds) do result.nodes[id]=node(i) end
  for i=1,sections.nodeKeys.count do result.nodeKeys[keyText(column('nodeKeys',i,1))]=nodeIds[column('nodeKeys',i,2)] end
  for i,id in ipairs(edgeIds) do result.edges[id]=edge(i) end
  for i,id in ipairs(roadIds) do local own=road(i);result.roads[i]=own;result.roadsById[id]=own;result.segments[i]=segment(i) end
  for i=1,sections.spatial.count do result.spatial[text(column('spatial',i,1))]=list('segmentLists',column('spatial',i,2)) end
  return result
 end
 return reader,token
end
local function multiply(a,b,modulus)
 local low=b%65536
 local high=math.floor(b/65536)
 return ((a*low)%modulus+((a*high)%modulus)*65536)%modulus
end
function Data.sourceSignature(store,mapSignature,labelsVerified)
 if labelsVerified~=false and mapSignature==store.mapSignature then return store.sourceSignature end
 local suffix=check(labelsVerified==false and store.unlabelledSuffix or store.sourceSuffix,"Cached source has no coordinate-frame binding")
 local h,g=5381,7;local prefix=mapSignature.."|"
 for i=1,#prefix do h=(h*33+prefix:byte(i))%4294967296;g=(g*65599+prefix:byte(i))%2147483647 end
 h=(multiply(h,suffix.power1,4294967296)+suffix.tail1)%4294967296
 g=(multiply(g,suffix.power2,2147483647)+suffix.tail2)%2147483647
 return string.format("%08x%08x",h,g)
end
function Data.unwrap(value)
 if type(value)~="table" then return value end
 local meta=getmetatable(value);local marker=meta and meta[viewKey]
 return type(marker)=="function" and marker(value) or value
end
function Data.owner(value)
 if type(value)~="table" then return nil end
 local meta=getmetatable(value);local marker=meta and meta[ownerKey]
 if type(marker)=="function" then return marker(value) end
end
return Data
